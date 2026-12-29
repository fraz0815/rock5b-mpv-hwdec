# mpv hardware video decoding on the Radxa Rock 5B (RK3588) — mainline kernel

Also available in German: [README.de.md](README.de.md)

![CPU load by codec: H.264 46%→5%, HEVC 72%→7%, AV1 82%→4% of one CPU core, software vs VPU hardware decoding](docs/comparison.png)

Get **H.264, HEVC, VP9, MPEG-2, VP8 and AV1** decoding on the RK3588's video
processor (VPU) instead of the CPU cores, using mainline (upstream) kernels.
Should work the same on other RK3588/RK3588S boards with an upstream kernel.

Tested on: Radxa Rock 5B (RK3588, 8 GB), Armbian-style image, kernel
**7.3.10-edge-rockchip64** (upstream 7.x), Debian-based userland, Wayland
desktop. Verified 2026-12-28/29.

Measured on 1080p30 (share of one CPU core, software → hardware zero-copy):
**H.264 46 % → 5 %, HEVC 72 % → 7 %, AV1 82 % → 4 %**.

## Scaling across resolutions and codecs

![VPU decode load by resolution and codec: AVC and AV1 from 1080p30 to 2160p60, all between 4 and 8 percent of one CPU core](docs/scaling.png)

Full matrix — share of one CPU core, 10 s testsrc2 clips, software vs zero-copy VPU:

| Resolution | H.264 software | H.264 VPU | AV1 software | AV1 VPU |
|------------|----------------|-----------|--------------|---------|
| 1080p30    | 37 %           | **5 %**   | 68 %         | **5 %** |
| 1080p60    | 53 %           | **7 %**   | 103 %        | **7 %** |
| 1440p30    | 60 %           | **6 %**   | 99 %         | **4 %** |
| 1440p60    | 69 %           | **6 %**   | 162 %        | **6 %** |
| 2160p30    | 55 %           | **5 %**   | 187 %        | **4 %** |
| 2160p60    | 168 %          | **8 %**   | 324 %        | **6 %** |

Software decode scales with pixel count (4K60 AV1 ≈ 3.2 cores), the VPU does
not care: **4–8 % of one core at any resolution**, up to 4K60. H.264 runs on
rkvdec, AV1 on the separate AV1 VPU node. (Numbers above are one consistent
measurement run, 2026-12-29; software figures vary by roughly ±10 points
between runs depending on system load — the VPU figures are stable.)

### What about browsers?

Chromium (Debian build 156, which ships the VAAPI + V4L2 decoder stacks) at
1080p60: H.264 ≈ 98 %, AV1 ≈ 137 % of one core — i.e. **software decoding**.
The `PreferV4L2VideoAcceleration` feature (documented in
`/etc/chromium.d/armbian-flags`) does not reach the V4L2 backend on kernel
7.3.10 in headless tests: VAAPI fails (no driver for the RK3588 VPU) and the
V4L2 backend is never attempted. Google Chrome has no V4L2/VAAPI decode path
for Rockchip at all. So at the moment no browser can use the RK3588 VPU —
for 4K60, this mpv build is the only option that leaves the cores free.

## Quick start

```sh
git clone https://github.com/fraz0815/rock5b-mpv-hwdec.git
cd rock5b-mpv-hwdec
./build.sh                      # builds FFmpeg + mpv into $HOME, installs the wrapper
~/.local/bin/mpv some-video.mkv # use this mpv (not /usr/bin/mpv)
```

`build.sh` installs everything into your home directory; **system mpv/FFmpeg
are untouched**. See [build.sh](build.sh) for configuration options
(`SRC_DIR`, `DEBS_ROOT`, prefixes) and [mpv-wrapper.sh](mpv-wrapper.sh) for
the launcher script.

---

## 1. Why stock mpv does not use the VPU

The RK3588 has three video decoder blocks, exposed as V4L2 mem-to-mem devices.
The `/dev/videoN` numbers are **not stable across reboots** — identify them by
driver name via `cat /sys/class/video4linux/video*/name` or the
`/dev/video-dec*` symlinks:

| Driver (card name) | Decodes |
|--------------------|---------|
| `rkvdec` | H.264 (`S264`), HEVC (`S265`), VP9 (`VP9F`) — *slice formats* |
| `hantro-vpu` / `rockchip,rk3588-av1-vpu-dec` | AV1 (`AV1F`) |
| `hantro-vpu` / `rockchip,rk3328-vpu-dec` | MPEG-2 (`MG2S`), VP8 (`VP8F`) |

