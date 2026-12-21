// Functional checks for monitor refresh and the fallback to app-maintained mirrors.
import assert from 'node:assert/strict';
import { parseSlum, refreshSlum, slumOrder, slumSummary } from '../src/slum.js';
import { settings } from '../src/config.js';

const card = (name, doms) => '<div class="site-card"><a class="site-card-title">' + name + '</a><ul>'
    + doms.map(([host, state]) => '<li><a href="https://' + host + '" class="domain-link">Mirror</a><a class="status-badge compact ' + state + '">Status</a></li>').join('') + '</ul></div>';
const libgen = card('Library Genesis', [['libgen.bz', 'degraded'], ['libgen.vg', 'down'], ['libgen.li', 'up']]);
const html = libgen + card('Anna&#39;s Archive', [['annas-archive.gl', 'protected'], ['example.invalid', 'up']])
    + card('Z-Library', [['z-library.sk', 'protected'], ['unreviewed.example.invalid', 'up']])
    + card('Other', [['status.example.invalid', 'up']]);
assert.deepEqual(Object.keys(parseSlum(html)), ['libgen', 'annas', 'zlibrary']);
assert.equal(parseSlum(card('Anna’s Archive', [['annas-archive.gl', 'up']])).annas[0].status, 'up');
assert.equal(parseSlum(card('libgen', [['libgen.li', 'up']])).libgen[0].status, 'up');

let status = 200, markup = html, requests = 0;
const savedFetch = globalThis.fetch, savedNow = Date.now, savedSwitch = settings.sources.slum;
let now = 9_000_000;
settings.sources.slum = true;
Date.now = () => now;
globalThis.fetch = async () => { requests++; return new Response(markup, { status }); };
try {
    const first = refreshSlum();
    assert.equal(first, refreshSlum());
    await first;
    assert.equal(requests, 1);
    assert.deepEqual(Object.keys(slumSummary().groups), ['annas', 'libgen', 'zlibrary']);
    assert.deepEqual(slumSummary().groups.zlibrary.map(d => d.host), ['z-library.sk']);
    assert.deepEqual(slumSummary().groups.annas.map(d => d.host), ['annas-archive.gl']);
    const mirrors = ['https://libgen.vg', 'https://libgen.bz', 'https://libgen.li'];
    assert.deepEqual(slumOrder('libgen', mirrors), [mirrors[2], mirrors[1], mirrors[0]]);
    const lastOk = slumSummary().at;
    now += 30 * 60000;
    status = 503;
    await refreshSlum();
    assert.equal(slumSummary().at, lastOk);
    assert.equal(slumSummary().attemptAt, now);
    assert.match(slumSummary().error, /503/);
    assert.equal(slumOrder('libgen', mirrors)[0], mirrors[2]);

    status = 200;
    markup = libgen;
    now += 2 * 60 * 60000;
    await refreshSlum();
    assert.deepEqual(Object.keys(slumSummary().groups), ['libgen'], 'partial feed cannot extend expired groups');
    markup = '<html><title>Maintenance</title></html>';
    await refreshSlum();
    assert.match(slumSummary().error, /did not return any recognized/);
    now += 2 * 60 * 60000;
    assert.deepEqual(slumSummary().groups, {});
    assert.deepEqual(slumOrder('libgen', mirrors), mirrors);
    settings.sources.slum = false;
    const before = requests;
    await refreshSlum();
    assert.equal(requests, before);
    assert.deepEqual(slumSummary().groups, {});
} finally {
    globalThis.fetch = savedFetch;
    Date.now = savedNow;
    settings.sources.slum = savedSwitch;
}
console.log('slum: live heading formats, allowlist, coalesced refresh, retained/expired fallback and off switch passed');
