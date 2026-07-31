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
| Dependent view, full 2954-frame film | **2954/2954 frames, 0 errors** |
| Right eye contaminated by the base view? | **0 of 24 frames** identical to the left eye |
| Decode speed, Jetson Orin Nano | **177 fps — 7.4× realtime** |
| JVT MVC conformance vectors | **5 of 5 decode both views**, 0 errors |
| Patch applied to pristine `n7.1` | applies clean, builds, **bit-identical output** |

An earlier version of this table claimed the base view was bit-identical to
stock FFmpeg. **That was wrong** — `-mvc_view 0` is broken, see limitation 3.
It does not affect playback, because the left eye comes from stock FFmpeg.

## Quick start

```sh
git clone https://github.com/elliottshort/jetson-3d-theater
cd jetson-3d-theater

sudo ./install.sh --xorg --service ~/Videos   # tools, modelines, web remote on boot
cd mvc-decoder && ./build.sh                  # the MVC decoder (only needed for MVC rips)
```

Then play something:

```sh
play3d movie.mkv                  # frame-packed, straight to the projector
play3d --out tb movie.mkv         # ordinary 1080p, survives an AV receiver
play3d --audio bitstream movie.mkv  # TrueHD/Atmos, DTS-HD/DTS:X to the receiver
play3d --dry-run movie.mkv        # show what it detected, change nothing
```

…or open **`http://<box>:8380`** on your phone and tap a film. That is
`theater`: it lists the library, lets you pick the output format and audio mode,
and gives you play/pause/seek. The box is headless next to the projector, so
the remote is a web page rather than a UI on screen.

Layout (side-by-side, over-under, MVC, …) is detected automatically from
container metadata, then filename, then geometry. `--fmt` overrides it.

<details><summary>Using the decoder directly</summary>

```sh
# right eye (the MVC substream) — this is the part nothing else can do
ffmpeg -thread_type slice -mvc_view 1 -i movie.mkv -f rawvideo right.yuv

# both eyes into one side-by-side file
mvc3d --sbs movie.mkv movie-sbs.mkv
```

`-thread_type slice` is **required**: frame threading cannot carry per-view
state, and the decoder will refuse rather than silently corrupt output.
</details>

## Getting it to the projector

| `--out` | per-eye resolution | video mode | through a receiver |
|---|---|---|---|
| `fp` *(default)* | 1920×1080 | 1920×2205 — **non-standard** | often refused |
| `tb` | 1920×540 | 1920×1080 — ordinary | passes |
| `sbs` | 960×1080 | 1920×1080 — ordinary | passes |

Use `fp` on a direct connection: it is HDMI 1.4a frame packing, both eyes at
full resolution, exactly what a 3D Blu-ray player sends. Use `tb` or `sbs` when
a receiver, matrix or active adapter sits in the middle and will not pass a
2205-line mode — they are ordinary 1080p pictures that anything will carry.

**With `tb`/`sbs` you must set the 3D format manually in the projector menu.**
Nothing in the signal identifies them as 3D, so a projector left on Auto shows
a plausible-looking 2D picture that is really two squashed eyes.

Audio can be **bitstreamed** rather than decoded locally, which is the only way
the receiver can apply Atmos or DTS:X. `--audio auto` (the default) reads the
receiver's ELD and passes through whatever it declares; `--audio bitstream`
forces it for gear that drops the ELD but passes audio fine.

One thing that gets asked for and cannot be done: **HDMI cannot carry a
compressed video bitstream to the receiver.** It is uncompressed baseband only,
and no receiver decodes MVC in any case — so the box has to decode, which is
what the rest of this repo is about. `docs/AV-CHAIN.md` covers this, the
DisplayPort adapter trap, and the audio path in full.

## What's here

| Path | |
|---|---|
| `install.sh` | install the tools, modelines and web remote |
| `mvc-decoder/patches/` | the FFmpeg patch (627 insertions, 7 files, against `n7.1`) |
| `mvc-decoder/build.sh` | clone + apply + configure + build |
| `mvc-decoder/test-conformance.sh` | fetch JVT MVC conformance vectors, verify |
| `tools/play3d` | playback: frame packing, top/bottom or side-by-side, any stereo layout, audio passthrough |
| `tools/mvc3d` | decode and pair both eyes of an MVC rip |
| `tools/theater` | web remote — browse the library and play from a phone |
| `systemd/` | run `theater` on boot |
| `xorg/` | X11 modelines for HDMI 1.4a frame packing |
| `docs/AV-CHAIN.md` | picking an output format, receivers, adapters, audio bitstreaming |
| `docs/DESIGN.md` | how the decoder works, and why it's built this way |
| `docs/VERIFICATION.md` | exactly how the numbers above were measured |

## Known limitations

Stated plainly, because they matter if you're going to rely on this:

1. **Stereo only.** Two views. The subset SPS parser reads up to 16, but only
   view order index 1 is wired for inter-view prediction. A reference to any
   other view logs `not decoded (stereo only)` and is skipped rather than
   failing the slice.
2. **In-decoder side-by-side (`-mvc_mode 1`) is experimental and off by
   default.** It needs both views' output-reorder pipelines in step; under
   per-view state swapping the base view's pipeline drops frames (2826 of
   2954). Pair the eyes outside the decoder instead — that is what `mvc3d`
   does.
3. **`-mvc_view 0` is broken — do not use it to extract a base view.** It
   emits the correct base-view picture on even outputs and a *dependent-view*
   picture on odd ones, and drops frames (230 where an unpatched decoder emits
   240, over a 10 s segment). Same root cause as limitation 2: the two views'
   output-reorder pipelines are not in step. **This does not affect playback** —
   `mvc3d` takes the left eye from **stock** FFmpeg and only ever uses the
   patched binary for `-mvc_view 1`, which is clean (0 of 24 frames identical
   to the left eye). If you want a base view, use any unpatched decoder; it is
   ordinary H.264. Fixing this is the most useful contribution available.
4. **Multi-view (more than two views) is out of scope.** The JVT conformance
   vectors are many-view streams; this decodes view order index 0 and 1 of
   them and ignores the rest. The target is stereo Blu-ray content.
5. **Progressive frame coding only** — tested on progressive 1080p24 content.
   Field/PAFF/MBAFF MVC is untested.
6. `co located POCs unavailable` at debug level is expected, not a fault: an
   inter-view reference is a picture from the other view and carries no
   temporal references of its own.
7. **The receiver-facing paths have not been tested against a receiver.** The
   development box had nothing plugged into its DisplayPort output, so no EDID
   and no ELD were ever available. Audio passthrough is built from the codec's
   declared capabilities (its HDA pin advertises HBR) and from the documented
   ELD format — the geometry and eye placement are measured, the handshake is
   not. `--out fp` locking on a real projector is likewise unverified.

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
