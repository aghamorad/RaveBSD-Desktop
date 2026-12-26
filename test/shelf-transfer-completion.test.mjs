import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, rmSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { once } from 'node:events';

// Disposable own files and local service only. No external catalog or user data.
test('HEAD and partial ranges never mark a shelf book saved; full transfer does',async()=>{
 const dir=mkdtempSync(join(tmpdir(),'rave-transfer-proof-')),data=join(dir,'data'),books=join(dir,'books'),audio=join(dir,'audio');
 for(const d of [data,books,audio])mkdirSync(d);
 const content=Buffer.from('Original synthetic QA content, not a downloaded book.');
 const items=[];
 for(const id of ['11111111','22222222','33333333']){const p=join(books,id+'.epub');writeFileSync(p,content);items.push({id,kind:'ebook',title:'Fixture '+id,author:'QA',size:content.length,path:p,format:'epub',addedAt:Date.now(),savedAt:0,removedAt:0});}
 writeFileSync(join(data,'settings.json'),JSON.stringify({setupDone:true,sources:{slum:false},qbit:{enabled:false},vpn:{enabled:false},shelves:{ebookDir:books,audioDir:audio},storage:{removeAfterSaved:false,lowSpaceGB:0}}));
 writeFileSync(join(data,'shelf.json'),JSON.stringify({items,jobs:[]}));
 // No optional Playwright install: test only the server with local fixture files. Child startup still bounded.
 const child=spawn(process.execPath,[resolve('src/server.js')],{cwd:process.cwd(),env:{...process.env,PORT:'0',DATA_DIR:data,BOOKS_DIR:books,AUDIOBOOKS_DIR:audio,PLAYWRIGHT_BROWSERS_PATH:join(dir,'browser')},stdio:['ignore','pipe','pipe']});
 let timer;try{
  const port=await new Promise((ok,fail)=>{timer=setTimeout(()=>fail(Error('server did not start')),7000);child.stdout.on('data',d=>{const m=String(d).match(/listening on 127\.0\.0\.1:(\d+)/);if(m)ok(m[1])});child.once('exit',()=>fail(Error('server exited')))});clearTimeout(timer);
  const call=(id,opts)=>fetch('http://127.0.0.1:'+port+'/files/'+id,opts);
  const shelf=async()=>await (await fetch('http://127.0.0.1:'+port+'/api/shelf')).json();
  const head=await call('11111111',{method:'HEAD'});assert.equal(head.status,200);assert.equal((await head.arrayBuffer()).byteLength,0);
  const range=await call('22222222',{headers:{Range:'bytes=-1'}});assert.equal(range.status,206);assert.equal((await range.arrayBuffer()).byteLength,1);
  const full=await call('33333333');assert.equal(full.status,200);assert.deepEqual(Buffer.from(await full.arrayBuffer()),content);
  await new Promise(r=>setTimeout(r,120));const by=Object.fromEntries((await shelf()).items.map(i=>[i.id,i]));
  const saved=['11111111','22222222','33333333'].map(id=>by[id].savedAt>0);
  console.log('Saved flags HEAD, suffix range, full GET:',saved);
  assert.deepEqual(saved,[false,false,true],'only full transfer is recorded');
  for(const item of items)assert.deepEqual(readFileSync(item.path),content);
 }finally{clearTimeout(timer);child.kill();if(child.exitCode===null)await once(child,'exit');rmSync(dir,{recursive:true,force:true});}
});
