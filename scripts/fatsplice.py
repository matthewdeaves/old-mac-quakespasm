#!/usr/bin/env python3
"""fatsplice.py FAT OUT ARCH=THIN [...]  |  fatsplice.py --list FAT  |  fatsplice.py --extract FAT DIR

Replace whole slices of a fat Mach-O with thin files, keeping every other slice
byte-identical (copied verbatim, same order). ARCH: i386, x86_64, arm64, ppc,
ppc750, ppc7400, ppc970. Prints sha256 of every slice before/after.
"""
import hashlib, struct, sys, os

CPU = {7: 'i386', 0x01000007: 'x86_64', 0x0100000c: 'arm64', 18: 'ppc'}
PPCSUB = {0: 'ppc', 9: 'ppc750', 10: 'ppc7400', 100: 'ppc970'}

def name(ct, cs):
    if ct == 18:
        return PPCSUB.get(cs & 0xffffff, 'ppc(%d)' % cs)
    return CPU.get(ct, '%x/%x' % (ct, cs))

def read_fat(path):
    d = open(path, 'rb').read()
    magic, n = struct.unpack('>II', d[:8])
    if magic != 0xcafebabe:
        raise SystemExit('%s: not a fat file' % path)
    out = []
    for i in range(n):
        ct, cs, off, size, align = struct.unpack('>iiIII', d[8 + 20 * i: 28 + 20 * i])
        ct &= 0xffffffff
        out.append([name(ct, cs & 0xffffffff), ct, cs & 0xffffffff, align, d[off:off + size]])
    return out

def thin_info(data):
    magic = struct.unpack('<I', data[:4])[0]
    if magic in (0xfeedface, 0xfeedfacf):
        ct, cs = struct.unpack('<iI', data[4:12])
    else:
        magic = struct.unpack('>I', data[:4])[0]
        if magic not in (0xfeedface, 0xfeedfacf):
            raise SystemExit('not a thin Mach-O')
        ct, cs = struct.unpack('>iI', data[4:12])
    ct &= 0xffffffff
    return name(ct, cs), ct, cs

def sha(b):
    return hashlib.sha256(b).hexdigest()[:16]

def write_fat(slices, path):
    hdr = struct.pack('>II', 0xcafebabe, len(slices))
    off = 8 + 20 * len(slices)
    body = b''; ents = b''
    cur = off
    for s in slices:
        a = 1 << s[3]
        pad = (-cur) % a
        body += b'\0' * pad; cur += pad
        ents += struct.pack('>IIIII', s[1], s[2], cur, len(s[4]), s[3])
        body += s[4]; cur += len(s[4])
    open(path + '.tmp', 'wb').write(hdr + ents + body)
    os.chmod(path + '.tmp', 0o755)
    os.replace(path + '.tmp', path)

def main(a):
    if a[0] == '--list':
        for s in read_fat(a[1]):
            print('%-8s align=2^%d size=%d sha=%s' % (s[0], s[3], len(s[4]), sha(s[4])))
        return
    if a[0] == '--extract':
        os.makedirs(a[2], exist_ok=True)
        for s in read_fat(a[1]):
            open(os.path.join(a[2], os.path.basename(a[1]) + '.' + s[0]), 'wb').write(s[4])
        return
    fat, out, reps = a[0], a[1], a[2:]
    slices = read_fat(fat)
    want = {}
    for r in reps:
        k, f = r.split('=', 1)
        d = open(f, 'rb').read()
        nm, ct, cs = thin_info(d)
        if nm != k:
            raise SystemExit('%s is %s, not %s' % (f, nm, k))
        want[k] = (d, ct, cs)
    seen = set()
    for s in slices:
        if s[0] in want:
            d, ct, cs = want[s[0]]
            print('REPLACED %-8s %s -> %s' % (s[0], sha(s[4]), sha(d)))
            s[4] = d; s[2] = cs; seen.add(s[0])
        else:
            print('SAME     %-8s %s' % (s[0], sha(s[4])))
    missing = set(want) - seen
    if missing:
        raise SystemExit('no slice for %s in %s' % (missing, fat))
    write_fat(slices, out)
    # verify
    new = read_fat(out)
    for o, n in zip(slices, new):
        assert o[4] == n[4] and o[0] == n[0]
    print('wrote', out)

if __name__ == '__main__':
    main(sys.argv[1:])
