// No external traffic or user directories. Reachability probes are metadata only.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import assert from 'node:assert/strict';
import { test, after } from 'node:test';
const root = fs.mkdtempSync(path.join(os.tmpdir(),'rave-scan-'));
for (const k of ['HOME','DATA_DIR','BOOKS_DIR','AUDIOBOOKS_DIR','XDG_CONFIG_HOME','XDG_CACHE_HOME','TMPDIR']) {
    process.env[k]=path.join(root,k); fs.mkdirSync(process.env[k]);
}
process.chdir(root);
globalThis.fetch = () => { throw Error('Fixture must not use a network'); };
fs.writeFileSync(path.join(process.env.DATA_DIR,'settings.json'),JSON.stringify({sources:{slum:false},qbit:{enabled:false},vpn:{enabled:false}}));
const impl = await import('../src/jobs.js');
const {settings} = await import('../src/config.js');
const p=n=>path.join(process.env.BOOKS_DIR,'row'+n+'.txt');
const row=n=>({id:'i'+n,kind:'ebook',title:'Row '+n,author:'Unit',path:p(n),owners:[],moved:false});
after(()=>fs.rmSync(root,{recursive:true,force:true}));
test('overlapping readers share one scan, a later read observes current files',async()=>{
    const items=Array.from({length:128},(_,i)=>row(i));
    items.forEach(item=>fs.writeFileSync(item.path,'fixture'));
    impl.shelfRestore({items});
    const oldSync=fs.existsSync, oldAccess=fs.accessSync;
    let probes=0;
    for (const [k,fn] of [['existsSync',oldSync],['accessSync',oldAccess]])
        fs[k]=function(f,...a){ if(f.startsWith(process.env.BOOKS_DIR+'/'))probes++; return fn.call(this,f,...a); };
    try {
        const batch=Array.from({length:8},()=>impl.checkMoved());
        assert.equal(probes,0,'no filesystem sweep in the calling turn');
        await Promise.all(batch); assert.equal(probes,128);
        fs.unlinkSync(p(3)); await impl.checkMoved();
        assert.equal(impl.getItem('i3').moved,true);
        assert.equal(impl.listShelf(null).filter(i=>i.moved).length,1);
    } finally { fs.existsSync=oldSync;fs.accessSync=oldAccess; }
});
test('unknown reachability is not deletion; stale work cannot mark a replacement shelf row',async()=>{
    settings.shelves.keepMoved=false;
    const initial=row(1); fs.writeFileSync(initial.path,'current');
    impl.shelfRestore({items:[initial]});
    const old=fs.accessSync;
    try {
        fs.accessSync=()=>{throw Object.assign(Error('offline'),{code:'EACCES'});};
        await impl.checkMoved(); assert.equal(impl.getItem(initial.id),initial);
        fs.accessSync=old;
        const stale=impl.checkMoved();
        assert.equal(typeof stale?.then,'function','the caller can await its scan');
        const replacement={...initial,path:p('new')};fs.writeFileSync(replacement.path,'replacement');
        impl.shelfRestore({items:[replacement]});fs.unlinkSync(initial.path);
        await Promise.all([stale,impl.checkMoved()]);
        assert.equal(impl.getItem(initial.id),replacement);assert.equal(replacement.moved,false);
        fs.unlinkSync(replacement.path);await impl.checkMoved();assert.equal(impl.getItem(initial.id),undefined);
    } finally {fs.accessSync=old;settings.shelves.keepMoved=true;}
});
