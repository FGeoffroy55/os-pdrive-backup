// Account connection and Drive client creation, adapted from vendor/sdk/cli/src/init.ts (MIT).
// No telemetry and no on-disk cache: each run reads the actual state of the Drive.
//
// License of the original file:
//
// The MIT License
//
// Copyright (c) 2025-2026 Proton AG
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in
// all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
// THE SOFTWARE.
import { chmodSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { CryptoProxy } from '@protontech/crypto';
import { Api as CryptoApi } from '@protontech/crypto/proxy/endpoint/api.ts';
import { MemoryCache, OpenPGPCryptoWithCryptoProxy, ProtonDriveClient } from '@protontech/drive-sdk';
import { LogLevel } from '@protontech/drive-sdk/telemetry';
import { initApi } from '../../vendor/sdk/cli/src/api';
import { getOrGenerateClientUid } from '../../vendor/sdk/cli/src/clientUid';
import { CredentialsStoreType, type Config } from '../../vendor/sdk/cli/src/config';
import { Credentials } from '../../vendor/sdk/cli/src/credentials/credentials';
import type { Credentials as Snapshot, CredentialsStore } from '../../vendor/sdk/cli/src/credentials/interface';
import { parseStoredSnapshot } from '../../vendor/sdk/cli/src/credentials/parseCredentials';
import type { Drive } from './drive';

declare const APP_VERSION: string;
declare const SDK_VERSION: string;

export const stateDir = process.env.PROTONDRIVE_BACKUP_DIR || '/var/db/protondrive-backup';
export const files = {
    session: path.join(stateDir, 'session.json'),
    account: path.join(stateDir, 'account.json'),
    login: path.join(stateDir, 'login.json'),
};

export function prepareStateDir(): void {
    process.umask(0o077);
    mkdirSync(stateDir, { recursive: true, mode: 0o700 });
    chmodSync(stateDir, 0o700);
}

/** Atomic write: an interruption must not lose the session, whose tokens get renewed. */
export function writePrivate(file: string, value: unknown): void {
    const temporary = `${file}.${process.pid}.tmp`;
    writeFileSync(temporary, JSON.stringify(value), { mode: 0o600, flush: true });
    renameSync(temporary, file);
}

class FileStore implements CredentialsStore {
    async load(): Promise<Snapshot | null> {
        try {
            return parseStoredSnapshot(readFileSync(files.session, 'utf8'));
        } catch (error) {
            if ((error as NodeJS.ErrnoException).code === 'ENOENT') {
                return null;
            }
            throw error;
        }
    }
    async save(snapshot: Snapshot): Promise<void> {
        writePrivate(files.session, snapshot);
    }
    async remove(): Promise<void> {
        rmSync(files.session, { force: true });
    }
}

const describe = (value: unknown) =>
    value instanceof Error ? value.message : value instanceof Response ? `HTTP ${value.status}` : '';
const log = (level: string, message: string, rest: unknown[]) =>
    console.error([level, message, ...rest.map(describe)].filter(Boolean).join(' '));
const quiet = () => {};
// stderr ends up in the system log: warnings and errors only.
const logger = {
    debug: quiet,
    info: quiet,
    warn: (message: string, ...rest: unknown[]) => log('warning:', message, rest),
    error: (message: string, ...rest: unknown[]) => log('error:', message, rest),
};

export async function connect() {
    prepareStateDir();
    const config: Config = {
        clientUidPrefix: 'opnsense-backup',
        appVersion: APP_VERSION,
        authClientId: 'external-drive',
        sdkVersion: SDK_VERSION,
        baseUrl: 'drive-api.proton.me',
        accountUrl: 'account.proton.me',
        cacheDir: stateDir,
        appDir: stateDir,
        logDir: stateDir,
        enablePersistedEvents: false,
        enableConsoleLog: false,
        enableMetrics: false,
        logLevel: LogLevel.WARNING,
        credentialsStore: CredentialsStoreType.UnsafeFile,
        unsafeCache: false,
    };
    CryptoApi.init({});
    CryptoProxy.setEndpoint(new CryptoApi(), (endpoint) => endpoint.clearKeyStore());
    const credentials = new Credentials(new FileStore(), logger as never);
    const { auth, addresses, srp, httpClient } = await initApi(config, credentials, logger as never, CryptoProxy);
    const clientUid = await getOrGenerateClientUid(config, logger as never);
    const createDrive = () =>
        new ProtonDriveClient({
            config: { baseUrl: config.baseUrl, clientUid },
            httpClient,
            entitiesCache: new MemoryCache(),
            cryptoCache: new MemoryCache(),
            telemetry: { getLogger: () => logger, recordMetric: quiet } as never,
            openPGPCryptoModule: new OpenPGPCryptoWithCryptoProxy(CryptoProxy),
            account: addresses,
            srpModule: srp,
        }) as unknown as Drive;
    return { auth, addresses, createDrive };
}
