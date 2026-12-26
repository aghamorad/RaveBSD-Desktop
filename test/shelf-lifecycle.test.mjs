// Plain text marker bytes, locally generated; no network, hosts or real user library.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';

const tmp = await fs.mkdtemp(path.join(os.tmpdir(), 'rbsd-shelf-'));
Object.assign(process.env, {
    DATA_DIR: path.join(tmp, 'data'), BOOKS_DIR: path.join(tmp, 'books'), AUDIOBOOKS_DIR: path.join(tmp, 'audio'),
});
const { settings } = await import('../src/config.js');
const jobs = await import('../src/jobs.js');
const source = path.join(tmp, 'input'); await fs.mkdir(source);
after(() => fs.rm(tmp, { recursive: true, force: true }));
let n = 0;
const job = (title, kind = 'audiobook') => ({ id: 'fixture' + (++n), kind, title, author: 'Lab', format: kind === 'audiobook' ? 'mp3' : 'pdf', how: 'qbit', owners: [] });
const put = async (p, bytes) => { await fs.mkdir(path.dirname(p), { recursive: true }); await fs.writeFile(p, bytes); return p; };
const make = async (n, v) => put(path.join(source, n), v);
const trackset = async s => Promise.all([make(s + '/01.mp3', 'one'), make(s + '/02.mp3', 'second')]);
const get = title => jobs.listShelf({ role: 'admin' }).find(i => i.title === title);
const read = f => fs.readFile(f, 'utf8');

test('files the matching document, not a larger unrelated sidecar', async () => {
    const title = 'Choose'; const pdf = await make(title + '/demo.pdf', 'original PDF marker');
    const info = await make(title + '/index.nfo', 'sidecar '.repeat(30));
    await jobs.fileIt(job(title, 'ebook'), [info, pdf], { copy: true });
    const row = get(title); assert.equal(row.format, 'pdf'); assert.equal(await read(row.path), 'original PDF marker');
});
test('a repeating track template preserves every track and reports actual size', async () => {
    const title = 'Repeated'; const saved = settings.shelves.audioTemplate;
    try {
        settings.shelves.audioTemplate = '{author}/{title}/{title}.{ext}';
        await jobs.fileIt(job(title), await trackset(title), { copy: true });
        const row = get(title); const tracks = await fs.readdir(row.path);
        assert.equal(tracks.length, 2); assert.equal(row.size, 9);
        assert.deepEqual((await Promise.all(tracks.map(t => read(path.join(row.path, t))))).sort(), ['one','second']);
    } finally { settings.shelves.audioTemplate = saved; }
});
test('a similarly named in-progress folder from another app is untouched', async () => {
    const title = 'Temporary'; const marker = await put(path.join(process.env.AUDIOBOOKS_DIR, 'Lab', title + '.incoming', 'work.txt'), 'user work');
    await jobs.fileIt(job(title), await trackset(title), { copy: true });
    assert.equal(await read(marker), 'user work');
});
test('replace cannot erase an untracked folder', async () => {
    const title = 'Same Name'; const marker = await put(path.join(process.env.AUDIOBOOKS_DIR, 'Lab', title, 'notes.txt'), 'keep my notes');
    const saved = settings.shelves.duplicate; settings.shelves.duplicate = 'replace';
    try {
        await jobs.fileIt(job(title), await trackset(title), { copy: true });
        assert.notEqual(get(title).path, path.dirname(marker)); assert.equal(await read(marker), 'keep my notes');
    } finally { settings.shelves.duplicate = saved; }
});
test('normal shelf delete does not delete a user note added after filing', async () => {
    const title = 'Annotated';
    await jobs.fileIt(job(title), await trackset(title), { copy: true });
    const row = get(title); const marker = await put(path.join(row.path, 'reader-notes.txt'), 'private annotation');
    await jobs.deleteItems([row.id], { role: 'admin' });
    assert.equal(await read(marker), 'private annotation');
    assert.deepEqual(await fs.readdir(row.path), ['reader-notes.txt']);
});
test('a file replaced by the user after filing is not removed with the old shelf row', async () => {
    const title = 'Updated'; await jobs.fileIt(job(title, 'ebook'), [await make('initial.pdf', 'first version')], { copy: true });
    const row = get(title); await fs.unlink(row.path); await put(row.path, 'new handwritten version');
    await jobs.deleteItems([row.id], { role: 'admin' });
    assert.equal(await read(row.path), 'new handwritten version');
});
test('keeping two simultaneous copies really preserves both byte streams', async () => {
    const title = 'Parallel'; const saved = settings.shelves.duplicate; settings.shelves.duplicate = 'both';
    try {
        const [a,b] = await Promise.all([make('first.pdf', 'first'), make('second.pdf', 'later')]);
        await Promise.all([jobs.fileIt(job(title, 'ebook'), [a], { copy: true }), jobs.fileIt(job(title, 'ebook'), [b], { copy: true })]);
        const rows = jobs.listShelf({ role: 'admin' }).filter(i => i.title === title);
        assert.equal(rows.length, 2); assert.deepEqual((await Promise.all(rows.map(r => read(r.path)))).sort(), ['first','later']);
    } finally { settings.shelves.duplicate = saved; }
});
test('a saved audiobook includes only filed assets, never later annotations; missing chapter is not Complete', async () => {
    const title = 'Portable'; await jobs.fileIt(job(title), await trackset(title), { copy:true });
    const row = get(title); const annotation = await put(path.join(row.path,'private.txt'),'my private notes');
    const f = jobs.fileFor(row); assert.equal(f.members.length, 2);
    const { zipFolder, zipSize, extractZip } = await import('../src/zip.js');
    const archive = path.join(tmp, 'subset.zip'), dest = path.join(tmp, 'roundtrip');
    const { createWriteStream } = await import('node:fs'); const { finished } = await import('node:stream/promises');
    const out = createWriteStream(archive); await zipFolder(row.path, out, 'Portable', f.members); out.end(); await finished(out);
    assert.equal((await fs.stat(archive)).size, zipSize(row.path,'Portable',f.members));
    const extracted = await extractZip(archive,dest); assert.equal(extracted.length,2);
    assert.deepEqual((await Promise.all(extracted.map(read))).sort(), ['one','second']);
    await fs.unlink(f.members[0].abs); assert.equal(jobs.fileFor(row),null);
    await jobs.deleteItems([row.id], {role:'admin'}); assert.equal(await read(annotation),'my private notes');
});
test('replace swaps an unchanged tracked document but preserves a foreign namesake', async () => {
    const title = 'Editions'; settings.shelves.duplicate='replace';
    try {
        await jobs.fileIt(job(title,'ebook'),[await make('edition1.pdf','edition1')],{copy:true});
        const orig = get(title).path;
        await jobs.fileIt(job(title,'ebook'),[await make('edition2.pdf','edition2')],{copy:true});
        assert.equal(get(title).path,orig); assert.equal(await read(orig),'edition2');
        await fs.unlink(orig); await put(orig,'local new file');
        await jobs.fileIt(job(title,'ebook'),[await make('edition3.pdf','edition3')],{copy:true});
        assert.notEqual(get(title).path,orig); assert.equal(await read(orig),'local new file');
    } finally { settings.shelves.duplicate='skip'; }
});
