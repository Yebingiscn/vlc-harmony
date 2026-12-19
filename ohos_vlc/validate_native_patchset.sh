#!/bin/bash

set -Eeuo pipefail
trap 'printf "ERROR: native preflight failed at line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
WORKFLOW_FILE="$ROOT_DIR/../.github/workflows/build-native-vlc.yml"
WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT

VLC_REPO=https://github.com/videolan/vlc.git
VLC_BRANCH=3.0.24
VLC_COMMIT=6de05adcbaf2e8b85fe86aad4169393098628119
VLC_PATCH=$ROOT_DIR/patches/0030-vlc-3.0.24-ohos.patch
FFMPEG_SYSTEM_REFRESH_PATCH=$ROOT_DIR/patches/0011-ffmpeg-ohcodec-system-refresh.patch
FFMPEG_STALL_DIAGNOSTICS_PATCH=$ROOT_DIR/patches/0012-ffmpeg-ohcodec-stall-diagnostics.patch
FFMPEG_FRAME_PTS_PATCH=$ROOT_DIR/patches/0013-ffmpeg-ohcodec-propagate-frame-pts.patch
FFMPEG_PTS_FALLBACK_PATCH=$ROOT_DIR/patches/0014-ffmpeg-ohcodec-pts-fallback.patch
FFMPEG_BOUNDED_OUTPUT_PATCH=$ROOT_DIR/patches/0015-ffmpeg-ohcodec-bounded-output-queue.patch
FFMPEG_OUTPUT_OFFSET_PATCH=$ROOT_DIR/patches/0016-ffmpeg-ohcodec-respect-output-offset.patch
FFMPEG_P010_BUFFER_PATCH=$ROOT_DIR/patches/0017-ffmpeg-ohcodec-handle-p010-buffer-output.patch
FFMPEG_SYNTHETIC_PTS_PATCH=$ROOT_DIR/patches/0018-ffmpeg-ohcodec-synthesize-missing-timestamps.patch

FFMPEG_REPO=https://github.com/FFmpeg/FFmpeg.git
FFMPEG_TAG=n9.1
FFMPEG_COMMIT=74e4393595cf2b5857f0da925c4e0dd74ea306e5
OHCODEC_PATCH_REPO=https://github.com/Yebingiscn/libmpv-ohos-ErBW_s-5en.git
OHCODEC_PATCH_COMMIT=54f298cddd162f459ed49e58974e3b8e763db177

bash -n "$ROOT_DIR/prebuild.sh"
bash -n "$ROOT_DIR/recipes/brotli-v1.0.9.HPKBUILD"
bash -n "$ROOT_DIR/recipes/openssl-3.5.9.HPKBUILD"
bash -n "$ROOT_DIR/recipes/dav1d-1.5.5.HPKBUILD"
FFMPEG_RECIPE="$ROOT_DIR/recipes/ffmpeg-${FFMPEG_TAG#n}.HPKBUILD"
VLC_RECIPE="$ROOT_DIR/recipes/vlc-ffmpeg9.HPKBUILD"
bash -n "$FFMPEG_RECIPE"
bash -n "$VLC_RECIPE"
grep -Fxq "pkgver=${FFMPEG_TAG#n}" "$FFMPEG_RECIPE"
grep -Fxq "source_commit=$FFMPEG_COMMIT" "$FFMPEG_RECIPE"
grep -Fq "recipes/ffmpeg-${FFMPEG_TAG#n}.HPKBUILD" "$ROOT_DIR/prebuild.sh"
grep -q 'OHCodec Surface frames use VLC vout timing' "$WORKFLOW_FILE"
grep -q 'OHCodec Surface vout is not ready; dropping frame' "$WORKFLOW_FILE"
grep -q 'OHCodec transparent OSD Surface attached (async display-size RGBA blend' "$WORKFLOW_FILE"
if grep -q 'OHCodec Surface uses deadline-gated immediate release' "$WORKFLOW_FILE"
then
    echo "ERROR: native workflow still verifies the superseded decoder-side deadline marker"
    exit 1
