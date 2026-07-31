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

## 2. The base view — `-mvc_view 0` is BROKEN

This section previously claimed the base view was bit-identical to stock
FFmpeg. **That is wrong**, and the test that produced it was flawed twice over.
The correct test and the real result:

```sh
# control MUST be the same FFmpeg version, unpatched — not the distro's ffmpeg
pristine-n7.1/ffmpeg -i movie.mkv -fps_mode passthrough -frames:v 61 \
                     -pix_fmt yuv420p -f rawvideo pristine.yuv
./ffmpeg -mvc_mode 0 -mvc_view 0 -thread_type slice \
         -i movie.mkv -fps_mode passthrough -frames:v 61 \
         -pix_fmt yuv420p -f rawvideo mine.yuv
cmp pristine.yuv mine.yuv
```

Result: **they differ, at frame 1.** Hashing each frame and matching it against
the pristine output shows the pattern exactly:

```
patched output frame ->  0  -1   2  -1   4  -1   6  -1   8  -1  10  -1 ...
index in pristine output 0   1   2   3   4   5   6   7   8   9  10  11   <- ideal
```

Even outputs are the correct base-view picture. **Every odd output is a
dependent-view picture**, bit-identical to what `-mvc_view 1` emits at the same
index. Frame counts disagree too: over a 10 s segment, pristine emits 240
frames and `-mvc_view 0` emits 230.

`-mvc_view 1` is *not* affected — see section 3 — and neither is playback,
because `mvc3d` takes the left eye from **stock** FFmpeg and only ever uses the
patched binary for `-mvc_view 1`. But `-mvc_view 0` should not be used to
extract a base view. Use an unpatched FFmpeg for that; it is ordinary H.264 and
every decoder handles it.

Two methodology errors produced the original false "inf", both worth avoiding:

- **The control was a different FFmpeg version.** The comparison ran the
  distro's `ffmpeg` (4.4.2) against the patched n7.1 build. To attribute a
  difference to the patch, the control must be the *same version, unpatched*.
  (For the record 4.4.2 and pristine n7.1 are byte-identical on this file, so
  the version was not itself the problem — but the test could not have shown
  that.)
- **CFR padding hid the frame counts.** Without `-fps_mode passthrough`,
  ffmpeg duplicates frames to fill a constant-rate timeline, so a decoder that
  drops or misorders frames can still emit exactly the expected number. Always
  pass `-fps_mode passthrough` when counting decoder output.

## 3. The dependent view decodes

```sh
./ffmpeg -thread_type slice -threads 6 -mvc_view 1 \
         -i movie.mkv -fps_mode passthrough -f rawvideo -y /dev/null
```

Result: **2954 frames, 0 errors** (excluding the expected debug-level
`co located POCs unavailable`), at **177 fps ≈ 7.4× realtime** on a Jetson
Orin Nano Super.

Checked for the contamination that affects `-mvc_view 0`: over the first 24
frames, **0 of 24** right-eye frames are bit-identical to the corresponding
left-eye frame, and there are no duplicates within the right eye. A genuine
dependent-view picture never equals its base-view partner, so this is the check
that catches a leaked or repeated view.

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
against the known source eyes, all in yuv444p so no scaler is involved:

| band | vs left source | vs right source |
|---|---|---|
| rows 0–1079 | **54.5 dB** | 39.6 dB |
| rows 1125–2204 | 39.6 dB | **54.6 dB** |

Two reference points make those numbers readable, and you should measure both
on your own material rather than trusting the table:

| | |
|---|---|
| left eye vs right eye, full res | 36.9 dB |
| left eye frame N vs frame N+1 | 46.2 dB |

The correct eye sits ~15 dB above the wrong one, and the wrong-eye figure sits
just above the inherent difference between the two eyes — which is exactly what
it should do, because the wrong-eye comparison *is* an eye-to-eye comparison.

**PSNR is a weak discriminator here; do not lean on it alone.** The test
material is a mostly static resolution chart whose two eyes differ only in a
small floating badge, so the eyes are already similar (36.9 dB) and every
comparison lands in the same range. Worse, comparing against a reference built
through a *different* filter chain costs 10–15 dB on its own — a correctly
placed band measured against a differently-scaled reference reads about 39 dB,
which is indistinguishable from a swapped eye. Two habits avoid this:

- compare against a reference produced by the **same** pipeline (same scaler,
  same pixel format), or use a path with no scaling at all, as above;
- **look at a frame.** `ffmpeg -i packed.yuv -frames:v 1 out.png`, then check
  that both eyes are present, correctly placed, and horizontally offset from
  one another. On this material that is far more conclusive than any dB figure.

Earlier revisions of this file reported 6.8 dB for the wrong-eye comparisons.
That number does not reproduce and was wrong. The geometry conclusion it was
offered in support of does hold, by the measurements above.

## 5b. Receiver-safe output formats

`--out tb` and `--out sbs` emit an ordinary 1920x1080 picture, so they survive
AV receivers and pre-processors that refuse the 1920×2205 frame-packing mode.

```sh
mvc3d --pack tb movie.mkv | head -c $((1920*1080*3/2*20)) > tb.yuv
ffmpeg -s 1920x1080 -pix_fmt yuv420p -i tb.yuv -frames:v 1 tb.png
```

Verified by inspection on the MVC rip: `tb.png` shows the two eyes stacked at
1920x540 each, the side-by-side equivalent shows them at 960x1080 each, and in
both the floating badge sits at a different offset within each eye. The
parallax is present, so these are two genuine views rather than one view
duplicated — which is the failure this check exists to catch.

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
This is also the before/after for inter-view reference list modification
(`modification_of_pic_nums_idc` 4/5, H.8.2.1.2), measured with two builds that
differ *only* by that change:

| Vector | before (base/dep) | after (base/dep) | `illegal ..._idc` errors |
|---|---|---|---|
| `MVCNV-2`  | 0/0 | **9/13** | 126 → 0 |
| `MVCNV-3`  | 9/9 | **9/10** | 18 → 0 |
| `MVCSPS-1` | 0/0 | **9/9**  | 18 → 0 |
| `MVCDS-4`  | 9/7 | **9/9**  | 4 → 0 |
| `MVCDS-5`  | 0/0 | **9/9**  | 18 → 0 |

All five now decode both views, and all 184 errors are gone. Three vectors went
from decoding nothing at all to decoding fully — an unhandled reordering op
aborted the slice, and everything after it in that stream fell over.

A real stereo Blu-ray showed **0 occurrences** of idc 4/5 across all 2954
frames, so this changes nothing for Blu-ray content; it matters for conformance
and for anyone feeding this multi-view material.

Two corrections to earlier revisions of this section:

- It claimed `MVCNV-2`, `MVCSPS-1` and `MVCDS-5` decode 0 frames on **stock**
  FFmpeg too. They do not — unpatched n7.1 decodes **9 base-view frames** from
  every one of the five. The 0/0 was this patch failing on them, not upstream.
- Frame counts here are measured with `-fps_mode passthrough`. Without it,
  ffmpeg pads to a constant frame rate and a decoder that drops frames still
  appears to emit the expected number.
