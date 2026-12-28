# ffmpeg 6.0: no more grey video from damaged HEVC

Patches for ffmpeg 6.0, with builds for Linux and macOS and the tests to back them up.

## The problem

When a frame is missing from an H.265 recording, for example because of packet loss between camera and recorder, all frames up to the next keyframe refer to a picture that does not exist. ffmpeg 6.0 invents a flat grey picture in its place and decodes on top of it. You get a grey background on which only moving parts are visible.

A player that does this recovers at the next keyframe and the file is unchanged. A transcode **stores the grey as real picture**, so the output looks broken in every player, including those that handle the original gracefully.

The frames are already missing from the source file. To see it for any file:

```
ffmpeg -v error -i source.mp4 -f null -
```

`Could not find ref with POC ...` means that frames are missing.

## The patches

| Patch | What it does | Origin |
|---|---|---|
| `0001-hevc-drop-frames-with-missing-refs.patch` | Drops frames that cannot be decoded. The last good picture stays until the next keyframe. | Backport of upstream [bc1a3bfd](https://github.com/FFmpeg/FFmpeg/commit/bc1a3bfd2cbc01ffa386312662af8a014890d861) by Zhao Zhili, released in 8.0 |
| `0002-hevc-resume-at-recovery-point.patch` | For streams that refresh the picture gradually instead of sending keyframes: resume after a loss instead of staying frozen until the end. | Written for this repo, **not in upstream** |

The second patch needs the first. The first works alone and then behaves like ffmpeg 8.0.

Command lines do not need to change. To get the old behaviour back for one run, put this before the input:

```
ffmpeg -flags +output_corrupt -i source.mp4 ...
```

## Apply to your own ffmpeg 6.0 tree

```
cd ffmpeg-6.0
patch -p1 < 0001-hevc-drop-frames-with-missing-refs.patch
patch -p1 < 0002-hevc-resume-at-recovery-point.patch
```

Then build with your usual configure flags. No new options or dependencies. Patch 1 was also checked to apply to 6.0.1.

## Build from this repo

Both builds produce a patched and an unpatched ffmpeg from the same source with the same flags, so the patches are the only difference. They are minimal: ffmpeg's own codecs plus libx264 and zlib. libx264 makes the binaries GPL.

**Linux**, for the CPU Docker runs on, or add `--platform linux/amd64` or `linux/arm64`. Other CPUs are cross-compiled, so this is fast in both directions. It needs BuildKit, which is the default since Docker 23:

```
DOCKER_BUILDKIT=1 docker build -t ffmpeg-hevc-patch .
docker run --rm -v "$PWD:/data" -w /data ffmpeg-hevc-patch ffmpeg-patched -i in.mp4 out.mp4
```

Only the binaries, into `dist/linux/`. They need glibc 2.36 or newer (Debian 12):

```
DOCKER_BUILDKIT=1 docker build --target export --output dist/linux .
```

**macOS**, into `dist/macos-<arch>/`. Docker cannot build native Mac binaries, so this runs directly on the Mac. It needs the Xcode command line tools and pkg-config, on Intel also nasm:

```
./build-macos.sh
```

## Test

```
test/run.sh path/to/unpatched/ffmpeg path/to/patched/ffmpeg [damaged.mp4 [overlay.png]]
```

With a damaged file it also runs the overlay command on it and leaves both results in `test/out/`. `STEP=1` tries every frame position instead of every 7th.

In the container:

```
docker run --rm -v "$PWD/test:/t" ffmpeg-hevc-patch /t/run.sh ffmpeg-unpatched ffmpeg-patched
```

### Results

`test/run.sh` passes on macOS arm64, Linux arm64 and Linux amd64. amd64 ran under emulation with a 12 second cut of the customer's file and fewer loss positions.

| Check | Result |
|---|---|
| Customer's command on their file, unpatched | 460 of 2399 frames grey, in the same ten places as in the customer's own transcode |
| Same command, patched | no grey frames |
| Decoded customer file, patched against stock ffmpeg 9.0.2 | all 1736 frames identical |
| Same, `+output_corrupt` against unpatched 6.0 | all 2123 frames identical |
| Every single-frame loss in two clips (298 cases, macOS) | no damaged frame in the output, `+output_corrupt` equals unpatched, one thread equals many |
| ffmpeg's `fate-hevc` (Linux arm64) | 175 of 175 pass, patched and unpatched |
| 188 HEVC conformance streams, default options | patched and unpatched identical |

`fate-hevc` needs samples from ffmpeg's servers and is not part of `test/run.sh`.

## Limits

- **The lost frames stay lost.** The picture freezes where it used to turn grey.
- **The new default applies to all HEVC input** of this build, not only to the overlay job.
- **Streams with neither keyframes nor recovery point messages:** after a loss, the picture stays frozen to the end. If such a stream is joined midway there is no picture at all. ffmpeg 8.0 and newer do the same. Use `-flags +output_corrupt` for these.
- **Vendor decoders** such as `hevc_cuvid` and `hevc_qsv` do not use this code and are not affected. Hardware acceleration through `-hwaccel` does go through it, but was not tested.
- Only HEVC is changed, not H.264 or other codecs.
