// Desktop distribution and its embedded upstream engine have independent versions.
export const DESKTOP_VERSION = '2.2.2';
export const DESKTOP_REPO = 'https://github.com/aghamorad/RaveBSD-Desktop';
export const DESKTOP_RELEASES = DESKTOP_REPO + '/releases/latest';
const stable = v => /^v?(?:0|[1-9]\d{0,8})(?:\.(?:0|[1-9]\d{0,8})){2}$/.test(String(v));
const version = v => String(v).replace(/^v/, '');
const parts = v => version(v).split('.').map(Number);
function newer(a,b) { const aa=parts(a), bb=parts(b); for(let i=0;i<3;i++) if(aa[i]!==bb[i]) return aa[i]>bb[i]; return false; }
export function evaluateDesktopRelease(release, platform, arch, current = DESKTOP_VERSION) {
    const unavailable = () => ({current,error:'Could not verify the current Desktop release. Visit the official Releases page.',url:DESKTOP_RELEASES});
    const tag = release?.tag_name;
    if (!stable(tag) || !stable(current) || release.draft !== false || release.prerelease !== false) return unavailable();
    const latest=version(tag), url=DESKTOP_REPO+'/releases/tag/'+tag;
    if (release.html_url !== url || !Array.isArray(release.assets)) return unavailable();
    const suffix=platform==='darwin' ? 'universal' : platform==='win32' && arch==='x64' ? 'windows-x64' : null;
    if(!suffix) return unavailable();
    const name='RaveBSD-'+latest+'-'+suffix+'.zip';
    const assets=release.assets.filter(a=>a?.name===name);
    if(assets.length!==1) return unavailable();
    const a=assets[0], exact=DESKTOP_REPO+'/releases/download/'+tag+'/'+name;
    if(a.state!=='uploaded'||a.browser_download_url!==exact||!/^sha256:[0-9a-f]{64}$/i.test(a.digest||'')) return unavailable();
    return {current,latest,newer:newer(latest,current),relation:newer(latest,current)?'newer':newer(current,latest)?'ahead':'equal',url,sha256:a.digest.slice(7).toLowerCase(),asset:name};
}
export async function desktopUpdate(fetcher=fetch, platform=process.platform, arch=process.arch) {
    try {
        const res=await fetcher('https://api.github.com/repos/aghamorad/RaveBSD-Desktop/releases/latest',{headers:{Accept:'application/vnd.github+json'},redirect:'error',signal:AbortSignal.timeout(8000)});
        if (!res.ok) throw Error();
        return evaluateDesktopRelease(await res.json(),platform,arch);
    } catch {return {current:DESKTOP_VERSION,error:'Could not check the official Desktop release. Visit the Releases page or try again.',url:DESKTOP_RELEASES};}
}