fi
grep -q 'invalidate_restored_native_outputs' "$ROOT_DIR/prebuild.sh"
grep -q 'rm -rf -- "$cached_vlc_dir"' "$ROOT_DIR/prebuild.sh"
grep -q 'rm -rf -- "$cached_ffmpeg_dir"' "$ROOT_DIR/prebuild.sh"
grep -q "sed -i '/\^vlc,/d'" "$ROOT_DIR/prebuild.sh"
grep -q "sed -i '/\^FFmpeg,/d'" "$ROOT_DIR/prebuild.sh"
grep -q 'patches/0013-ffmpeg-ohcodec-propagate-frame-pts.patch' "$ROOT_DIR/prebuild.sh"
grep -q 'patches/0014-ffmpeg-ohcodec-pts-fallback.patch' "$ROOT_DIR/prebuild.sh"
grep -q 'patches/0015-ffmpeg-ohcodec-bounded-output-queue.patch' "$ROOT_DIR/prebuild.sh"
grep -q 'patches/0016-ffmpeg-ohcodec-respect-output-offset.patch' "$ROOT_DIR/prebuild.sh"
grep -q 'patches/0017-ffmpeg-ohcodec-handle-p010-buffer-output.patch' "$ROOT_DIR/prebuild.sh"
grep -q 'patches/0018-ffmpeg-ohcodec-synthesize-missing-timestamps.patch' "$ROOT_DIR/prebuild.sh"
grep -q '0014-ffmpeg-ohcodec-pts-fallback.patch' "$FFMPEG_RECIPE"
grep -q '0015-ffmpeg-ohcodec-bounded-output-queue.patch' "$FFMPEG_RECIPE"
grep -q '0016-ffmpeg-ohcodec-respect-output-offset.patch' "$FFMPEG_RECIPE"
grep -q '0017-ffmpeg-ohcodec-handle-p010-buffer-output.patch' "$FFMPEG_RECIPE"
grep -q '0018-ffmpeg-ohcodec-synthesize-missing-timestamps.patch' "$FFMPEG_RECIPE"
grep -q '0030-vlc-3.0.24-ohos.patch' "$ROOT_DIR/prebuild.sh"
grep -q '0030-vlc-3.0.24-ohos.patch' "$VLC_RECIPE"
grep -q "source_commit=$VLC_COMMIT" "$VLC_RECIPE"
grep -q '"openssl_3.4.3"' "$VLC_RECIPE"

clone_with_retry() {
    local destination=$1
    shift
    local attempt
    for attempt in 1 2 3
    do
        rm -rf "$destination"
        if git clone --quiet "$@" "$destination"
        then
            return 0
        fi
        echo "Clone attempt $attempt failed: $destination" >&2
        sleep $((attempt * 5))
    done
    return 1
}

fetch_with_retry() {
    local repository=$1
    shift
    local attempt
    for attempt in 1 2 3
    do
        if git -C "$repository" fetch --quiet "$@"
        then
            return 0
        fi
        echo "Fetch attempt $attempt failed: $repository" >&2
        sleep $((attempt * 5))
    done
    return 1
}

clone_with_retry "$WORK_DIR/vlc" --depth=1 --branch "$VLC_BRANCH" "$VLC_REPO"
test "$(git -C "$WORK_DIR/vlc" rev-parse HEAD)" = "$VLC_COMMIT"

