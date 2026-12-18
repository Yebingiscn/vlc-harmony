// Run the real native callback with a simulated device and an eight-slot ring.
const fs = require('node:fs');
const path = require('node:path');
const cp = require('node:child_process');
const [root, clang, dir] = process.argv.slice(2);
const source = fs.readFileSync(path.join(root, 'modules/audio_output/audiounit_ohos.c'), 'utf8');
const callback = source.match(/static int32_t WriteVivid\([\s\S]*?\n\}/)?.[0];
if (!callback) throw Error('Missing Audio Vivid callback');
fs.mkdirSync(dir, {recursive: true});
const c = path.join(dir, 'vivid.c');
const win = process.platform === 'win32';
const exe = path.resolve(dir, win ? 'vivid.exe' : 'vivid');
fs.writeFileSync(c, `
typedef unsigned char uint8_t;
typedef unsigned uint32_t;
typedef int int32_t;
typedef unsigned long long uint64_t;
typedef __SIZE_TYPE__ size_t;
typedef void OH_AudioRenderer;
#define VLC_UNUSED(x) (void)(x)
#define __MAX(a,b) ((a)>(b)?(a):(b))
#define VIVID_SLOTS 8
#define true 1
#define mdate() 20
#define RecordResumeCallback(q,short_write) ((void)0)
#define vlc_mutex_trylock(p) (*(p))
#define vlc_cond_signal(p) (++*(p))
#define vlc_mutex_unlock(p) ((void)0)
typedef struct { uint64_t layout; uint32_t pcm_bytes, metadata_bytes; float speed; } vlc_vivid_frame_t;
typedef struct { uint8_t *p_buffer; int i_length; } block_t;
typedef struct { int lock,writable,total_size,submitted_bytes,submitted_until; } audio_queue_t;
typedef struct { audio_queue_t queue; int vivid_failed,vivid_count,vivid_head; block_t *vivid_frames[8]; } aout_sys_t;
void *memcpy(void *d,const void *s,size_t n) {
    for(size_t i=0;i<n;i++) ((uint8_t*)d)[i]=((const uint8_t*)s)[i]; return d;
}
void *memset(void *d,int v,size_t n) {
    for(size_t i=0;i<n;i++) ((uint8_t*)d)[i]=v; return d;
}
${callback}
static aout_sys_t sys;
static struct { vlc_vivid_frame_t h; uint8_t data[6]; } frame={{3,4,2,1},{1,2,3,4,5,6}};
static block_t b={(uint8_t*)&frame,10};
int main(void) {
    uint8_t pcm[4], meta[4]={9,9,9,9};
    if(!WriteVivid(0,&sys,pcm,4,meta,4)) return 1;
    sys.vivid_head=7; sys.vivid_frames[7]=&b; sys.vivid_count=1;
    sys.queue.total_size=4; sys.queue.lock=1;
    if(!WriteVivid(0,&sys,pcm,4,meta,4) || sys.vivid_count!=1) return 2;
    sys.queue.lock=0;
    if(WriteVivid(0,&sys,pcm,4,meta,4)) return 3;
    if(sys.vivid_count || sys.vivid_head || sys.queue.total_size || sys.queue.submitted_bytes!=4) return 4;
    if(pcm[0]!=1 || pcm[3]!=4 || meta[0]!=5 || meta[1]!=6 || meta[2] || meta[3]) return 5;
    sys.vivid_frames[0]=&b; sys.vivid_count=1;
    if(!WriteVivid(0,&sys,pcm,4,meta,1) || !sys.vivid_failed || !sys.vivid_count) return 6;
    sys.vivid_failed=0;
    if(!WriteVivid(0,&sys,pcm,3,meta,4) || !sys.vivid_failed || !sys.vivid_count) return 7;
    return 0;
}
`);
const flags = ['-fno-builtin', '-fno-stack-protector', c];
if (win) {
    cp.execFileSync(clang, ['--target=x86_64-pc-windows-msvc', ...flags, '-c', '-o', exe+'.obj']);
    cp.execFileSync(path.join(path.dirname(clang),'lld-link.exe'),
        ['/entry:main','/subsystem:console','/nodefaultlib',exe+'.obj','/out:'+exe]);
} else {
    cp.execFileSync(clang, [...flags, '-o', exe]);
}
cp.execFileSync(exe);
console.log('PASS Audio Vivid callback, pairing, padding, ring, lock contention and invalid dimensions');
