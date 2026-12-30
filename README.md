# lz4

LZ4 for Kiln: `.lz4` frame files, whole or a piece at a time, and raw LZ4 blocks. Written in Kiln,
no C library needed. The block compressor writes the same bytes as liblz4's `LZ4_compress_default`.

A `.lz4` file, whole:

```
#include <stdlib::{core, vec, result, io}>
#include <lz4::lz4>

main -> int {
    small: Vec<u8> = lz4Compress("hello hello hello hello" as [u8]);
    match lz4Decompress(small.asSlice(), 1 << 20) {
        Ok(data) { println("{}", data.len()); }
        Err(why) { println("{}", why); }
    }
    return 0;
}
```

A piece at a time, with `CodecReader` and `CodecWriter` (here over files, so memory stays small
however large the file is):

```
#include <stdlib::{core, vec, result, io, file, codec}>
#include <lz4::lz4>

main -> int {
    match File.create("notes.lz4") {
        Err(e) { return 1; }
        Ok(f) {
            w: CodecWriter<Lz4Encoder, File> = CodecWriter.of(Lz4Encoder.new(), f);
            _ = w.write("one line\n" as [u8]);
            _ = w.write("another\n" as [u8]);
            match w.finish() { Ok(n) { } Err(e) { return 1; } }
        }
    }
    match File.openRead("notes.lz4") {
        Err(e) { return 1; }
        Ok(f) {
            r: CodecReader<Lz4Decoder, File> = CodecReader.of(Lz4Decoder.new(), f);
            buf: [u8; 4096];
            total: long = 0;
            loop {
                n: long = r.read(&buf[..]);
                if (n <= 0) { break; }
                total += n;
            }
            println("{} bytes", total);
        }
    }
    return 0;
}
```

One raw block, into buffers you give (nothing is allocated). A block does not record its own
length or what it unpacks to, and has no check value, so keep those beside it:

```
#include <stdlib::{core, vec, result, io}>
#include <lz4::lz4>

main -> int {
    text: [u8] = "abcabcabcabcabcabcabcabc" as [u8];
    packed: [u8; 64];                               // lz4BlockBound(text.len) is 40
    back: [u8; 24];
    match lz4CompressBlock(text, &packed[..]) {
        Err(why) { println("{}", why); }
        Ok(n) {
            match lz4DecompressBlock(packed[..n], &back[..]) {
                Ok(k) { println("{} bytes in {}", k, n); }
                Err(why) { println("{}", why); }
            }
        }
    }
    return 0;
}
```

## What is read and written

`lz4Compress` writes one frame: independent blocks of 4 MB, the content's size and its checksum.
`Lz4Encoder` writes the same without the size. Data that does not compress is stored.

Reading takes every frame of the format: any block size, linked or independent blocks, block and
content checksums, content size, several frames one after another and skippable frames. All checks
present are verified. Refused, as `Unsupported`: frames that need a dictionary and the legacy frame
format (magic 0x184C2102).

`lz4Decompress` is strict: every frame and then nothing, so cut input and trailing bytes are errors,
and at most `max` bytes come out. `Lz4Decoder` stops at the end of the data, and `unused()` says how
many of the bytes it took lie beyond; it limits its memory (8 MB) but not its output, so count what
comes out when you do not trust the file. `kilnc interface` prints every public name.

## Installing

    kiln add lz4

needs Kiln (https://github.com/kiln-language/kiln).

## Tests

    bash tests/run.sh [compiler]

## License

Mozilla Public License 2.0, see [LICENSE](LICENSE). `lz4block.k` is a port of lz4.c of LZ4 1.10.0,
Copyright (c) 2011-2020 Yann Collet, under the BSD 2-Clause notice at the end of LICENSE and at the
top of that file.
