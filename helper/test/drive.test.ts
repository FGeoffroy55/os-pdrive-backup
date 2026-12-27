import { beforeEach, describe, expect, test } from 'bun:test';
import { backup, backupPattern, fetchBackup, listBackups, parseFolder, type Drive, type DriveNode } from '../src/drive';

type Entry = { node: DriveNode; parent: string; content?: Buffer };

/** In-memory fake Drive with the rules that matter: unique names, deletion only from the trash. */
class FakeDrive implements Drive {
    entries = new Map<string, Entry>();
    deleted: string[] = [];
    corrupt = false;
    failTrash = false;
    offline = false;
    downloads = 0;
    private next = 1;
    constructor() {
        this.add('', 'root', 'folder');
    }
    add(parent: string, name: string, type: string, content?: Buffer) {
        for (const entry of this.entries.values()) {
            if (parent && entry.parent === parent && !entry.node.trashTime && entry.node.name.ok && entry.node.name.value === name) {
                throw new Error(`exists: ${name}`);
            }
        }
        const uid = `n${this.next++}`;
        const node: DriveNode = {
            uid, type, name: { ok: true, value: name }, creationTime: new Date(0),
            activeRevision: content ? { claimedSize: content.length } : undefined,
        };
        this.entries.set(uid, { node, parent, content });
        return node;
    }
    async getMyFilesRootFolder() {
        return this.entries.get('n1')!.node;
    }
    async *iterateFolderChildren(parent: string) {
        for (const entry of [...this.entries.values()]) {
            if (entry.parent === parent && !entry.node.trashTime) yield entry.node;
        }
    }
    async createFolder(parent: string, name: string) {
        return this.add(parent, name, 'folder');
    }
    async getFileUploader(parent: string, name: string, metadata: { expectedSize: number }) {
        return {
            uploadFromStream: async (stream: ReadableStream) => {
                const content = Buffer.from(await new Response(stream).arrayBuffer());
                expect(content.length).toBe(metadata.expectedSize);
                const node = this.add(parent, name, 'file', this.corrupt ? Buffer.from('x') : content);
                return { completion: async () => ({ nodeUid: node.uid }) };
            },
        };
    }
    async getFileDownloader(uid: string) {
        this.downloads++;
        if (this.offline) throw new Error('network lost');
        const content = this.entries.get(uid)!.content!;
        return {
            downloadToStream: (stream: WritableStream) => ({
                completion: async () => {
                    const writer = stream.getWriter();
                    await writer.write(content.subarray(0, 3));
                    await writer.write(content.subarray(3));
                    await writer.close();
                },
            }),
        };
    }
    async *trashNodes(uids: string[]) {
        for (const uid of uids) {
            if (this.failTrash) {
                yield { uid, ok: false as const, error: new Error('refused') };
                continue;
            }
            this.entries.get(uid)!.node.trashTime = new Date();
            yield { uid, ok: true as const };
        }
    }
    async *deleteNodes(uids: string[]) {
        for (const uid of uids) {
            expect(this.entries.get(uid)!.node.trashTime).toBeDefined();
            this.entries.delete(uid);
            this.deleted.push(uid);
            yield { uid, ok: true as const };
        }
    }
}

const name = (day: number, suffix = '') => `fw.lan-202612${String(day).padStart(2, '0')}-101500-0001${suffix}.xml`;
const request = (day: number, extra = {}) => ({
    folder: 'OPNsense/Backups', prefix: 'fw.lan', name: name(day), keep: 3, prune: 'trash' as const, ...extra,
});
const xml = Buffer.from('<opnsense>é</opnsense>');
let drive: FakeDrive;
beforeEach(() => {
    drive = new FakeDrive();
});

