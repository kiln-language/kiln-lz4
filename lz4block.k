// The LZ4 block format, ported from the reference library's lz4.c (LZ4 1.10.0,
// https://github.com/lz4/lz4) so the two can be raced like for like: the same hash, the same
// table, the same choice at every step. For any input the compressed bytes are identical to what
// LZ4_compress_default writes, and lz4_unpack accepts and refuses the blocks LZ4_decompress_safe
// does (with a prefix, LZ4_decompress_safe_continue), with the same result, but for one thing: a
// match offset of 0, which the format does not allow and the C decoder lets through, is refused.
//
// Ported: LZ4_compress_default (one block, no dictionary, acceleration 1) and
// LZ4_decompress_safe (one whole block, the bytes before the output as a prefix). Not ported:
// streaming compression, dictionaries, the compressors that stop at a small destination (here a
// destination under the bound gets 0), partial decoding and LZ4HC.
//
// Where the port does the same thing another way:
// - C compiles the compressor once per hash table width by inlining it on a constant argument.
//   Here it is a generic over a marker type, ByU16 or ByU32, so each width gets its own copy.
// - C's decoder jumps from its fast loop into the middle of its careful loop with goto. Kiln has
//   no goto, so `stage` says where the careful loop picks up.
// - Counting the equal bytes at the end of a match uses the library's portable count (its
//   LZ4_FORCE_SW_BITCOUNT path), since Kiln has no count-trailing-zeros builtin; C uses tzcnt.
// - The last literals are moved with memcpy where C uses memmove: C allows decoding in place,
//   this port does not.
//
// The original's notice, which covers this port:
//
//   LZ4 - Fast LZ compression algorithm
//   Copyright (c) 2011-2020, Yann Collet.
//   All rights reserved.
//
//   Redistribution and use in source and binary forms, with or without modification, are
//   permitted provided that the following conditions are met:
//
//   * Redistributions of source code must retain the above copyright notice, this list of
//     conditions and the following disclaimer.
//
//   * Redistributions in binary form must reproduce the above copyright notice, this list of
//     conditions and the following disclaimer in the documentation and/or other materials
//     provided with the distribution.
//
//   THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS
//   OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF
//   MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
//   COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
//   EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
//   SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
//   HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR
//   TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
//   SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
#include <stdlib::{core, mem}>

// ─── the format's constants ─────────────────────────────────────────────────

local MINMATCH: long = 4;
local LASTLITERALS: long = 5;                   // a block ends with at least this many literals
local MFLIMIT: long = 12;                       // and its last match starts at least this far back
local MATCH_SAFEGUARD_DISTANCE: long = 12;      // 2 * WILDCOPYLENGTH - MINMATCH
local MIN_LENGTH: long = 13;                    // MFLIMIT + 1: shorter input is all literals
local ML_BITS: long = 4;
local ML_MASK: long = 15;
local RUN_MASK: long = 15;
local DISTANCE_MAX: long = 65535;
local LIMIT_64K: long = 65547;                  // 64 KB + MFLIMIT - 1: below it, 16-bit indexes
local SKIP_TRIGGER: long = 6;                   // how fast the search speeds up over a miss run
local HASHLOG: long = 12;                       // LZ4_MEMORY_USAGE 14: a 16 KB table
local MAX_INPUT_SIZE: long = 0x7E000000;
local FASTLOOP_SAFE_DISTANCE: long = 64;

// How far a short-offset match copy moves its source between its two four-byte halves
local INC32: [long; 8] = [0, 1, 2, 1, 0, 4, 4, 4];
local DEC64: [long; 8] = [0, 0, 0, -1, -4, 1, 2, 3];

// The most a block of `n` input bytes can take, or 0 when `n` is too large for the format.
pkg lz4_bound n:long -> long {
    if (n < 0 || n > MAX_INPUT_SIZE) { return 0; }
    return n + n / 255 + 16;
}

// ─── memory, a word at a time ───────────────────────────────────────────────
//
// x86 takes unaligned loads and stores, as lz4.c assumes there too.

