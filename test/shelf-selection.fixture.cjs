const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');

// All calls use the hosted test's fake routes. No server, personal profile, or shelf.
module.exports = async function selectionFixture({ page, browser, context, setItems }) {
    const n = 400, items = Array.from({ length:n }, (_, i) => ({
        id:'f'+i, title:'Invented '+i, path:'fixture/'+i+'.epub', kind:'ebook', size:123, available:true
    }));
    setItems(items);
    const session = await browser.newBrowserCDPSession();
    const proc = async () => (await session.send('SystemInfo.getProcessInfo')).processInfo.filter(p => p.type === 'renderer');
    const rss = async () => {
        if (process.platform !== 'darwin') return null;
        const ids = (await proc()).map(p => String(p.id));
        return ids.length ? execFileSync('/bin/ps',['-o','rss=','-p',ids.join(',')],{encoding:'utf8'}).trim().split(/\s+/).reduce((a,s)=>a+Number(s)/1024,0) : 0;
    };
    await page.goto('http://127.0.0.1:48981/shelf');
    await page.locator('[data-act=select]').click();
    const result = await page.evaluate(() => {
        const picks = [...document.querySelectorAll('#items [data-act=pick]')];
        const ids = picks.map(b=>b.dataset.id), final = picks.at(-1);
        final.focus({preventScroll:true});
        let parses=0, chars=0;
        const desc = Object.getOwnPropertyDescriptor(Element.prototype,'innerHTML');
        Object.defineProperty(Element.prototype,'innerHTML',{...desc,set(v){
            if (this.tagName==='TEMPLATE') {parses++;chars+=v.length;}
            return desc.set.call(this,v);
        }});
        const start = performance.now();
        try {
            for(let i=0;i<16;++i) picks[(i*27)%picks.length].click();
            // The input modality is irrelevant to activation: the real checkbox is clicked.
        } finally { Object.defineProperty(Element.prototype,'innerHTML',desc); }
        return {ms:performance.now()-start, parses,chars, ids,
            checked:[...document.querySelectorAll('[data-act=pick][aria-checked=true]')].map(b=>b.dataset.id),
            summary:document.querySelector('.selbar b').textContent,
            save:!document.querySelector('[data-act=bulk-save]').disabled, del:!document.querySelector('[data-act=bulk-delete]').disabled,
            focus:document.activeElement===final };
    });
    const expected = items.filter((_,k)=>Array.from({length:16},(_,i)=>(i*27)%n).includes(k)).map(x=>x.id);
    assert.deepEqual(result.checked,expected); assert.deepEqual(result.ids,items.map(x=>x.id));
    assert.deepEqual([result.summary,result.save,result.del,result.focus],['16 selected',true,true,true]);
    const opened = await rss(), cycles=[], retained=[];
    const pageCDP = await context.newCDPSession(page);
    const pick = page.locator('#items [data-act=pick]').last();
    await pick.focus(); await page.keyboard.press('Space'); assert.equal(await pick.getAttribute('aria-checked'),'true');
    await page.keyboard.press('Space'); assert.equal(await pick.getAttribute('aria-checked'),'false');
    // Keep an unrelated row, drop one selection, reorder the rest: reloaded authoritative state wins.
    const reloaded = items.slice(1).reverse(); setItems(reloaded);
    await page.evaluate(async()=>{(await import('/js/app.js')).bus.dispatchEvent(new CustomEvent('shelf'));});
    await page.waitForFunction(()=>document.querySelector('#items [data-act=pick]')?.dataset.id==='f399');
    assert.equal(await page.locator('.selbar b').innerText(),'15 selected');
    assert.deepEqual(await page.locator('#items [data-act=pick][aria-checked=true]').evaluateAll(bs=>bs.map(b=>b.dataset.id)),expected.slice(1).reverse());
    // Repeated page lifecycle with an open tab; RSS is a snapshot, not an allocation or leak test.
    for(let i=0;i<4;i++){
        await page.evaluate(async()=>{window.__previousShelf=new WeakRef(document.querySelector('#app').firstElementChild);await (await import('/js/app.js')).go('/settings');});
        await pageCDP.send('HeapProfiler.collectGarbage');
        retained.push(await page.evaluate(()=>Boolean(window.__previousShelf.deref())));
        cycles.push(await rss());
        await page.evaluate(async()=>await (await import('/js/app.js')).go('/shelf'));
        assert.equal(await page.locator('#items .item').count(),n-1);
        assert.equal(await page.locator('[data-act=select]').getAttribute('aria-pressed'),'false');
    }
    const before = await proc(), t=performance.now(); await page.waitForTimeout(5000); const after=await proc();
    const seconds=(performance.now()-t)/1000;
    const stable=before.length===after.length&&after.every(p=>before.some(q=>q.id===p.id));
    const idle=stable?100*after.reduce((s,p)=>s+p.cpuTime-before.find(q=>q.id===p.id).cpuTime,0)/seconds:null;
    console.log(JSON.stringify({fixtureRows:n,clicks:16,ms:result.ms,templateParses:result.parses,templateChars:result.chars,
        previousShelfRetainedAfterGc:retained,openedRendererRssMiB:opened,awayRendererRssMiB:cycles,settledRendererRssMiB:await rss(),idleRendererPct:idle,idleSeconds:seconds}));
    // Do not turn a single checkbox action into a full shelf-sized parse.
    assert.deepEqual(retained,[false,false,false,false],'shelf module must release the previous page root');
    assert.equal(result.parses,0,'local picks must not rebuild any shelf template');
};
