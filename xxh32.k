// XXH32 with seed 0, the checksum of the LZ4 frame format, over data given in pieces.
#include <stdlib::{core}>

local P1: u32 = 2654435761;
local P2: u32 = 2246822519;
local P3: u32 = 3266489917;
local P4: u32 = 668265263;
local P5: u32 = 374761393;
local STRIPE: long = 16;

pkg struct Lz4_Hash { v1: u32, v2: u32, v3: u32, v4: u32, buf: [u8; 16], filled: long, length: long }

local turn x:u32 n:long -> u32 { return x << n | x >> (32 - n); }
local round acc:u32 lane:u32 -> u32 { return turn(acc + lane * P2, 13) * P1; }
local unsafe lane p:long -> u32 { return *(p as *u32); }

// Whole stripes from `p`: `stripes` of them, at least one
local unsafe stripes inout h:Lz4_Hash p:long n:long -> void {
    v1: u32 = h.v1;
    v2: u32 = h.v2;
    v3: u32 = h.v3;
    v4: u32 = h.v4;
    at: long = p;
    for _ in 0..n {
        v1 = round(v1, lane(at));
        v2 = round(v2, lane(at + 4));
        v3 = round(v3, lane(at + 8));
        v4 = round(v4, lane(at + 12));
        at += STRIPE;
    }
    h.v1 = v1;
    h.v2 = v2;
    h.v3 = v3;
    h.v4 = v4;
}

pkg lz4_hash -> Lz4_Hash { return Lz4_Hash { v1: P1 + P2, v2: P2, v3: 0, v4: 0 - P1 }; }

pkg lz4_hashed inout h:Lz4_Hash data:[u8] -> void {
    h.length += data.len;
    at: long = 0;
    if (h.filled > 0) {
        while (h.filled < STRIPE && at < data.len) { h.buf[h.filled] = data[at]; h.filled += 1; at += 1; }
        if (h.filled < STRIPE) { return; }
        held: [u8; 16] = h.buf;
        unsafe { stripes(&h, &held as long, 1); }
        h.filled = 0;
    }
    n: long = (data.len - at) / STRIPE;
    if (n > 0) { unsafe { stripes(&h, data.ptr as long + at, n); } }
    at += n * STRIPE;
    while (at < data.len) { h.buf[h.filled] = data[at]; h.filled += 1; at += 1; }
}

pkg lz4_digest of:&Lz4_Hash -> u32 {
    h: u32 = P5;
    if (of.length >= STRIPE) { h = turn(of.v1, 1) + turn(of.v2, 7) + turn(of.v3, 12) + turn(of.v4, 18); }
    h += of.length as u32;
    held: [u8; 16] = of.buf;
    at: long = 0;
    while (at + 4 <= of.filled) {
        unsafe { h = turn(h + lane(&held as long + at) * P3, 17) * P4; }
        at += 4;
    }
    while (at < of.filled) { h = turn(h + held[at] as u32 * P5, 11) * P1; at += 1; }
    h = (h ^ h >> 15) * P2;
    h = (h ^ h >> 13) * P3;
    return h ^ h >> 16;
}

pkg lz4_xxh32 data:[u8] -> u32 {
    h: Lz4_Hash = lz4_hash();
    lz4_hashed(&h, data);
    return lz4_digest(&h);
}
