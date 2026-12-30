// lz4: frames the reference wrote, frames written by hand, damage, pieces, and the raw blocks
// against what the library wrote before it became a package.
#include <stdlib::{core, vec, string, option, result, fmt, io, codec, basenc}>
#include <lz4::lz4>

local unpacked b:str -> Vec<u8> {
    match runAll(Base64Decode.new(), b as [u8]) { Ok(v) { return v; } Err(e) { panic("base64"); } }
}
// the text the fixtures were made from
local sample -> Vec<u8> {
    v: Vec<u8>;
    for i in 0..80 {
        unsafe { l: String = String.format("line {} of the sample text\n", i * i % 97); v.extendSlice(l.view() as [u8]); }
    }
    return v;
}
local same a:[u8] b:[u8] -> bool {
    if (a.len != b.len) { return false; }
    for i in 0..a.len { if (a[i] != b[i]) { return false; } }
    return true;
}
local copy a:[u8] -> Vec<u8> { v: Vec<u8>; v.extendSlice(a); return v; }
// which error, 0 for none
local kind r:Result<Vec<u8>, Lz4Error> -> long {
    match r {
        Ok(v) { return 0; }
        Err(e) {
            match e { Damaged { return 1; } Truncated { return 2; } TooLarge { return 3; } Checksum { return 4; } Unsupported(w) { return 5; } Trailing { return 6; } _ { return 7; } }
        }
    }
}
local refused src:[u8] -> long { return kind(lz4Decompress(src, 1 << 24)); }

