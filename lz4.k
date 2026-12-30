// LZ4: `.lz4` frames, whole buffers or a piece at a time, and raw blocks.
//
//     #include <lz4::lz4>
//     small: Vec<u8> = lz4Compress(data);
//     back: Result<Vec<u8>, Lz4Error> = lz4Decompress(small.asSlice(), 1 << 20);
//
// `Lz4Decoder` and `Lz4Encoder` are stdlib's `Codec`, so `CodecReader`, `CodecWriter`, `Chain`
// and `runAll` work with them.
#include <stdlib::{core, mem, vec, option, result, fmt, io, codec}>
#include <{lz4block, lz4frame, xxh32}>

// Why something failed. `Display` gives the sentence.
@open pub enum Lz4Error {
    Damaged,
    Truncated,              // the data ends before it is complete
    TooLarge,               // more than `max` comes out, or `dst` is too short
    Checksum,               // a header, a block or the content does not match its check value
    Unsupported(str),       // what is not supported
    Trailing                // whole buffers: something follows the data
}

methods Lz4Error for Display {
    display &self w:Write -> void {
        match self {
            Damaged { putStr(w, "the data is damaged"); }
            Truncated { putStr(w, "the data is cut short"); }
            TooLarge { putStr(w, "the data is larger than the limit given"); }
            Checksum { putStr(w, "the data does not match its check value"); }
            Unsupported(what) { writeTo(w, "{} is not supported", what); }
            Trailing { putStr(w, "something follows the end of the data"); }
        }
    }
}

local MOST: long = 1 << 62;                 // no limit

local errorOf why:long -> Lz4Error {
    if (why == LZ4_SHORT) { return Lz4Error.Truncated; }
    if (why == LZ4_BIG) { return Lz4Error.TooLarge; }
    if (why == LZ4_CHECK) { return Lz4Error.Checksum; }
    if (why == LZ4_VERSION) { return Lz4Error.Unsupported("this version of the frame format"); }
    if (why == LZ4_RESERVED) { return Lz4Error.Unsupported("a reserved bit in the frame header"); }
    if (why == LZ4_DICTIONARY) { return Lz4Error.Unsupported("a dictionary"); }
    if (why == LZ4_LEGACY) { return Lz4Error.Unsupported("the legacy frame format"); }
    return Lz4Error.Damaged;
}

// ─── unpacking ───────────────────────────────────────────────────────────────
// Unpacks `.lz4` data: every frame one after another, skippable ones passed over. It stops at the
// end of the last one; what follows is left to the caller (see `unused`).
pub struct Lz4Decoder {
    pkg reader: Lz4_Reader,
    pkg held: Vec<u8>,                      // the part of a unit that has arrived
    pkg window: Vec<u8>,                    // history, and from `given` on what is not yet taken
    pkg given: long,
    pkg over: bool,                         // Done has been said
    pkg past: long
}

methods Lz4Decoder {
    // It holds a block and the history before it, 8 MB at the most. It sets no limit on what comes
    // out, and a small file can unpack to very much: count it, or use `lz4Decompress`.
    new -> Lz4Decoder { return Lz4Decoder { reader: Lz4_Reader.new(MOST) }; }
    // Once `Done`: how many of the bytes counted as read lie beyond the data
    unused &self -> long { return self.past; }
    failure &self -> Option<Lz4Error> {
        if (self.reader.why == 0) { return Option.None; }
        return Option.Some(errorOf(self.reader.why));
    }

    // Before a block: what has been taken goes, but for the history a linked block reaches into
    local forget &self -> void {
        if (!self.reader.linked) {
            self.window.clear();
            self.reader.base = 0;
        } else if (self.window.len() >= 2 * LZ4_HISTORY) {
            shift: long = self.window.len() - LZ4_HISTORY;
            unsafe { memcpy(self.window.rawPtr(), self.window.rawPtr() + shift, LZ4_HISTORY); }
            self.window.truncate(LZ4_HISTORY);
            self.reader.base = (self.reader.base - shift).max(0);
        }
        self.given = self.window.len();
    }
}

