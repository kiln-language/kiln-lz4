// The LZ4 frame format (lz4_Frame_format.md, 1.6): frames read a unit at a time, and the blocks
// of one written. A unit is what has to be there whole before anything can be done with it: a
// magic number, a frame descriptor, a block's size, a block with its checksum.
#include <stdlib::{core, mem, vec}>
#include <{lz4block, xxh32}>

local FRAME: long = 0x184D2204;
local LEGACY: long = 0x184C2102;
local SKIPPABLE: long = 0x184D2A50;             // and the fifteen after it
local STORED: long = 0x80000000;                // in a block's size: it is not compressed
pkg LZ4_HISTORY: long = 65536;                  // how far a linked block's matches reach back
pkg LZ4_BLOCK: long = 1 << 22;                  // the largest block, and the one written

// What is being read
pkg LZ4_MAGIC: long = 0;
local DESCRIPTOR: long = 1;
pkg LZ4_SIZE: long = 2;                         // of a block
local BLOCK: long = 3;
local SUM: long = 4;
local SKIP_SIZE: long = 5;
pkg LZ4_SKIP: long = 6;                         // `skip` bytes of a skippable frame, not held

// Why it failed
pkg LZ4_DAMAGED: long = 1;
pkg LZ4_SHORT: long = 2;
pkg LZ4_BIG: long = 3;
pkg LZ4_CHECK: long = 4;
pkg LZ4_VERSION: long = 5;
pkg LZ4_RESERVED: long = 6;
pkg LZ4_DICTIONARY: long = 7;
pkg LZ4_LEGACY: long = 8;

pkg struct Lz4_Reader {
    stage: long,
    why: long,                                  // one of the above, 0 if it has not failed
    any: bool,                                  // a whole frame has been read
    skip: long,
    most: long,                                 // the most that may come out, of all frames
    total: long,                                // what has
    // the frame
    linked: bool, blockSums: bool, contentSum: bool,
    blockMax: long,
    content: long,                              // what it says it unpacks to, -1 if it does not
    made: long,
    size: long,                                 // the block's size field
    base: long,                                 // where in the output this frame's history begins
    hash: Lz4_Hash
}

local le b:[u8] at:long n:long -> long {
    v: long = 0;
    for k in 0..n { v |= (b[at + k] as long) << (8 * k); }
    return v;
}

// Whether `b`, one to four bytes, is how a frame of any kind begins
pkg lz4_begins b:[u8] -> bool {
    want: long = FRAME;
    if (b[0] as long >> 4 == 5) { want = SKIPPABLE | (b[0] as long & 15); }
    else if (b[0] as long == (LEGACY & 255)) { want = LEGACY; }
    return le(b, 0, b.len) == (want & ((1 << (8 * b.len)) - 1));
}