// ─── frames of the reference ─────────────────────────────────────────────────
// liblz4 1.10 through python: linked blocks of 300 bytes with every check, independent ones with
// none, and one that states its size
// linked 601
local linked -> Vec<u8> {
    t: String;
    t.pushStr("BCJNGFRArlgAAADxC2xpbmUgMCBvZiB0aGUgc2FtcGxlIHRleHQKGgAfMRoABh80GgAGHzkaAAYvMTYbAAYvMjUbAAYfMzYABx80");
    t.pushStr("bAAHHzahAAcfONYABx8zhgAEUGUgMjQgoZZ9/D0AAAAPJQEFLzQ3NgAGLzcyGwAGDxoABx8zoAAHHzY2AAcfOUIBCA/XAAcfN/wB");
    t.pushStr("CA9sAAcfNVEAB3A5NiBvZiB0omOPolMAAAD/B2hlIHNhbXBsZSB0ZXh0CmxpbmUgNDQNAQYfOfMABx80bAAID1EABx812AAHHziG");
    t.pushStr("AAYfNkMBBx8y5AEHHzhRAAcfNaEAB7AyMiBvZiB0aGUgc2PBKIY/AAAADCgBLzg5ogAHDygBBx8zvQAHHzE2AAcvODZsAAcPGwAH");
    t.pushStr("HzTzAAcvMzJRAAYfMTYABw9rAAcVOf8BUHNhbXBsYY/JYEAAAADfZSB0ZXh0CmxpbmUgOPIABx83QwEHHzc2AAgPbAAHDxsACQ9R");
    t.pushStr("AAgPhwAHD70ACA/zAAgPKAEHCl0BUGxlIHRlKZtHnlAAAAAEKAH4ADMyIG9mIHRoZSBzYW1wbEMBLzQ4GwAGHzZsAAcfOBsABy8x");
    t.pushStr("MVEABh8zKAEHHzY2AAcfOEMBBx8y2AAHLzU0hwAGHDjzAFB0ZXh0CuWUfwZDAAAAf2xpbmUgMjc2AAYfNr0ABw9QAAcvNTBQAAYf");
    t.pushStr("OaEABy80MzYABw8oAQcfNFEABx85rwEHHzVsAAcfMV4BAVAKbGluZfopMF8QAAAALyA32AAHHDNRAFB0ZXh0ClnhF5sAAAAAS0TQ");
    t.pushStr("RA==");
    unsafe { return unpacked(t.view()); }
}
// independent 714
local independent -> Vec<u8> {
    t: String;
    t.pushStr("BCJNGGBAglgAAADxC2xpbmUgMCBvZiB0aGUgc2FtcGxlIHRleHQKGgAfMRoABh80GgAGHzkaAAYvMTYbAAYvMjUbAAYfMzYABx80");
    t.pushStr("bAAHHzahAAcfONYABx8zhgAEUGUgMjQgWQAAAP8Mb2YgdGhlIHNhbXBsZSB0ZXh0CmxpbmUgNDcgGwAFLzcyGwAGDxoABy8zMTUA");
    t.pushStr("Bh82NgAHLzk1NgAGLzMzGwAGLzcwGwAGHzFsAAcfNVEAB3A5NiBvZiB0XgAAAP8MaGUgc2FtcGxlIHRleHQKbGluZSA0NCBvZiB0");
    t.pushStr("GwABLzkxGwAGLzQzGwAGHzlRAAcvNTA2AAYfOBoABi82NRsABi8yNxsABh84UQAHHzWhAAewMjIgb2YgdGhlIHNbAAAA/AxhbXBs");
    t.pushStr("ZSB0ZXh0CmxpbmUgODkgb2YgdGhlIHMbAC82MRsABi8zNRsABh8xNgAHLzg2NgAGHzYbAAcvNDg2AAYvMzIbAAYfMTYABw9rAAck");
    t.pushStr("OTNQAFBzYW1wbFMAAAD4DGUgdGV4dApsaW5lIDg1IG9mIHRoZSBzYW1wbBsALzc5GwAHDzYACB8zNgAHDxsACA9RAAgPhwAHD70A");
    t.pushStr("CB85bAAHHzahAAYoMTgbAFBsZSB0ZVwAAAD0DHh0CmxpbmUgMzIgb2YgdGhlIHNhbXBsZSB0ZRsALzQ4GwAGLzY2GwAGHzgbAAcv");
    t.pushStr("MTE2AAYvMzUbAAYfNjYABy84OTYABh8y2AAHLzU0NgAGHDjzAFB0ZXh0Cl4AAADxDGxpbmUgMjcgb2YgdGhlIHNhbXBsZSB0ZXh0");
    t.pushStr("ChsALzY1GwAGHzgaAAYvNTAbAAYvOTQbAAYvNDMbAAYvOTEbAAYfNFEABy85NjYABh81bAAHLzEyNgAAUApsaW5lKAAAAPsPIDcw");
    t.pushStr("IG9mIHRoZSBzYW1wbGUgdGV4dApsaW5lIDMzGwBQdGV4dAoAAAAA");
    unsafe { return unpacked(t.view()); }
}
// sized 427
local sized -> Vec<u8> {
    t: String;
    t.pushStr("BCJNGGxAZggAAAAAAAAdkAEAAPELbGluZSAwIG9mIHRoZSBzYW1wbGUgdGV4dAoaAB8xGgAGHzQaAAYfORoABi8xNhsABi8yNRsA");
    t.pushStr("Bh8zNgAHHzRsAAcfNqEABx841gAHHzOGAAYfMlAABy80NzYABi83MhsABg8aAAcfM6AABx82NgAHHzlCAQgP1wAHHzf8AQgPbAAH");
    t.pushStr("HzVRAAcfOa4BCA9DAQcfOfMABx80bAAID1EABx812AAHHziTAQYfNkMBBx8y5AEHHzhRAAcfNaEABx8yXgEHHzjWAggPKAEHHzO9");
    t.pushStr("AAcfMTYABx84rwEHHzYbAAcfNPMABx8z2AAHHzE2AAcPawAHHzn/AQcfOPIABx83QwEHHzc2AAgPbAAHDxsACQ9RAAgPhwAHD70A");
    t.pushStr("CA/zAAgPKAEHD10BCA+TAQgPyQEID/8BCA81AggPawIID6ECCB82oQIID0MBBw9DAwgPeQMID68DCA/lAwgPGwQID9YCBw+FBAgf");
    t.pushStr("ORoEBw/xBAkPKAEHHzRRAAcPkwUID8kFCB8xyQMHDzUGCBwzKANQdGV4dAoAAAAAS0TQRA==");
    unsafe { return unpacked(t.view()); }
}

