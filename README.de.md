# mpv mit Hardware-Decoding auf dem Radxa Rock 5B (RK3588) — Mainline-Kernel

Englische Fassung: [README.md](README.md)

![CPU-Last nach Codec: H.264 46%→5%, HEVC 72%→7%, AV1 82%→4% eines CPU-Kerns, Software vs. VPU-Hardware-Dekodierung](docs/comparison.png)

**H.264, HEVC, VP9, MPEG-2, VP8 und AV1** werden auf dem RK3588 auf dem
Videoprozessor (VPU) anstelle der CPU-Kerne dekodiert — mit Mainline-Kernels
(upstream). Sollte auf anderen RK3588/RK3588S-Boards mit upstream-Kernel
genauso funktionieren.

Getestet auf: Radxa Rock 5B (RK3588, 8 GB), Armbian-Image, Kernel
**7.3.10-edge-rockchip64** (upstream 7.x), Debian-basierte Userland, Wayland
Desktop. Verifiziert 28./29.12.2026.

Gemessen bei 1080p30 (Anteil an einem CPU-Kern, Software → Hardware zero-copy):
**H.264 46 % → 5 %, HEVC 72 % → 7 %, AV1 82 % → 4 %**.

## Skalierung über Auflösungen und Codecs

![VPU-Dekodierlast nach Auflösung und Codec: AVC und AV1 von 1080p30 bis 2160p60, alle zwischen 4 und 8 Prozent eines CPU-Kerns](docs/scaling.png)

Komplette Matrix — Anteil an einem CPU-Kern, 10-s-testsrc2-Clips, Software
vs. zero-copy-VPU:

| Auflösung  | H.264 Software | H.264 VPU | AV1 Software | AV1 VPU |
|------------|----------------|-----------|--------------|---------|
| 1080p30    | 37 %           | **5 %**   | 68 %         | **5 %** |
| 1080p60    | 53 %           | **7 %**   | 103 %        | **7 %** |
| 1440p30    | 60 %           | **6 %**   | 99 %         | **4 %** |
| 1440p60    | 69 %           | **6 %**   | 162 %        | **6 %** |
| 2160p30    | 55 %           | **5 %**   | 187 %        | **4 %** |
| 2160p60    | 168 %          | **8 %**   | 324 %        | **6 %** |

Software-Dekodierung skaliert mit der Pixelzahl (4K60 AV1 ≈ 3,2 Kerne), der
VPU nicht: **4–8 % eines Kerns bei jeder Auflösung**, bis 4K60. H.264 läuft
auf rkvdec, AV1 auf dem separaten AV1-VPU-Knoten. (Die Werte stammen aus
einem konsistenten Messdurchlauf, 29.12.2026; Software-Werte schwanken
zwischen Durchläufen um etwa ±10 Punkte je nach Systemlast — die VPU-Werte
sind stabil.)

### Wie ist es mit Browsern?

Chromium (Debian-Build 156, mit VAAPI- + V4L2-Dekode-Stacks) bei 1080p60:
H.264 ≈ 98 %, AV1 ≈ 137 % eines CPU-Kerns — also **Software-Dekodierung**.
Die Feature `PreferV4L2VideoAcceleration` (dokumentiert in
`/etc/chromium.d/armbian-flags`) erreicht den V4L2-Backend auf Kernel 7.3.10
in Headless-Tests nicht: VAAPI scheitert (kein Treiber für die RK3588-VPU),
und der V4L2-Backend wird nie versucht. Google Chrome hat überhaupt keinen
V4L2/VAAPI-Dekodierungspfad für Rockchip. Zurzeit kann also kein Browser die
RK3588-VPU nutzen — für 4K60 ist dieser mpv-Build die einzige Option, die
die Kerne frei lässt.

## Schnellstart

```sh
git clone https://github.com/fraz0815/rock5b-mpv-hwdec.git
cd rock5b-mpv-hwdec
./build.sh                      # baut FFmpeg + mpv nach $HOME, installiert den Wrapper
~/.local/bin/mpv some-video.mkv # dieses mpv verwenden (nicht /usr/bin/mpv)
```

`build.sh` installiert alles im Home-Verzeichnis; **System-mpv/FFmpeg bleiben
unberührt**. Konfigurationsmöglichkeiten (`SRC_DIR`, `DEBS_ROOT`, Prefixe)
stehen in [build.sh](build.sh), das Startskript in
[mpv-wrapper.sh](mpv-wrapper.sh).

---

## 1. Warum stock-mpv den VPU nicht nutzt

Der RK3588 hat drei Videodekodier-Blöcke, die als V4L2-Mem-to-Mem-Geräte
erscheinen. Die Nummern `/dev/videoN` sind **nicht stabil über Reboots** —
sie am besten am Treibernamen über `cat /sys/class/video4linux/video*/name`
oder die Symlinks `/dev/video-dec*` erkennen:

| Treiber (Kartenname) | Dekodiert |
|----------------------|-----------|
| `rkvdec` | H.264 (`S264`), HEVC (`S265`), VP9 (`VP9F`) — *Slice-Formate* |
| `hantro-vpu` / `rockchip,rk3588-av1-vpu-dec` | AV1 (`AV1F`) |
| `hantro-vpu` / `rockchip,rk3328-vpu-dec` | MPEG-2 (`MG2S`), VP8 (`VP8F`) |

Auf dem Testboard war rkvdec vor einem Reboot `/dev/video3` und kam danach
als `/dev/video1` (`/dev/video-dec1`) hoch — immer am Namen, nicht an der
Nummer erkennen.

Der upstream-Kernel unterstützt diese Dekodier-Blöcke **nur über die V4L2
Request API**. Stock-FFmpeg/mpv nutzen den Legacy-Pfad `QBUF`, den der Kernel
mit errno 53 (*"Invalid request descriptor"*) ablehnt — mpv fällt dann
still auf Software-Dekodierung zurück.

**VAAPI ist keine Option:** Es gibt keinen Rockchip-VAAPI-Treiber für diesen
VPU (früher mit Chromium auf demselben Board bestätigt).

Die Lösung sind die beiden (noch nicht mergeden) Patch-Sets, die die
Request API sprechen:

* **FFmpeg PR #20847** — V4L2-Request-API-Unterstützung im `v4l2_m2m`-Wrapper.
  Benutze Kwibos Fork, Branch `v4l2request-2025-v3-rkvdec`, ergänzt zusätzlich
  die rkvdec-Slice-Formate (`S264`/`S265`) und NV15/NV20 (10 Bit).
  Upstream: <https://code.ffmpeg.org/FFmpeg/FFmpeg/pulls/20847>
  Fork: <https://code.ffmpeg.org/Kwiboo/FFmpeg>
* **mpv PR #14690** — fügt `--hwdec=v4l2request` (zero-copy) und
  `--hwdec=v4l2request-copy` hinzu. Benutze philipls Fork, Branch `v4l2request`.
  Upstream: <https://github.com/mpv-player/mpv/pull/14690>
  Fork: <https://github.com/philipl/mpv>

Einen guten Überblick (GStreamer + Kernel-Anforderungen):
<https://seoulsaram.org/articles/RK3588/mainline-hwdec/>

---

## 2. Aufbau auf dem Testboard

Alles liegt im Home-Verzeichnis; **System-mpv/FFmpeg bleiben unberührt**
(`/usr/bin/mpv` existiert weiter und dekodiert in Software).

| Pfad | Inhalt |
|------|--------|
| `~/ffmpeg-v4l2req` | FFmpeg-Installationsprefix (Libs + Header) |
| `~/src/ffmpeg` | FFmpeg-Quellen + Build (Branch `v4l2request-2025-v3-rkvdec`, Commit `ab76ffd`) |
| `~/src/mpv` | mpv-Quellen + Build-Verzeichnis (philipl-Fork, Branch `v4l2request`, Commit `beb3771179`) |
| `~/mpv-v4l2req` | mpv-Installationsprefix (`bin/mpv`, `lib/`) |
| `~/debs` | lokal gebaute Abhängigkeits-`.deb`s (optional) |
| `~/.local/bin/mpv` | Wrapper-Skript — **das hier auszuführen** |

Der Wrapper setzt `LD_LIBRARY_PATH` auf die eigenen FFmpeg-Bibliotheken und
führt aus:

```sh
exec "$HOME/mpv-v4l2req/bin/mpv" --hwdec=v4l2request "$@"
```

---

## 3. Verwendung

### Desktop-Sitzung (Wayland) — der Normalfall

```sh
~/.local/bin/mpv some-video.mkv
```

Die Frames werden auf dem VPU dekodiert und der GPU als DRM-PRIME-dmabufs
übergeben (zero-copy). Gemessen bei 1080p HEVC: **~14 % eines CPU-Kerns**.

Für die effizienteste Variante (expliziter zero-copy-VO, kein Software-Fallback):

```sh
~/.local/bin/mpv --vo=dmabuf-wayland --hwdec-software-fallback=no some-video.mkv
```

Gemessen: **~7 % eines CPU-Kerns**.

### Headless / über SSH / ohne Wayland-Sitzung

Der zero-copy-Pfad braucht eine Wayland-(oder DRM-)Sitzung. Ohne sie gibt es
die Copy-Variante — die Dekodierung läuft weiterhin auf dem VPU,
die Frames werden in den Systemspeicher kopiert:

```sh
~/.local/bin/mpv --hwdec=v4l2request-copy some-video.mkv
```

(mehr CPU als zero-copy, ~48 % eines Kerns bei 1080p, aber der VPU
dekodiert weiterhin.)

### Prüfen, ob Hardware-Dekodierung wirklich aktiv ist

Während ein Video läuft:

```sh
ls -l /proc/$(pgrep -n -f mpv)/fd | grep video
```

Es sollte der rkvdec-Knoten (H.264/HEVC/VP9) oder der AV1-Knoten auftauchen.
Wenn nichts sichtbar ist, dekodiert mpv in Software.

### Dateimanager (Nautilus & Co.)