describe('backup', () => {
    test('creates the folder, uploads, reads back', async () => {
        const result = await backup(drive, request(1), xml);
        expect(result).toMatchObject({ uploaded: true, removed: [], warnings: [] });
        expect(result.files.map((f) => f.name)).toEqual([name(1)]);
        expect((await fetchBackup(drive, 'OPNsense/Backups', 'fw.lan', name(1))).equals(xml)).toBe(true);
    });
    test('same configuration: no second upload, no duplicate folder', async () => {
        await backup(drive, request(1), xml);
        const count = drive.entries.size;
        expect((await backup(drive, request(1), xml)).uploaded).toBe(false);
        expect(drive.entries.size).toBe(count);
    });
    test('keeps the N most recent and moves the rest to the trash', async () => {
        for (const day of [1, 2, 3, 4]) await backup(drive, request(day), xml);
        const result = await backup(drive, request(5), xml);
        expect(result.files.map((f) => f.name)).toEqual([name(5), name(4), name(3)]);
        expect(result.removed).toEqual([name(2)]);
        expect(drive.deleted).toEqual([]);
    });
    test('permanent deletion if requested, keeps everything with 0', async () => {
        for (const day of [1, 2, 3, 4, 5]) await backup(drive, request(day, { keep: 0 }), xml);
        expect(await listBackups(drive, 'OPNsense/Backups', 'fw.lan')).toHaveLength(5);
        const result = await backup(drive, request(6, { keep: 1, prune: 'delete' }), xml);
        expect(result.removed).toHaveLength(5);
        expect(drive.deleted).toHaveLength(5);
    });
    test('leaves other files and other firewalls alone', async () => {
        await backup(drive, request(1), xml);
        const folder = [...drive.entries.values()].find((e) => e.node.name.ok && e.node.name.value === 'Backups')!.node.uid;
        const others = ['notes.txt', 'fwxlan-20261201-101500-0001.xml', 'fw.lan-photo.xml', 'other-20261201-101500-0001.xml'];
        for (const other of others) drive.add(folder, other, 'file', xml);
        await backup(drive, request(2, { keep: 1, prune: 'delete' }), xml);
        const left = [...drive.entries.values()].map((e) => (e.node.name.ok ? e.node.name.value : ''));
        expect(left).toEqual(expect.arrayContaining([...others, name(2)]));
        expect(left).not.toContain(name(1));
    });
    test('read-back differs: fails, file discarded, nothing deleted', async () => {
        for (const day of [1, 2, 3]) await backup(drive, request(day), xml);
        drive.corrupt = true;
        await expect(backup(drive, request(4, { keep: 1 }), xml)).rejects.toThrow('Verification failed');
        expect((await listBackups(drive, 'OPNsense/Backups', 'fw.lan')).map((f) => f.name)).toEqual([name(3), name(2), name(1)]);
    });
    test('read-back interrupted: fails, file discarded, uploaded again later', async () => {
        for (const day of [1, 2]) await backup(drive, request(day), xml);
        drive.offline = true;
        await expect(backup(drive, request(3, { keep: 1 }), xml)).rejects.toThrow('Verification failed');
        drive.offline = false;
        expect((await listBackups(drive, 'OPNsense/Backups', 'fw.lan')).map((f) => f.name)).toEqual([name(2), name(1)]);
        expect((await backup(drive, request(3), xml)).uploaded).toBe(true);
    });
    test('unverified leftover: checked, kept if identical, otherwise replaced', async () => {
        await backup(drive, request(1), xml);
        expect((await backup(drive, request(1), xml)).uploaded).toBe(false);
        // Interruption such that the damaged file could not be discarded.
        Object.assign(drive, { corrupt: true, failTrash: true });
        await expect(backup(drive, request(2), xml)).rejects.toThrow('Verification failed');
        await expect(backup(drive, request(2), xml)).rejects.toThrow('Cannot remove the unverified backup');
        Object.assign(drive, { corrupt: false, failTrash: false });
        expect((await backup(drive, request(2, { verified: name(1) }), xml)).uploaded).toBe(true);
        expect(await fetchBackup(drive, 'OPNsense/Backups', 'fw.lan', name(2))).toEqual(xml);
    });
    test('already verified: neither read back nor uploaded again, even if encryption changes the content', async () => {
        const encrypted = { name: name(1, '.enc') };
        await backup(drive, request(1, encrypted), Buffer.from('salt 1'));
        const { downloads } = drive;
        const again = await backup(drive, request(1, { ...encrypted, verified: encrypted.name }), Buffer.from('salt 2'));
        expect([again.uploaded, drive.downloads]).toEqual([false, downloads]);
    });
    test('cleanup refused: warning only', async () => {
        await backup(drive, request(1), xml);
        drive.failTrash = true;
        const result = await backup(drive, request(2, { keep: 1 }), xml);
        expect(result.warnings).toHaveLength(1);
        expect(result.files).toHaveLength(2);
    });
    test('refuses empty content, an unexpected name, a file in place of the folder', async () => {
        await expect(backup(drive, request(1), Buffer.alloc(0))).rejects.toThrow('empty');
        await expect(backup(drive, request(1, { name: 'x.xml' }), xml)).rejects.toThrow('Unexpected');
        drive.add('n1', 'OPNsense', 'file', xml);
        await expect(backup(drive, request(1), xml)).rejects.toThrow('not a folder');
    });
});

test('listing a missing folder: empty, without creating it', async () => {
    expect(await listBackups(drive, 'Missing', 'fw.lan')).toEqual([]);
    expect(drive.entries.size).toBe(1);
});
test('names and paths', () => {
    expect(parseFolder('/A//B/')).toEqual(['A', 'B']);
    for (const bad of ['', '/', 'A/../B']) expect(() => parseFolder(bad)).toThrow();
    expect(backupPattern('a.b').test('a.b-20261201-101500-0001.enc.xml')).toBe(true);
    expect(backupPattern('a.b').test('aXb-20261201-101500-0001.xml')).toBe(false);
});