# Platform APIs are introduced by this patch; validate the final tree below.
git -C "$WORK_DIR/vlc" apply --check "$VLC_PATCH"
git -C "$WORK_DIR/vlc" apply "$VLC_PATCH"
git -C "$WORK_DIR/vlc" apply --check "$ROOT_DIR/patches/0031-vlc-ohcodec-content-adaptive-policy.patch"
git -C "$WORK_DIR/vlc" apply "$ROOT_DIR/patches/0031-vlc-ohcodec-content-adaptive-policy.patch"
git -C "$WORK_DIR/vlc" apply --check "$ROOT_DIR/patches/0032-vlc-ohaudiosuite-effects.patch"
git -C "$WORK_DIR/vlc" apply "$ROOT_DIR/patches/0032-vlc-ohaudiosuite-effects.patch"
git -C "$WORK_DIR/vlc" apply --check "$ROOT_DIR/patches/0033-vlc-ohaudio-playhead.patch"
git -C "$WORK_DIR/vlc" apply "$ROOT_DIR/patches/0033-vlc-ohaudio-playhead.patch"
git -C "$WORK_DIR/vlc" apply "$ROOT_DIR/patches/0034-vlc-av3a-vivid.patch"
git -C "$WORK_DIR/vlc" apply "$ROOT_DIR/patches/0035-vlc-ohaudio-resume-clock.patch"
git -C "$WORK_DIR/vlc" apply "$ROOT_DIR/patches/0036-vlc-ohos-playback.patch"
git -C "$WORK_DIR/vlc" apply "$ROOT_DIR/patches/0037-vlc-music-clock.patch"
cp "$ROOT_DIR/audio/ohos_audio_effects.c" "$ROOT_DIR/audio/ohos_audio_effects.h" "$WORK_DIR/vlc/modules/audio_output/"
grep -Fq 'libvlc_media_player_set_ohos_audio_effect' "$WORK_DIR/vlc/lib/libvlc.sym"
grep -Fxq 'libvlc_media_player_get_ohos_audio_effect_max_preset' "$WORK_DIR/vlc/lib/libvlc.sym"
audio_output="$WORK_DIR/vlc/modules/audio_output/audiounit_ohos.c"
if ! grep -Fq 'if (!ApplyEffects(p_aout, p_block))' "$audio_output" ||
   ! grep -Fq 'ohos_effects_feed_chunk(' "$audio_output" ||
   ! grep -Fq 'ohos_effects_select_stem(' "$audio_output" ||
   ! grep -Fq 'AudioSuite playback effect active' "$audio_output"; then
    echo "ERROR: VLC audio output is missing the streaming AudioSuite bridge" >&2
    exit 1
fi
grep -q 'AC_INIT(vlc, 3.0.24)' "$WORK_DIR/vlc/configure.ac"
grep -Fq '[PlaybackStage] receive' "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
grep -Fq '[PlaybackStage] subtitle-render' "$WORK_DIR/vlc/src/video_output/video_output.c"
grep -q 'VLC_CODEC_SUBT, AV_CODEC_ID_SUBRIP' "$WORK_DIR/vlc/modules/codec/avcodec/fourcc.c"
grep -q 'cl->b_paused ? cl->i_pause_date : mdate()' "$WORK_DIR/vlc/src/input/clock.c"
if grep -q 'send_packet EAGAIN x' "$WORK_DIR/vlc/modules/codec/avcodec/video.c"; then
    echo "ERROR: EAGAIN must not trigger a decoder flush"
    exit 1
fi
grep -q 'flushed_since_play' "$WORK_DIR/vlc/modules/audio_output/audiounit_ohos.c"
if grep -qE 'post_flush_drop = [1-9]' "$WORK_DIR/vlc/modules/codec/avcodec/video.c"; then
    echo "ERROR: valid Buffer frames must not be dropped by a fixed flush quota"
    exit 1
fi

grep -q 'AUDIO_RING_CAPACITY' \
    "$WORK_DIR/vlc/modules/audio_output/audiounit_ohos.c"
grep -q 'SetRendererWriteDataCallbackAdvanced' \
    "$WORK_DIR/vlc/modules/audio_output/audiounit_ohos.c"
grep -q 'Audio low-latency queue configured' \
    "$WORK_DIR/vlc/modules/audio_output/audiounit_ohos.c"
grep -q 'OHCodec transparent OSD Surface attached (async display-size RGBA blend' \
    "$WORK_DIR/vlc/modules/video_output/ohos/display.c"
grep -q 'static void \*OsdThread' \
    "$WORK_DIR/vlc/modules/video_output/ohos/display.c"
grep -q 'QueueOsd(vd, subpic)' \
    "$WORK_DIR/vlc/modules/video_output/ohos/display.c"
grep -q 'scale_subpictures_to_display = true' \
    "$WORK_DIR/vlc/modules/video_output/ohos/display.c"
grep -q 'vd->info.scale_subpictures_to_display ||' \
    "$WORK_DIR/vlc/src/video_output/video_output.c"
grep -q '!sys->osd_visible && !sys->osd_force_upload' \
    "$WORK_DIR/vlc/modules/video_output/ohos/display.c"
grep -Fq 'static const vlc_fourcc_t subpicture_chromas[] = { VLC_CODEC_RGBA, 0 };' \
    "$WORK_DIR/vlc/modules/video_output/ohos/display.c"
if grep -Fq 'subpicture_chromas[] = { VLC_CODEC_BGRA' \
    "$WORK_DIR/vlc/modules/video_output/ohos/display.c"
then
    echo "ERROR: OSD requests BGRA subtitle sources, which VLC 3 cannot blend onto BGRA"
    exit 1
