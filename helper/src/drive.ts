// Backup logic, independent of the connection: can be tested with a fake Drive.
import { createHash } from 'node:crypto';

/** Part of ProtonDriveClient used here. */
export interface DriveNode {
    uid: string;
    type: string;
    name: { ok: true; value: string } | { ok: false; error: unknown };
    creationTime: Date;
    trashTime?: Date;
    activeRevision?: { claimedSize?: number };
}
type NodeResult = { uid: string; ok: true } | { uid: string; ok: false; error: Error };
export interface Drive {
    getMyFilesRootFolder(): Promise<DriveNode>;
    iterateFolderChildren(parent: string): AsyncIterable<DriveNode>;
    createFolder(parent: string, name: string): Promise<DriveNode>;
    getFileUploader(
        parent: string,
        name: string,
        metadata: { mediaType: string; expectedSize: number; expectedSha1: string; modificationTime: Date },
    ): Promise<{
        uploadFromStream(stream: ReadableStream, thumbnails: []): Promise<{ completion(): Promise<{ nodeUid: string }> }>;
    }>;
    getFileDownloader(uid: string): Promise<{ downloadToStream(stream: WritableStream): { completion(): Promise<void> } }>;
    trashNodes(uids: string[]): AsyncIterable<NodeResult>;
    deleteNodes(uids: string[]): AsyncIterable<NodeResult>;
}

export interface RemoteBackup {
    name: string;
    size: number | null;
    created: string;
}
export interface BackupRequest {
    folder: string;
    prefix: string;
    name: string;
    /** Number of backups to keep; 0 = all. */
    keep: number;
    /** "trash": Proton trash; "delete": permanent deletion. */
    prune: 'trash' | 'delete';
    /** Name of the last backup successfully read back: the only one that is not checked again. */
    verified?: string | null;
}
export interface BackupResult {
    uploaded: boolean;
    files: RemoteBackup[];
    removed: string[];
    warnings: string[];
}

export function parseFolder(folder: string): string[] {
    const parts = folder.split('/').map((part) => part.trim()).filter(Boolean);
    if (!parts.length || parts.some((part) => part === '.' || part === '..')) {
        throw new Error(`Invalid remote folder: ${folder}`);
    }
    return parts;
}

/**
 * Names created by the plugin: <prefix>-YYYYMMDD-HHMMSS-ffff[.enc].xml. Only these files are
 * listed, downloaded or deleted: the rest of the folder is never touched.
 */
export function backupPattern(prefix: string): RegExp {
    return new RegExp(`^${RegExp.escape(prefix)}-\\d{8}-\\d{6}-\\d{4}(\\.enc)?\\.xml$`);
}

export async function findFolder(drive: Drive, folder: string, create: boolean): Promise<string | null> {
    let uid = (await drive.getMyFilesRootFolder()).uid;
    for (const name of parseFolder(folder)) {
        let next: string | undefined;
        for await (const node of drive.iterateFolderChildren(uid)) {
            if (node.name.ok && node.name.value === name && !node.trashTime) {
                if (node.type !== 'folder') {
                    throw new Error(`"${name}" exists on Proton Drive but is not a folder`);
                }
                next = node.uid;
            }
        }
        if (!next) {
            if (!create) {
                return null;
            }
            next = (await drive.createFolder(uid, name)).uid;
        }
        uid = next;
    }
    return uid;
}

/** Existing backups, from newest to oldest. */
async function backupNodes(drive: Drive, folderUid: string, prefix: string) {
    const pattern = backupPattern(prefix);
    const found: { uid: string; info: RemoteBackup }[] = [];
    for await (const node of drive.iterateFolderChildren(folderUid)) {
        if (node.type === 'file' && !node.trashTime && node.name.ok && pattern.test(node.name.value)) {
            found.push({
                uid: node.uid,
                info: {
                    name: node.name.value,
                    size: node.activeRevision?.claimedSize ?? null,
                    created: node.creationTime.toISOString(),
                },
            });
        }
    }
    return found.sort((a, b) => (a.info.name < b.info.name ? 1 : a.info.name > b.info.name ? -1 : 0));
}

export async function listBackups(drive: Drive, folder: string, prefix: string): Promise<RemoteBackup[]> {
    const uid = await findFolder(drive, folder, false);
    return uid ? (await backupNodes(drive, uid, prefix)).map((node) => node.info) : [];
}

