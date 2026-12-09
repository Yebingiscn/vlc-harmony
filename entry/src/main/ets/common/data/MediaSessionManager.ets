import { avSession } from '@kit.AVSessionKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppContext } from './AppContext';
import { EmbeddedLyrics, LyricsDocument } from './EmbeddedLyrics';
import { MediaSessionLyrics } from './MediaSessionLyrics';
import { PlayState } from '../models/MediaModels';
import { image } from '@kit.ImageKit';

const LOG_DOMAIN: number = 0x0001;
const LOG_TAG: string = 'VLC';

/** 媒体会话控制回调(由 PlaybackService 注入,处理通知栏/锁屏命令)。 */
export interface MediaSessionCallbacks {
  onPlay: () => void;
  onPause: () => void;
  onStop: () => void;
  onNext: () => void;
  onPrevious: () => void;
  onSeek: (ms: number) => void;
  onSetSpeed: (speed: number) => void;
}

interface PlaybackStateUpdate {
  state: PlayState;
  position: number;
  duration: number;
  speed: number;
  updateTime: number;
}

/**
 * MediaSessionManager —— AVSession(媒体会话)封装,对应 Android MediaSessionCallback。
 * 作用:1) 后台播放时系统通过会话识别"正在播放媒体",配合 backgroundModes 不被冻结;
 *       2) 通知栏/锁屏展示媒体信息与控制按钮(用户看到的媒体通知)。
 */
export class MediaSessionManager {
  private static session: avSession.AVSession | null = null;
  private static creatingPromise: Promise<avSession.AVSession | null> | null = null;
  private static callbacks: MediaSessionCallbacks | null = null;
  private static lastStateUpdate: number = 0;
  private static lastPlaybackState: PlayState = PlayState.IDLE;
  private static playbackUpdateInFlight: boolean = false;
  private static pendingPlaybackUpdate: PlaybackStateUpdate | null = null;
  private static metadata: avSession.AVMetadata | null = null;
  private static publishedMetadata: avSession.AVMetadata | null = null;
  private static metadataDirty: boolean = false;
  private static metadataWrite: Promise<void> | null = null;
  private static artworkPath: string = '';
  private static artworkPixelMap: image.PixelMap | null = null;
  private static metadataVersion: number = 0;
  private static lyrics: LyricsDocument | null = null;
  private static lyricsPosition: number = -1;
  private static lyricLineIndex: number = -1;

  static setCallbacks(cb: MediaSessionCallbacks | null): void {
    MediaSessionManager.callbacks = cb;
  }

  /** 懒创建并激活会话(失败不阻塞播放,仅打日志)。 */
  static async ensure(): Promise<avSession.AVSession | null> {
    if (MediaSessionManager.session !== null) {
      return MediaSessionManager.session;
    }
    if (MediaSessionManager.creatingPromise !== null) {
      return MediaSessionManager.creatingPromise;
    }
    const creating: Promise<avSession.AVSession | null> = MediaSessionManager.createSession();
    MediaSessionManager.creatingPromise = creating;
    try {
      return await creating;
    } finally {
      MediaSessionManager.creatingPromise = null;
    }
  }