@test framesOfTheReferenceUnpack t:&Test -> void {
    want: Vec<u8> = sample();
    all: [Vec<u8>; 3] = [linked(), independent(), sized()];
    for k in 0..3 {
        match lz4Decompress(all[k].asSlice(), want.len()) {
            Ok(v) { checkSlices!(t, v.asSlice(), want.asSlice()); }
            Err(e) { t.fail(String.format("frame {}: {}", k, e)); }
        }
        over: long = kind(lz4Decompress(all[k].asSlice(), want.len() - 1));
        check!(t, over == 3);
    }
}

@test everyCutAndEveryChangedByteOfACheckedFrameIsAnError t:&Test -> void {
    v: Vec<u8> = linked();
    for cut in 0..v.len() {
        k: long = refused(v.asSlice()[..cut]);
        require!(t, k == 2);
    }
    for i in 0..v.len() {
        old: u8 = v.get(i);
        v.set(i, old ^ 0x10);
        k: long = refused(v.asSlice());
        require!(t, k != 0);
        v.set(i, old);
    }
}

// Without checks a changed byte may go unseen, but never past the frame's rules
@test damageInAnUncheckedFrameGivesBytesOrAnError t:&Test -> void {
    v: Vec<u8> = independent();
    for i in 0..v.len() {
        old: u8 = v.get(i);
        v.set(i, 0xFF);
        _ = refused(v.asSlice());
        v.set(i, 0);
        _ = refused(v.asSlice());
        v.set(i, old);
    }
}

// ─── written here ────────────────────────────────────────────────────────────
local noise n:long -> Vec<u8> {
    v: Vec<u8>;
    x: u32 = 2463534242;
    for i in 0..n { x ^= x << 13; x ^= x >> 17; x ^= x << 5; v.push((x >> 11) as u8); }
    return v;
}
local repeating n:long -> Vec<u8> {
    v: Vec<u8>;
    s: Vec<u8> = sample();
    while (v.len() < n) { v.extendSlice(s.asSlice()[..s.len().min(n - v.len())]); }
    return v;
}

@test whatIsWrittenComesBack t:&Test -> void {
    sizes: [long; 8] = [0, 1, 13, 65536, (4 << 20) - 1, 4 << 20, (4 << 20) + 1, 9 << 20];
    for n in sizes {
        for kind_ in 0..2 {
            d: Vec<u8> = repeating(n);
            if (kind_ == 1) { d = noise(n); }
            c: Vec<u8> = lz4Compress(d.asSlice());
            // noise is stored: the header, the blocks' sizes, the end and the checksum
            if (kind_ == 1) { require!(t, c.len() == n + 15 + 4 * ((n + (4 << 20) - 1) >> 22) + 8); }
            match lz4Decompress(c.asSlice(), n) {
                Ok(v) { require!(t, same(v.asSlice(), d.asSlice())); }
                Err(e) { t.fail(String.format("size {}: {}", n, e)); t.stop(); }
            }
        }
    }
}

@test theHeaderOfAWrittenFrame t:&Test -> void {
    c: Vec<u8> = lz4Compress("" as [u8]);
    want: [u8; 23] = [4, 0x22, 0x4D, 0x18, 0x6C, 0x70, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x05, 0x5D, 0xCC, 0x02];
    want[14] = c.get(14);                                        // the header's check byte
    for i in 0..23 { require!(t, c.get(i) == want[i]); }
    require!(t, c.len() == 23);
}

