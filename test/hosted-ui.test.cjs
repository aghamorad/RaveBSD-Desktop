const assert=require('node:assert/strict'), fs=require('node:fs'), path=require('node:path'), os=require('node:os'), {pathToFileURL}=require('node:url');
const {chromium}=require(process.env.PLAYWRIGHT_MODULE||'playwright');
const source=path.resolve(process.argv[2]), out=path.resolve(process.argv[3]);
fs.mkdirSync(out,{recursive:true});
(async()=>{
const fixture=fs.mkdtempSync(path.join(os.tmpdir(),'rave-ui-data-'));
process.env.DATA_DIR=fixture;process.env.BOOKS_DIR=path.join(fixture,'books');process.env.AUDIOBOOKS_DIR=path.join(fixture,'audio');
const config=await import(pathToFileURL(path.join(source,'src/config.js')).href);
const settings=config.publicSettings(); settings.setupDone=true;settings.qbit.enabled=false; settings.vpn.enabled=false;
const originalStatus={version:'fixture',active:0,attention:0,needs:[],passwordOn:false,lowSpace:true,vpn:{enabled:false},mirrors:{on:true,at:1,groups:{libgen:[]}}};
const browser=await chromium.launch({...(process.env.CHROMIUM_EXECUTABLE ? {executablePath:process.env.CHROMIUM_EXECUTABLE} : {}),headless:true,chromiumSandbox:true,args:['--disable-background-networking','--disable-sync','--mute-audio','--host-resolver-rules=MAP * ~NOTFOUND']});
let pass=0,fail=0,settingsFail=false,shelfFail=false,slumFail=false,statusRace=false,shelfRace=false,statusCalls=0,shelfCalls=0,shelfContent=null,deleteCalls=[],errors=[];
const context=await browser.newContext({viewport:{width:1350,height:850},serviceWorkers:'block',reducedMotion:'reduce'});
try{
await context.addInitScript(()=>{localStorage.setItem('rbsd-sound','off');});
const page=await context.newPage();
page.on('pageerror',e=>errors.push(String(e)));
const mime={'.html':'text/html','.js':'application/javascript','.css':'text/css','.png':'image/png','.jpg':'image/jpeg','.svg':'image/svg+xml','.woff2':'font/woff2','.woff':'font/woff'};
await page.route('**/*',async r=>{
 const u=new URL(r.request().url()),p=u.pathname;
 if(u.origin!=='http://127.0.0.1:48981')return r.abort();
 if(p==='/search/all'){
   const result={id:"synthetic",title:"A Local Fixture",author:"Fictional Author",source:"Project Gutenberg",format:"epub",linkType:"direct",kind:"ebook",filesize:100};
   return r.fulfill({status:200,contentType:'application/x-ndjson',body:[JSON.stringify({sources:['gutenberg','openstax']}),JSON.stringify({done:'gutenberg',status:'ok',results:[result]})].join('\n')+'\n'});
 }
 if(p==='/events')return r.fulfill({status:200,contentType:'text/event-stream',body:'data: {"type":"hello","jobs":[],"active":0}\n\n'});
 if(p.startsWith('/api/')){
  let d,status=200;
  if(p==='/api/session') d={signedIn:true,setupDone:true,role:'admin',mode:'private',username:'Fixture'};
  else if(p==='/api/settings'){d=settings;if(settingsFail){status=503;d={error:'settings offline'};}}
  else if(p==='/api/status'){d=structuredClone(originalStatus);if(statusRace){const n=++statusCalls;if(n===1){await new Promise(r=>setTimeout(r,350));d.active=1;}else d.active=3;}}
  else if(p==='/api/libraries')d={list:[],annas:{browser:false},zlib:{},mobilism:{}};
  else if(p==='/api/slum'){d={on:true,groups:{}};if(slumFail){status=503;d={error:'Monitor unavailable'};}}
  else if(p==='/api/shelf'){
   d={jobs:[],items:[],space:{ebook:{free:0,total:1e9},audiobook:{free:500e6,total:1e9}}};
   if(shelfContent) d.items=structuredClone(shelfContent);
   if(shelfFail){status=503;d={error:'Shelf unavailable'};}
   if(shelfRace){const n=++shelfCalls;if(n===1){await new Promise(r=>setTimeout(r,350));d.items=[{id:'one',title:'Old result',kind:'ebook',available:true,size:10}]}else d.items=[{id:'two',title:'New result',kind:'ebook',available:true,size:10}]}
  }
  else if(p==='/api/shelf/delete'){deleteCalls.push(r.request().postDataJSON());d={deleted:0};}
  else if(p==='/api/folders') d={ebookDir:{writable:true,free:0},audioDir:{writable:true,free:500e6}};
  else if(p==='/api/qbit/test')d={ok:false};
  else if(p==='/api/fixture-invalid')return r.fulfill({status:200,contentType:'text/html',body:'not json'});
  else d={};
  return r.fulfill({status,contentType:'application/json',body:JSON.stringify(d)});
 }
 let f;
 if(['/','/shelf','/shelf/stats','/settings','/admin','/results'].includes(p))f=path.join(source,'public/index.html');
 else if(p==='/js/rename.js')f=path.join(source,'src/rename.js');
 else f=path.join(source,'public',p.replace(/^\//,''));
 if(!f.startsWith(source+path.sep)||!fs.existsSync(f)||!fs.statSync(f).isFile())return r.fulfill({status:404});
 return r.fulfill({contentType:mime[path.extname(f)]||'application/octet-stream',body:fs.readFileSync(f)});
});
const test=async(name,fn)=>{try {await fn();pass++; console.log('PASS '+name)}catch(e){fail++;console.log('FAIL '+name+': '+e.message)}};
const start=async(p)=>{await page.goto('http://127.0.0.1:48981'+p); await page.waitForTimeout(300)};
if(process.env.RAVE_SHELF_BENCH==='1'){
 await test('large shelf real selection and lifecycle',async()=>require('./shelf-selection.fixture.cjs')({page,browser,context,setItems:v=>shelfContent=v}));
 shelfContent=null;
}
await test('healthy shelf renders',async()=>{await start('/shelf');assert.match(await page.locator('#app').textContent(),/The shelf is empty/);await page.screenshot({path:out+'/Shelf.png'});});
await test('zero bytes is not shown as 500 MB free',async()=>{const t=await page.locator('#app').textContent();assert.match(t,/0 (?:B|bytes) free/i);assert.doesNotMatch(t,/500 MB free/i);});
await test('shelf initial failure shows retryable failure, not blank',async()=>{shelfFail=true;try{await start('/shelf');assert.match(await page.locator('#app').textContent(),/Shelf unavailable|Could not load/i)}finally{shelfFail=false}});
await test('older shelf request cannot overwrite newer result',async()=>{await start('/shelf');shelfRace=true;shelfCalls=0;await page.evaluate(async()=>{const {bus}=await import('/js/app.js');bus.dispatchEvent(new CustomEvent('shelf'));setTimeout(()=>bus.dispatchEvent(new CustomEvent('shelf')),30)});await page.waitForTimeout(550);shelfRace=false;const t=await page.locator('#items').textContent();assert.match(t,/New result/);assert.doesNotMatch(t,/Old result/);});
await test('stale status cannot overwrite newer status',async()=>{statusRace=true;statusCalls=0;await page.evaluate(async()=>{const {refreshStatus}=await import('/js/app.js');await Promise.all([refreshStatus(),new Promise(r=>setTimeout(r,30)).then(refreshStatus)])});statusRace=false;const n=await page.evaluate(async()=> (await import('/js/app.js')).app.status.active);assert.equal(n,3);});
await test('invalid JSON is not accepted as a successful response',async()=>{const v=await page.evaluate(async()=>{try{await (await import('/js/ui.js')).api('/api/fixture-invalid');return false}catch{return true}});assert.equal(v,true)});
await test('startup settings error produces actionable error',async()=>{settingsFail=true;try{await start('/');assert.match(await page.locator('#app').textContent(),/settings offline|Could not start/i)}finally{settingsFail=false}});
await test('SLUM failure is visible and Check now recovers',async()=>{await start('/admin');const btn=page.locator('[data-act=slum-check]');await btn.waitFor({timeout:3000});slumFail=true;try{await btn.click();await page.waitForTimeout(300);assert.match(await page.locator('body').textContent(),/Monitor unavailable|Could not check/i);assert.ok(await page.locator('[data-act=slum-check]').isEnabled())}finally{slumFail=false}});
await test('confirming an outdated shelf review cannot submit a replacement record',async()=>{
 shelfContent=[{id:'reviewed',title:'Reviewed fixture',path:'fictional/book.epub',kind:'ebook',available:true,size:12}];deleteCalls=[];
 try {await start('/shelf');await page.locator('[data-act=select]').click();await page.locator('[data-act=pick]').click();await page.locator('[data-act=bulk-delete]').click();
 await page.locator('dialog[value],dialog [value=yes]').first().waitFor({timeout:2000});
 shelfContent=[{id:'reviewed',title:'Replacement fixture',path:'fictional/replacement.epub',kind:'ebook',available:true,size:13}];
 await page.evaluate(async()=>{(await import('/js/app.js')).bus.dispatchEvent(new CustomEvent('shelf'))});
 await page.waitForTimeout(150);await page.locator('dialog [value=yes]').click();await page.waitForTimeout(150);assert.equal(deleteCalls.length,0);assert.match(await page.locator('body').textContent(),/reviewed shelf changed|Select the books again/i)
 } finally {shelfContent=null;deleteCalls=[];}
});
await test('single-row delete rechecks the reviewed book, and still accepts an unchanged book',async()=>{
 shelfContent=[{id:'one',title:'Original',path:'fictional/original.epub',kind:'ebook',available:true,size:12}];deleteCalls=[];
 const review=async()=>{await page.locator('#items [data-act=menu]').click();await page.getByRole('menuitem',{name:'Delete files'}).click();await page.locator('dialog [value=yes]').waitFor();};
 try {await start('/shelf');await review();
 shelfContent=[{...shelfContent[0],title:'New version',path:'fictional/new.epub'}];
 await page.evaluate(async()=>{(await import('/js/app.js')).bus.dispatchEvent(new CustomEvent('shelf'))});
 await page.getByText('New version',{exact:true}).waitFor();await page.locator('dialog [value=yes]').click();
 await page.waitForTimeout(100);assert.deepEqual(deleteCalls,[]);
 await review();await page.locator('dialog [value=yes]').click();await page.waitForTimeout(100);assert.deepEqual(deleteCalls,[{ids:['one']}]);
 }finally{shelfContent=null;deleteCalls=[];}
});
await test('truncated search retains partial results but shows terminal incomplete status',async()=>{
 await start('/results?q=Synthetic');await page.waitForTimeout(300);
 assert.match(await page.locator('#app').textContent(),/A Local Fixture/i);
 assert.match(await page.locator('#app').textContent(),/incomplete|ended before/i);
 assert.equal(await page.locator('[aria-label="Search progress"]').count(),0);
});
await test('narrow shelf viewport has no horizontal clipping',async()=>{await page.setViewportSize({width:390,height:700});await start('/shelf');await page.screenshot({path:out+'/Shelf-Narrow.png'});const d=await page.evaluate(()=>({w:document.documentElement.clientWidth,scroll:document.documentElement.scrollWidth}));assert.ok(d.scroll<=d.w+2,JSON.stringify(d));});
await test('no uncaught exceptions',async()=>assert.deepEqual(errors,[]));
}finally{await browser.close();fs.rmSync(fixture,{recursive:true,force:true})}
console.log(`Result: ${pass} passed, ${fail} failed`);process.exitCode=fail?1:0
})().catch(err=>{console.error(err);process.exitCode=2})