fi
grep -q 'libvlc_media_player_set_ohos_osd_nativewindow_ptr' \
    "$WORK_DIR/vlc/lib/libvlc.sym"
grep -q 'libohos_surface_display_plugin_la_LIBADD = -lnative_window -lnative_buffer' \
    "$WORK_DIR/vlc/modules/video_output/Makefile.am"
grep -q 'av_ohcodec_release_buffer_at_time' \
    "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
grep -q 'OHCodec Surface frames use VLC vout timing' \
    "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
grep -q 'OHCodec Surface vout is not ready; dropping frame' \
    "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
grep -q 'OHCodec Buffer output enabled for VLC subtitle composition' \
    "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
grep -q 'var_InheritBool(p_dec, "avcodec-dr")' \
    "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
grep -q 'codec->id == AV_CODEC_ID_OPUS && ctx->sample_rate <= 0' \
    "$WORK_DIR/vlc/modules/codec/avcodec/audio.c"
grep -q 'p_dec->fmt_in.audio.i_channels > 0' \
    "$WORK_DIR/vlc/modules/codec/avcodec/audio.c"
grep -q 'cannot start codec (%s): %s (%d)' \
    "$WORK_DIR/vlc/modules/codec/avcodec/avcodec.c"
grep -q 'avcodec_find_decoder_by_name( "libopus" )' \
    "$WORK_DIR/vlc/modules/codec/avcodec/avcodec.c"
grep -q 'unwrapped Xiph-laced OpusHead' \
    "$WORK_DIR/vlc/modules/codec/avcodec/audio.c"
if grep -q 'VLC_TICK_FROM_MS' \
    "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
then
    echo "VLC 3.0.24 compatibility error: VLC_TICK_FROM_MS is unavailable" >&2
    exit 1
fi
grep -q 'ohos_present_surface(void \*surface_ctx' \
    "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
grep -q 'av_ohcodec_release_buffer((AVOHCodecBuffer \*)surface_ctx, 0)' \
    "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
grep -q 'picture_t \*surface_pic = decoder_NewPicture(p_dec)' \
    "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
grep -q 'ctx->pf_render(ctx->surface_ctx, now_ns)' \
    "$WORK_DIR/vlc/modules/video_output/ohos/display.c"
grep -q 'i_pts = frame->pts' \
    "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
grep -q 'p_context->pkt_timebase = AV_TIME_BASE_Q' \
    "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
if grep -qE '16666667|ohos_frame_period_ns' \
    "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
then
    echo "ERROR: VLC OHCodec presentation still contains a fixed 60 Hz cadence"
    exit 1
fi
if grep -q 'ohos_surface_deadline' \
    "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
then
    echo "ERROR: VLC OHCodec still uses the decoder-side presentation clock"
    exit 1
fi
if grep -q 'audio_buffer_t' \
    "$WORK_DIR/vlc/modules/audio_output/audiounit_ohos.c"
then
    echo "ERROR: VLC OHAudio still uses the per-block linked-list queue"
    exit 1
fi
if grep -q '\[OHOS-DBG\] frame received:' \
    "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
then
    echo "ERROR: VLC still logs every decoded video frame"
    exit 1
fi

if git -C "$WORK_DIR/vlc" grep -E \
    'ohosavcodec|OHOSAVCodec|AV_PIX_FMT_OHOSCODEC' -- \
    modules/codec/avcodec/avcodec.c modules/codec/avcodec/chroma.c \
    modules/codec/avcodec/video.c
then
    echo "ERROR: consolidated VLC patch leaves legacy OHOS FFmpeg APIs behind"
    exit 1
fi

clone_with_retry "$WORK_DIR/ffmpeg" --depth=1 --branch "$FFMPEG_TAG" "$FFMPEG_REPO"
test "$(git -C "$WORK_DIR/ffmpeg" rev-parse HEAD)" = "$FFMPEG_COMMIT"
ffmpeg_version=$(sh "$WORK_DIR/ffmpeg/ffbuild/version.sh" "$WORK_DIR/ffmpeg")
if [[ "${ffmpeg_version#n}" != "${FFMPEG_TAG#n}" ]]; then
    echo "ERROR: FFmpeg would embed '$ffmpeg_version', expected release ${FFMPEG_TAG#n}" >&2
    exit 1