local unsafe read16 p:long -> long { return *(p as *u16) as long; }
local unsafe read32 p:long -> u64 { return *(p as *u32) as u64; }
local unsafe read64 p:long -> u64 { return *(p as *u64); }
local unsafe copy2 d:long s:long -> void { *(d as *u16) = *(s as *u16); }
local unsafe copy4 d:long s:long -> void { *(d as *u32) = *(s as *u32); }
local unsafe copy8 d:long s:long -> void { *(d as *u64) = *(s as *u64); }
local unsafe copy16 d:long s:long -> void {
    *(d as *u64) = *(s as *u64);
    *((d + 8) as *u64) = *((s + 8) as *u64);
}

// Eight bytes at a time until `d` reaches `e`: may write up to 7 bytes past it.
local unsafe wildCopy8 d0:long s0:long e:long -> void {
    d: long = d0;
    s: long = s0;
    loop {
        copy8(d, s);
        d += 8;
        s += 8;
        if (d >= e) { break; }
    }
}

// Thirty-two bytes at a time, as two sixteens so a source 16 or more bytes back still works.
local unsafe wildCopy32 d0:long s0:long e:long -> void {
    d: long = d0;
    s: long = s0;
    loop {
        copy16(d, s);
        copy16(d + 16, s + 16);
        d += 32;
        s += 32;
        if (d >= e) { break; }
    }
}

// The number of equal low bytes, given the two words XORed (nonzero): the trailing zero bits
// over eight. `v ^ (v - 1)` sets every bit up to the lowest set one, and the multiply adds up how
// many whole bytes that covers into the top byte.
local nbCommonBytes v:u64 -> long {
    m: u64 = 0x0101010101010101;
    x: u64 = v ^ (v - 1);
    return (((x & (m - 1)) * m) >> 56) as long;
}

// How many bytes from `in0` on equal those from `match0` on, stopping at `limit`.
local unsafe count in0:long match0:long limit:long -> long {
    p: long = in0;
    m: long = match0;
    if (p < limit - 7) {
        diff: u64 = read64(m) ^ read64(p);
        if (diff != 0) { return nbCommonBytes(diff); }
        p += 8;
        m += 8;
    }
    while (p < limit - 7) {
        diff: u64 = read64(m) ^ read64(p);
        if (diff == 0) { p += 8; m += 8; continue; }
        p += nbCommonBytes(diff);
        return p - in0;
    }
    if (p < limit - 3 && read32(m) == read32(p)) { p += 4; m += 4; }
    if (p < limit - 1 && read16(m) == read16(p)) { p += 2; m += 2; }
    if (p < limit && *(m as *u8) == *(p as *u8)) { p += 1; }
    return p - in0;
}

// ─── compression ────────────────────────────────────────────────────────────
//
// The hash table holds, for each hash of four or five bytes, where they were last seen, as an
// offset from the start of the input. Below 64 KB of input the offsets fit 16 bits and the table
// has twice the slots; above, 32 bits, and a candidate more than 64 KB back is skipped.

trait LzTable {
    hashAt &self p:long -> long;
    indexAt &self t:long h:long -> long;
    setIndex &self t:long h:long i:long -> void;
    checksDistance &self -> bool;
}
struct ByU16 { }
struct ByU32 { }
methods ByU16 for LzTable {
    // Four bytes, Knuth's multiplicative hash, into 13 bits
    hashAt &self p:long -> long {
        unsafe { return (((read32(p) * 2654435761) & 0xFFFFFFFF) >> (32 - (HASHLOG + 1))) as long; }
    }
    indexAt &self t:long h:long -> long { unsafe { return *((t + h * 2) as *u16) as long; } }
    setIndex &self t:long h:long i:long -> void { unsafe { *((t + h * 2) as *u16) = i as u16; } }
    checksDistance &self -> bool { return false; }
}
methods ByU32 for LzTable {
    // The low five bytes of a word, shifted to the top and multiplied by a five-byte prime
    hashAt &self p:long -> long {
        unsafe { return (((read64(p) << 24) * 889523592379) >> (64 - HASHLOG)) as long; }
    }
    indexAt &self t:long h:long -> long { unsafe { return *((t + h * 4) as *u32) as long; } }
    setIndex &self t:long h:long i:long -> void { unsafe { *((t + h * 4) as *u32) = i as u32; } }
    checksDistance &self -> bool { return true; }
}

