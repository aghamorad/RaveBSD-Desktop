// Only maintainers can add search/credential destinations. Monitor data never adds a host.
export const LIBGEN_MIRRORS = Object.freeze(['https://libgen.li', 'https://libgen.bz', 'https://libgen.gl', 'https://libgen.la', 'https://libgen.vg']);
export const ANNAS_MIRRORS = Object.freeze(['https://annas-archive.gl', 'https://annas-archive.pk', 'https://annas-archive.gd']);
export const ZLIB_DOMAINS = Object.freeze(['https://z-library.sk', 'https://1lib.sk', 'https://z-lib.gd', 'https://z-lib.gl', 'https://libb.la', 'https://zlib.li']);
export const REVIEWED_HOSTS = Object.freeze({
    annas: Object.freeze(ANNAS_MIRRORS.map(url => new URL(url).hostname)),
    libgen: Object.freeze(LIBGEN_MIRRORS.map(url => new URL(url).hostname)),
    zlibrary: Object.freeze(ZLIB_DOMAINS.map(url => new URL(url).hostname)),
});
