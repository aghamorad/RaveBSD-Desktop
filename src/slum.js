// Mirror status from SLUM, the Shadow Library Uptime Monitor (open-slum.org). It checks the shadow libraries'
// domains around the clock, so RaveBSD can try the ones that are up first and skip the ones that are down,
// instead of learning that the slow way during a search. SLUM has no API; its page is plain HTML, one card per
// site with a status per domain (up, degraded, protected = behind a bot check, down). RaveBSD only reads that
// page; nothing about searches is sent. Checked every 30 minutes; the built-in lists are the fallback.
import { settings } from './config.js';
import { REVIEWED_HOSTS } from './mirrors.js';

const SLUM_URL = 'https://open-slum.org/';
const EVERY_MS = 30 * 60e3;
const STALE_MS = 4 * EVERY_MS;
// Lower is better. Domains SLUM does not know sit between protected and down.
export const RANK = { up: 0, degraded: 1, protected: 2, unknown: 2.5, down: 3 };
// Accept both the original short labels and the provider's current display names.
const GROUPS = Object.freeze({
    annas: 'annas', annasarchive: 'annas', libgen: 'libgen', librarygenesis: 'libgen', zlibrary: 'zlibrary',
});
function groupOf(name) {
    const key = name.replace(/&(?:#0*39|#x0*27|apos|rsquo);/gi, "'").toLowerCase().replace(/[^a-z]/g, '');
    return Object.hasOwn(GROUPS, key) ? GROUPS[key] : null;
}

export const slum = { at: 0, attemptAt: 0, error: '', sites: {} };
let pending;
const usableSites = sites => Object.fromEntries(Object.keys(REVIEWED_HOSTS)
    .map(k => [k, (sites[k] || []).filter(d => REVIEWED_HOSTS[k].includes(d.host))])
    .filter(([, list]) => list.length));
const usableNow = () => settings.sources.slum && slum.at > 0 && Date.now() - slum.at < STALE_MS;

export function parseSlum(html) {
    const sites = {};
    for (const card of String(html).split('<div class="site-card">').slice(1)) {
        const name = (card.match(/class="site-card-title">\s*([^<]+?)\s*</) || [])[1];
        const group = name && groupOf(name);
        if (!group) continue;
        // Each domain: an <a> with class "domain-link" (attributes in any order), then its status badge.
        const re = /<a\s([^>]*class="domain-link"[^>]*)>[\s\S]*?status-badge compact (\w+)/g;
        const list = [];
        let m;
        while ((m = re.exec(card))) {
            const href = (m[1].match(/href="(https?:\/\/[^"]+)"/) || [])[1];
            let host;
            try {
                const url = new URL(href);
                if (url.username || url.password || url.port) continue;
                host = url.hostname.toLowerCase();
            } catch { continue; }
            const status = m[2].toLowerCase();
            list.push({ host, status: Object.hasOwn(RANK, status) ? status : 'unknown' });
        }
        if (list.length) sites[group] = [...(sites[group] || []), ...list];
    }
    return sites;
}

export function refreshSlum() {
    if (!settings.sources.slum) return Promise.resolve(slum);
    if (pending) return pending;
    slum.attemptAt = Date.now();
    pending = (async () => {
        try {
            const res = await fetch(SLUM_URL, { signal: AbortSignal.timeout(15000) });
            if (!res.ok) throw new Error('SLUM answered ' + res.status);
            const sites = usableSites(parseSlum(await res.text()));
            if (!Object.keys(sites).length) throw new Error('SLUM did not return any recognized mirror statuses');
            // Keep prior groups if the feed temporarily reports only part of the catalog.
            // Preserve each group's own freshness so a partial feed cannot keep another group alive indefinitely.
            const now = Date.now();
            for (const [group, list] of Object.entries(sites)) slum.sites[group] = { list, at: now };
            slum.at = now;
            slum.error = '';
        } catch (error) {
            slum.error = error.cause?.code || error.name === 'TimeoutError' ? 'Could not reach open-slum.org' : error.message;
        } finally { pending = undefined; }
        return slum;
    })();
    return pending;
}

const currentList = service => {
    const entry = slum.sites[service];
    return usableNow() && entry && Date.now() - entry.at < STALE_MS ? entry.list : [];
};

const statusOf = (service, host) => {
    const hit = currentList(service).find(d => d.host === host);
    return hit ? hit.status : 'unknown';
};

// The built-in mirror list, best first by SLUM's status. Stable within a status, so the built-in order still
// breaks ties. SLUM only reorders: it never adds a domain, so a listing there can never receive a login (Z-Library
// is sent the account's email and password) or hand out download links. With SLUM off this is the built-in list.
export function slumOrder(service, staticList) {
    if (!currentList(service).length) return staticList.slice();
    const urls = [...staticList];
    const host = u => u.replace(/^https?:\/\//, '').replace(/\/.*$/, '');
    return urls.map((u, i) => ({ u, i, r: RANK[statusOf(service, host(u))] }))
        .sort((a, b) => a.r - b.r || a.i - b.i)
        .map(x => x.u);
}

// What the page shows in Settings and uses to swap link-out pills to a working mirror.
export function slumSummary() {
    const groups = {};
    for (const k of Object.keys(REVIEWED_HOSTS)) {
        const list = currentList(k);
        if (list.length) groups[k] = list;
    }
    return { on: settings.sources.slum, at: slum.at, attemptAt: slum.attemptAt, error: slum.error, groups };
}

setInterval(refreshSlum, EVERY_MS).unref();