local struct Got { out: Vec<u8>, status: CodecStatus, read: long }
// `src` through `c`, at most `inN` bytes given and `outN` taken at a time
local pieces<C: Codec> c:&C src:[u8] inN:long outN:long -> Got {
    c.reset();
    out: Vec<u8>;
    buf: Vec<u8>;
    buf.growTo(outN, 0);
    at: long = 0;
    end: long = 0;
    loop {
        if (end < at) { end = at; }
        if (end == at) { end = (at + inN).min(src.len); }
        s: CodecStep = c.step(src[at..end], &buf.asSlice(), end == src.len);
        at += s.read;
        part: [u8] = buf.asSlice()[..s.wrote];
        out.extendSlice(part);
        match s.status {
            NeedOutput { }
            NeedInput { end = (end + inN).min(src.len); }
            _ { return Got { out: out, status: s.status, read: at }; }
        }
    }
}
// Offers what is not yet read in random parts, often a smaller one than the time before
local shrinking<C: Codec> c:&C src:[u8] seed:u32 most:long -> Got {
    c.reset();
    out: Vec<u8>;
    buf: Vec<u8>;
    buf.growTo(most, 0);
    at: long = 0;
    x: u32 = seed;
    loop {
        x ^= x << 13; x ^= x >> 17; x ^= x << 5;
        end: long = at + (x % (most + 1) as u32) as long;
        end = end.min(src.len);
        s: CodecStep = c.step(src[at..end], &buf.asSlice(), end == src.len);
        at += s.read;
        part: [u8] = buf.asSlice()[..s.wrote];
        out.extendSlice(part);
        match s.status { NeedOutput { } NeedInput { } _ { return Got { out: out, status: s.status, read: at }; } }
    }
}
local isDone s:CodecStatus -> bool { match s { Done { return true; } _ { return false; } } }

// Two frames with skippable ones around them
local several -> Vec<u8> {
    v: Vec<u8>;
    skip: [u8; 11] = [0x53, 0x2A, 0x4D, 0x18, 3, 0, 0, 0, 'a', 'b', 'c'];
    none: [u8; 8] = [0x50, 0x2A, 0x4D, 0x18, 0, 0, 0, 0];
    v.extendSlice(skip[..]);
    v.extendSlice(linked().asSlice());
    v.extendSlice(none[..]);
    v.extendSlice(independent().asSlice());
    v.extendSlice(skip[..]);
    return v;
}

@test severalFramesAndSkippableOnesInPieces t:&Test -> void {
    v: Vec<u8> = several();
    want: Vec<u8> = sample();
    want.extendSlice(sample().asSlice());
    match lz4Decompress(v.asSlice(), want.len()) {
        Ok(back) { checkSlices!(t, back.asSlice(), want.asSlice()); }
        Err(e) { t.fail(String.format("{}", e)); }
    }
    d: Lz4Decoder = Lz4Decoder.new();
    steps: [long; 4] = [1, 7, 100, 100000];
    for i in steps {
        for o in steps {
            g: Got = pieces(&d, v.asSlice(), i, o);
            done: bool = isDone(g.status);
            require!(t, done);
            require!(t, same(g.out.asSlice(), want.asSlice()));
            require!(t, g.read == v.len() && d.unused() == 0);
        }
    }
    for seed in 1..60 {
        g: Got = shrinking(&d, v.asSlice(), seed as u32, 1 + seed * 7);
        done: bool = isDone(g.status);
        require!(t, done);
        require!(t, same(g.out.asSlice(), want.asSlice()));
    }
}

// Linked blocks far past the history kept, a little at a time
@test aLongLinkedStreamKeepsItsHistory t:&Test -> void {
    // blocks of 40 bytes, each a match 65535 back into the one before it, after 64 KB stored
    v: Vec<u8>;
    head: [u8; 7] = [4, 0x22, 0x4D, 0x18, 0x40, 0x40, 0xC0];
    v.extendSlice(head[..]);
    first: Vec<u8> = noise(65536);
    stored: [u8; 4] = [0, 0, 1, 0x80];
    v.extendSlice(stored[..]);
    v.extendSlice(first.asSlice());
    block: [u8; 14] = [10, 0, 0, 0, 0x0F, 0xFF, 0xFF, 16, 0x50, 'h', 'e', 'l', 'l', 'o'];
    for i in 0..6000 { v.extendSlice(block[..]); }
    end: [u8; 4] = [0, 0, 0, 0];
    v.extendSlice(end[..]);
    want: Vec<u8> = copy(first.asSlice());
    for i in 0..6000 {
        for k in 0..35 { b: u8 = want.get(want.len() - 65535); want.push(b); }
        want.extendSlice("hello" as [u8]);
    }
    match lz4Decompress(v.asSlice(), want.len()) {
        Ok(back) { require!(t, same(back.asSlice(), want.asSlice())); }
        Err(e) { t.fail(String.format("{}", e)); t.stop(); }
    }
    d: Lz4Decoder = Lz4Decoder.new();
    g: Got = pieces(&d, v.asSlice(), 1000, 777);
    done: bool = isDone(g.status);
    require!(t, done);
    require!(t, same(g.out.asSlice(), want.asSlice()));
}