async function download(drive: Drive, uid: string): Promise<Buffer> {
    const chunks: Uint8Array[] = [];
    const downloader = await drive.getFileDownloader(uid);
    // downloadToStream also verifies signatures and integrity.
    await downloader
        .downloadToStream(new WritableStream<Uint8Array>({ write: (chunk) => void chunks.push(new Uint8Array(chunk)) }))
        .completion();
    return Buffer.concat(chunks);
}

export async function fetchBackup(drive: Drive, folder: string, prefix: string, name: string): Promise<Buffer> {
    const uid = await findFolder(drive, folder, false);
    const node = uid ? (await backupNodes(drive, uid, prefix)).find((entry) => entry.info.name === name) : undefined;
    if (!node) {
        throw new Error(`Backup not found on Proton Drive: ${name}`);
    }
    return download(drive, node.uid);
}

/** False if the backup differs or cannot be read back, connection loss included. */
async function readsBack(drive: Drive, uid: string, content: Buffer): Promise<boolean> {
    return download(drive, uid).then((remote) => content.equals(remote), () => false);
}

async function discard(drive: Drive, uid: string, name: string): Promise<void> {
    for await (const result of drive.trashNodes([uid])) {
        if (!result.ok) {
            throw new Error(`Cannot remove the unverified backup ${name}: ${result.error.message}`);
        }
    }
}

export async function backup(drive: Drive, request: BackupRequest, content: Buffer): Promise<BackupResult> {
    if (!backupPattern(request.prefix).test(request.name)) {
        throw new Error(`Unexpected backup name: ${request.name}`);
    }
    if (!content.length) {
        throw new Error('Refusing to upload an empty backup');
    }
    const folderUid = (await findFolder(drive, request.folder, true))!;
    let nodes = await backupNodes(drive, folderUid, request.prefix);
    let existing = nodes.find((node) => node.info.name === request.name);
    // Left over from an upload interrupted before it was fully read back? An encrypted file changes on
    // every run: it is then always replaced.
    if (existing && request.verified !== request.name && !(await readsBack(drive, existing.uid, content))) {
        await discard(drive, existing.uid, request.name);
        existing = undefined;
    }
    const uploaded = !existing;
    if (uploaded) {
        const uploader = await drive.getFileUploader(folderUid, request.name, {
            mediaType: 'application/xml',
            expectedSize: content.length,
            expectedSha1: createHash('sha1').update(content).digest('hex'),
            modificationTime: new Date(),
        });
        const controller = await uploader.uploadFromStream(new Blob([new Uint8Array(content)]).stream(), []);
        const { nodeUid } = await controller.completion();
        // Read back: a backup is only reported as successful if it reads back identically.
        if (!(await readsBack(drive, nodeUid, content))) {
            // If discarding it fails too, the next run will check it.
            await discard(drive, nodeUid, request.name).catch(() => {});
            throw new Error(`Verification failed: ${request.name} could not be read back intact from Proton Drive`);
        }
        nodes = await backupNodes(drive, folderUid, request.prefix);
        if (!nodes.some((node) => node.info.name === request.name)) {
            throw new Error(`Verification failed: ${request.name} is missing from the remote folder`);
        }
    }

    // Cleanup only comes after a verified upload; a failure here does not invalidate the backup.
    const removed: string[] = [];
    const warnings: string[] = [];
    const excess = request.keep > 0 ? nodes.slice(request.keep).filter((node) => node.info.name !== request.name) : [];
    if (excess.length) {
        const names = new Map(excess.map((node) => [node.uid, node.info.name]));
        const apply = async (results: AsyncIterable<NodeResult>) => {
            const done: string[] = [];
            for await (const result of results) {
                if (result.ok) {
                    done.push(result.uid);
                } else {
                    warnings.push(`Cannot remove ${names.get(result.uid)}: ${result.error.message}`);
                }
            }
            return done;
        };
        try {
            const trashed = await apply(drive.trashNodes([...names.keys()]));
            removed.push(...trashed.map((uid) => names.get(uid)!));
            if (request.prune === 'delete' && trashed.length) {
                await apply(drive.deleteNodes(trashed));
            }
        } catch (error) {
            warnings.push(`Cleanup failed: ${error instanceof Error ? error.message : String(error)}`);
        }
    }
    const gone = new Set(removed);
    return { uploaded, files: nodes.map((node) => node.info).filter((info) => !gone.has(info.name)), removed, warnings };
}
