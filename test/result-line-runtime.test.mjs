// Fixture-only coverage for outgoing result annotations; no providers, servers or real shelves.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test, after } from 'node:test';
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'rave-result-line-'));
for (const name of ['HOME','DATA_DIR','BOOKS_DIR','AUDIOBOOKS_DIR','XDG_CONFIG_HOME','XDG_CACHE_HOME','TMPDIR']) {
    process.env[name] = path.join(root, name);
    fs.mkdirSync(process.env[name]);
}
process.chdir(root);
globalThis.fetch = () => { throw Error('Fixture must not use a network'); };
const book = n => ({id: 'item'+n, title:'Entry '+n, author:'Unit', kind:'ebook', path:path.join(process.env.BOOKS_DIR, 'fixture.txt'), owners:[{id:n%2 ? 'b':'a', at:Date.now()}], moved:n%17===0, removedAt:n%23===0 ? 1:0});
const result = n => ({id:'r'+n,title:'Entry '+n,author:'Unit',format:'txt',kind:'ebook',onShelf:'stale',jobId:'stale'});
const items = Array.from({length:1200},(_,i)=>book(i));
const jobs = Array.from({length:300},(_,i)=>({id:'job'+i,resultId:'r'+(i>>1),owners:[i%2?'a':'b'],how:'direct',state:'failed'}));
fs.writeFileSync(items[0].path,'invented');
fs.writeFileSync(path.join(process.env.DATA_DIR,'shelf.json'), JSON.stringify({items,jobs}));
fs.writeFileSync(path.join(process.env.DATA_DIR,'settings.json'),JSON.stringify({sources:{slum:false},qbit:{enabled:false},vpn:{enabled:false}}));
const impl = await import('../src/jobs.js');
const { settings } = await import('../src/config.js');
after(()=>fs.rmSync(root,{recursive:true,force:true}));
function old(o,me,resolve=false,lookup=()=>null) {
    const mark = x => {if(x && x.id) Object.assign(x,impl.liveMarks(me,lookup(x.id)||x));};
    for (const list of [o.results,o.final?.results]) if(Array.isArray(list)) list.forEach(mark);
    if(resolve)mark(o);
    return o;
}
const annotate = impl.annotateResultLine || old;
const make = () => ({results:Array.from({length:100},(_,i)=>result(100+i)),final:{results:[null,{},result(0),result(23),result(91)]}});
test('per-viewer marks preserve every byte, first visible job, order and empty slots',()=>{
    for(const me of [null,{role:'user',user:{id:'u'}},{role:'visitor',vid:'a'},{role:'visitor',vid:'b'},{role:'visitor',vid:'none'}]) {
        const lookup = id=>id==='r93'?{...result(93),kind:'audiobook',author:'Other'}:null;
        const inputs = [make(),{results:[result(91),result(93)]},{...result(91),results:[]},{id:'r93'}, {final:{results:[]}},{}];
        for(const o of inputs) {
            const expected = old(structuredClone(o),me,true,lookup);
            annotate(o,me,true,lookup); assert.deepEqual(o,expected);
        }
    }
});
test('fresh per-line membership, settings and queue state; no full shelf scan per result',()=>{
    const me={role:'visitor',vid:'a'};
    const row=impl.getItem('item100'), initial=row.title;
    let reads=0;
    Object.defineProperty(row,'title',{configurable:true,get(){reads++;return initial;}});
    const o={results:Array.from({length:64},(_,i)=>result(2000+i))};
    annotate(o,me,false,()=>null);
    assert.ok(reads<=2, 'one shelf key read per batch, saw '+reads);
    row.owners=[]; const line={results:[result(100),result(102)]}; annotate(line,me,false,()=>null);
    assert.equal(line.results[0].onShelf,false);
    row.owners=[{id:'a',at:Date.now()}];
    settings.shelves.ebookTemplate='{title}.{ext}';
    annotate(line,me,false,()=>null); assert.equal(line.results[0].onShelf,true);assert.equal(line.results[0].fileAs,'Entry 100.txt');
    assert.equal(line.results[0].jobId,'job201');
    impl.forget('job201',{role:'admin'}); annotate(line,me,false,()=>null); assert.equal(line.results[0].jobId,'');
});