fi
clone_with_retry "$WORK_DIR/ohcodec-patches" --filter=blob:none --no-checkout \
    "$OHCODEC_PATCH_REPO"
fetch_with_retry "$WORK_DIR/ohcodec-patches" --depth=1 origin "$OHCODEC_PATCH_COMMIT"
git -C "$WORK_DIR/ohcodec-patches" checkout --quiet --detach "$OHCODEC_PATCH_COMMIT"
test "$(git -C "$WORK_DIR/ohcodec-patches" rev-parse HEAD)" = "$OHCODEC_PATCH_COMMIT"

git -C "$WORK_DIR/ffmpeg" apply "$ROOT_DIR/patches/0021-ffmpeg-av3a-vivid.patch"
for patch_name in \
    0002-ffmpeg-support-OHCodec-zero-copy-decode.patch \
    0003-ffmpeg-tune-OHCodec-decoder-frame-rate.patch \
    0006-avcodec-ohcodec-auto-vrr-smart-fluency.patch \
    0007-avcodec-ohcodec-fix-buffer-ownership-and-input-splitting.patch \
    0009-avcodec-ohcodec-preserve-dovi-metadata.patch \
    0010-avcodec-ohcodec-gate-dovi-metadata-parsing.patch
do
    patch_file="$WORK_DIR/ohcodec-patches/patches/ffmpeg/$patch_name"
    git -C "$WORK_DIR/ffmpeg" apply --check "$patch_file"
    git -C "$WORK_DIR/ffmpeg" apply "$patch_file"
done

git -C "$WORK_DIR/ffmpeg" apply --check "$FFMPEG_SYSTEM_REFRESH_PATCH"
git -C "$WORK_DIR/ffmpeg" apply "$FFMPEG_SYSTEM_REFRESH_PATCH"
git -C "$WORK_DIR/ffmpeg" apply --check "$FFMPEG_STALL_DIAGNOSTICS_PATCH"
git -C "$WORK_DIR/ffmpeg" apply "$FFMPEG_STALL_DIAGNOSTICS_PATCH"
git -C "$WORK_DIR/ffmpeg" apply --check "$FFMPEG_FRAME_PTS_PATCH"
git -C "$WORK_DIR/ffmpeg" apply "$FFMPEG_FRAME_PTS_PATCH"
git -C "$WORK_DIR/ffmpeg" apply --check "$FFMPEG_PTS_FALLBACK_PATCH"
git -C "$WORK_DIR/ffmpeg" apply "$FFMPEG_PTS_FALLBACK_PATCH"
git -C "$WORK_DIR/ffmpeg" apply --check "$FFMPEG_BOUNDED_OUTPUT_PATCH"
git -C "$WORK_DIR/ffmpeg" apply "$FFMPEG_BOUNDED_OUTPUT_PATCH"
git -C "$WORK_DIR/ffmpeg" apply --check "$FFMPEG_OUTPUT_OFFSET_PATCH"
git -C "$WORK_DIR/ffmpeg" apply "$FFMPEG_OUTPUT_OFFSET_PATCH"
git -C "$WORK_DIR/ffmpeg" apply --check "$FFMPEG_P010_BUFFER_PATCH"
git -C "$WORK_DIR/ffmpeg" apply "$FFMPEG_P010_BUFFER_PATCH"
git -C "$WORK_DIR/ffmpeg" apply --check "$FFMPEG_SYNTHETIC_PTS_PATCH"
git -C "$WORK_DIR/ffmpeg" apply "$FFMPEG_SYNTHETIC_PTS_PATCH"
git -C "$WORK_DIR/ffmpeg" apply --check "$ROOT_DIR/patches/0019-ffmpeg-ohcodec-wake-for-output.patch"
git -C "$WORK_DIR/ffmpeg" apply "$ROOT_DIR/patches/0019-ffmpeg-ohcodec-wake-for-output.patch"
git -C "$WORK_DIR/ffmpeg" apply --check "$ROOT_DIR/patches/0020-ffmpeg-ohcodec-content-adaptive-policy.patch"
git -C "$WORK_DIR/ffmpeg" apply "$ROOT_DIR/patches/0020-ffmpeg-ohcodec-content-adaptive-policy.patch"
git -C "$WORK_DIR/ffmpeg" apply "$ROOT_DIR/patches/0022-ffmpeg-ohcodec-sacd-avsplus.patch"