On the test board rkvdec was `/dev/video3` before a reboot and came up as
`/dev/video1` (`/dev/video-dec1`) after it — always resolve by name, not by
number.

On the upstream kernel these decoders **only support the V4L2 Request API**.
Stock FFmpeg/mpv use the legacy `QBUF` path, which the kernel rejects with
errno 53 (*"Invalid request descriptor"*), so mpv silently falls back to
software decoding.

VAAPI is **not** an option: there is no Rockchip VAAPI driver for this VPU
(confirmed earlier by testing Chromium on the same board).

The fix is to use the two upstream-pending patch sets that speak the Request
API:

* **FFmpeg PR #20847** — V4L2 Request API support in the `v4l2_m2m` wrapper.
  Use Kwiboo's fork, branch `v4l2request-2025-v3-rkvdec`, which additionally
  adds the rkvdec slice formats (`S264`/`S265`) and NV15/NV20 (10-bit) handling.
  Upstream: <https://code.ffmpeg.org/FFmpeg/FFmpeg/pulls/20847>
  Fork: <https://code.ffmpeg.org/Kwiboo/FFmpeg>
* **mpv PR #14690** — adds `--hwdec=v4l2request` (zero-copy) and
  `--hwdec=v4l2request-copy`. Use philipl's fork, branch `v4l2request`.
  Upstream: <https://github.com/mpv-player/mpv/pull/14690>
  Fork: <https://github.com/philipl/mpv>

A good write-up of the whole approach (GStreamer + kernel requirements):
<https://seoulsaram.org/articles/RK3588/mainline-hwdec/>

---

## 2. What the setup looks like on the test board

Everything lives in the user's home directory; **system mpv/FFmpeg are
untouched** (`/usr/bin/mpv` still exists and decodes in software).

| Path | Contents |
|------|----------|
| `~/ffmpeg-v4l2req` | FFmpeg install prefix (libs + include) |
| `~/src/ffmpeg` | FFmpeg source + build (branch `v4l2request-2025-v3-rkvdec`, commit `ab76ffd`) |
| `~/src/mpv` | mpv source + build dir (philipl fork, branch `v4l2request`, commit `beb3771179`) |
| `~/mpv-v4l2req` | mpv install prefix (`bin/mpv`, `lib/`) |
| `~/debs` | locally built dependency `.deb`s used for the builds (optional) |
| `~/.local/bin/mpv` | wrapper script — **this is what you run** |

The wrapper sets `LD_LIBRARY_PATH` to the custom FFmpeg libraries and runs:

```sh
exec "$HOME/mpv-v4l2req/bin/mpv" --hwdec=v4l2request "$@"
```

---

## 3. Usage

### Desktop session (Wayland) — the normal case

```sh
~/.local/bin/mpv some-video.mkv
```

Frames are decoded on the VPU and handed to the GPU as DRM PRIME dmabufs
(zero-copy). Measured on 1080p HEVC: **~14 % of one core**.

For the leanest path (explicit zero-copy VO, no software fallback):

```sh
~/.local/bin/mpv --vo=dmabuf-wayland --hwdec-software-fallback=no some-video.mkv
```

Measured: **~7 % of one core**.

### Headless / over SSH / no Wayland session

The zero-copy path needs a Wayland (or DRM) session. Without one, use the
copy variant — decoding still happens on the VPU, frames are copied to system
memory:

```sh
~/.local/bin/mpv --hwdec=v4l2request-copy some-video.mkv
```

(Heavier CPU use than zero-copy, ~48 % of one core for 1080p, but the VPU
still does the decoding.)

### Checking that hardware decoding is really active

While a video is playing:

```sh
ls -l /proc/$(pgrep -n -f mpv)/fd | grep video
```

You should see the rkvdec node (H.264/HEVC/VP9) or the AV1 node. If you
see nothing, mpv is decoding in software.

### File managers (Nautilus & friends)

`build.sh` also points a user-level `mpv.desktop` (in
`~/.local/share/applications/`) at the wrapper and registers it as the
default handler for common video types (`video/mp4`, `video/x-matroska`,
`video/x-msvideo`, `video/quicktime`, `video/webm`, …), so double-clicking a
video in Nautilus, Thunar, … launches the VPU build — the system mpv stays
untouched. Verified 2026-12-29: `xdg-open file.mp4` starts the wrapper and
mpv opens the rkvdec node.

To redo the registration by hand on an existing setup:

```sh
for m in video/mp4 video/x-matroska video/x-msvideo video/quicktime \
         video/webm video/mpeg video/mp2t video/3gpp; do
    xdg-mime default mpv.desktop "$m"
done
update-desktop-database ~/.local/share/applications
```

