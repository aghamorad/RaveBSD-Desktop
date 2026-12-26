/** Export only reviewed source blobs from a single commit. Never recursively copy a
 * developer checkout, browser profile, test artifacts, or an installed dependency tree. */
import { execFileSync } from 'node:child_process';
import { lstatSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { pathToFileURL } from 'node:url';

export function stageEngine(root, dest) {
    const git = (...args) => execFileSync('git', ['-C', root, ...args], { maxBuffer: 32 * 1024 * 1024 });
    if (lstatSync(dest).isSymbolicLink() || readdirSync(dest).length) throw Error('Expected an empty, fresh staging directory');
    const commit = git('rev-parse', '--verify', 'HEAD').toString().trim();
    const allowed = git('show', commit + ':desktop/engine-manifest.txt').toString().trim().split(/\r?\n/);
    const entries = git('ls-tree', '-r', '-z', commit, '--', 'src', 'public', 'package.json', 'package-lock.json')
        .toString().split('\0').filter(Boolean).map(s => s.match(/^(100(?:644|755)) blob ([a-f0-9]+)\t(.+)$/));
    if (entries.some(m => !m) || entries.length !== allowed.length ||
        !entries.every(m => allowed.includes(m[3]))) throw Error('Engine file list changed; review and commit the exact runtime manifest first.');
    for (const [,mode,oid,name] of entries) {
        const out = join(dest, name);
        mkdirSync(dirname(out), { recursive: true });
        writeFileSync(out, git('cat-file', 'blob', oid), { mode: mode === '100755' ? 0o755 : 0o644, flag: 'wx' });
    }
    return commit;
}
if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
    const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
    if (!process.argv[2]) throw Error('Supply an empty stage directory');
    console.log('Staged reviewed engine files from ' + stageEngine(root, resolve(process.argv[2])));
}