grep -q 'ohcodec_buffer.h' "$WORK_DIR/ffmpeg/libavcodec/Makefile"
grep -q 'av_ohcodec_release_buffer_at_time' "$WORK_DIR/ffmpeg/libavcodec/ohcodec_buffer.h"
grep -q 'avcodec_ohcodec_set_playback_speed' "$WORK_DIR/ffmpeg/libavcodec/avcodec.h"
grep -q 'direct_surface' "$WORK_DIR/ffmpeg/libavutil/hwcontext_oh.h"
grep -q 'refresh-rate=system-managed' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
grep -q '\[OHCodecStall\] callback=output' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
grep -q 'best_effort_timestamp = frame->pts' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
grep -q '\[OHCodecPTS\] output timestamp fallback' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
grep -q '\[OHCodecQueue\] bounded backlog' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
grep -q 'OH_SURFACE_MAX_QUEUED_OUTPUTS 3' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
grep -q '\[OHCodecWatchdog\] consumer idle=' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
if grep -qE 'OH_SURFACE_MAX_PENDING_INPUTS|surface_input_limit' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"; then
    echo "ERROR: fixed input gate can starve OHCodec during decoder priming"
    exit 1
fi
grep -q 'p += attr->offset' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
grep -q 'Invalid OHCodec output layout' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
grep -q 'depth > 8 ? AV_PIX_FMT_P010' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
grep -q 'layout_width /= 2' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
grep -q 'pkt->pts != AV_NOPTS_VALUE ? pkt->pts : pkt->dts' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
grep -q '\[OHCodecPTS\] synthesized missing packet timestamp' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
if grep -qE 'effective_frame_rate|OH_FRAME_RETENTION_MODE_UNIFORM' \
    "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
then
    echo "ERROR: FFmpeg OHCodec uses a multiplied/fixed cadence or uniform frame dropping"
    exit 1
fi

grep -q 'MV bootstrap configured' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
grep -q 's->direct_surface_output && !fast_playback && !s->output_pts_unreliable' "$WORK_DIR/ffmpeg/libavcodec/ohdec.c"
grep -q 'avcodec_ohcodec_set_video_vrr_allowed' "$WORK_DIR/ffmpeg/libavcodec/avcodec.h"
grep -q 'libvlc_media_player_set_ohos_video_vrr_allowed' "$WORK_DIR/vlc/lib/libvlc.sym"
grep -q 'ohcodec-video-vrr-allowed' "$WORK_DIR/vlc/modules/codec/avcodec/video.c"

grep -q 'avcodec_ohcodec_set_decode_hints' "$WORK_DIR/ffmpeg/libavcodec/avcodec.h"
grep -q 'avcodec_ohcodec_set_decode_hints' "$WORK_DIR/vlc/modules/codec/avcodec/video.c"
grep -q 'int8_t bits_to_go;' "$WORK_DIR/ffmpeg/libavcodec/libcavs.c"
grep -q 'ff_sacd_demuxer' "$WORK_DIR/ffmpeg/libavformat/allformats.c"
grep -q 'SACDMTOC' "$WORK_DIR/vlc/modules/demux/avformat/demux.c"
grep -q 'ohaudio_wg_begin' "$WORK_DIR/vlc/modules/audio_output/audiounit_ohos.c"
node "$ROOT_DIR/test_codec_policy.cjs" "$WORK_DIR/ffmpeg" clang "$WORK_DIR/policy-test" "$WORK_DIR/vlc"
clang -std=gnu11 -O2 -pthread -Wall -Wextra -Werror \
    -I"$ROOT_DIR/tests/workgroup-shim" -I"$WORK_DIR/vlc/modules/audio_output" \
    "$ROOT_DIR/tests/ohaudio-workgroup.c" -o "$WORK_DIR/workgroup-test"
"$WORK_DIR/workgroup-test"
node "$ROOT_DIR/test_audio_resume.cjs" "$WORK_DIR/vlc" clang "$WORK_DIR/resume-test"
node "$ROOT_DIR/test_audio_vivid.cjs" "$WORK_DIR/vlc" clang "$WORK_DIR/vivid-test"
node "$ROOT_DIR/test_audio_effects.cjs" clang "$WORK_DIR/audio-effects-test"

echo "Native VLC/FFmpeg patch preflight passed."
