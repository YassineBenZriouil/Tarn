# Performance

Measured on an M3 Pro, macOS 27.2, one 3456 x 2234 display, the same 12 s 4K 30 fps HEVC clip. Memory is the physical footprint of the app plus the `VTDecoderXPCService` process macOS starts for it. LiveWall 1.1.0 was measured with `bench/measure.py`; Tarn's engine with a 5.5 minute run.

| | LiveWall | Tarn |
|---|---|---|
| Playing, 4K 30 fps | 213 MB | 105 MB |
| Paused or hidden | 215 MB | 21 MB |

Why:
- About 90% of a video wallpaper's memory is decoded frames in macOS's decoder process, which Activity Monitor lists separately.
- `VTDecompressionSession` writing lossless-compressed 4:2:0 buffers needs about half the memory AVPlayer does (4K 30: 85 against 176 MB, 4K 60: 100 against 258, 10-bit: 103 against 231, 1440p 30: 43 against 85, decoder only).
- Feeding compressed samples to `AVSampleBufferDisplayLayer`, or decoding through `AVAssetReader`, used as much memory as AVPlayer or more. Both were dropped.
- Once hidden for a few seconds, Tarn frees the decoder and keeps one half-size still.

CPU while playing is not lower than LiveWall's: about 11% of one core for app and decoder together at 4K 30, against about 6%. The Mac was busy with other work during these runs, so treat CPU as rough. Hidden, it is about 0%.

Raw output is in `bench/results/`.
