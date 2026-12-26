import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { stageEngine } from './stage-engine.mjs';
import { runDesktop } from '../desktop/windows-launcher.mjs';

test('ship committed manifest only, exclude working tree data, reject changed catalog', t => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(),'rave-release-'));
    t.after(() => fs.rmSync(root,{recursive:true,force:true}));
    const git = (...args) => execFileSync('git',['-c','user.name=QA','-c','user.email=qa@invalid.example','-C',root,...args]);
    git('init','-q');
    for (const dir of ['src','public','desktop','node_modules','fresh','other','third']) fs.mkdirSync(path.join(root,dir));
    const put = (name,data) => fs.writeFileSync(path.join(root,name),data);
    put('src/server.js','original engine'); put('public/index.html','reviewed');
    put('package.json','{}'); put('package-lock.json','{}');
    put('desktop/engine-manifest.txt','package-lock.json\npackage.json\npublic/index.html\nsrc/server.js\n');
    git('add','desktop','src','public','package.json','package-lock.json'); git('commit','-qm','reviewed base');
    put('public/private-note.txt','synthetic untracked');
    put('node_modules/local-only.notes','synthetic user content');
    put('src/server.js','uncommitted local changes');
    stageEngine(root,path.join(root,'fresh'));
    assert.equal(fs.readFileSync(path.join(root,'fresh/src/server.js'),'utf8'),'original engine');
    assert(!fs.existsSync(path.join(root,'fresh/public/private-note.txt')));
    assert(!fs.existsSync(path.join(root,'fresh/node_modules')));
    assert.throws(()=>stageEngine(root,path.join(root,'fresh')), /empty/);
    git('add','public/private-note.txt'); git('commit','-qm','unreviewed additions');
    assert.throws(()=>stageEngine(root,path.join(root,'other')), /review/);
    assert.deepEqual(fs.readdirSync(path.join(root,'other')),[]);
});

for (const mode of ['valid','wrong','redirect','early-exit','idle']) {
    test('portable launcher: ' + mode, async t => {
        const root = fs.mkdtempSync(path.join(os.tmpdir(),'rave windows fixture '));
        t.after(()=> fs.rmSync(root,{recursive:true,force:true}));
        const src = path.join(root,'engine','src'); fs.mkdirSync(src,{recursive:true});
        const script = `
          const http = require('node:http');
          const mode = ${JSON.stringify(mode)};
          if (mode === 'early-exit') process.exit(0);
          const s = http.createServer((req,res)=>{
             if (mode === 'redirect' && req.url === '/health') { res.writeHead(302,{Location:'/elsewhere'}); return res.end(); }
             res.writeHead(200,{'X-RaveBSD-Launch-ID': mode === 'wrong' ? 'wrong-child' : process.env.RAVE_DESKTOP_LAUNCH_ID}); res.end('ok');
             if (mode === 'valid') setTimeout(()=>process.exit(0),100);
          });
          s.listen(0,'127.0.0.1',()=>{process.send({progress:'opening'}); if(mode !== 'idle') process.send({port:s.address().port});});
        `;
        fs.writeFileSync(path.join(src,'server.js'),script);
        const info=[]; const warn=[];
        const code = await runDesktop({ root, home:path.join(root,'Fresh User Data'), timeout:1200, info:s=>info.push(s),warn:s=>warn.push(s) });
        assert.equal(code,mode==='valid'?0:1); assert.equal(info.length,mode==='valid'?1:0);
    });
}

test('Mac release refuses to replace an already reviewed set before any fetch', { skip: process.platform !== 'darwin' }, t => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(),'rave-release occupied-'));
    t.after(() => fs.rmSync(root,{recursive:true,force:true}));
    for (const dir of ['script','RaveBSD','Distribution/mac-9.0.0','Distribution/foreign']) fs.mkdirSync(path.join(root,dir),{recursive:true});
    const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
    fs.copyFileSync(path.join(repo,'script/package_release.sh'),path.join(root,'script/package_release.sh'));
    fs.writeFileSync(path.join(root,'script/fetch_node.sh'),'exit 83\n');
    fs.writeFileSync(path.join(root,'RaveBSD/Info.plist'),'<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>9.0.0</string></dict></plist>');
    fs.writeFileSync(path.join(root,'Distribution/mac-9.0.0/proof'),'keep');
    assert.throws(()=>execFileSync('bash',[path.join(root,'script/package_release.sh')],{stdio:'pipe'}), e => e.status===1 && String(e.stderr).includes('Refusing to overwrite'));
    assert.equal(fs.readFileSync(path.join(root,'Distribution/mac-9.0.0/proof'),'utf8'),'keep');
    assert(fs.existsSync(path.join(root,'Distribution/foreign')));
});
