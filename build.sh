#!/usr/bin/env bash
# Build FFmpeg + mpv with V4L2 Request API support and install the mpv
# wrapper for RK3588 hardware video decoding. See README.md.
#
# Everything is installed under $HOME; system packages are not touched.
# Run with: ./build.sh   (re-runnable: existing checkouts are reused/updated)

set -euo pipefail

# --- configuration ---------------------------------------------------------
FFMPEG_REPO="https://code.ffmpeg.org/Kwiboo/FFmpeg.git"
FFMPEG_BRANCH="v4l2request-2025-v3-rkvdec"
MPV_REPO="https://github.com/philipl/mpv.git"
MPV_BRANCH="v4l2request"

SRC_DIR="${SRC_DIR:-$HOME/src}"                    # where sources are cloned
FFMPEG_PREFIX="${FFMPEG_PREFIX:-$HOME/ffmpeg-v4l2req}"
MPV_PREFIX="${MPV_PREFIX:-$HOME/mpv-v4l2req}"
DEBS_ROOT="${DEBS_ROOT:-}"                         # optional: root dir of
                                                   # locally built dependency
                                                   # debs, e.g. $HOME/debs/root
JOBS="${JOBS:-$(nproc)}"
# ---------------------------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

clone_or_update() {
    local repo="$1" dir="$2" branch="$3"
    if [ -d "$dir/.git" ]; then
        echo "== updating $dir =="
        git -C "$dir" fetch --all --prune || true
        git -C "$dir" checkout "$branch" 2>/dev/null || true
        git -C "$dir" pull --ff-only || true
    else
        echo "== cloning $repo (branch $branch) =="
        git clone -b "$branch" "$repo" "$dir"
    fi
}

# Optional extra include/lib paths for locally built dependencies
EXTRA_CFLAGS=()
EXTRA_LDFLAGS=()
PKG_CONFIG_PATH_EXTRA=""
if [ -n "$DEBS_ROOT" ]; then
    EXTRA_CFLAGS+=("-I$DEBS_ROOT/usr/include")
    EXTRA_LDFLAGS+=("-L$DEBS_ROOT/usr/lib/aarch64-linux-gnu")
    PKG_CONFIG_PATH_EXTRA=":$DEBS_ROOT/usr/lib/aarch64-linux-gnu/pkgconfig"
fi

mkdir -p "$SRC_DIR"

clone_or_update "$FFMPEG_REPO" "$SRC_DIR/ffmpeg" "$FFMPEG_BRANCH"
clone_or_update "$MPV_REPO" "$SRC_DIR/mpv" "$MPV_BRANCH"

echo
echo "== building FFmpeg (this takes a while) =="
(
    cd "$SRC_DIR/ffmpeg"
    ./configure \
        --prefix="$FFMPEG_PREFIX" \
        --disable-doc --enable-shared --disable-static \
        --enable-libopus --enable-libvorbis --enable-libdav1d --enable-libvpx \
        "${EXTRA_CFLAGS[@]+${EXTRA_CFLAGS[@]}}" \
        "${EXTRA_LDFLAGS[@]+${EXTRA_LDFLAGS[@]}}"
    make -j"$JOBS"
    make install
)

echo
echo "== building mpv =="
(
    cd "$SRC_DIR/mpv"
    if [ ! -d build ]; then
        meson setup build --buildtype=release \
            --prefix="$MPV_PREFIX" --libdir=lib \
            --pkg_config_path="$FFMPEG_PREFIX/lib/pkgconfig$PKG_CONFIG_PATH_EXTRA"
    fi
    ninja -C build
    ninja -C build install
)

echo
echo "== installing wrapper =="
mkdir -p "$HOME/.local/bin"
install -m 755 "$SCRIPT_DIR/mpv-wrapper.sh" "$HOME/.local/bin/mpv"

cat <<EOF

Done.

  Use:   ~/.local/bin/mpv some-video.mkv
  Check: ls -l /proc/\$(pgrep -n -f mpv)/fd | grep video   (while playing)

Make sure ~/.local/bin comes before /usr/bin in your PATH.
EOF