@test whatFollowsTheDataIsLeftToTheCaller t:&Test -> void {
    v: Vec<u8> = independent();
    n: long = v.len();
    v.extendSlice("zz" as [u8]);
    trailing: long = refused(v.asSlice());
    check!(t, trailing == 6);
    d: Lz4Decoder = Lz4Decoder.new();
    g: Got = pieces(&d, v.asSlice(), 100000, 100000);
    done: bool = isDone(g.status);
    check!(t, done);
    check!(t, g.read - d.unused() == n);
    // the start of another frame, and no more of it: cut off
    v.truncate(n);
    v.push(4);
    v.push(0x22);
    cut: long = refused(v.asSlice());
    check!(t, cut == 2);
}

// Every `Codec` user: a runAll, and a CodecWriter and CodecReader
@test theEncoderWritesWhatLz4CompressWritesButForTheSize t:&Test -> void {
    sizes: [long; 4] = [0, 5000, (4 << 20), (4 << 20) + 17];
    e: Lz4Encoder = Lz4Encoder.new();
    for n in sizes {
        d: Vec<u8> = repeating(n);
        whole: Vec<u8> = lz4Compress(d.asSlice());
        e.reset();
        g: Got = pieces(&e, d.asSlice(), 9999, 7001);
        done: bool = isDone(g.status);
        require!(t, done);
        require!(t, g.out.len() == whole.len() - 8);
        ours: [u8] = g.out.asSlice()[7..];
        theirs: [u8] = whole.asSlice()[15..];
        right: bool = same(ours, theirs);
        require!(t, right);
        require!(t, g.out.get(4) == 0x64);
        match lz4Decompress(g.out.asSlice(), n) {
            Ok(back) { require!(t, same(back.asSlice(), d.asSlice())); }
            Err(x) { t.fail(String.format("size {}: {}", n, x)); }
        }
        match runAll(Lz4Encoder.new(), d.asSlice()) {
            Ok(all) { require!(t, same(all.asSlice(), g.out.asSlice())); }
            Err(x) { t.fail(String.of("runAll failed")); }
        }
    }
}

@test theDecoderSaysWhy t:&Test -> void {
    v: Vec<u8> = linked();
    v.set(v.len() - 1, v.get(v.len() - 1) ^ 1);
    d: Lz4Decoder = Lz4Decoder.new();
    none: bool = d.failure().isNone();
    check!(t, none);
    g: Got = pieces(&d, v.asSlice(), 50, 50);
    // all that was unpacked came out before the content check failed
    check!(t, g.out.len() == sample().len());
    why: str = d.why();
    check!(t, why == "the LZ4 data does not match its check value");
    k: long = 0;
    match d.failure() { Some(e) { match e { Checksum { k = 1; } _ { } } } None { } }
    check!(t, k == 1);
    d.reset();
    none = d.failure().isNone();
    check!(t, none);
}

// ─── written by hand ─────────────────────────────────────────────────────────
// Each is the magic number, a descriptor with its check byte, and what follows. The check byte is
// the second byte of XXH32 of the descriptor, worked out by the test's generator.
local one src:[u8] max:long -> long { return kind(lz4Decompress(src, max)); }

