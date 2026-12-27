// protondrive-helper: one command per run, JSON request on stdin, JSON response on stdout.
//   login   sign-in through the browser; progress is written to login.json
//   logout  forgets the local session
//   backup  {folder, prefix, name, keep, prune, verified, file}
//   list    {folder, prefix}
//   fetch   {folder, prefix, name, file}
import { readFileSync, rmSync, writeFileSync } from 'node:fs';
import { backup, fetchBackup, listBackups, type BackupRequest } from './drive';
import { connect, files, prepareStateDir, writePrivate } from './session';

declare const APP_VERSION: string;
declare const SDK_VERSION: string;

const OPERATION_TIMEOUT_MS = 8 * 60 * 1000;
const NOT_CONNECTED = 'Not connected to Proton Drive: sign in from System > Configuration > Proton Drive (unofficial)';

const message = (error: unknown) => (error instanceof Error ? error.message : String(error));

async function login() {
    prepareStateDir();
    const started = Math.floor(Date.now() / 1000);
    const state = (value: object) => writePrivate(files.login, { started, pid: process.pid, ...value });
    state({ state: 'starting' });
    try {
        const { auth, addresses } = await connect();
        await auth.authViaWeb((url) => state({ state: 'waiting', url }));
        // The session is already saved: the address is for display only.
        const email = await addresses.getOwnPrimaryAddress().then((address) => address.email, () => null);
        writePrivate(files.account, { email, since: Math.floor(Date.now() / 1000) });
        rmSync(files.login, { force: true });
    } catch (error) {
        state({ state: 'error', error: message(error) });
        throw error;
    }
    return {};
}

async function run(command: string | undefined): Promise<object> {
    switch (command) {
        case 'version':
            return { app: APP_VERSION, sdk: SDK_VERSION, runtime: `bun ${Bun.version} ${process.platform}/${process.arch}` };
        case 'login':
            return login();
        case 'logout':
            for (const file of Object.values(files)) {
                rmSync(file, { force: true });
            }
            return {};
    }
    const request = JSON.parse(await Bun.stdin.text()) as BackupRequest & { file: string };
    const { auth, createDrive } = await connect();
    if (!auth.isLoggedIn()) {
        throw new Error(NOT_CONNECTED);
    }
    try {
        switch (command) {
            case 'backup':
                return await backup(createDrive(), request, readFileSync(request.file));
            case 'list':
                return { files: await listBackups(createDrive(), request.folder, request.prefix) };
            case 'fetch':
                writeFileSync(
                    request.file,
                    await fetchBackup(createDrive(), request.folder, request.prefix, request.name),
                    { mode: 0o600 },
                );
                return {};
        }
    } catch (error) {
        // Session rejected by Proton during the operation: the SDK has erased it.
        throw auth.isLoggedIn() ? error : new Error(`Session expired or revoked. ${NOT_CONNECTED}`);
    }
    throw new Error(`Unknown command: ${command ?? ''}`);
}

const command = process.argv[2];
const finish = (code: number, value: object) => {
    process.stdout.write(JSON.stringify(value) + '\n', () => process.exit(code));
};
if (command !== 'login') {
    setTimeout(() => finish(1, { status: 'failed', message: 'Proton Drive did not answer in time' }), OPERATION_TIMEOUT_MS).unref();
}
run(command).then(
    (result) => finish(0, { status: 'ok', ...result }),
    (error) => finish(1, { status: 'failed', message: message(error) }),
);
