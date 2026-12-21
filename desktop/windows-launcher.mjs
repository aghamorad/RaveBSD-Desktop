import { fork, spawn } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

if (process.platform !== 'win32' || !process.env.LOCALAPPDATA) {
    console.error('Start this package on Windows from Start RaveBSD.cmd.');
    process.exit(1);
}
const root = path.dirname(fileURLToPath(import.meta.url));
const engine = path.join(root, 'engine');
const home = path.join(process.env.LOCALAPPDATA, 'RaveBSD');
const child = fork(path.join(engine, 'src', 'server.js'), [], {
    cwd: engine,
    env: { ...process.env, PORT: '0', DATA_DIR: path.join(home, 'runtime-data'),
        BOOKS_DIR: '', AUDIOBOOKS_DIR: '', TRUST_PROXY: '', PUBLIC_INSTANCE: '', ALLOWED_HOSTS: '',
        PLAYWRIGHT_BROWSERS_PATH: path.join(home, 'browser') },
});
const timer = setTimeout(() => { console.error('RaveBSD did not start within 30 seconds.'); child.kill(); }, 30_000);
let ready = false;
child.once('message', message => {
    if (!Number.isInteger(message?.port) || message.port < 1 || message.port > 65535) return;
    clearTimeout(timer);
    ready = true;
    const url = 'http://127.0.0.1:' + message.port + '/';
    console.log('RaveBSD is ready: ' + url + '\nKeep this window open while using RaveBSD. Press Ctrl+C to stop.');
    if (!process.argv.includes('--no-open')) {
        const browser = spawn('explorer.exe', [url], { stdio: 'ignore' });
        browser.on('error', () => console.warn('Open the address above in your browser.'));
        browser.unref();
    }
});
child.once('error', error => { console.error(error.message); clearTimeout(timer); process.exitCode = 1; });
child.once('exit', code => { clearTimeout(timer); process.exitCode = ready ? (code ?? 1) : 1; });
for (const signal of ['SIGINT', 'SIGTERM']) process.once(signal, () => child.kill());
