import test from 'node:test';
import assert from 'node:assert/strict';
import { DESKTOP_VERSION, DESKTOP_REPO, evaluateDesktopRelease, desktopUpdate } from '../src/desktop-release.js';
const tag='v2.2.3',name='RaveBSD-2.2.3-universal.zip';
const release={tag_name:tag,draft:false,prerelease:false,html_url:DESKTOP_REPO+'/releases/tag/'+tag,assets:[{name,state:'uploaded',digest:'sha256:'+'1'.repeat(64),browser_download_url:DESKTOP_REPO+'/releases/download/'+tag+'/'+name}]};
test('Mac manual release notice binds exact stable package and hash',()=>assert.deepEqual(evaluateDesktopRelease(release,'darwin','arm64'),{current:DESKTOP_VERSION,latest:'2.2.3',newer:true,relation:'newer',url:release.html_url,sha256:'1'.repeat(64),asset:name}));
test('No Windows package means unavailable, not a Mac update',()=>assert.ok(evaluateDesktopRelease(release,'win32','x64').error));
test('No preview, wrong release, or duplicate asset',()=>{ for(const r of [{...release,prerelease:true},{...release,tag_name:'v3.0.0-rc.1'},{...release,html_url:'https://example.test'},{...release,assets:[...release.assets,...release.assets]},{...release,assets:[{...release.assets[0],digest:null}]}])assert.ok(evaluateDesktopRelease(r,'darwin','arm64').error);});
test('Uses official Desktop endpoint; failure never indicates up to date',async()=>{let called='';const result=await desktopUpdate(async url=>{called=url;return {ok:false}},'darwin','arm64');assert.match(called,/aghamorad\/RaveBSD-Desktop\/releases\/latest$/);assert.ok(result.error);assert.equal(result.newer,undefined);});

test('Private candidate ahead of official release is distinct from verified equality',()=>{const r=evaluateDesktopRelease(release,'darwin','arm64','2.3.0');assert.equal(r.relation,'ahead');assert.equal(r.newer,false)});
