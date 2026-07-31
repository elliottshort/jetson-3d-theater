# jetson-3d-theater

Watch 3D Blu-ray rips on a real projector, from Linux — including the ones that
**nothing else can decode**.

Contains a working **H.264 MVC decoder** for FFmpeg (the thing 3D Blu-rays
actually use, and which no open-source software decoder has supported), plus the
HDMI 1.4a frame-packing plumbing to get it onto a 3D projector.

Built and verified on an NVIDIA Jetson Orin Nano Super driving a JVC DLA-RS3000,
but the decoder patch is plain FFmpeg and is not Jetson-specific.

---

## The problem

A 3D Blu-ray stores the left eye as ordinary H.264 and the right eye as an
**MVC substream** (H.264 Annex H): NAL type 20 slices that are *inter-view
predicted* from the left eye. Every normal decoder silently decodes only the
base view — which is exactly why your 3D rip plays flat, with no error.

**There is no open-source software MVC decoder.** FFmpeg has MV-HEVC (since
7.1) but H.264 MVC was proposed in 2010, 2014 and 2019 and never merged. Every
tool that "works" — LAV Filters, FRIM, BD3D2MK3D, VLC+VDPAU — delegates to
Intel QuickSync or older NVIDIA desktop GPUs. The JMVC reference decoder is
correct but runs about 0.3 fps at 1080p, roughly 160 hours per movie.

So this was written from scratch.

## Results

| Check | Result |
|---|---|
| Base view vs stock FFmpeg | **bit-identical** (PSNR = ∞) |
| Dependent view, full 2954-frame film | **2954/2954 frames, 0 errors** |
| Decode speed, Jetson Orin Nano | **177 fps — 7.4× realtime** |
| Patch applied to pristine `n7.1` | applies clean, builds, **bit-identical output** |

## Quick start

```sh
git clone https://github.com/elliottshort/jetson-3d-theater
cd jetson-3d-theater/mvc-decoder
./build.sh                     # clones FFmpeg n7.1, applies the patch, builds
./test-conformance.sh          # downloads JVT MVC vectors and checks decoding
```

Then, with the built `ffmpeg`:

```sh
# right eye (the MVC substream) — this is the part nothing else can do
ffmpeg -thread_type slice -mvc_view 1 -i movie.mkv -f rawvideo right.yuv

# both eyes into one side-by-side file
tools/mvc3d --sbs movie.mkv movie-sbs.mkv

# play frame-packed straight to a 3D projector
tools/play3d movie.mkv
```

`-thread_type slice` is **required**: frame threading cannot carry per-view
state, and the decoder will refuse rather than silently corrupt output.

## What's here

| Path | |
|---|---|
| `mvc-decoder/patches/` | the FFmpeg patch (539 insertions, 7 files, against `n7.1`) |
| `mvc-decoder/build.sh` | clone + apply + configure + build |
| `mvc-decoder/test-conformance.sh` | fetch JVT MVC conformance vectors, verify |
| `tools/mvc3d` | decode and pair both eyes (SBS, frame-packed, or per-eye) |
| `tools/play3d` | frame-packed playback for a 3D projector, any stereo layout |
| `xorg/` | X11 modelines for HDMI 1.4a frame packing |
| `docs/DESIGN.md` | how the decoder works, and why it's built this way |
| `docs/VERIFICATION.md` | exactly how the numbers above were measured |

## Known limitations

Stated plainly, because they matter if you're going to rely on this:

1. **Inter-view reference list modification (`modification_of_pic_nums_idc`
   4/5) is not implemented.** Streams that reorder inter-view references log
   `illegal modification_of_pic_nums_idc` and that slice is not decoded
   correctly. Measured: **0 occurrences across all 2954 frames of a real 3D
   Blu-ray**, but present in the JVT multi-view conformance vectors. Stereo
   Blu-ray content does not appear to use it. **This is the best first
   contribution if you want to help** — roughly 30 lines in `h264_refs.c`.
2. **Stereo only.** Two views. The subset SPS parser reads up to 16, but only
   view order index 1 is wired for inter-view prediction.
3. **In-decoder side-by-side (`-mvc_mode 1`) is experimental and off by
   default.** It needs both views' output-reorder pipelines in step; under
   per-view state swapping the base view's pipeline drops frames (2826 of
   2954). Pair the eyes outside the decoder instead — that is what `mvc3d`
   does, using the two paths that are provably exact.
4. **Multi-view (more than two views) is out of scope.** Several JVT
   conformance vectors are many-view raw elementary streams that decode to 0
   frames — note that *stock, unpatched FFmpeg also decodes 0 frames* on those
   same files, so this is not a regression introduced here. The target is
   stereo Blu-ray content.
5. **Progressive frame coding only** — tested on progressive 1080p24 content.
   Field/PAFF/MBAFF MVC is untested.
6. `co located POCs unavailable` at debug level is expected, not a fault: an
   inter-view reference is a picture from the other view and carries no
   temporal references of its own.

## Licence

The patch modifies FFmpeg's `libavcodec`, so it is **LGPL-2.1-or-later**, like
the files it touches. The tools in `tools/` are released under the same terms
for coherence. See `LICENSE`.

## Credits and prior art

- [FFmpeg](https://ffmpeg.org) — the decoder this patches.
- [`jojva/FFmpeg`](https://github.com/jojva/FFmpeg) — the only prior public
  attempt found (circa 2013). It established that per-view DPB separation is
  the right shape, but never implemented inter-view prediction, which is the
  part that actually makes MVC decode. This work takes a different approach
  (state swapping rather than rewriting every DPB access) and implements the
  prediction. See `docs/DESIGN.md`.
- JVT/ITU-T for the freely available MVC conformance bitstreams.

Written with [Claude Code](https://claude.ai/code).
