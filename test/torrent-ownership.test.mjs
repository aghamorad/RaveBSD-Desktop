// A simulated private transfer server and ASCII text standing in for documents. No source requests.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';

test('finishing, cancelling or recovering a borrowed torrent never deletes its existing payload', async () => {
    const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'rbsd-qbt-'));
    const marks = new Map(), existing = new Map(), deleted = [];
    const key = c => c.repeat(40);
    const file = path.join(dir,'source','borrowed.pdf');
    await fs.mkdir(path.dirname(file)); await fs.writeFile(file, 'original fixture');
    const info = (hash, progress, tags = '') => ({ hash, progress, tags, name: 'borrowed.pdf', content_path: file, save_path: path.dirname(file), size: 16, state: progress === 1 ? 'stalledUP' : 'downloading' });
    existing.set(key('1'), info(key('1'),1)); existing.set(key('2'), info(key('2'),0.2));
    const srv = http.createServer(async(req,res) => {
        const u = new URL(req.url,'http://localhost'); let raw=''; for await (const c of req) raw+=c;
        const b = new URLSearchParams(raw);
        if (u.pathname.endsWith('/info')) {
            const t=existing.get(u.searchParams.get('hashes')); res.setHeader('content-type','application/json'); res.end(JSON.stringify(t ? [t] : [])); return;
        }
        if (u.pathname.endsWith('/add')) {
            const hash=b.get('urls').split(':').pop(); marks.set(hash, b.get('tags')); existing.set(hash,info(hash,0.2,b.get('tags')));
        }
        if (u.pathname.endsWith('/delete')) deleted.push(b.get('hashes'));
        res.end('Ok.');
    });
    await new Promise(resolve => srv.listen(0,'127.0.0.1',resolve));
    try {
        Object.assign(process.env,{DATA_DIR:path.join(dir,'data'),BOOKS_DIR:path.join(dir,'books'),AUDIOBOOKS_DIR:path.join(dir,'audio')});
        await fs.mkdir(process.env.DATA_DIR);
        const qurl='http://127.0.0.1:'+srv.address().port;
        await fs.writeFile(path.join(process.env.DATA_DIR,'settings.json'),JSON.stringify({setupDone:true,qbit:{enabled:true,url:qurl,onFinish:'move'}}));
        const job=(c,title,state)=>({id:c.repeat(16),hash:key(c),link:'magnet:?xt=urn:btih:'+key(c),how:'qbit',kind:'ebook',title,format:'pdf', state,owners:[],owner:{type:'admin'},addedToQbit:Date.now()});
        const list=[job('1','Borrowed complete','queued'),job('2','Borrowed active','downloading'),job('3','Owned new transfer','queued'),job('4','Tag removed','queued')];
        await fs.writeFile(path.join(process.env.DATA_DIR,'shelf.json'), JSON.stringify({items:[],jobs:list}));
        const jobs = await import('../src/jobs.js');
        const until=async fn=>{for(let i=0;i<120&&!fn();i++) await new Promise(r=>setTimeout(r,50)); assert.ok(fn(),'fixture reached the expected state');};
        await until(()=>marks.size===2);
        await until(()=>jobs.listJobs({role:'admin'}).every(j=>j.state==='downloading'));
        await jobs.cancel(list[1].id,{role:'admin'});
        await jobs.cancel(list[2].id,{role:'admin'});
        existing.get(key('4')).tags='';
        await jobs.cancel(list[3].id,{role:'admin'});
        await until(()=>jobs.listShelf({role:'admin'}).length===1);
        await new Promise(r=>setTimeout(r,100));
        assert.deepEqual(deleted,[key('3')],'only a positively identified transfer created by this job may be removed');
        assert.equal(await fs.readFile(file,'utf8'),'original fixture');
    } finally { srv.closeAllConnections(); await new Promise(r=>srv.close(r)); await fs.rm(dir,{recursive:true,force:true}); }
});