// One block from `src` (`n` bytes, at least 1) into `dst`, which has room for lz4_bound(n);
// `table` is a zeroed 16 KB. Returns the compressed size. LZ4_compress_generic_validated with
// notLimited, noDict, noDictIssue and acceleration 1.
local unsafe compressGeneric<K: LzTable> kind:K src:long n:long dst:long table:long -> long {
    ip: long = src;
    anchor: long = src;
    iend: long = src + n;
    mflimitPlusOne: long = iend - MFLIMIT + 1;
    matchlimit: long = iend - LASTLITERALS;
    op: long = dst;

    if (n >= MIN_LENGTH) {
        kind.setIndex(table, kind.hashAt(ip), 0);
        ip += 1;
        forwardH: long = kind.hashAt(ip);
        done: bool = false;
        while (!done) {
            // Find a match: each miss in a row moves the search on a little further
            matchAt: long = 0;
            forwardIp: long = ip;
            step: long = 1;
            searchMatchNb: long = 1 << SKIP_TRIGGER;
            loop {
                h: long = forwardH;
                current: long = forwardIp - src;
                matchIndex: long = kind.indexAt(table, h);
                ip = forwardIp;
                forwardIp += step;
                step = searchMatchNb >> SKIP_TRIGGER;
                searchMatchNb += 1;
                if (forwardIp > mflimitPlusOne) { done = true; break; }
                matchAt = src + matchIndex;
                forwardH = kind.hashAt(forwardIp);
                kind.setIndex(table, h, current);
                if (kind.checksDistance() && matchIndex + DISTANCE_MAX < current) { continue; }
                if (read32(matchAt) == read32(ip)) { break; }
            }
            if (done) { break; }

            // Catch up: extend the match backwards over equal bytes
            if (matchAt > src && *((ip - 1) as *u8) == *((matchAt - 1) as *u8)) {
                loop {
                    ip -= 1;
                    matchAt -= 1;
                    if (!(ip > anchor && matchAt > src && *((ip - 1) as *u8) == *((matchAt - 1) as *u8))) { break; }
                }
            }

            // The literals before it: their count in the token, then any extra length bytes
            litLength: long = ip - anchor;
            token: long = op;
            op += 1;
            if (litLength >= RUN_MASK) {
                len: long = litLength - RUN_MASK;
                *(token as *u8) = (RUN_MASK << ML_BITS) as u8;
                while (len >= 255) { *(op as *u8) = 255; op += 1; len -= 255; }
                *(op as *u8) = len as u8;
                op += 1;
            } else {
                *(token as *u8) = (litLength << ML_BITS) as u8;
            }
            wildCopy8(op, anchor, op + litLength);
            op += litLength;

            // The match, and each one that follows straight after it
            loop {
                *(op as *u16) = (ip - matchAt) as u16;
                op += 2;
                matchCode: long = count(ip + MINMATCH, matchAt + MINMATCH, matchlimit);
                ip += matchCode + MINMATCH;
                if (matchCode >= ML_MASK) {
                    *(token as *u8) = *(token as *u8) + (ML_MASK as u8);
                    matchCode -= ML_MASK;
                    *(op as *u32) = 0xFFFFFFFF;
                    while (matchCode >= 4 * 255) {
                        op += 4;
                        *(op as *u32) = 0xFFFFFFFF;
                        matchCode -= 4 * 255;
                    }
                    op += matchCode / 255;
                    *(op as *u8) = (matchCode % 255) as u8;
                    op += 1;
                } else {
                    *(token as *u8) = *(token as *u8) + (matchCode as u8);
                }
                anchor = ip;
                if (ip >= mflimitPlusOne) { done = true; break; }

                // Fill the table, and try the next position at once
                kind.setIndex(table, kind.hashAt(ip - 2), ip - 2 - src);
                h: long = kind.hashAt(ip);
                current: long = ip - src;
                matchIndex: long = kind.indexAt(table, h);
                matchAt = src + matchIndex;
                kind.setIndex(table, h, current);
                if ((!kind.checksDistance() || matchIndex + DISTANCE_MAX >= current) && read32(matchAt) == read32(ip)) {
                    token = op;
                    *(token as *u8) = 0;
                    op += 1;
                    continue;
                }
                break;
            }
            if (done) { break; }
            ip += 1;
            forwardH = kind.hashAt(ip);
        }
    }

    // The last literals
    lastRun: long = iend - anchor;
    if (lastRun >= RUN_MASK) {
        acc: long = lastRun - RUN_MASK;
        *(op as *u8) = (RUN_MASK << ML_BITS) as u8;
        op += 1;
        while (acc >= 255) { *(op as *u8) = 255; op += 1; acc -= 255; }
        *(op as *u8) = acc as u8;
        op += 1;
    } else {
        *(op as *u8) = (lastRun << ML_BITS) as u8;
        op += 1;
    }
    memcpy(op, anchor, lastRun);
    op += lastRun;
    return op - dst;
}