  private static async createSession(): Promise<avSession.AVSession | null> {
    try {
      if (!AppContext.isReady()) {
        return null;
      }
      const session: avSession.AVSession = await avSession.createAVSession(AppContext.get(), 'VLC Audio', 'audio');
      session.on('play', () => {
        MediaSessionManager.callbacks?.onPlay();
      });
      session.on('pause', () => {
        MediaSessionManager.callbacks?.onPause();
      });
      session.on('stop', () => {
        MediaSessionManager.callbacks?.onStop();
      });
      session.on('playNext', () => {
        MediaSessionManager.callbacks?.onNext();
      });
      session.on('playPrevious', () => {
        MediaSessionManager.callbacks?.onPrevious();
      });
      session.on('seek', (time: number) => {
        MediaSessionManager.callbacks?.onSeek(time);
      });
      session.on('setSpeed', (speed: number) => {
        MediaSessionManager.callbacks?.onSetSpeed(speed);
      });
      await session.activate();
      MediaSessionManager.session = session;
      hilog.info(LOG_DOMAIN, LOG_TAG, '[VLC] AVSession created & activated');
    } catch (e) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, '[VLC] AVSession create failed: %{public}s',
        (e as Error).message ?? String(e));
    }
    return MediaSessionManager.session;
  }

  /** 切歌时先发布基础信息，歌词读取完成后再补报。 */
  static updateMetadata(title: string, artist: string, duration: number, artworkPath: string,
    album: string, lyricsUri: string): Promise<void> {
    const metadata: avSession.AVMetadata = {
      assetId: `vlc-media-${++MediaSessionManager.metadataVersion}`,
      title: title,
      artist: artist,
      album: album,
      duration: duration,
      lyric: '',
      singleLyricText: '',
    };
    MediaSessionManager.metadata = metadata;
    MediaSessionManager.artworkPath = artworkPath;
    MediaSessionManager.lyrics = null;
    MediaSessionManager.lyricsPosition = 0;
    MediaSessionManager.lyricLineIndex = -1;
    if (lyricsUri.length > 0) {
      void MediaSessionManager.loadLyrics(lyricsUri, metadata);
    }
    return MediaSessionManager.queueMetadataWrite();
  }

  private static async loadLyrics(uri: string, metadata: avSession.AVMetadata): Promise<void> {
    try {
      const document: LyricsDocument = await EmbeddedLyrics.load(uri);
      if (metadata !== MediaSessionManager.metadata || !document.timed) {
        return;
      }
      metadata.lyric = MediaSessionLyrics.toLrc(document);
      MediaSessionManager.lyrics = document;
      MediaSessionManager.updateLyricsPosition(MediaSessionManager.lyricsPosition);
      void MediaSessionManager.queueMetadataWrite();
    } catch (e) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, '[VLC] AVSession lyrics preparation failed: %{public}s',
        (e as Error).message ?? String(e));
    }
  }

  static updateLyricsPosition(position: number): void {
    MediaSessionManager.lyricsPosition = position;
    const metadata: avSession.AVMetadata | null = MediaSessionManager.metadata;
    const lyrics: LyricsDocument | null = MediaSessionManager.lyrics;
    if (metadata === null || lyrics === null) {
      return;
    }
    const index: number = position < 0 ? -1 : EmbeddedLyrics.activeLine(lyrics, position);
    if (index === MediaSessionManager.lyricLineIndex) {
      return;
    }
    MediaSessionManager.lyricLineIndex = index;
    const text: string = index < 0 ? '' : MediaSessionLyrics.singleLine(lyrics.lines[index].text);
    if (text !== metadata.singleLyricText) {
      metadata.singleLyricText = text;
      void MediaSessionManager.queueMetadataWrite();
    }
  }

  /** 播控中心进度条依赖 metadata.duration。 */
  static updateMetadataDuration(duration: number): void {
    const metadata: avSession.AVMetadata | null = MediaSessionManager.metadata;
    if (metadata !== null && duration > 0 && metadata.duration !== duration) {
      metadata.duration = duration;
      void MediaSessionManager.queueMetadataWrite();
    }
  }

  private static queueMetadataWrite(): Promise<void> {
    MediaSessionManager.metadataDirty = true;
    if (MediaSessionManager.metadataWrite === null) {
      MediaSessionManager.metadataWrite = Promise.resolve().then(() => MediaSessionManager.flushMetadata());
    }
    return MediaSessionManager.metadataWrite;
  }

  /** 合并等待中的更新，后续歌词行只发送变化的字段。 */
  private static async flushMetadata(): Promise<void> {
    try {
      while (MediaSessionManager.metadataDirty) {
        MediaSessionManager.metadataDirty = false;
        const current: avSession.AVMetadata | null = MediaSessionManager.metadata;
        if (current === null) {
          continue;
        }
        const s: avSession.AVSession | null = MediaSessionManager.session ?? await MediaSessionManager.ensure();
        if (s === null || s !== MediaSessionManager.session || current !== MediaSessionManager.metadata) {
          continue;
        }
        await MediaSessionManager.publishMetadata(s, current);
      }
    } finally {
      MediaSessionManager.metadataWrite = null;
    }
  }

  private static async publishMetadata(s: avSession.AVSession, current: avSession.AVMetadata): Promise<void> {
    const previous: avSession.AVMetadata | null = MediaSessionManager.publishedMetadata;
    const trackChanged: boolean = previous?.assetId !== current.assetId;
    let nextImage: image.PixelMap | null = null;
    try {
      if (trackChanged) {
        nextImage = await MediaSessionManager.loadArtwork(MediaSessionManager.artworkPath);
        if (s !== MediaSessionManager.session || current !== MediaSessionManager.metadata) {
          return;
        }
      }
      const latest: avSession.AVMetadata = {
        assetId: current.assetId,
        duration: current.duration,
        lyric: current.lyric,
        singleLyricText: current.singleLyricText,
      };
      const update: avSession.AVMetadata = { assetId: current.assetId };
      if (trackChanged) {
        update.title = current.title;
        update.artist = current.artist;
        update.album = current.album;
        if (nextImage !== null) {
          update.mediaImage = nextImage;
        }
      }
      if (trackChanged || latest.duration !== previous?.duration) {
        update.duration = latest.duration;
      }
      if (trackChanged || latest.lyric !== previous?.lyric) {
        update.lyric = latest.lyric;
      }
      if (trackChanged || latest.singleLyricText !== previous?.singleLyricText) {
        update.singleLyricText = latest.singleLyricText;
      }
      if (!trackChanged && update.duration === undefined && update.lyric === undefined &&
        update.singleLyricText === undefined) {
        return;
      }
      await s.setAVMetadata(update);
      if (s === MediaSessionManager.session) {
        MediaSessionManager.publishedMetadata = latest;
        if (trackChanged) {
          MediaSessionManager.releaseArtwork();
          MediaSessionManager.artworkPixelMap = nextImage;
          nextImage = null;
        }
      }
    } catch (e) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, '[VLC] AVSession setAVMetadata failed: %{public}s',
        (e as Error).message ?? String(e));
    } finally {
      nextImage?.release();
    }
  }

  /**
   * 更新播放状态。播放中只需低频校准位置，AVSession 会根据 updateTime 和 speed
   * 自行推算进度；同时将并发请求合并为最后一次，避免 IPC 超时反过来干扰解码线程。
   */
  static async updatePlaybackState(state: PlayState, position: number, duration: number, speed: number): Promise<void> {
    if (state === PlayState.STOPPED || state === PlayState.ERROR) {
      MediaSessionManager.updateLyricsPosition(-1);
    }
    const now: number = Date.now();
    const stateChanged: boolean = state !== MediaSessionManager.lastPlaybackState;
    if (!stateChanged && state === PlayState.PLAYING && now - MediaSessionManager.lastStateUpdate < 5000) {
      return;
    }
    MediaSessionManager.pendingPlaybackUpdate = {
      state: state,
      position: position,
      duration: duration,
      speed: speed,
      updateTime: now,
    };
    if (MediaSessionManager.playbackUpdateInFlight) {
      return;
    }
    MediaSessionManager.playbackUpdateInFlight = true;
    try {
      while (MediaSessionManager.pendingPlaybackUpdate !== null) {
        const update: PlaybackStateUpdate = MediaSessionManager.pendingPlaybackUpdate;
        MediaSessionManager.pendingPlaybackUpdate = null;
        const s: avSession.AVSession | null = MediaSessionManager.session ?? await MediaSessionManager.ensure();
        if (s === null) {
          continue;
        }
        const ps: avSession.AVPlaybackState = {
          state: MediaSessionManager.toAVState(update.state),
          position: { elapsedTime: update.position, updateTime: update.updateTime },
          duration: update.duration,
          speed: update.speed,
        };
        try {
          await s.setAVPlaybackState(ps);
          MediaSessionManager.lastStateUpdate = update.updateTime;
          MediaSessionManager.lastPlaybackState = update.state;
        } catch (e) {
          hilog.warn(LOG_DOMAIN, LOG_TAG, '[VLC] AVSession setAVPlaybackState failed: %{public}s',
            (e as Error).message ?? String(e));
        }
      }
    } finally {
      MediaSessionManager.playbackUpdateInFlight = false;
    }
  }

  /** 销毁会话(播放服务 release 时调用)。 */
  static async release(): Promise<void> {
    const s: avSession.AVSession | null = MediaSessionManager.session;
    MediaSessionManager.session = null;
    MediaSessionManager.creatingPromise = null;
    MediaSessionManager.callbacks = null;
    MediaSessionManager.pendingPlaybackUpdate = null;
    MediaSessionManager.playbackUpdateInFlight = false;
    MediaSessionManager.lastStateUpdate = 0;
    MediaSessionManager.lastPlaybackState = PlayState.IDLE;
    MediaSessionManager.metadata = null;
    MediaSessionManager.publishedMetadata = null;
    MediaSessionManager.metadataDirty = false;
    MediaSessionManager.lyrics = null;
    MediaSessionManager.lyricsPosition = -1;
    MediaSessionManager.lyricLineIndex = -1;
    MediaSessionManager.releaseArtwork();
    if (s === null) {
      return;
    }
    try {
      s.off('play');
      s.off('pause');
      s.off('stop');
      s.off('playNext');
      s.off('playPrevious');
      s.off('seek');
      s.off('setSpeed');
      await s.deactivate();
      await s.destroy();
      hilog.info(LOG_DOMAIN, LOG_TAG, '[VLC] AVSession released');
    } catch (e) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, '[VLC] AVSession release failed: %{public}s',
        (e as Error).message ?? String(e));
    }
  }

  private static toAVState(state: PlayState): avSession.PlaybackState {
    switch (state) {
      case PlayState.PLAYING:
        return avSession.PlaybackState.PLAYBACK_STATE_PLAY;
      case PlayState.PAUSED:
        return avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
      case PlayState.STOPPED:
        return avSession.PlaybackState.PLAYBACK_STATE_STOP;
      case PlayState.ERROR:
        return avSession.PlaybackState.PLAYBACK_STATE_ERROR;
      case PlayState.PREPARED:
        return avSession.PlaybackState.PLAYBACK_STATE_PREPARE;
      case PlayState.IDLE:
      default:
        return avSession.PlaybackState.PLAYBACK_STATE_IDLE;
    }
  }

  /** SweetVideo also decodes the local cover into PixelMap before assigning AVMetadata.mediaImage. */
  private static async loadArtwork(artworkPath: string): Promise<image.PixelMap | null> {
    if (artworkPath.length > 0) {
      let source: image.ImageSource | null = null;
      try {
        // Image 组件接受 file:// URL，ImageSource 则需要沙箱文件路径。
        const localPath: string = artworkPath.startsWith('file://') ? artworkPath.slice(7) : artworkPath;
        source = image.createImageSource(localPath);
        if (!source) {
          throw new Error('Cannot create artwork ImageSource');
        }
        return await source.createPixelMap({
          desiredSize: { width: 512, height: 512 },
          desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        });
      } catch (e) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, '[VLC] AVSession artwork decode failed path=%{public}s err=%{public}s',
          artworkPath, (e as Error).message ?? String(e));
      } finally {
        try {
          source?.release();
        } catch (_e) {
          // ignore already released source
        }
      }
    }
    let defaultSource: image.ImageSource | null = null;
    try {
      const content: Uint8Array = AppContext.get().resourceManager.getMediaContentSync($r('app.media.Layer1').id);
      defaultSource = image.createImageSource(content.buffer);
      if (!defaultSource) {
        throw new Error('Cannot create default artwork ImageSource');
      }
      return await defaultSource.createPixelMap({
        desiredSize: { width: 512, height: 512 },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
      });
    } catch (e) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, '[VLC] AVSession default artwork decode failed: %{public}s',
        (e as Error).message ?? String(e));
      return null;
    } finally {
      try {
        defaultSource?.release();
      } catch (_e) {
        // ignore already released source
      }
    }
  }

  private static releaseArtwork(): void {
    try {
      MediaSessionManager.artworkPixelMap?.release();
    } catch (_e) {
      // ignore already released image
    }
    MediaSessionManager.artworkPixelMap = null;
  }
}
