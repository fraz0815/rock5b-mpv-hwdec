#!/bin/sh
# mpv wrapper for RK3588 (Radxa Rock 5B) hardware video decoding.
#
# The mainline kernel's rkvdec decoder only supports the V4L2 *request* API:
# legacy QBUF is rejected with errno 53 ("Invalid request descriptor"), so
# stock Debian mpv/ffmpeg decode in software. This wrapper runs a locally
# built mpv + FFmpeg pair with V4L2 Request API support (see README.md):
#
#   FFmpeg: https://code.ffmpeg.org/Kwiboo/FFmpeg  branch
#           v4l2request-2025-v3-rkvdec  (PR #20847 + rkvdec/NV15 bits)
#   mpv:    https://github.com/philipl/mpv branch v4l2request (PR #14690)
#
# Decoding runs on the VPU: the rkvdec node for H.264/HEVC/VP9/MPEG-2/VP8,
# the AV1 VPU node for AV1. Zero-copy (DRM PRIME dmabufs to the GPU) works
# under Wayland; with --hwdec=v4l2request-copy frames are copied to system
# memory instead (useful headless). Codecs without HW support fall back to
# software automatically.
#
# Install as ~/.local/bin/mpv (make sure ~/.local/bin precedes /usr/bin
# in PATH). The system mpv/ffmpeg are untouched; to use them, run
# /usr/bin/mpv.
#
# Override build locations via environment variables if you used
# different prefixes in build.sh:
#   FFMPEG_LIB_DIR (default: $HOME/ffmpeg-v4l2req/lib)
#   MPV_PREFIX     (default: $HOME/mpv-v4l2req)

FFMPEG_LIB_DIR="${FFMPEG_LIB_DIR:-$HOME/ffmpeg-v4l2req/lib}"
MPV_PREFIX="${MPV_PREFIX:-$HOME/mpv-v4l2req}"

LD_LIBRARY_PATH="$FFMPEG_LIB_DIR:$MPV_PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export LD_LIBRARY_PATH

exec "$MPV_PREFIX/bin/mpv" --hwdec=v4l2request "$@"