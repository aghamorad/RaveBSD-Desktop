// Streams a folder as a .zip without compressing (audio is already compressed), so an audiobook folder
// can be saved to a device as one file. No dependency: the format is simple when nothing is compressed.
// ponytail: no ZIP64, so files over 4 GB (or archives over 4 GB) are not supported; add ZIP64 records if that matters.
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { Readable, Transform } from 'node:stream';
import { pipeline } from 'node:stream/promises';

const u16 = n => { const b = Buffer.alloc(2); b.writeUInt16LE(n); return b; };
const u32 = n => { const b = Buffer.alloc(4); b.writeUInt32LE(n >>> 0); return b; };

// Same order as localeCompare(b, undefined, { numeric: true }), which builds a new collator on every call
// (about a quarter of a big shelf listing's time went there, through zipSize).
const byName = new Intl.Collator(undefined, { numeric: true }).compare;

export function listFiles(dir, base = dir) {
    const out = [];
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
        const p = path.join(dir, e.name);
        if (e.isDirectory()) out.push(...listFiles(p, base));
        else if (e.isFile()) out.push({ abs: p, rel: path.relative(base, p).split(path.sep).join('/') });
    }
    return out.sort((a, b) => byName(a.rel, b.rel));
}

// Writes the zip of `dir` to the writable `out` (an http response). `prefix` is the folder name inside the zip.
export async function zipFolder(dir, out, prefix, files = listFiles(dir)) {
    const central = [];
    let offset = 0;
    // Waits for the socket to take more. If the device hangs up, stop instead of waiting forever.
    const write = async buf => {
        if (out.destroyed) throw new Error('closed');
        offset += buf.length;
        if (!out.write(buf)) await new Promise(res => { const done = () => { out.off('drain', done); out.off('close', done); res(); }; out.on('drain', done); out.on('close', done); });
    };
    const d = new Date();
    const dosTime = (d.getHours() << 11) | (d.getMinutes() << 5) | (d.getSeconds() >> 1);
    const dosDate = ((d.getFullYear() - 1980) << 9) | ((d.getMonth() + 1) << 5) | d.getDate();
    for (const f of files) {
        const name = Buffer.from((prefix ? prefix + '/' : '') + f.rel, 'utf8');
        const start = offset;
        // Flag 0x0808: sizes follow the data (data descriptor) and the name is UTF-8.
        await write(Buffer.concat([u32(0x04034b50), u16(20), u16(0x0808), u16(0), u16(dosTime), u16(dosDate), u32(0), u32(0), u32(0), u16(name.length), u16(0), name]));
        let crc = 0, size = 0;
        for await (const chunk of fs.createReadStream(f.abs)) { crc = zlib.crc32(chunk, crc); size += chunk.length; await write(chunk); }
        await write(Buffer.concat([u32(0x08074b50), u32(crc), u32(size), u32(size)]));
        central.push(Buffer.concat([u32(0x02014b50), u16(20), u16(20), u16(0x0808), u16(0), u16(dosTime), u16(dosDate), u32(crc), u32(size), u32(size),
            u16(name.length), u16(0), u16(0), u16(0), u16(0), u32(0), u32(start), name]));
    }
    const cdStart = offset;
    const cd = Buffer.concat(central);
    await write(cd);
    await write(Buffer.concat([u32(0x06054b50), u16(0), u16(0), u16(central.length), u16(central.length), u32(cd.length), u32(cdStart), u16(0)]));
}

// Size of the zip zipFolder will write, for the "Save as .zip · 412 MB" label and Content-Length.
export function zipSize(dir, prefix, files = listFiles(dir)) {
    let total = 22;
    for (const f of files) {
        const n = Buffer.byteLength((prefix ? prefix + '/' : '') + f.rel, 'utf8');
        total += 30 + n + fs.statSync(f.abs).size + 16 + 46 + n;
    }
    return total;
}