@test theRulesOfTheDescriptor t:&Test -> void {
    stored: [u8; 22] = [0x04, 0x22, 0x4D, 0x18, 0x60, 0x40, 0x82, 0x00, 0x00, 0x00, 0x80, 0x03, 0x00, 0x00, 0x80, 0x61, 0x62, 0x63, 0x00, 0x00, 0x00, 0x00];
    storedGot: long = one(stored[..], 3);
    check!(t, storedGot == 0);
    blockSum: [u8; 22] = [0x04, 0x22, 0x4D, 0x18, 0x70, 0x40, 0xAD, 0x03, 0x00, 0x00, 0x80, 0x61, 0x62, 0x63, 0xFF, 0x53, 0xD1, 0x32, 0x00, 0x00, 0x00, 0x00];
    blockSumGot: long = one(blockSum[..], 3);
    check!(t, blockSumGot == 0);
    badBlockSum: [u8; 22] = [0x04, 0x22, 0x4D, 0x18, 0x70, 0x40, 0xAD, 0x03, 0x00, 0x00, 0x80, 0x61, 0x62, 0x63, 0xFE, 0x53, 0xD1, 0x32, 0x00, 0x00, 0x00, 0x00];
    badBlockSumGot: long = one(badBlockSum[..], 3);
    check!(t, badBlockSumGot == 4);
    badHeaderSum: [u8; 22] = [0x04, 0x22, 0x4D, 0x18, 0x60, 0x40, 0x83, 0x00, 0x00, 0x00, 0x80, 0x03, 0x00, 0x00, 0x80, 0x61, 0x62, 0x63, 0x00, 0x00, 0x00, 0x00];
    badHeaderSumGot: long = one(badHeaderSum[..], 3);
    check!(t, badHeaderSumGot == 4);
    rightSize: [u8; 26] = [0x04, 0x22, 0x4D, 0x18, 0x68, 0x40, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x87, 0x03, 0x00, 0x00, 0x80, 0x61, 0x62, 0x63, 0x00, 0x00, 0x00, 0x00];
    rightSizeGot: long = one(rightSize[..], 3);
    check!(t, rightSizeGot == 0);
    sizeTooGreat: [u8; 26] = [0x04, 0x22, 0x4D, 0x18, 0x68, 0x40, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xCD, 0x03, 0x00, 0x00, 0x80, 0x61, 0x62, 0x63, 0x00, 0x00, 0x00, 0x00];
    sizeTooGreatGot: long = one(sizeTooGreat[..], 9);
    check!(t, sizeTooGreatGot == 1);
    sizeTooSmall: [u8; 26] = [0x04, 0x22, 0x4D, 0x18, 0x68, 0x40, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xA0, 0x03, 0x00, 0x00, 0x80, 0x61, 0x62, 0x63, 0x00, 0x00, 0x00, 0x00];
    sizeTooSmallGot: long = one(sizeTooSmall[..], 9);
    check!(t, sizeTooSmallGot == 1);
    sizeHuge: [u8; 19] = [0x04, 0x22, 0x4D, 0x18, 0x68, 0x40, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80, 0x3B, 0x00, 0x00, 0x00, 0x00];
    sizeHugeGot: long = one(sizeHuge[..], 9);
    check!(t, sizeHugeGot == 3);
    blockOverMax: [u8; 11] = [0x04, 0x22, 0x4D, 0x18, 0x60, 0x40, 0x82, 0x70, 0x11, 0x01, 0x00];
    blockOverMaxGot: long = one(blockOverMax[..], 1048576);
    check!(t, blockOverMaxGot == 1);
    storedOverMax: [u8; 47] = [0x04, 0x22, 0x4D, 0x18, 0x60, 0x40, 0x82, 0x01, 0x00, 0x01, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    storedOverMaxGot: long = one(storedOverMax[..], 1048576);
    check!(t, storedOverMaxGot == 1);
    version0: [u8; 11] = [0x04, 0x22, 0x4D, 0x18, 0x20, 0x40, 0x03, 0x00, 0x00, 0x00, 0x00];
    version0Got: long = one(version0[..], 9);
    check!(t, version0Got == 5);
    version2: [u8; 11] = [0x04, 0x22, 0x4D, 0x18, 0xA0, 0x40, 0x0F, 0x00, 0x00, 0x00, 0x00];
    version2Got: long = one(version2[..], 9);
    check!(t, version2Got == 5);
    reservedFlag: [u8; 11] = [0x04, 0x22, 0x4D, 0x18, 0x62, 0x40, 0xF0, 0x00, 0x00, 0x00, 0x00];
    reservedFlagGot: long = one(reservedFlag[..], 9);
    check!(t, reservedFlagGot == 5);
    reservedHigh: [u8; 11] = [0x04, 0x22, 0x4D, 0x18, 0x60, 0xC0, 0x2A, 0x00, 0x00, 0x00, 0x00];
    reservedHighGot: long = one(reservedHigh[..], 9);
    check!(t, reservedHighGot == 5);
    reservedLow: [u8; 11] = [0x04, 0x22, 0x4D, 0x18, 0x60, 0x41, 0xBD, 0x00, 0x00, 0x00, 0x00];
    reservedLowGot: long = one(reservedLow[..], 9);
    check!(t, reservedLowGot == 5);
    blockCode3: [u8; 11] = [0x04, 0x22, 0x4D, 0x18, 0x60, 0x30, 0xD4, 0x00, 0x00, 0x00, 0x00];
    blockCode3Got: long = one(blockCode3[..], 9);
    check!(t, blockCode3Got == 1);
    dictionary: [u8; 15] = [0x04, 0x22, 0x4D, 0x18, 0x61, 0x40, 0x07, 0x00, 0x00, 0x00, 0xE3, 0x00, 0x00, 0x00, 0x00];
    dictionaryGot: long = one(dictionary[..], 9);
    check!(t, dictionaryGot == 5);
    legacy: [u8; 9] = [0x02, 0x21, 0x4C, 0x18, 1, 0, 0, 0, 0];
    old: long = one(legacy[..], 100);
    check!(t, old == 5);
    message: String;
    match lz4Decompress(legacy[..], 100) { Ok(v) { } Err(e) { message = String.format("{}", e); } }
    unsafe { right: bool = message.view() == "the legacy frame format is not supported"; check!(t, right); }

    negative: long = one(legacy[..], -1);
    check!(t, negative == 3);
    empty: long = one("" as [u8], 100);
    check!(t, empty == 2);
    other: long = one("PK\x03\x04" as [u8], 100);
    check!(t, other == 1);
}

// ─── raw blocks ──────────────────────────────────────────────────────────────
// What `lz4CompressBlock` writes is what the library's `lz4Compress` wrote before this was a
// package: the same corpus, hashed, against the number that program printed.
@test blocksAreTheSameBytesAsBefore t:&Test -> void {
    x: u64 = 88172645463325252;
    h: u64 = 0xcbf29ce484222325;
    for kind_ in 0..4 {
        for n in 0..300 {
            size: long = n;
            if (n > 280) { size = n * 700; }                    // past 64 KB, where the table's entries are wider
            d: Vec<u8>;
            for i in 0..size {
                x ^= x << 13; x ^= x >> 7; x ^= x << 17;
                if (kind_ == 0) { d.push((x & 255) as u8); } else if (kind_ == 1) { d.push(7); } else if (kind_ == 2) { d.push((x & 3) as u8); } else { d.push(((i * i) >> 6 & 255) as u8); }
            }
            c: Vec<u8>;
            c.growTo(lz4BlockBound(size), 0);
            made: long = 0;
            match lz4CompressBlock(d.asSlice(), &c.asSlice()) { Ok(k) { made = k; } Err(e) { t.fail(String.of("not packed")); t.stop(); } }
            c.truncate(made);
            h = (h ^ c.len() as u64) * 0x100000001b3;
            for b in c.asSlice() { h = (h ^ b as u64) * 0x100000001b3; }
            back: Vec<u8>;
            back.growTo(size + 100, 0);
            roomy: long = -1;
            match lz4DecompressBlock(c.asSlice(), &back.asSlice()) { Ok(k) { roomy = k; } Err(e) { } }
            got: [u8] = back.asSlice()[..size];
            right: bool = same(got, d.asSlice());
            require!(t, roomy == size && right);
            exact: long = -1;
            match lz4DecompressBlock(c.asSlice(), &back.asSlice()[..size]) { Ok(k) { exact = k; } Err(e) { } }
            require!(t, exact == size);
            if (size > 0) {
                large: bool = false;
                match lz4DecompressBlock(c.asSlice(), &back.asSlice()[..size - 1]) { Ok(k) { } Err(e) { match e { TooLarge { large = true; } _ { } } } }
                require!(t, large);
            }
            if (n > 20 && n < 60) { for cut in 0..c.len() { _ = lz4DecompressBlock(c.asSlice()[..cut], &back.asSlice()); } }
        }
    }
    require!(t, h == 7278068685138617334);
}

local block src:[u8] inout dst:[u8] -> long {
    match lz4DecompressBlock(src, &dst) {
        Ok(n) { return n; }
        Err(e) { match e { TooLarge { return -2; } Damaged { return -1; } _ { return -3; } } }
    }
}

@test aBlockWrittenByHandAndWhatIsRefused t:&Test -> void {
    hand: [u8; 13] = [0x44, 97, 98, 99, 100, 4, 0, 0x50, 120, 121, 122, 122, 121];
    out: [u8; 400];
    n: long = block(hand[..], &out[..100]);
    require!(t, n == 17);
    got: [u8] = out[..n];
    right: bool = same(got, "abcdabcdabcdxyzzy" as [u8]);
    check!(t, right);
    hand[5] = 5;                                                // further back than there is anything
    far: long = block(hand[..], &out[..100]);
    check!(t, far == -1);
    nothing: [u8; 1] = [0];
    zero: long = block(nothing[..], &out[..0]);
    check!(t, zero == 0);
    cut: long = block("" as [u8], &out[..]);
    check!(t, cut == -1);
}

// The format has no offset 0; a match that far back would copy bytes that are not there yet
@test aMatchOffsetOfZeroIsRefused t:&Test -> void {
    // one literal, a match of 4 bytes, twelve literals; then the same with a long match
    short_: [u8; 17] = [0x10, 'a', 1, 0, 0xC0, 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'l', 'm'];
    long_: [u8; 18] = [0x1F, 'a', 1, 0, 100, 0xC0, 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'l', 'm'];
    out: [u8; 400];
    exact: long = block(short_[..], &out[..17]);
    roomy: long = block(short_[..], &out[..]);
    far: long = block(long_[..], &out[..]);
    require!(t, exact == 17 && roomy == 17);
    require!(t, far == 132);
    short_[2] = 0;
    long_[2] = 0;
    exact = block(short_[..], &out[..17]);
    roomy = block(short_[..], &out[..]);
    far = block(long_[..], &out[..]);
    check!(t, exact == -1 && roomy == -1 && far == -1);
}

@test theBoundAndAShortDestination t:&Test -> void {
    check!(t, lz4BlockBound(0) == 16);
    check!(t, lz4BlockBound(0x7E000000) > 0x7E000000);
    check!(t, lz4BlockBound(0x7E000001) == 0);
    check!(t, lz4BlockBound(-1) == 0);
    out: [u8; 15];
    large: bool = false;
    match lz4CompressBlock("" as [u8], &out[..]) { Ok(n) { } Err(e) { match e { TooLarge { large = true; } _ { } } } }
    check!(t, large);
}

// Nothing is set aside for the limit itself, and the answer is the same however far above the
// contents it lies. 70 MB is past what any first allocation would guess.
@test aBoundFarAboveTheContentsIsNotReserved t:&Test -> void {
    sizes: [long; 3] = [1, (1 << 26) + 1, 70000000];
    for n in sizes {
        d: Vec<u8>;
        d.growTo(n, 0);
        c: Vec<u8> = lz4Compress(d.asSlice());
        bounds: [long; 4] = [n, n + 1, 1 << 40, 1 << 62];
        for max in bounds {
            match lz4Decompress(c.asSlice(), max) {
                Ok(v) { require!(t, same(v.asSlice(), d.asSlice())); }
                Err(e) { t.fail(String.format("{} bytes under {}: {}", n, max, e)); t.stop(); }
            }
        }
        under: long = kind(lz4Decompress(c.asSlice(), n - 1));
        check!(t, under == 3);
        negative: long = kind(lz4Decompress(c.asSlice(), -1));
        check!(t, negative == 3);
    }
}

@test aSourceTooLargeForOneBlockIsRefused t:&Test -> void {
    one: Vec<u8>;
    one.push(0);
    big: [u8] = "";
    unsafe { big = one.rawPtr()[..0x7E000001]; }                // never read: the length is refused first
    bound: long = lz4BlockBound(big.len);
    check!(t, bound == 0);
    out: [u8; 16];
    why: long = 0;
    match lz4CompressBlock(big, &out[..]) { Ok(n) { } Err(e) { match e { TooLarge { why = 1; } _ { why = 2; } } } }
    check!(t, why == 1);
}