methods Lz4Decoder for Codec {
    step &self input:[u8] inout out:[u8] last:bool -> CodecStep {
        i: long = 0;
        o: long = 0;
        if (self.over) { return CodecStep { read: 0, wrote: 0, status: CodecStatus.Done }; }
        status: CodecStatus = CodecStatus.NeedOutput;
        loop {
            n: long = (self.window.len() - self.given).min(out.len - o);
            if (n > 0) {
                unsafe { memcpy(out.ptr as long + o, self.window.rawPtr() as long + self.given, n); }
                o += n;
                self.given += n;
            }
            if (self.given < self.window.len()) { break; }
            if (self.reader.why != 0) { status = CodecStatus.Failed; break; }
            if (self.reader.stage == LZ4_SKIP) {
                k: long = self.reader.skip.min(input.len - i);
                i += k;
                self.reader.skip -= k;
                if (self.reader.skip == 0) { self.reader.ended(); continue; }
                if (last) { self.reader.why = LZ4_SHORT; continue; }
                status = CodecStatus.NeedInput;
                break;
            }
            have: long = self.held.len();
            need: long = self.reader.need(self.held.asSlice());
            if (have == 0 && need <= input.len - i && self.reader.stage != LZ4_MAGIC) {
                // all of it is at hand: used where it is
                unit: [u8] = input[i..i + need];
                if (self.reader.need(unit) == need) {
                    if (self.reader.stage == LZ4_SIZE) { self.forget(); }
                    self.reader.take(unit, &self.window);
                    i += need;
                    continue;
                }
            }
            k: long = (need - have).min(input.len - i);
            if (k > 0) {
                self.held.extendSlice(input[i..i + k]);
                i += k;
                have += k;
            }
            // at a frame's start the bytes may turn out to be somebody else's
            if (self.reader.stage == LZ4_MAGIC && have > 0 && !lz4_begins(self.held.asSlice())) {
                if (!self.reader.any) { self.reader.why = LZ4_DAMAGED; continue; }
                self.past = have;
                self.over = true;
                status = CodecStatus.Done;
                break;
            }
            if (have < need) {
                if (i < input.len) { continue; }
                if (!last) { status = CodecStatus.NeedInput; break; }
                if (self.reader.stage == LZ4_MAGIC && have == 0 && self.reader.any) {
                    self.over = true;
                    status = CodecStatus.Done;
                    break;
                }
                self.reader.why = LZ4_SHORT;
                continue;
            }
            // the descriptor's length shows only when its first two bytes are in
            if (self.reader.need(self.held.asSlice()) != need) { continue; }
            if (self.reader.stage == LZ4_SIZE) { self.forget(); }
            self.reader.take(self.held.asSlice(), &self.window);
            self.held.clear();
        }
        return CodecStep { read: i, wrote: o, status: status };
    }
    why &self -> str {
        why: long = self.reader.why;
        if (why == 0) { return ""; }
        if (why == LZ4_SHORT) { return "the LZ4 data is cut short"; }
        if (why == LZ4_BIG) { return "the LZ4 data is larger than the limit given"; }
        if (why == LZ4_CHECK) { return "the LZ4 data does not match its check value"; }
        if (why == LZ4_VERSION) { return "the LZ4 data is of a frame version which is not supported"; }
        if (why == LZ4_RESERVED) { return "the LZ4 data has a reserved bit set, which is not supported"; }
        if (why == LZ4_DICTIONARY) { return "the LZ4 data uses a dictionary, which is not supported"; }
        if (why == LZ4_LEGACY) { return "the LZ4 data is in the legacy frame format, which is not supported"; }
        return "the LZ4 data is damaged";
    }
    reset &self -> void {
        self.reader = Lz4_Reader.new(MOST);
        self.held.clear();
        self.window.clear();
        self.given = 0;
        self.over = false;
        self.past = 0;
    }
}

// ─── packing ─────────────────────────────────────────────────────────────────
// Writes one LZ4 frame: independent blocks of 4 MB and a checksum of the content. The same data
// gives the same bytes, however it arrives.
pub struct Lz4Encoder {
    pkg held: Vec<u8>,                      // of the block being gathered
    pkg out: Vec<u8>,
    pkg sent: long,
    pkg hash: Lz4_Hash,
    pkg finished: bool
}

methods Lz4Encoder {
    // It holds up to 4 MB of input and about as much again of output.
    new -> Lz4Encoder {
        e: Lz4Encoder = Lz4Encoder { hash: lz4_hash() };
        lz4_header(&e.out, -1);
        return e;
    }
}