`build.sh` richtet außerdem eine benutzerdefinierte `mpv.desktop` (in
`~/.local/share/applications/`) auf den Wrapper ein und trägt sie als
Standard-Anwendung für gängige Video-Typen ein (`video/mp4`,
`video/x-matroska`, `video/x-msvideo`, `video/quicktime`, `video/webm`, …) —
ein Doppelklick auf ein Video in Nautilus, Thunar, … startet damit den
VPU-Build; das System-mpv bleibt unberührt. Verifiziert am 29.12.2026:
`xdg-open file.mp4` startet den Wrapper, mpv öffnet den rkvdec-Knoten.

Die Eintragung auf einem bestehenden System nachträglichholen:

```sh
for m in video/mp4 video/x-matroska video/x-msvideo video/quicktime \
         video/webm video/mpeg video/mp2t video/3gpp; do
    xdg-mime default mpv.desktop "$m"
done
update-desktop-database ~/.local/share/applications
```

(Zeigt `~/.local/share/applications/mpv.desktop` noch auf `/usr/bin/mpv`,
dort die `Exec`-/`TryExec`-Zeilen auf `~/.local/bin/mpv` ändern — `build.sh`
macht das automatisch.)

---

## 4. Neuer Aufbau von Grund auf (für andere Rock-5B-/RK3588-Boards)

Der kurze Weg ist `./build.sh` (Konfiguration ganz oben im Skript). Die
manuellen Schritte:

### Voraussetzungen

* upstream-Kernel ≥ 7.0 mit aktivierten Rockchip-VPU-Treibern
  (`CONFIG_VIDEO_ROCKCHIP_VDEC`, hantro-vpu, AV1-VPU). Prüfen, dass ein
  Knoten `rkvdec` heißt und ein AV1-Dekodier-Knoten existiert:
  `grep -H . /sys/class/video4linux/video*/name`
* Der eigene Benutzer in der Gruppe `video`: `groups` sollte `video` listen.
* Build-Pakete: `build-essential meson ninja-build python3 pkg-config
  libplacebo-dev libass-dev libpulse-dev` und Ähnliches. Ein paar
  Abhängigkeiten waren für diesen Build nicht als Debian-Pakete verfügbar und
  wurden lokal nach `~/debs` gebaut (libaom, libdav1d, libjpeg, liblua5.2,
  libogg, libopus, libpulse, libudev …) — in `build.sh` `DEBS_ROOT` setzen
  (oder die Pfade unten anpassen), wenn man dasselbe macht.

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

### Wrapper-Skript (`~/.local/bin/mpv`)

[mpv-wrapper.sh](mpv-wrapper.sh) als `~/.local/bin/mpv` installieren:

```sh
install -m 755 mpv-wrapper.sh ~/.local/bin/mpv
```

Sicherstellen, dass `~/.local/bin` vor `/usr/bin` im `PATH` steht.

---

## 5. Fehlerbehebung

* **Läuft, aber CPU-lastig** — die `fd`-Auflistung oben prüfen; wenn kein
  Video-Knoten offen ist, ist auf Software zurückgefallen. `LD_LIBRARY_PATH`
  im Wrapper und das Vorhandensein von `libavcodec.so.*` in
  `~/ffmpeg-v4l2req/lib` prüfen.
* **`Could not find a valid device`** von FFmpegs `*_v4l2m2m`-Dekodierern —
  das ist das *Stock*-FFmpeg-Verhalten (es sucht Full-Frame-Formate, die der
  rkvdec-Knoten nicht exportiert). Erwartet; den eigenen Build nutzen.
* **errno 53 / "Invalid request descriptor"** — es wurde Legacy-QBUF genutzt,
  also nur Software-mpv/FFmpeg. Auf diesem Kernel erwartet.
* **Wiedergabe hängt plötzlich systemweit** — `dmesg` auf einen Oops prüfen.
  Das Testboard hatte einen Kernel-Bug im HDMI-Audio-Shutdown-Pfad
  (`dw_hdmi_qp`-Regmap-Zugriff während `snd_pcm_close` von PipeWire); der
  Oops tötete den PipeWire-Daemon und ließ die Wiedergabe bis zum Reboot
  hängen. Wenn in `dmesg` `pipewire ... exited with irqs disabled` steht:
  rebooten.
* **AV1** wird über den AV1-VPU-Knoten dekodiert; wird automatisch ausgewählt.

---

## 6. Referenzen

* <https://seoulsaram.org/articles/RK3588/mainline-hwdec/> — "Hardware-accelerated 4K video on RK3588 with Linux 7.0"
* <https://code.ffmpeg.org/FFmpeg/FFmpeg/pulls/20847> — FFmpeg-V4L2-Request-API-PR
* <https://github.com/mpv-player/mpv/pull/14690> — mpv-v4l2request-PR
* <https://gitlab.collabora.com/detlev/ffmpeg> — Collaboras FFmpeg-Fork
* Collabora-Blog: "RK3588 and RK3576 video decoders support merged in the upstream Linux kernel"

## Lizenz

MIT — siehe [LICENSE](LICENSE).