# Verification

Every claim in the README, and how to reproduce it. Test material was a real
MakeMKV rip of a commercial 3D Blu-ray (1920×1080, 23.976 fps, 2954 frames,
`stereo_mode=block_lr`). That file is not redistributable, so the conformance
script uses the freely available JVT MVC bitstreams instead.

## 1. Stock FFmpeg cannot decode it

```sh
ffmpeg -i movie.mkv -f null -            # note: "sps_id 1 out of range"
```

The error is stock FFmpeg hitting the subset SPS (NAL 15) that the dependent
view's PPS refers to. It then decodes the base view only, with no further
complaint — the failure mode is silent 2D.

NAL histogram of a real rip (8 s): 1104× type 1, 54× type 5, 1158× **type 20**,
9× **type 15**, 193× AUD. Type 20 is the second eye; type 15 is what stock
FFmpeg rejects.

## 2. The base view is not disturbed

The patch must not change ordinary H.264 decoding.

```sh
ffmpeg          -i movie.mkv -frames:v 61 -pix_fmt yuv420p -f rawvideo stock.yuv
./ffmpeg -mvc_mode 0 -mvc_view 0 -thread_type slice \
                -i movie.mkv -frames:v 61 -pix_fmt yuv420p -f rawvideo mine.yuv
ffmpeg -s 1920x1080 -pix_fmt yuv420p -i mine.yuv \
       -s 1920x1080 -pix_fmt yuv420p -i stock.yuv -lavfi psnr -f null -
```

Result: **PSNR = inf** — bit-identical.

## 3. The dependent view decodes

```sh
./ffmpeg -thread_type slice -threads 6 -mvc_view 1 \
         -i movie.mkv -fps_mode passthrough -f rawvideo -y /dev/null
```

Result: **2954 frames, 0 errors** (excluding the expected debug-level
`co located POCs unavailable`), at **177 fps ≈ 7.4× realtime** on a Jetson
Orin Nano Super.

## 4. Inter-view prediction is actually doing the work

Build with and without `append_inter_view()` and compare the dependent view
against the base view of the same frame:

| | PSNR, left vs right eye |
|---|---|
| without inter-view prediction | **10.7 dB** (garbage) |
| with inter-view prediction | **39.7 dB** (a plausible stereo pair) |

Visual confirmation matters here too: without it the right eye is blocky
mush; with it, it is a sharp image with correct horizontal parallax.

Beware of one trap when checking this: comparing "frame N of run A" against
"frame N of run B" can show a healthy-looking ~39 dB purely because the two
runs are offset in time. Verify that the two eyes of *the same* frame differ
(and differ by parallax), not merely that two files differ.

## 5. Frame packing geometry

```sh
tools/play3d --dry-run movie.mkv
ffmpeg -i movie.mkv -vf "<graph from --dry-run>" -frames:v 1 packed.png
```

Must report **1920×2205**. If you get 2204, the chain is running in yuv420p —
see `docs/DESIGN.md`.

Eye placement is verified by cropping the packed frame and comparing each band
against the known source eyes:

| band | vs left source | vs right source |
|---|---|---|
| rows 0–1079 | **39.4 dB** | 6.8 dB |
| rows 1125–2204 | 6.8 dB | **40.7 dB** |

High against the correct eye, garbage against the wrong one — so eye order and
row placement are right, not merely plausible.

## 6. The patch is reproducible from scratch

```sh
cd mvc-decoder && ./build.sh
```

This clones pristine FFmpeg `n7.1`, applies the patch, and builds. Verified:
`git apply --check` passes, the build succeeds, and the resulting binary
produces **byte-identical** output to the development build.

## 7. Conformance vectors

```sh
cd mvc-decoder && ./test-conformance.sh
```

Downloads the JVT MVC conformance bitstreams and decodes both views of each.
Observed on the reference build:

| Vector | base | dependent | |
|---|---|---|---|
| `MVCNV-3` | 9 | 9 | reports unimplemented inter-view ref list modification |
| `MVCDS-4` | 9 | 7 | same |
| `MVCNV-2`, `MVCSPS-1`, `MVCDS-5` | 0 | 0 | **stock FFmpeg also decodes 0 frames** on these |

Two things worth being clear about. `illegal modification_of_pic_nums_idc`
marks inter-view reference list modification, which is **not implemented** (see
README limitation 1); a real stereo Blu-ray showed 0 occurrences across 2954
frames. And the vectors that decode nothing fail identically on unpatched
upstream FFmpeg — they are many-view raw elementary streams, not stereo
content, and are outside what this patch targets.
