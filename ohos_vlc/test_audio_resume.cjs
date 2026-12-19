// Execute the patched VLC clock, pause and delay paths with a scripted OHAudio device.
const fs = require('node:fs');
const path = require('node:path');
const cp = require('node:child_process');
const [root, clang, dir] = process.argv.slice(2);
const src = fs.readFileSync(path.join(root, 'modules/audio_output/audiounit_ohos.c'), 'utf8').replaceAll('\r', '');
function section(begin, end, source = src) {
    const i = source.indexOf(begin);
    const j = source.indexOf(end, i);
    if (i < 0 || j < 0) throw Error('Missing OHAudio section ' + begin);
    return source.slice(i, j);
}
fs.mkdirSync(dir, {recursive: true});
const syncSource = fs.readFileSync(path.join(root, 'src/audio_output/dec.c'), 'utf8');
const c = path.join(dir, 'resume.c');
const win = process.platform === 'win32';
const exe = path.resolve(dir, win ? 'resume.exe' : 'resume');
fs.writeFileSync(c, `
#ifdef _WIN32
int _fltused = 0; /* Standalone harness links without the MSVC runtime. */
#endif
typedef __SIZE_TYPE__ size_t;
typedef unsigned char uint8_t;
typedef unsigned long long uint64_t;
typedef long long int64_t, vlc_tick_t;
typedef int vlc_mutex_t, vlc_cond_t, OH_AudioStream_Result;
typedef _Bool bool;
#define true 1
#define false 0
#define VLC_EGENERIC (-1)
#define VLC_SUCCESS 0
#define AUDIOSTREAM_SUCCESS 0
#define CLOCK_FREQ 1000000LL
#define VLC_TICK_FROM_MS(x) ((x)*1000LL)
#define VLC_UNUSED(x) (void)(x)
#define unlikely(x) (x)
#define __MAX(a,b) ((a)>(b)?(a):(b))
#define __MIN(a,b) ((a)<(b)?(a):(b))
#define msg_Dbg(...)
#define msg_Err(...)
#define msg_Warn(...)
#define vlc_mutex_lock(p)
#define vlc_mutex_unlock(p)
#define vlc_timer_schedule(...)
#define ohos_effects_pending(s) 0
#define update_delay_statistics(...)
#define log_delay_debug_info(...)
#define vlc_tick_from_samples(n,r) ((n)*CLOCK_FREQ/(r))
${section('#define AUDIO_CLOCK_POLL_MS', '#define RENDERER_STALL_TIMEOUT')}
${section('// Audio data queue structure', '// delay statistics structure')}
typedef struct {
    audio_queue_t queue;
    unsigned sample_rate;
    int p_renderer, clock_timer, is_initialized, is_playing, vivid, slow_poll, music, suite_preset;
    float vivid_speed;
    vlc_tick_t estimated_hardware_latency, last_write_time;
    vlc_tick_t trace_next, trace_expected;
} aout_sys_t;
typedef struct { aout_sys_t *sys; } audio_output_t;
static aout_sys_t sys;
static audio_output_t out = {&sys};
static int64_t now_us, pos, sample_us;
static int start_error, pause_error, restart, change_epoch;
#define mdate() now_us
#define OH_AudioRenderer_Pause(r) pause_error
#define OH_AudioRenderer_Start(r) start_error
#define aout_RestartRequest(a,mode) (++restart)
static int OH_AudioRenderer_GetAudioTimestampInfo(int r, int64_t *p, int64_t *ts) {
    if (change_epoch) sys.queue.clock_epoch++;
    *p = pos;
    *ts = sample_us * 1000;
    return 0;
}
${section('static bool MusicClock(', 'static void StartRendererClock(')}
${section('static bool RendererClockDelay(', 'static void ResetEffects(')}
${section('static void RecordResumeCallback(', 'static bool audio_queue_push(')}
${section('static void Pause(', 'static void Flush(')}
${section('static int TimeGet(', 'static int Open(')}
#define CHECK(x) do { if (!(x)) return __LINE__; } while (0)
static struct {
    struct { int discontinuity, last_input_rate; vlc_tick_t rate_drain_until; } sync;
    struct { int i_format; } mixer_format;
} state, *owner = &state;
static vlc_tick_t queued;
static int corrections;
#define VLC_CODEC_VIVID 7
#define aout_OutputTimeGet(a,d) ((*(d) = queued), queued < 0)
#define aout_StopResampling(a) ((void)0)
#define aout_DecSynchronize(a,p,r) (++corrections)
#ifndef __MIN
#define __MIN(x,y) ((x)<(y)?(x):(y))
#endif
static void change_rate(int input_rate) {
    ${section('/* PCM already queued', '/* Output */', syncSource)}
}
int main(void) {
    now_us = 1000000;
    change_rate(1000);
    queued = 120000;
    change_rate(500);
    CHECK(corrections == 1 && owner->sync.rate_drain_until == 1120000);
    now_us += 120000;
    change_rate(500);
    CHECK(corrections == 2);
    queued = 900000;
    change_rate(1000);
    CHECK(owner->sync.rate_drain_until == now_us + CLOCK_FREQ / 2);
    queued = -1;
    change_rate(750);
    CHECK(corrections == 3 && !owner->sync.rate_drain_until);
    queued = 90000;
    owner->mixer_format.i_format = VLC_CODEC_VIVID;
    change_rate(500);
    CHECK(corrections == 4);
    owner->mixer_format.i_format = 0;
    owner->sync.discontinuity = 1;
    change_rate(1000);
    CHECK(corrections == 5);
    audio_queue_t *q = &sys.queue;
    vlc_tick_t delay;
    now_us = 1000000;
    sys.p_renderer = sys.clock_timer = sys.is_initialized = sys.is_playing = 1;
    sys.sample_rate = 48000;
    sys.estimated_hardware_latency = 30000;
    q->bytes_per_second = 192000;
    q->total_size = 48000;
    q->submitted_bytes = 60000 * 4;
    SetRendererClockRunning(&sys, CLOCK_INITIAL_START);
    CHECK(TimeGet(&out, &delay) == 0 && delay == 280000);
    pos = 48000;
    sample_us = now_us;
    SampleRendererClock(&out);
    CHECK(TimeGet(&out, &delay) == 0 && delay == 500000);
    Pause(&out, true, 0);
    now_us += 600000000;
    Pause(&out, false, 0);
    CHECK(sys.is_playing && q->clock_sampling && q->total_size == 48000);
    CHECK(TimeGet(&out, &delay) == VLC_EGENERIC);
    pos = 49000;
    SampleRendererClock(&out); /* Timestamp from before pause. */
    CHECK(!q->clock_timestamp);
    sample_us = now_us;
    pos = 48000;
    SampleRendererClock(&out); /* Frozen playhead. */
    CHECK(!q->clock_timestamp);
    pos = 1;
    SampleRendererClock(&out); /* Transient backwards position. */
    CHECK(!q->clock_timestamp && q->submitted_bytes == 240000);
    pos = 49920;
    now_us += 40000;
    sample_us = now_us;
    change_epoch = 1;
    SampleRendererClock(&out);
    CHECK(!q->clock_timestamp);
    change_epoch = 0;
    SampleRendererClock(&out);
    CHECK(TimeGet(&out, &delay) == VLC_EGENERIC && q->clock_position == 48000);
    RecordResumeCallback(q, false);
    pos = 50000;
    SampleRendererClock(&out); /* Same timestamp, larger position. */
    CHECK(!q->clock_timestamp);
    now_us += 40000;
    sample_us = now_us;
    pos = 49000;
    SampleRendererClock(&out); /* Regresses but still exceeds the pre-pause poll. */
    CHECK(!q->clock_timestamp);
    sample_us = ++now_us;
    pos = 49920;
    SampleRendererClock(&out); /* Rebound to the first sample is not progress. */
    CHECK(TimeGet(&out, &delay) == VLC_EGENERIC);
    RecordResumeCallback(q, true);
    CHECK(q->max_callback_gap == 40001 && q->short_writes == 1);
    now_us += 40000;
    sample_us = now_us;
    pos = 51840;
    SampleRendererClock(&out);
    CHECK(TimeGet(&out, &delay) == 0 && delay == 420000 && !q->clock_wait_until);
    CHECK(sys.trace_expected == now_us + delay);
    now_us = q->resume_at + CLOCK_FREQ;
    TimeGet(&out, &delay);
    CHECK(!q->resume_at && !sys.trace_expected);
    sys.music = 1;
    sample_us = now_us;
    pos = 52800;
    SampleRendererClock(&out);
    TimeGet(&out, &delay);
    CHECK(sys.slow_poll);
    sys.suite_preset = 1;
    TimeGet(&out, &delay);
    CHECK(!sys.slow_poll);
    sys.suite_preset = sys.music = 0;
    Pause(&out, true, 0);
    Pause(&out, false, 0);
    sample_us = now_us;
    pos = 53000;
    SampleRendererClock(&out);
    CHECK(!q->clock_timestamp && !q->short_writes);
    Pause(&out, true, 0);
    Pause(&out, false, 0);
    now_us += 1000;
    sample_us = now_us;
    pos = 54000;
    SampleRendererClock(&out);
    CHECK(TimeGet(&out, &delay) == VLC_EGENERIC);
    now_us += 40000;
    sample_us = now_us;
    pos = 55920;
    SampleRendererClock(&out);
    CHECK(!q->clock_wait_until && q->clock_position == 55920);
    Pause(&out, true, 0);
    Pause(&out, false, 0);
    now_us = q->clock_wait_until - 1;
    CHECK(TimeGet(&out, &delay) == VLC_EGENERIC);
    now_us++;
    CHECK(TimeGet(&out, &delay) == 0 && delay == 280000);
    ResetRendererClock(&sys, true);
    CHECK(!q->submitted_bytes && TimeGet(&out, &delay) == VLC_EGENERIC);
    q->submitted_bytes = 4800 * 4;
    sample_us = now_us;
    pos = 960;
    SampleRendererClock(&out);
    CHECK(!q->resume_at && !q->clock_wait_until && q->clock_position == 960);
    /* Screen-off track change: 192 kHz stereo float PCM, delayed playhead. */
    sys.music = 1;
    sys.sample_rate = 192000;
    q->bytes_per_second = 192000 * 8;
    q->total_size = 0;
    ResetRendererClock(&sys, false);
    SetRendererClockRunning(&sys, CLOCK_INITIAL_START);
    CHECK(TimeGet(&out, &delay) == VLC_EGENERIC);
    ResetRendererClock(&sys, true);
    q->submitted_bytes = 192000 * 8;
    now_us += 668000;
    sample_us = now_us;
    pos = 0;
    SampleRendererClock(&out);
    CHECK(TimeGet(&out, &delay) == VLC_EGENERIC);
    pos = 120000;
    SampleRendererClock(&out);
    CHECK(TimeGet(&out, &delay) == VLC_EGENERIC);
    sample_us = now_us += 40000;
    pos += 7680;
    SampleRendererClock(&out);
    CHECK(TimeGet(&out, &delay) == 0 && delay == 335000);
    now_us += 1200000;
    q->submitted_bytes += 230400 * 8;
    CHECK(TimeGet(&out, &delay) == 0 && delay == 335000);
    pos = 123;
    sample_us = now_us;
    SampleRendererClock(&out);
    CHECK(q->clock_position == 127680 && q->submitted_bytes == 422400 * 8);
    now_us += 900000;
    q->submitted_until = now_us;
    CHECK(TimeGet(&out, &delay) == 0 && delay == 250000);
    now_us += 300000;
    CHECK(TimeGet(&out, &delay) == 0 && delay == 30000);
    ResetRendererClock(&sys, true);
    now_us += CLOCK_FREQ;
    q->submitted_bytes = 19200 * 8;
    q->submitted_until = now_us;
    CHECK(TimeGet(&out, &delay) == 0 && delay == 100000);
    sys.music = 0;
    pause_error = 1;
    Pause(&out, true, 0);
    CHECK(sys.is_playing && q->clock_sampling);
    pause_error = 0;
    Pause(&out, true, 0);
    start_error = 1;
    Pause(&out, false, 0);
    CHECK(!sys.is_playing && !q->clock_sampling && restart == 1);
    return 0;
}
`);
const flags = ['-fno-builtin', '-fno-stack-protector', c];
if (win) {
    cp.execFileSync(clang, ['--target=x86_64-pc-windows-msvc', ...flags, '-c', '-o', exe+'.obj']);
    cp.execFileSync(path.join(path.dirname(clang), 'lld-link.exe'),
        ['/entry:main', '/subsystem:console', '/nodefaultlib', exe+'.obj', '/out:'+exe]);
} else {
    cp.execFileSync(clang, [...flags, '-o', exe]);
}
cp.execFileSync(exe);
console.log('PASS PCM rate transitions, OHAudio resume clock, stale samples, queue preservation, timeout, flush and renderer errors');