methods Lz4Encoder for Codec {
    step &self input:[u8] inout out:[u8] last:bool -> CodecStep {
        i: long = 0;
        o: long = 0;
        status: CodecStatus = CodecStatus.NeedOutput;
        loop {
            n: long = (self.out.len() - self.sent).min(out.len - o);
            if (n > 0) {
                unsafe { memcpy(out.ptr as long + o, self.out.rawPtr() as long + self.sent, n); }
                o += n;
                self.sent += n;
            }
            if (self.sent < self.out.len()) { break; }
            self.out.clear();
            self.sent = 0;
            if (self.finished) { status = CodecStatus.Done; break; }
            k: long = (input.len - i).min(LZ4_BLOCK - self.held.len());
            if (k > 0) {
                lz4_hashed(&self.hash, input[i..i + k]);
                self.held.extendSlice(input[i..i + k]);
                i += k;
            }
            ending: bool = last && i == input.len;
            if (self.held.len() == LZ4_BLOCK || (ending && self.held.len() > 0)) {
                lz4_block(&self.out, self.held.asSlice());
                self.held.clear();
                continue;
            }
            if (ending) {
                lz4_trailer(&self.out, &self.hash);
                self.finished = true;
                continue;
            }
            status = CodecStatus.NeedInput;
            break;
        }
        return CodecStep { read: i, wrote: o, status: status };
    }
    why &self -> str { return ""; }
    reset &self -> void {
        self.held.clear();
        self.out.clear();
        self.sent = 0;
        self.finished = false;
        self.hash = lz4_hash();
        lz4_header(&self.out, -1);
    }
}

// ─── whole buffers ───────────────────────────────────────────────────────────
// A `.lz4` file: one frame that states its size and carries a checksum of its content
pub lz4Compress src:[u8] -> Vec<u8> {
    out: Vec<u8>;
    lz4_header(&out, src.len);
    hash: Lz4_Hash = lz4_hash();
    lz4_hashed(&hash, src);
    for (at: long = 0; at < src.len; at += LZ4_BLOCK) { lz4_block(&out, src[at..at + LZ4_BLOCK.min(src.len - at)]); }
    lz4_trailer(&out, &hash);
    return out;
}

// A whole `.lz4` file, at most `max` bytes out: every frame and nothing else. Beside the output it
// holds nothing.
pub lz4Decompress src:[u8] max:long -> Result<Vec<u8>, Lz4Error> {
    out: Vec<u8>;
    if (max < 0) { return Result.Err(Lz4Error.TooLarge); }
    r: Lz4_Reader = Lz4_Reader.new(max);
    at: long = 0;
    loop {
        left: long = src.len - at;
        if (r.stage == LZ4_SKIP) {
            if (r.skip > left) { return Result.Err(Lz4Error.Truncated); }
            at += r.skip;
            r.ended();
            continue;
        }
        if (r.stage == LZ4_MAGIC) {
            if (left == 0 && r.any) { return Result.Ok(out); }
            if (left > 0 && !lz4_begins(src[at..at + left.min(4)])) {
                if (r.any) { return Result.Err(Lz4Error.Trailing); }
                return Result.Err(Lz4Error.Damaged);
            }
        }
        need: long = r.need(src[at..at + left.min(2)]);
        if (need > left) { return Result.Err(Lz4Error.Truncated); }
        r.take(src[at..at + need], &out);
        at += need;
        if (r.why != 0) { return Result.Err(errorOf(r.why)); }
    }
}

// ─── raw blocks ──────────────────────────────────────────────────────────────
// A block is the compressed data alone: it does not say how long it or its contents are, and
// carries no check value, so keep that beside it. Neither function allocates.

// The room `lz4CompressBlock` needs for `n` bytes; 0 when `n` is too large for one block
// (more than 0x7E000000)
pub lz4BlockBound n:long -> long { return lz4_bound(n); }

// `src` as one block at the start of `dst`: how many bytes it took, the same ones the reference
// library's LZ4_compress_default writes. `TooLarge` when `dst` is shorter than
// lz4BlockBound(src.len) or `src` is too large for a block.
pub lz4CompressBlock src:[u8] inout dst:[u8] -> Result<long, Lz4Error> {
    n: long = lz4_pack(src, &dst);
    if (n == 0) { return Result.Err(Lz4Error.TooLarge); }
    return Result.Ok(n);
}

// The block `src` into `dst`, never writing past its end: how many bytes came out. `TooLarge`
// when they do not fit, `Damaged` when it is no block. After an error `dst` holds no result.
pub lz4DecompressBlock src:[u8] inout dst:[u8] -> Result<long, Lz4Error> {
    n: long = 0;
    unsafe { to: long = dst.ptr as long; n = lz4_unpack(src.ptr as long, src.len, to, dst.len, to); }
    if (n >= 0) { return Result.Ok(n); }
    if (lz4_measure(src, 0) > dst.len) { return Result.Err(Lz4Error.TooLarge); }
    return Result.Err(Lz4Error.Damaged);
}