// LZ4_compress_default: `src` as one block into `dst`. Returns the compressed size, or 0 when
// `src` is too large or `dst` is shorter than lz4_bound(src.len).
pkg lz4_pack src:[u8] inout dst:[u8] -> long {
    n: long = src.len;
    if (n > MAX_INPUT_SIZE || dst.len < lz4_bound(n)) { return 0; }
    if (n == 0) { dst[0] = 0; return 1; }
    table: [u8; 16384];                         // zeroed, as LZ4_initStream does
    unsafe {
        if (n < LIMIT_64K) { return compressGeneric(ByU16 { }, src.ptr as long, n, dst.ptr as long, &table as long); }
        return compressGeneric(ByU32 { }, src.ptr as long, n, dst.ptr as long, &table as long);
    }
}

// ─── decompression ──────────────────────────────────────────────────────────

// A length's extra bytes: each 255 adds 255 and goes on. -1 when the bytes run past `ilimit`.
local unsafe readVarLen inout ip:long ilimit:long initialCheck:bool -> long {
    if (initialCheck && ip >= ilimit) { return -1; }
    s: long = *(ip as *u8) as long;
    ip += 1;
    length: long = s;
    if (ip > ilimit) { return -1; }
    if (s != 255) { return length; }
    loop {
        s = *(ip as *u8) as long;
        ip += 1;
        length += s;
        if (ip > ilimit) { return -1; }
        if (s != 255) { break; }
    }
    return length;
}

// A match closer than 16 bytes, which overlaps what it writes. Offsets 1, 2 and 4 repeat a
// pattern that fits one word; the others go through memcpyUsingOffsetBase.
local unsafe memcpyUsingOffset d0:long s:long e:long offset:long -> void {
    v: u64 = 0;
    match offset {
        1 { v = (*(s as *u8) as u64) * 0x0101010101010101; }
        2 { v = (*(s as *u16) as u64) * 0x0001000100010001; }
        4 { v = (*(s as *u32) as u64) * 0x0000000100000001; }
        _ { memcpyUsingOffsetBase(d0, s, e, offset); return; }
    }
    d: long = d0;
    *(d as *u64) = v;
    d += 8;
    while (d < e) {
        *(d as *u64) = v;
        d += 8;
    }
}

local unsafe memcpyUsingOffsetBase d0:long s0:long e:long offset:long -> void {
    d: long = d0;
    s: long = s0;
    if (offset < 8) {
        *(d as *u32) = 0;
        *(d as *u8) = *(s as *u8);
        *((d + 1) as *u8) = *((s + 1) as *u8);
        *((d + 2) as *u8) = *((s + 2) as *u8);
        *((d + 3) as *u8) = *((s + 3) as *u8);
        s += INC32[offset];
        copy4(d + 4, s);
        s -= DEC64[offset];
        d += 8;
    } else {
        copy8(d, s);
        d += 8;
        s += 8;
    }
    wildCopy8(d, s, e);
}

// Where the careful loop picks up
local STAGE_TOKEN: long = 0;            // read a token
local STAGE_LITERALS: long = 1;         // copy `length` literals
local STAGE_MATCH_LENGTH: long = 2;     // finish the match length from the token's low half
local STAGE_MATCH: long = 3;            // copy a match of `length`