(If `~/.local/share/applications/mpv.desktop` still points at
`/usr/bin/mpv`, copy it from there and change its `Exec`/`TryExec` to
`~/.local/bin/mpv` — `build.sh` does this automatically.)

---

## 4. Rebuilding from scratch (for other Rock 5B / RK3588 boards)

The short way is `./build.sh` (see the configuration block at its top).
The manual steps:

### Prerequisites

* Upstream kernel ≥ 7.0 with the Rockchip VPU drivers enabled
  (`CONFIG_VIDEO_ROCKCHIP_VDEC`, hantro-vpu, AV1 VPU). Check that one node is
  named `rkvdec` and an AV1 decoder node exists:
  `grep -H . /sys/class/video4linux/video*/name`
* Your user in the `video` group: `groups` should list `video`.
* Build packages: `build-essential meson ninja-build python3 pkg-config
  libplacebo-dev libass-dev libpulse-dev` and friends. Some dependencies were
  not available as Debian packages for this build and were built locally into
  `~/debs` (libaom, libdav1d, libjpeg, liblua5.2, libogg, libopus, libpulse,
  libudev …) — set `DEBS_ROOT` in `build.sh` (or adjust the paths below) if
  you do the same.

### FFmpeg

```sh
git clone -b v4l2request-2025-v3-rkvdec https://code.ffmpeg.org/Kwiboo/FFmpeg.git
cd FFmpeg
./configure --prefix=$HOME/ffmpeg-v4l2req \
    --disable-doc --enable-shared --disable-static \
    --enable-libopus --enable-libvorbis --enable-libdav1d --enable-libvpx \
    --extra-cflags=-I$HOME/debs/root/usr/include \
    --extra-ldflags=-L$HOME/debs/root/usr/lib/aarch64-linux-gnu
make -j$(nproc) && make install
```

### mpv

```sh
git clone -b v4l2request https://github.com/philipl/mpv.git
cd mpv
meson setup build --buildtype=release \
    --prefix=$HOME/mpv-v4l2req --libdir=lib \
    --pkg_config_path=$HOME/ffmpeg-v4l2req/lib/pkgconfig:$HOME/debs/root/usr/lib/aarch64-linux-gnu/pkgconfig
ninja -C build && ninja -C build install
```

### Wrapper script (`~/.local/bin/mpv`)

Install [mpv-wrapper.sh](mpv-wrapper.sh) as `~/.local/bin/mpv`:

```sh
install -m 755 mpv-wrapper.sh ~/.local/bin/mpv
```

Make sure `~/.local/bin` comes before `/usr/bin` in your `PATH`.

---

## 5. Troubleshooting

* **Plays but CPU-bound** — check the `fd` listing above; if no video node is
  open, the build fell back to software. Re-check the `LD_LIBRARY_PATH` in the
  wrapper and that `~/ffmpeg-v4l2req/lib` contains `libavcodec.so.*`.
* **`Could not find a valid device`** from FFmpeg's `*_v4l2m2m` decoders —
  that is the *stock* FFmpeg behaviour (it looks for full-frame formats the
  rkvdec node does not export). It is expected; use the custom build.
* **errno 53 / "Invalid request descriptor"** — legacy QBUF was used, i.e.
  software-only mpv/FFmpeg. Expected on this kernel.
* **Playback suddenly hangs system-wide** — check `dmesg` for an oops. The
  test board hit a kernel bug in the HDMI-audio shutdown path (`dw_hdmi_qp`
  regmap access during `snd_pcm_close` from PipeWire); the oops killed the
  PipeWire daemon and left playback hanging until a reboot. If you see
  `pipewire ... exited with irqs disabled` in `dmesg`, reboot.
* **AV1** decodes via the AV1 VPU node; it is selected automatically.

---

## 6. References

* <https://seoulsaram.org/articles/RK3588/mainline-hwdec/> — "Hardware-accelerated 4K video on RK3588 with Linux 7.0"
* <https://code.ffmpeg.org/FFmpeg/FFmpeg/pulls/20847> — FFmpeg V4L2 Request API PR
* <https://github.com/mpv-player/mpv/pull/14690> — mpv v4l2request PR
* <https://gitlab.collabora.com/detlev/ffmpeg> — Collabora's FFmpeg fork
* Collabora blog: "RK3588 and RK3576 video decoders support merged in the upstream Linux kernel"

## License

MIT — see [LICENSE](LICENSE).