methods Lz4_Reader {
    pkg new most:long -> Lz4_Reader { return Lz4_Reader { most: most, hash: lz4_hash() }; }

    // Bytes the next unit takes, given those of it already here. Never less than `have.len`.
    pkg need &self have:[u8] -> long {
        match self.stage {
            DESCRIPTOR {
                if (have.len < 2) { return 2; }
                flags: long = have[0] as long;
                // what cannot be read is refused on these two
                if (flags >> 6 != 1 || (flags & 2) != 0 || (have[1] as long & 0x8F) != 0 || have[1] >> 4 < 4) { return 2; }
                n: long = 3;
                if ((flags & 8) != 0) { n += 8; }
                if ((flags & 1) != 0) { n += 4; }
                return n;
            }
            BLOCK {
                n: long = self.size & (STORED - 1);
                if (self.blockSums) { n += 4; }
                return n;
            }
            _ { return 4; }
        }
    }

    // One whole unit. A block's contents go onto `out`, whose end is also its history.
    pkg take &self unit:[u8] inout out:Vec<u8> -> void {
        match self.stage {
            LZ4_MAGIC {
                m: long = le(unit, 0, 4);
                if (m == FRAME) { self.stage = DESCRIPTOR; }
                else if ((m & ~15) == SKIPPABLE) { self.stage = SKIP_SIZE; }
                else if (m == LEGACY) { self.why = LZ4_LEGACY; }
                else { self.why = LZ4_DAMAGED; }
            }
            DESCRIPTOR { self.descriptor(unit, out.len()); }
            LZ4_SIZE {
                self.size = le(unit, 0, 4);
                if (self.size == 0) {
                    if (self.content >= 0 && self.made != self.content) { self.why = LZ4_DAMAGED; return; }
                    if (self.contentSum) { self.stage = SUM; } else { self.ended(); }
                } else if ((self.size & (STORED - 1)) > self.blockMax) { self.why = LZ4_DAMAGED; }
                else { self.stage = BLOCK; }
            }
            BLOCK { self.block(unit, out); }
            SUM {
                if (le(unit, 0, 4) != lz4_digest(&self.hash) as long) { self.why = LZ4_CHECK; return; }
                self.ended();
            }
            SKIP_SIZE {
                self.skip = le(unit, 0, 4);
                self.stage = LZ4_SKIP;
                if (self.skip == 0) { self.ended(); }
            }
            _ { }
        }
    }

    // A frame is over
    pkg ended &self -> void {
        self.any = true;
        self.stage = LZ4_MAGIC;
    }

    local descriptor &self unit:[u8] at:long -> void {
        flags: long = unit[0] as long;
        bd: long = unit[1] as long;
        if (flags >> 6 != 1) { self.why = LZ4_VERSION; return; }
        if ((flags & 2) != 0 || (bd & 0x8F) != 0) { self.why = LZ4_RESERVED; return; }
        if (bd >> 4 < 4) { self.why = LZ4_DAMAGED; return; }
        sum: long = (lz4_xxh32(unit[..unit.len - 1]) >> 8) as long & 255;
        if (sum != unit[unit.len - 1] as long) { self.why = LZ4_CHECK; return; }
        if ((flags & 1) != 0) { self.why = LZ4_DICTIONARY; return; }
        self.linked = (flags & 32) == 0;
        self.blockSums = (flags & 16) != 0;
        self.contentSum = (flags & 4) != 0;
        self.blockMax = 1 << (8 + 2 * (bd >> 4));
        self.content = -1;
        if ((flags & 8) != 0) {
            self.content = le(unit, 2, 8);
            if (self.content < 0) { self.content = LONG_MAX; }
            if (self.content > self.most - self.total) { self.why = LZ4_BIG; return; }
        }
        self.made = 0;
        self.base = at;
        self.hash = lz4_hash();
        self.stage = LZ4_SIZE;
    }

    local block &self unit:[u8] inout out:Vec<u8> -> void {
        n: long = self.size & (STORED - 1);
        data: [u8] = unit[..n];
        if (self.blockSums && le(unit, n, 4) != lz4_xxh32(data) as long) { self.why = LZ4_CHECK; return; }
        start: long = out.len();
        left: long = self.most - self.total;
        if ((self.size & STORED) != 0) {
            if (n > left) { self.why = LZ4_BIG; return; }
            out.extendSlice(data);
        } else {
            // no block unpacks to more than 255 times itself, so this is room enough
            room: long = self.blockMax.min(left).min(255 * n + 16);
            history: long = 0;
            if (self.linked) { history = LZ4_HISTORY.min(start - self.base); }
            out.reserve(room);
            made: long = 0;
            unsafe {
                to: long = out.rawPtr() as long + start;
                made = lz4_unpack(data.ptr as long, n, to, room, to - history);
                if (made >= 0) { out.setLen(start + made); }
            }
            if (made < 0) {
                whole: long = lz4_measure(data, history);
                self.why = LZ4_DAMAGED;
                if (whole > left && whole <= self.blockMax) { self.why = LZ4_BIG; }
                return;
            }
        }
        made: long = out.len() - start;
        self.made += made;
        self.total += made;
        if (self.content >= 0 && self.made > self.content) { self.why = LZ4_DAMAGED; out.truncate(start); return; }
        if (self.contentSum) { lz4_hashed(&self.hash, out.asSlice()[start..]); }
        self.stage = LZ4_SIZE;
    }
}

// ─── writing ─────────────────────────────────────────────────────────────────
// A frame as written here: independent blocks of 4 MB, a checksum of the content, and its size
// where it is known beforehand (-1: not).

local putWord inout out:Vec<u8> v:long n:long -> void {
    for k in 0..n { out.push((v >> (8 * k)) as u8); }
}

pkg lz4_header inout out:Vec<u8> content:long -> void {
    putWord(&out, FRAME, 4);
    start: long = out.len();
    flags: long = 0x64;                         // version 1, independent blocks, content checksum
    if (content >= 0) { flags |= 8; }
    out.push(flags as u8);
    out.push(0x70);                             // blocks of 4 MB
    if (content >= 0) { putWord(&out, content, 8); }
    out.push((lz4_xxh32(out.asSlice()[start..]) >> 8) as u8);
}

// `data`, 1 to LZ4_BLOCK bytes, as one block, stored if compressing does not shorten it
pkg lz4_block inout out:Vec<u8> data:[u8] -> void {
    at: long = out.len();
    room: long = lz4_bound(data.len);
    out.reserve(4 + room);
    // the room is written before it is counted as contents, so it needs no clearing first
    unsafe {
        dst: [u8] = ((out.rawPtr() as long + at + 4) as *u8)[..room];
        n: long = lz4_pack(data, &dst);
        size: long = n;
        if (n >= data.len) {
            n = data.len;
            size = n | STORED;
            memcpy(dst.ptr, data.ptr, n);
        }
        *((out.rawPtr() as long + at) as *u32) = size as u32;
        out.setLen(at + 4 + n);
    }
}

pkg lz4_trailer inout out:Vec<u8> hash:&Lz4_Hash -> void {
    putWord(&out, 0, 4);
    putWord(&out, lz4_digest(hash) as long, 4);
}
