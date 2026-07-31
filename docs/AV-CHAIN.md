# Getting it through the AV chain

How to pick an output format, what to expect from a receiver in the middle, and
why one common request is not physically possible.

## HDMI carries pictures, not video bitstreams

A frequent ask is "send the raw bitstream out over HDMI and let the receiver or
pre-processor decode it". HDMI cannot do that, in either direction:

- **HDMI video is uncompressed baseband.** TMDS below 6 Gbit/s per lane, FRL
  above it. There is no container, no codec field, nowhere to put an H.264,
  HEVC or MVC elementary stream.
- **DSC is not an exception.** HDMI 2.1's Display Stream Compression is a
  link-layer scheme applied and removed inside the transmitter/receiver pair to
  fit a picture into the available bandwidth. It is not a way to hand a codec
  stream to a display.
- **Nothing downstream decodes MVC anyway.** No AV receiver or pre-processor
  decodes it. A real 3D Blu-ray player decodes MVC internally and outputs
  *uncompressed* frame-packed video; the receiver only switches and repeats it.

So the player has to decode. That is what the decoder in this repo is for.

**Audio is the opposite**, and there the request is exactly right. HDMI has a
dedicated audio channel that carries IEC 61937 bursts — the undecoded Dolby or
DTS bitstream. Sending that instead of PCM is the only way the receiver can
apply Atmos or DTS:X, since those live in the metadata a local decode discards.
See [Audio](#audio) below.

## Choosing a video format

| `--out` | per-eye resolution | video mode | through a receiver |
|---|---|---|---|
| `fp` | 1920×1080 | 1920×2205 @ 23.976 — **non-standard** | often refused |
| `tb` | 1920×540 | 1920×1080 @ 23.976 — ordinary | passes |
| `sbs` | 960×1080 | 1920×1080 @ 23.976 — ordinary | passes |

`fp` is HDMI 1.4a frame packing: both eyes at full resolution, stacked with 45
blank lines between them, which is what a 3D Blu-ray player sends. It is the
best picture available and the reason for the custom modeline in `xorg/`.

`tb` and `sbs` throw away half the resolution but are *ordinary 1080p pictures*.
Anything in the chain will pass them, because nothing in the chain can tell
them apart from 2D. That is the trade: use `fp` on a direct connection to the
projector, and `tb`/`sbs` when a receiver or matrix sits in the middle and will
not pass the 2205-line mode.

```sh
play3d --out fp  movie.mkv     # direct to the projector
play3d --out tb  movie.mkv     # through a receiver
```

## Telling the projector it is 3D

A 3D Blu-ray player announces the format in an HDMI Vendor Specific InfoFrame.
**This setup does not send one** — it pushes pixels and relies on the display to
work out what they are. In practice:

- **`fp`** — 1920×2205 at 23.976 is not a mode that means anything else, so a 3D
  projector normally locks onto it as frame packing on its own.
- **`tb` and `sbs`** — a top-and-bottom 3D frame is indistinguishable from an
  ordinary 2D picture without the InfoFrame, so the projector *cannot* detect
  it. **Set the 3D format manually** in the projector's 3D menu — pick
  "Top and Bottom" or "Side by Side" explicitly rather than leaving it on Auto.

If you leave a projector on Auto with `--out tb`, you get a correct-looking 2D
picture that is actually two squashed eyes. That is the expected failure, not a
bug.

## The DisplayPort adapter matters

The Orin Nano devkit has a DisplayPort output, not HDMI, so an adapter sits in
the path and it is not a neutral component:

- **Passive (DP++ / dual-mode)** — the GPU generates HDMI TMDS signalling
  directly and the adapter is little more than a level shifter. This is the one
  with any chance of carrying an unusual mode like 1920×2205.
- **Active (DP→HDMI converter)** — a chip re-times and regenerates the signal.
  These commonly reject non-standard modes and strip InfoFrames.

If `--out fp` will not lock, that adapter is the first thing to suspect. Fall
back to `--out tb`, which is an ordinary mode any adapter will pass.

## Audio

```sh
play3d --audio auto       movie.mkv   # default
play3d --audio bitstream  movie.mkv   # force passthrough
play3d --audio pcm        movie.mkv   # always decode locally
```

`auto` reads the receiver's **ELD** — the audio half of its EDID, which the
kernel exposes at `/proc/asound/card*/eld#*` — and bitstreams whatever the
receiver declares it can decode. Nothing connected, or nothing declared, means
PCM, which is always safe.

`bitstream` forces `ac3,eac3,dts,dts-hd,truehd` regardless. Use it when the ELD
is missing but the audio path works anyway, which is common with adapters,
switches and matrices that pass audio through while dropping the ELD. Atmos
rides inside TrueHD and DTS:X inside DTS-HD, so those two cover both.

Check what was detected without playing anything:

```sh
play3d --dry-run movie.mkv        # the "audio :" line reports the decision
```

Three things worth knowing:

- **Passthrough goes straight at ALSA.** `play3d` sets `--ao=alsa` whenever it
  bitstreams, because PulseAudio will accept the stream and resample it into
  noise rather than refuse it.
- **TrueHD and DTS-HD MA need HBR** — they go out as an 8-channel 192 kHz burst,
  not a 2-channel one. The Orin's HDA pin advertises this
  (`Pincap ... OUT Detect HBR HDMI DP`), so the hardware is capable.
- **The receiver owns the volume** while bitstreaming, and mpv's volume control
  will do nothing. That is how passthrough works, not a fault.

## Status of these claims


Measured on the hardware: the codec's HBR and format capabilities, the ELD
parsing, and the geometry and eye placement of all three video formats (see
`VERIFICATION.md`).

**Not yet tested against a real receiver or projector**, because the Jetson used
to develop this had nothing connected to its DisplayPort output at the time —
`/sys/class/drm/card1-DP-1/status` read `disconnected`, so no EDID and no ELD
were ever available. The audio path is built from the codec's declared
capabilities and the ELD format, not from an observed handshake. Treat the
receiver-facing behaviour as untested until you have run it yourself.
