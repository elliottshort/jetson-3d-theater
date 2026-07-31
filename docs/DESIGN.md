# How the MVC decoder works

## What MVC actually requires

An MVC access unit contains, in order:

| NAL | |
|---|---|
| 7 | SPS — base view |
| 8 | PPS |
| 1 / 5 | base view slices (plain H.264 — why 3D discs play flat everywhere) |
| 15 | **subset SPS** — an SPS plus `seq_parameter_set_mvc_extension()` |
| 8 | PPS referring to the subset SPS |
| 20 | **coded slice extension** — the dependent view |
| 14 | prefix NAL (optional; carries the MVC header for base-view slices) |

Decoding the dependent view needs four things:

1. parse the subset SPS (NAL 15),
2. parse the 3-byte `nal_unit_header_mvc_extension()` on NAL 20,
3. keep a **separate DPB and POC state** for the dependent view,
4. **inter-view prediction**: the base view's decoded picture *of the same
   access unit* is inserted into the dependent view's reference lists.

Point 4 is the whole game. Without it the dependent view decodes to garbage —
measured at 10.7 dB PSNR versus 39 dB once it is implemented.

## The design decision that makes this tractable

The obvious implementation is to rewrite every DPB access as
`short_ref[view][...]`, `short_ref_count[view]`, and so on. That is what the
2013 `jojva` fork did: roughly 150 call sites, and it still did not implement
inter-view prediction.

Instead, this patch **swaps the entire per-view state block in and out of
`H264Context` on a view change**:

```c
#define H264_VIEW_FIELDS(FN)                                     \
    FN(cur_pic_ptr) FN(short_ref) FN(long_ref)                   \
    FN(short_ref_count) FN(long_ref_count) FN(poc)               \
    FN(delayed_pic) FN(last_pocs) FN(next_output_pic)            \
    FN(next_outputed_poc) FN(poc_offset)                         \
    FN(mmco) FN(nb_mmco) FN(mmco_reset) FN(explicit_ref_marking) \
    FN(current_slice) FN(first_field) FN(picture_structure)      \
    FN(droppable) FN(prev_interlaced_frame)
```

One macro drives both save and load, so a field can never be saved but not
restored. Every existing line of decoder code then operates on whichever view
is currently loaded, unmodified. FFmpeg had already collected all POC state
into a single `H264POCContext`, which makes this far cleaner than it sounds.

`h264_switch_view()` completes the outgoing view's picture *while its own state
is still loaded*, stashes it as the inter-view reference, then swaps.

## Inter-view prediction

Per H.264 Annex H, H.8.2.1, inter-view references are appended **after** the
temporal references. `append_inter_view()` in `h264_refs.c` adds the base-view
picture of the current access unit to `RefPicList0` (and `List1` for B slices),
consulting the subset SPS's anchor / non-anchor reference lists to decide
whether the current picture may use one.

## Non-obvious things that bite

**A dependent-view IDR is not intra.** It predicts *from the base view*, so it
is coded as P or B. FFmpeg's `nal->type == IDR ⇒ slice_type must be I` check had
to be scoped to the base view. If you see `A non-intra slice in an IDR NAL
unit`, this is why — and it is direct evidence that inter-view prediction is
mandatory, not optional.

**Pictures get recycled underneath you.** The base view's completed picture is
referenced only by a pending-output pointer, which owns nothing. The dependent
view is then free to be allocated into that exact DPB slot and overwrite it in
place. Both eyes must be `av_frame_ref`'d the moment they complete.

**The two views' output-reorder pipelines are not in lockstep.** The base view
may emit POC 65536 then 65540 while the dependent view emits 65536, 65538,
65540. Pairing "the left I captured most recently" with "the right that just
came out" silently pairs frames from different times. Pair by POC.

**Frame threading cannot work here.** `decode_update_thread_context()` copies a
fixed set of fields between threads and knows nothing about per-view state. The
decoder refuses with `AVERROR_PATCHWELCOME` rather than corrupt output — use
`-thread_type slice`.

## Why pairing happens outside the decoder

`-mvc_mode 1` combines both eyes into one side-by-side frame inside the
decoder. It works, but only emits frames when *both* views' reorder pipelines
produce output for the same POC, and under state swapping the base view's
pipeline drops frames (2826 of 2954).

Rather than keep fighting FFmpeg's output reordering, `mvc3d` pairs the eyes
outside the decoder using the two paths that are provably exact:

- **left eye** — stock FFmpeg, bit-identical to upstream, complete;
- **right eye** — this patch with `-mvc_view 1`, 2954/2954 frames.

Both are streamed through process substitution and stacked, so there are no
intermediate files (raw 1080p24 would be roughly 500 GB for a feature).

## Frame packing

HDMI 1.4a frame packing for 1080p24 is a **1920×2205** frame: left eye, 45
blank lines of active space, right eye, at 148.5 MHz with 2750×2250 total.
Projectors like the JVC RS3000 sync to this directly.

Two traps, both of which fail silently:

- **2205 is odd.** yuv420p's 2×2 chroma subsampling cannot represent an odd
  height, so `pad` quietly rounds down to 2204 and the projector never syncs.
  The chain must run in **yuv444p**.
- **mpv needs `--no-keepaspect`**, or it "corrects" the unusual aspect ratio by
  rescaling, which destroys eye alignment.