// LZ4_decompress_generic for decode_full_block: the block at `src` into `dst`, never writing
// past `outputSize`. The bytes from `lowPrefix` to `dst` are what came before the block, where
// its matches may reach (`dst` itself when nothing did). Returns the bytes written, or a
// negative number for a malformed block or one that does not fit.
pkg unsafe lz4_unpack src:long srcSize:long dst:long outputSize:long lowPrefix:long -> long {
    if (outputSize < 0) { return -1; }
    ip: long = src;
    iend: long = src + srcSize;
    op: long = dst;
    oend: long = dst + outputSize;
    shortiend: long = iend - 14 - 2;
    shortoend: long = oend - 14 - 18;
    matchAt: long = 0;
    offset: long = 0;
    token: long = 0;
    length: long = 0;
    cpy: long = 0;

    if (outputSize == 0) {
        if (srcSize == 1 && *(ip as *u8) == 0) { return 0; }
        return -1;
    }
    if (srcSize == 0) { return -1; }

    stage: long = STAGE_TOKEN;
    failed: bool = false;

    // The fast loop: while the output has 64 bytes to spare, copy in whole words and let a copy
    // run past its end, to be overwritten by the next one
    if (oend - op >= FASTLOOP_SAFE_DISTANCE) {
        loop {
            token = *(ip as *u8) as long;
            ip += 1;
            length = token >> ML_BITS;
            if (length == RUN_MASK) {
                addl: long = readVarLen(&ip, iend - RUN_MASK, true);
                if (addl < 0) { failed = true; break; }
                length += addl;
                if (op + length > oend - 32 || ip + length > iend - 32) { stage = STAGE_LITERALS; break; }
                wildCopy32(op, ip, op + length);
                ip += length;
                op += length;
            } else if (ip <= iend - 17) {
                copy16(op, ip);                 // at most 14 literals, copied as 16
                ip += length;
                op += length;
            } else {
                stage = STAGE_LITERALS;
                break;
            }

            offset = read16(ip);
            ip += 2;
            matchAt = op - offset;
            length = token & ML_MASK;
            if (length == ML_MASK) {
                addl: long = readVarLen(&ip, iend - LASTLITERALS + 1, false);
                if (addl < 0) { failed = true; break; }
                length += addl + MINMATCH;
                if (op + length >= oend - FASTLOOP_SAFE_DISTANCE) { stage = STAGE_MATCH; break; }
            } else {
                length += MINMATCH;
                if (op + length >= oend - FASTLOOP_SAFE_DISTANCE) { stage = STAGE_MATCH; break; }
                if (matchAt >= lowPrefix && offset >= 8) {
                    copy8(op, matchAt);
                    copy8(op + 8, matchAt + 8);
                    copy2(op + 16, matchAt + 16);
                    op += length;
                    continue;
                }
            }
            if (matchAt < lowPrefix) { failed = true; break; }     // before the start of the output
            cpy = op + length;
            if (offset < 16) {
                if (offset == 0) { failed = true; break; }     // the format has no offset 0
                memcpyUsingOffset(op, matchAt, cpy, offset);
            }
            else { wildCopy32(op, matchAt, cpy); }
            op = cpy;
        }
    }

    // The careful loop, for the last 64 bytes of output, or from wherever the fast loop stopped
    if (!failed) {
        loop {
            if (stage == STAGE_TOKEN) {
                token = *(ip as *u8) as long;
                ip += 1;
                length = token >> ML_BITS;
                if (length != RUN_MASK && ip < shortiend && op <= shortoend) {
                    // Up to 14 literals and an 18-byte match, each copied whole
                    copy16(op, ip);
                    op += length;
                    ip += length;
                    length = token & ML_MASK;
                    offset = read16(ip);
                    ip += 2;
                    matchAt = op - offset;
                    if (length != ML_MASK && offset >= 8 && matchAt >= lowPrefix) {
                        copy8(op, matchAt);
                        copy8(op + 8, matchAt + 8);
                        copy2(op + 16, matchAt + 16);
                        op += length + MINMATCH;
                        continue;
                    }
                    stage = STAGE_MATCH_LENGTH;
                } else {
                    if (length == RUN_MASK) {
                        addl: long = readVarLen(&ip, iend - RUN_MASK, true);
                        if (addl < 0) { failed = true; break; }
                        length += addl;
                    }
                    stage = STAGE_LITERALS;
                }
            }
            if (stage == STAGE_LITERALS) {
                cpy = op + length;
                if (cpy > oend - MFLIMIT || ip + length > iend - (2 + 1 + LASTLITERALS)) {
                    // Too near either end for another match: this must be the last run, and
                    // end the input exactly
                    if (ip + length != iend || cpy > oend) { failed = true; break; }
                    memcpy(op, ip, length);
                    ip += length;
                    op += length;
                    break;
                }
                wildCopy8(op, ip, cpy);
                ip += length;
                op = cpy;
                offset = read16(ip);
                ip += 2;
                matchAt = op - offset;
                length = token & ML_MASK;
                stage = STAGE_MATCH_LENGTH;
            }
            if (stage == STAGE_MATCH_LENGTH) {
                if (length == ML_MASK) {
                    addl: long = readVarLen(&ip, iend - LASTLITERALS + 1, false);
                    if (addl < 0) { failed = true; break; }
                    length += addl;
                }
                length += MINMATCH;
            }

            // Copy the match
            stage = STAGE_TOKEN;
            if (matchAt < lowPrefix) { failed = true; break; }
            cpy = op + length;
            if (offset < 8) {
                if (offset == 0) { failed = true; break; }
                *(op as *u32) = 0;
                *(op as *u8) = *(matchAt as *u8);
                *((op + 1) as *u8) = *((matchAt + 1) as *u8);
                *((op + 2) as *u8) = *((matchAt + 2) as *u8);
                *((op + 3) as *u8) = *((matchAt + 3) as *u8);
                matchAt += INC32[offset];
                copy4(op + 4, matchAt);
                matchAt -= DEC64[offset];
            } else {
                copy8(op, matchAt);
                matchAt += 8;
            }
            op += 8;
            if (cpy > oend - MATCH_SAFEGUARD_DISTANCE) {
                oCopyLimit: long = oend - 7;
                if (cpy > oend - LASTLITERALS) { failed = true; break; }   // the last 5 must be literals
                if (op < oCopyLimit) {
                    wildCopy8(op, matchAt, oCopyLimit);
                    matchAt += oCopyLimit - op;
                    op = oCopyLimit;
                }
                while (op < cpy) {
                    *(op as *u8) = *(matchAt as *u8);
                    op += 1;
                    matchAt += 1;
                }
            } else {
                copy8(op, matchAt);
                if (length > 16) { wildCopy8(op + 8, matchAt + 8, cpy); }
            }
            op = cpy;
        }
    }

    if (failed) { return -(ip - src) - 1; }
    return op - dst;
}

// What a well formed block unpacks to, with `before` bytes of history behind it, or -1. Nothing
// is written: this is asked only after a block was refused, to tell a short destination from
// damage.
pkg lz4_measure src:[u8] before:long -> long {
    at: long = 0;
    made: long = 0;
    while (at < src.len) {
        token: long = src[at] as long;
        at += 1;
        length: long = token >> ML_BITS;
        if (length == RUN_MASK) { length += moreLength(src, &at); }
        if (length > src.len - at) { return -1; }
        made += length;
        at += length;
        if (at == src.len) { return made; }                 // the last literals have no match
        if (at > src.len - 2) { return -1; }
        offset: long = src[at] as long | (src[at + 1] as long) << 8;
        at += 2;
        if (offset == 0 || offset > made + before) { return -1; }
        length = token & ML_MASK;
        if (length == ML_MASK) { length += moreLength(src, &at); }
        made += length + MINMATCH;
    }
    return -1;
}
local moreLength src:[u8] inout at:long -> long {
    sum: long = 0;
    while (at < src.len) {
        s: long = src[at] as long;
        at += 1;
        sum += s;
        if (s != 255) { break; }
    }
    return sum;
}
