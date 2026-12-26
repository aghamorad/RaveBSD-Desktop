import { fork, spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

export async function runDesktop({ root, home, open = false, timeout = 30_000, info = console.log, warn = console.error }) {
    const engine = path.join(root, 'engine');
    const id = randomUUID();
    const child = fork(path.join(engine, 'src', 'server.js'), [], {
        cwd: engine, execArgv: [],
        env: { ...process.env, PORT: '0', RAVE_DESKTOP_LAUNCH_ID: id, DATA_DIR: path.join(home, 'runtime-data'),
            BOOKS_DIR: '', AUDIOBOOKS_DIR: '', TRUST_PROXY: '', PUBLIC_INSTANCE: '', ALLOWED_HOSTS: '',
            PLAYWRIGHT_BROWSERS_PATH: path.join(home, 'browser') },
    });
    let ready = false, probing = false, failed = false;
    const stop = () => { if (!child.killed) child.kill(); };
    const timer = setTimeout(() => { failed = true; warn('RaveBSD did not confirm startup in time.'); stop(); }, timeout);
    for (const signal of ['SIGINT','SIGTERM']) process.once(signal, stop);
    return await new Promise(resolve => {
        let finished = false;
        function finish(code) {
            if (finished) return;
            finished = true; clearTimeout(timer);
            for (const signal of ['SIGINT','SIGTERM']) process.off(signal, stop);
            resolve(!failed && ready ? (code ?? 1) : 1);
        }
        child.on('message', async message => {
            if (ready || probing || failed || !Number.isInteger(message?.port) || message.port < 1 || message.port > 65535) return;
            probing = true;
            const url = 'http://127.0.0.1:' + message.port + '/';
            try {
                const r = await fetch(url + 'health', { redirect:'error', signal: AbortSignal.timeout(Math.min(timeout, 3000)) });
                if (r.status !== 200 || r.headers.get('x-ravebsd-launch-id') !== id || await r.text() !== 'ok') throw Error();
                if (finished || failed || child.killed) return;
                ready = true; clearTimeout(timer);
                info('RaveBSD is ready: ' + url + '\nKeep this window open while using RaveBSD. Press Ctrl+C to stop.');
                if (open) {
                    const browser = spawn('explorer.exe', [url], { stdio: 'ignore' });
                    browser.on('error', () => warn('Open the address above in your browser.'));
                    browser.unref();
                }
            } catch {
                if (!finished && !failed) { failed = true; warn('Could not confirm the bundled local engine.'); stop(); }
            }
        });
        child.once('error', error => { failed = true; warn(error.message); finish(1); });
        child.once('exit', finish);
    });
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
    if (process.platform !== 'win32' || !process.env.LOCALAPPDATA) {
        console.error('Start this package on Windows from Start RaveBSD.cmd.');
        process.exitCode = 1;
    } else {
        process.exitCode = await runDesktop({ root: path.dirname(fileURLToPath(import.meta.url)),
            home: path.join(process.env.LOCALAPPDATA, 'RaveBSD'), open: !process.argv.includes('--no-open') });
    }
}
