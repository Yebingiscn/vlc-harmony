import { libvlcCreate, libvlcCreateAsync, libvlcRelease, setPlaybackDiagnostics } from 'libvlcnapi.so';
import { VLCObject } from './VLCObject';

// 排查播放卡顿时设为 true；发布时改为 false。
// 只需重新打 HAP，不需要重新构建 VLC/FFmpeg 原生库。
// VLC log debug 开关
const ENABLE_PLAYBACK_DIAGNOSTICS: boolean = true;

/**
 * LibVLC —— 对齐 org.videolan.libvlc.LibVLC。
 */
export class LibVLC extends VLCObject {
  constructor(options?: string[], handle?: number) {
    super(handle ?? LibVLC.createHandle(options));
  }

  private static createHandle(options?: string[]): number {
    setPlaybackDiagnostics(ENABLE_PLAYBACK_DIAGNOSTICS);
    return libvlcCreate(options);
  }

  static async createAsync(options: string[]): Promise<LibVLC> {
    setPlaybackDiagnostics(ENABLE_PLAYBACK_DIAGNOSTICS);
    const handle: number = await libvlcCreateAsync(options);
    return new LibVLC(undefined, handle);
  }

  protected onNativeRelease(): void {
    if (this.handle !== 0) {
      libvlcRelease(this.handle);
    }
  }
}