// Unpacks a downloaded .zip (LibriVox and Internet Archive hand out audiobooks as one) into `dest`. Stored
// and deflated entries; names that would land outside `dest` are skipped. Returns the paths written.
// ponytail: no ZIP64 here either, so a zip over 4 GB fails; add the ZIP64 end record if one turns up.
// maxBytes caps what it may write in total (a small zip can unpack to something huge).
export async function extractZip(file, dest, maxBytes = Infinity) {
    const fd = await fs.promises.open(file, 'r');
    const out = [];
    const damaged = () => new Error('This zip looks damaged');
    const exact = async (buf, pos) => {
        let n = 0;
        while (n < buf.length) {
            const r = await fd.read(buf, n, buf.length - n, pos + n);
            if (!r.bytesRead) throw damaged();
            n += r.bytesRead;
        }
    };
    try {
        const { size } = await fd.stat();
        const tail = Buffer.alloc(Math.min(size, 65557));
        await exact(tail, size - tail.length);
        let eocd = tail.length - 22;
        for (; eocd >= 0; eocd--) {
            if (tail.readUInt32LE(eocd) === 0x06054b50 && eocd + 22 + tail.readUInt16LE(eocd+20) === tail.length) break;
        }
        if (eocd < 0) throw damaged();
        const count = tail.readUInt16LE(eocd + 10), cdLen = tail.readUInt32LE(eocd + 12), cdOff = tail.readUInt32LE(eocd + 16);
        if (tail.readUInt16LE(eocd+4) || tail.readUInt16LE(eocd+6) || tail.readUInt16LE(eocd+8)!==count) throw new Error('Unsupported multi-disk zip');
        if (count > 16000 || cdLen > 16e6) throw new Error('Zip has too many entries or too much metadata');
        if (cdOff + cdLen > size - tail.length + eocd) throw damaged();
        const cd = Buffer.alloc(cdLen); await exact(cd, cdOff);
        const entries = [];
        let p = 0, declared = 0;
        for (let n = 0; n < count; n++) {
            if (p + 46 > cdLen || cd.readUInt32LE(p) !== 0x02014b50) throw damaged();
            const flags = cd.readUInt16LE(p+8), method = cd.readUInt16LE(p+10), crc = cd.readUInt32LE(p+16);
            const csize = cd.readUInt32LE(p+20), usize = cd.readUInt32LE(p+24), local = cd.readUInt32LE(p+42);
            const nameLen = cd.readUInt16LE(p+28), extra = cd.readUInt16LE(p+30), comment = cd.readUInt16LE(p+32);
            const end = p+46+nameLen+extra+comment;
            if (end > cdLen || !nameLen || nameLen > 2048) throw damaged();
            const name = cd.toString('utf8',p+46,p+46+nameLen); p=end;
            const target = path.resolve(dest,name);
            if (name.endsWith('/') || !target.startsWith(path.resolve(dest)+path.sep)) continue;
            if ((flags & 1) || (method !== 0 && method !== 8)) throw new Error('Unsupported encrypted or compressed zip entry');
            if (method === 0 && csize !== usize) throw damaged();
            if ((declared += usize) > maxBytes) throw new Error('The zip unpacks to more than there is room for');
            entries.push({name,target,flags,method,crc,csize,usize,local});
        }
        let written = 0;
        for (const e of entries) {
            const head = Buffer.alloc(30); await exact(head,e.local);
            if (head.readUInt32LE(0)!==0x04034b50 || head.readUInt16LE(8)!==e.method) throw damaged();
            const start = e.local + 30 + head.readUInt16LE(26) + head.readUInt16LE(28);
            if (start + e.csize > cdOff) throw damaged();
            await fs.promises.mkdir(path.dirname(e.target),{recursive:true});
            const parent = await fs.promises.realpath(path.dirname(e.target));
            const anchor = await fs.promises.realpath(dest);
            if (parent!==anchor && !parent.startsWith(anchor+path.sep)) throw damaged();
            const fileOut = await fs.promises.open(e.target,'wx',0o600);
            out.push(e.target);
            let crc=0, len=0;
            const verify = new Transform({ transform(chunk, enc, cb) {
                len += chunk.length; written += chunk.length;
                if (len>e.usize) return cb(damaged());
                if (written>maxBytes) return cb(new Error('The zip unpacks to more than there is room for'));
                crc=zlib.crc32(chunk,crc); cb(null,chunk);
            } });
            const src = e.csize ? fs.createReadStream(file,{start,end:start+e.csize-1}) : Readable.from([]);
            await pipeline(src,...(e.method===8?[zlib.createInflateRaw()]:[]),verify,fileOut.createWriteStream());
            if (len!==e.usize || crc!==e.crc) throw damaged();
        }
        return out;
    } catch (e) {
        for (const f of out) await fs.promises.unlink(f).catch(() => {});
        throw e;
    } finally { await fd.close(); }
}
