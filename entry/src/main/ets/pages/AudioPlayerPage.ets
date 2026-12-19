import { AppContext } from '../common/data/AppContext';
import { UiFeedback } from '../common/utils/UiFeedback';
import { BOTTOM_SHEET_TOP_CORNERS, NATIVE_BOTTOM_SHEET_RADIUS } from '../common/constants/BottomSheetStyle';
import { PlaybackListener, PlaybackMode, PlaybackService, PlaybackState } from '../common/data/PlaybackService';
import { PlaybackHistory } from '../common/data/PlaybackHistory';
import { AudioPlayerRoute, NavController } from '../common/data/NavController';
import { AudioPlayerDismissDrag } from '../common/data/AudioPlayerDismissDrag';
import { curves } from '@kit.ArkUI';
import { AudioBrowserRequest } from '../common/data/AudioBrowserRequest';
import { formatDuration, PlayState, Track } from '../common/models/MediaModels';
import { PlaybackSpeedAction, PlaybackSpeedDialog } from './PlaybackSpeedDialog';
import { AudioEffectsDialog } from './AudioEffectsDialog';
import { AudioInfoDialog, AudioInfoParams } from './AudioInfoDialog';
import { EmbeddedLyrics, LyricLine, LyricsDocument } from '../common/data/EmbeddedLyrics';

import { SleepTimerDialog } from './SleepTimerDialog';
import { JumpToTimeDialog } from './JumpToTimeDialog';
import { BookmarkDialog } from './BookmarkDialog';
import { BookMark } from '../common/models/BookmarkModels';
import { AddToPlaylistAction, AddToPlaylistDialog } from './AddToPlaylistDialog';
import { MediaLibrary } from '../common/data/MediaLibrary';
import { fileIo as fs } from '@kit.CoreFileKit';
import { PlayerModeButton } from '../common/components/PlayerModeButton';
import { PlayerControlButton } from '../common/components/PlayerControlButton';
import { PlayerQueuePanel } from '../common/components/PlayerQueuePanel';
import {
  buildPlayerAdvancedOptions,
  PlayerAdvancedOptionId,
  PlayerAdvancedOptions,
} from '../common/components/PlayerAdvancedOptions';

// 新增的详情控件随后渐入，共享封面/标题/歌手/当前歌词/播放按钮单独做几何转场。
const AUDIO_DETAIL_TRANSITION: TransitionEffect = TransitionEffect.asymmetric(
  TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 16 }))
    .animation({ duration: 240, delay: 80, curve: Curve.EaseOut }),
  TransitionEffect.OPACITY.animation({ duration: 140, curve: Curve.EaseIn })
);

const AUDIO_LIST_SURFACE_TRANSITION: TransitionEffect = TransitionEffect.asymmetric(
  TransitionEffect.OPACITY, TransitionEffect.IDENTITY
);
const AUDIO_MORE_BUTTON_SIZE: number = 40;

/**
 * AudioPlayerPage —— 音频播放详情页。
 * 封面 + 曲目标题/艺术家 + 时间轴 + 控制按钮。
 * 绑定 PlaybackService 事件驱动。
 */
@ObservedV2
class AudioPlayerViewModel implements PlaybackListener {
  @Trace uri: string = '';
  @Trace waitingForUri: string = '';
  @Trace state: PlayState = PlayState.IDLE;
  @Trace duration: number = 0;
  @Trace position: number = 0;
  @Trace sliderPreview: number = -1;
  private dragUri: string = '';

  sliderTime(): number {
    return this.sliderPreview >= 0 ? this.sliderPreview : this.position;
  }

  cancelDrag(): void {
    this.dragUri = '';
    this.sliderPreview = PlaybackService.getInstance().getAudioSeekTarget();
  }

  changeSlider(value: number, mode: SliderChangeMode): void {
    const service = PlaybackService.getInstance();
    if (this.duration <= 0 || this.locked || this.uri !== service.getCurrent()?.uri) {
      this.cancelDrag();
      return;
    }
    if (mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving) {
      if (!this.dragUri) {
        service.cancelAudioSeek();
        this.dragUri = this.uri;
      }
      if (this.dragUri === this.uri) {
        this.sliderPreview = Math.floor(value);
      }
      return;
    }
    if (this.dragUri && this.dragUri !== this.uri) {
      this.cancelDrag();
      return;
    }
    this.dragUri = '';
    service.seekAudioSlider(value);
  }
  @Trace title: string = '';
  @Trace artist: string = '';
  @Trace artworkPath: string = '';
  @Trace playbackMode: PlaybackMode = PlaybackMode.Sequence;
  @Trace speed: number = 1.0;
  @Trace globalSpeedEnabled: boolean = false;
  @Trace locked: boolean = false;
  /** A-B 循环回调：到 B 点时跳回 A。由 Page 层注入。 */
  onAbLoopCheck: ((position: number) => void) | null = null;
  onProgress: (() => void) | null = null;
  private playbackRequest: Promise<void> | null = null;
  private lastRecordedUri: string = '';

  attach(request: Promise<void> | null): void {
    this.playbackRequest = request;
    PlaybackService.addListener(this);
    this.onChange(PlaybackService.snapshot());
    if (request !== null && this.waitingForUri.length > 0) {
      // 页面出现前可能已经跳过了请求的曲目；请求结束后直接接管当前播放状态。
      const syncCurrent = (): void => {
        if (this.playbackRequest === request && this.waitingForUri.length > 0) {
          this.waitingForUri = '';
          this.onChange(PlaybackService.snapshot());
        }
      };
      void request.then(syncCurrent, syncCurrent);
    }
  }

  detach(): void {
    this.playbackRequest = null;
    PlaybackService.removeListener(this);
  }

  onChange(s: PlaybackState): void {
    const cur = PlaybackService.getCurrent();
    const uri: string = cur?.uri ?? '';
    // 队列准备期间保留点击时的封面和标题，避免上一首覆盖转场首帧。
    if (this.waitingForUri.length > 0 && uri !== this.waitingForUri) {
      return;
    }
    this.waitingForUri = '';
    if (s.state === PlayState.PLAYING && s.title.length > 0 && uri.length > 0 && uri !== this.lastRecordedUri) {
      this.lastRecordedUri = uri;
      void PlaybackHistory.record(uri, s.title, s.duration, s.artworkPath,
        cur?.artistName ?? '', cur?.albumName ?? '', 'audio');
    }
    if (!AppContext.isForeground) {
      if (uri === this.uri && PlaybackService.getInstance().getAudioSeekTarget() < 0) {
        this.onAbLoopCheck?.(s.position);
      }
      return;
    }
    this.uri = uri;
    this.state = s.state;
    this.duration = s.duration;
    this.position = s.position;
    if (!this.dragUri || this.dragUri !== uri) {
      this.sliderPreview = PlaybackService.getInstance().getAudioSeekTarget();
    }
    this.title = s.title;
    this.artist = s.artist.length > 0 ? s.artist : (cur?.artistName ?? '');
    this.artworkPath = s.artworkPath;
    this.playbackMode = s.mode;
    this.speed = s.speed;
    this.globalSpeedEnabled = s.globalSpeedEnabled;
    this.onProgress?.();
    if (this.sliderPreview < 0) {
      this.onAbLoopCheck?.(s.position);
    }
  }

  toggleLock(): void {
    this.locked = !this.locked;
  }
}

@ComponentV2
export struct AudioPlayerPage {
  @Param fromMiniPlayer: boolean = false;
  @Param sourceRoute: AudioPlayerRoute | null = null;
  @Param viewportWidth: number = 0;
  @Param viewportHeight: number = 0;
  @Local vm: AudioPlayerViewModel = new AudioPlayerViewModel();
  @Local showLyrics: boolean = false;
  @Local lyrics: LyricsDocument = new LyricsDocument();
  @Local lyricsLoading: boolean = false;
  @Local lyricIndex: number = -1;
  @Local closing: boolean = false;
  @Local artworkBackdropVisible: boolean = true;
  @Local dismissOffset: number = 0;
  @Local dismissDragging: boolean = false;
  @Local advancedOptionsOpen: boolean = false;
  @Local queueOpen: boolean = false;
  @Local bookmarkOpen: boolean = false;
  @Local speedOpen: boolean = false;
  @Local audioEffectsOpen: boolean = false;
  @Local sleepOpen: boolean = false;
  @Local jumpOpen: boolean = false;
  @Local savePlaylistOpen: boolean = false;
  @Local infoOpen: boolean = false;
  /** 信息弹窗打开时的一次性数据快照(打开时组装,避免每帧轮询做媒体库反查)。 */
  @Local infoParams: AudioInfoParams = new AudioInfoParams();
  // 书签
  @Local bookmarks: BookMark[] = [];
  // A-B 循环
  @Local abPointA: number = -1;
  @Local abPointB: number = -1;
  @Local abActive: boolean = false;
  private lyricUri: string = '';
  private snapLyricsOnReturn: boolean = false;
  private lyricVersion: number = 0;
  private lyricScroller: Scroller = new Scroller();
  private contentSwiper: SwiperController = new SwiperController();
  private lastLyricsTouch: number = 0;
  private closingLayoutCallback: (() => void) | null = null;
  private closingLayoutTimer: number = -1;
  private pendingAdvancedAction: PlayerAdvancedOptionId | null = null;
  // 睡眠定时器状态
  private sleepTimer: number = -1;
  private sleepMillis: number = 0;
  private bookmarkIdSeq: number = 1;

  private readonly visibilityChanged = (visible: boolean): void => {
    if (!visible) {
      this.lyricVersion++;
      return;
    }
    if (this.closing) { return; }
    this.vm.cancelDrag();
    this.snapLyricsOnReturn = this.lyricsVisible;
    this.lastLyricsTouch = this.lyricsVisible ? 1 : 0;
    const version = this.lyricVersion;
    this.vm.onChange(PlaybackService.snapshot());
    if (this.lyricsLoading && version === this.lyricVersion && this.lyricUri === this.vm.uri) {
      void this.loadLyrics(this.lyricUri, ++this.lyricVersion);
    }
  };

  aboutToAppear(): void {
    AppContext.onVisibility(this.visibilityChanged);
    const s = PlaybackService.snapshot();
    this.vm.title = s.title;
    this.vm.artist = s.artist.length > 0 ? s.artist : (PlaybackService.getCurrent()?.artistName ?? '');
    this.vm.artworkPath = s.artworkPath;
    this.vm.duration = s.duration;
    this.vm.position = s.position;
    this.vm.state = s.state;
    this.vm.playbackMode = s.mode;
    this.vm.speed = s.speed;
    this.vm.globalSpeedEnabled = s.globalSpeedEnabled;
    this.vm.uri = PlaybackService.getCurrent()?.uri ?? '';
    if (this.fromMiniPlayer && this.sourceRoute !== null && this.sourceRoute.uri === this.vm.uri) {
      // 共享文本首帧就绪，不等异步标签读取完成后才创建歌词转场目标。
      this.vm.artist = this.sourceRoute.artist;
      if (this.sourceRoute.lyrics !== null) {
        this.lyricUri = this.vm.uri;
        this.lyrics = this.sourceRoute.lyrics;
        this.lyricIndex = EmbeddedLyrics.activeLine(this.lyrics, this.vm.position);
      }
    }
    if (this.sourceRoute !== null && (this.sourceRoute.sourcePrefix.length > 0
      || this.sourceRoute.artistSourceId.length > 0)) {
      this.vm.uri = this.sourceRoute.uri;
      this.vm.title = this.sourceRoute.title;
      this.vm.artist = this.sourceRoute.artist;
      this.vm.artworkPath = this.sourceRoute.artworkPath;
      this.vm.duration = 0;
      this.vm.position = 0;
      this.vm.state = PlayState.IDLE;
      this.vm.waitingForUri = this.sourceRoute.uri;
    }
    this.vm.onAbLoopCheck = (position: number) => {
      if (this.abActive && this.abPointB > this.abPointA && position >= this.abPointB - 200) {
        PlaybackService.seek(this.abPointA);
      }
    };
    this.vm.onProgress = () => this.updateLyrics();
    this.vm.attach(this.sourceRoute?.playbackRequest ?? null);
  }

  aboutToDisappear(): void {
    AppContext.offVisibility(this.visibilityChanged);
    this.clearClosingLayoutWait();
    this.vm.detach();
    this.vm.onProgress = null;
    this.lyricVersion++;
    if (!this.closing) {
      this.sourceRoute?.releaseSource?.();
    }
  }

  @Computed
  get coverLyricIndex(): number {
    return this.lyrics.timed ? this.lyricIndex : EmbeddedLyrics.compactLineIndex(this.lyrics, 0);
  }

  @Computed
  get lyricsVisible(): boolean {
    return this.wideLayout || this.showLyrics;
  }

  @Computed
  get wideLayout(): boolean {
    return this.viewportHeight > 0 && this.viewportWidth >= 520 && this.viewportWidth > this.viewportHeight;
  }

  @Computed
  get compactHeight(): boolean {
    return this.viewportHeight > 0 && this.viewportHeight < 480;
  }

  @Monitor('wideLayout')
  onWideLayoutChange(): void {
    this.advancedOptionsOpen = false;
    if (this.lyricsVisible) {
      this.lastLyricsTouch = 1;
    }
  }

  @Builder
  compactLyricsView() {
    Column({ space: this.compactHeight ? 3 : 6 }) {
      this.compactAdjacentLyric(-1)
      if (this.coverLyricIndex >= 0 && this.coverLyricIndex < this.lyrics.lines.length) {
        Text(this.lyrics.lines[this.coverLyricIndex].displayText)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.lyrics.timed ? $r('app.color.orange500') : $r('app.color.list_title'))
          .textAlign(TextAlign.Center)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .transition(AUDIO_DETAIL_TRANSITION)
          .id('audio-detail-lyric')
      }
      this.compactAdjacentLyric(1)
    }
    .width('100%')
    .constraintSize({ minHeight: this.compactHeight ? 64 : 88 })
    .padding({
      left: 24,
      right: 24,
      top: this.compactHeight ? 4 : 12,
      bottom: this.compactHeight ? 4 : 8
    })
    .justifyContent(FlexAlign.Center)
    .onClick(() => this.selectContentPage(1))
  }

  @Builder
  compactAdjacentLyric(offset: number) {
    if (this.adjacentLyricText(offset).length > 0) {
      Text(this.adjacentLyricText(offset))
        .fontSize(12)
        .fontColor($r('app.color.list_subtitle'))
        .textAlign(TextAlign.Center)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .transition(AUDIO_DETAIL_TRANSITION)
    }
  }

  @Builder
  lyricsView() {
    if (this.lyrics.lines.length > 0) {
      List({ scroller: this.lyricScroller, space: 12 }) {
        Repeat(this.lyrics.lines)
          .each((item: RepeatItem<LyricLine>) => {
            ListItem() {
              Text(item.item.displayText)
                .fontSize(this.lyrics.timed && item.index === this.lyricIndex ? 22 : 18)
                .fontWeight(item.index === this.lyricIndex ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(item.index === this.lyricIndex ? $r('app.color.orange500') : $r('app.color.list_subtitle'))
                .textAlign(TextAlign.Center)
                .width('100%')
                .padding({
                  top: 8,
                  bottom: 8,
                  left: 24,
                  right: 24
                })
                .onClick(() => {
                  if (this.lyrics.timed && !this.vm.locked) {
                    PlaybackService.seek(item.item.time);
                    this.lastLyricsTouch = 0;
                  }
                })
            }
          })
          .key((line: LyricLine, index: number) => `${index}:${line.time}`)
          .virtualScroll()
      }
      .id('audio-lyrics-list')
      .width('100%')
      .height('100%')
      .padding({ top: this.compactHeight ? 4 : 36, bottom: this.compactHeight ? 4 : 36 })
      .scrollBar(BarState.Off)
      .onTouch(() => this.lastLyricsTouch = Date.now())
    } else {
      Text(this.lyricsLoading ? $r('app.string.audio_lyrics_loading') : $r('app.string.audio_lyrics_empty'))
        .fontSize(16)
        .fontColor($r('app.color.list_subtitle'))
        .textAlign(TextAlign.Center)
        .padding(24)
    }
  }

  @Builder
  playerMoreButton() {
    Button({ type: ButtonType.Circle, stateEffect: false }) {
      Image($r('app.media.ic_player_more'))
        .width(24)
        .height(24)
        .fillColor($r('app.color.list_title'))
    }
    .width(AUDIO_MORE_BUTTON_SIZE)
    .height(AUDIO_MORE_BUTTON_SIZE)
    .flexShrink(0)
    .padding(0)
    .backgroundColor(Color.Transparent)
    .accessibilityText($r('app.string.more'))
    .onClick(() => {
      this.advancedOptionsOpen = true;
    })
    .bindMenu(this.advancedOptionsOpen!!, this.advancedOptionsMenu(), {
      placement: Placement.Top,
      showInSubWindow: true
    })
  }

  @Builder
  trackDetails() {
    Column() {
      Text(this.vm.title)
        .fontSize(18)
        .fontColor($r('app.color.list_title'))
        .fontWeight(FontWeight.Medium)
        .geometryTransition(this.sharedElementId('title'))
        .transition(TransitionEffect.OPACITY)
        .id('audio-detail-title')
        .maxLines(1)
        .constraintSize({ maxWidth: '100%' })
        .textAlign(TextAlign.Center)
        .textOverflow({ overflow: TextOverflow.MARQUEE })
        .marqueeOptions({ start: !this.closing && !this.dismissDragging, fadeout: true })
        .margin({ bottom: 4 })
      Text(this.vm.artist.length > 0 ? this.vm.artist : $r('app.string.unknown_artist'))
        .fontSize(14)
        .fontColor($r('app.color.list_subtitle'))
        .maxLines(1)
        .constraintSize({ maxWidth: '100%' })
        .textAlign(TextAlign.Center)
        .textOverflow({ overflow: TextOverflow.MARQUEE })
        .marqueeOptions({ start: !this.closing && !this.dismissDragging, fadeout: true })
        .geometryTransition(this.sharedElementId('artist'))
        .transition(this.sharedElementId('artist').length > 0 ? TransitionEffect.OPACITY : AUDIO_DETAIL_TRANSITION)
        .id('audio-detail-artist')
    }
    .flexShrink(1)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  playbackFooter() {
    // 横屏底栏与上方封面、歌词的两个等宽区域对齐。
    Flex({ direction: this.wideLayout ? FlexDirection.Row : FlexDirection.Column, alignItems: ItemAlign.Center }) {
      Row({ space: 4 }) {
        // 左侧留出等宽空间，让曲目信息保持在封面中轴线上。
        Row().width(AUDIO_MORE_BUTTON_SIZE).height(1)
        this.trackDetails()
        this.playerMoreButton()
      }
      .width(this.wideLayout ? '50%' : '100%')
      .padding({
        left: this.wideLayout ? 12 : 24,
        right: this.wideLayout ? 12 : 24,
        bottom: this.compactHeight ? 4 : 12
      })
      .alignItems(VerticalAlign.Center)
      .justifyContent(FlexAlign.Center)

      Column() {
        // A-B 循环状态行（贴进度条上方，对齐视频端 bottomBar）
        if (this.abPointA >= 0) {
          Row() {
            Text(`A ${this.fmtAbPoint(this.abPointA)} → B ${this.abActive ? this.fmtAbPoint(this.abPointB) : '???'}`)
              .fontSize(12)
              .fontColor('#FF8800')
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.abActive ? $r('app.string.close') : $r('app.string.cancel'))
              .fontSize(12)
              .fontColor('#FFFFFF')
              .padding({ left: 12, right: 12, top: 4, bottom: 4 })
              .borderRadius(12)
              .backgroundColor('#33FFFFFF')
              .margin({ right: this.abActive ? 0 : 8 })
              .onClick(() => this.resetAb())
            if (!this.abActive) {
              Text($r('app.string.set_b_point'))
                .fontSize(12)
                .fontColor('#FFFFFF')
                .padding({
                  left: 12,
                  right: 12,
                  top: 4,
                  bottom: 4
                })
                .borderRadius(12)
                .backgroundColor('#FF8800')
                .onClick(() => this.setAbPointB())
            }
          }
          .width('100%')
          .padding({
            left: 12,
            right: 12,
            top: 4,
            bottom: 4
          })
        }

        // 时间轴
        Row() {
          Text(formatDuration(this.vm.sliderTime())).fontSize(12).fontColor($r('app.color.list_subtitle')).width(48)
          Slider({
            value: this.vm.sliderTime(),
            min: 0,
            max: Math.max(1, this.vm.duration),
            step: 1,
            style: SliderStyle.OutSet,
          })
            .layoutWeight(1)
            .blockColor($r('app.color.orange500'))
            .selectedColor($r('app.color.orange500'))
            .trackColor($r('app.color.card_border'))
            .enabled(!this.vm.locked && this.vm.duration > 0)
            .onChange((v: number, mode: SliderChangeMode) => {
              this.vm.changeSlider(v, mode);
            })
            .onTouch((event: TouchEvent) => {
              if (event.type === TouchType.Cancel) {
                this.vm.cancelDrag();
              }
            })
          Text(formatDuration(this.vm.duration))
            .fontSize(12)
            .fontColor($r('app.color.list_subtitle'))
            .width(48)
            .textAlign(TextAlign.End)
        }
        .width('100%')
        .padding({ left: 12, right: 12, bottom: this.compactHeight ? 4 : 12 })
        .alignItems(VerticalAlign.Center)
        .transition(AUDIO_DETAIL_TRANSITION)

        // 控制按钮行
        Row() {
          PlayerModeButton({
            mode: this.vm.playbackMode,
            onModeChange: (mode: PlaybackMode) => {
              this.vm.playbackMode = mode;
            },
          })
            .transition(AUDIO_DETAIL_TRANSITION)
          Blank()
          Image($r('app.media.ic_player_previous'))
            .width(40)
            .height(40)
            .fillColor($r('app.color.list_title'))
            .onClick(() => PlaybackService.prev())
            .transition(AUDIO_DETAIL_TRANSITION)
          Blank()
          Image(
            this.vm.state === PlayState.PLAYING ? $r('app.media.ic_pause_player') : $r('app.media.ic_play_player'))
            .width(this.compactHeight ? 56 : 64)
            .height(this.compactHeight ? 56 : 64)
            .fillColor($r('app.color.orange500'))
            .onClick(() => PlaybackService.togglePlay())
            .geometryTransition(this.fromMiniPlayer ? 'audio-player-play' : '')
            .transition(TransitionEffect.OPACITY)
            .id('audio-detail-play')
          Blank()
          Image($r('app.media.ic_player_next'))
            .width(40)
            .height(40)
            .fillColor($r('app.color.list_title'))
            .onClick(() => PlaybackService.next())
            .geometryTransition(this.fromMiniPlayer ? 'audio-player-next' : '')
            .transition(TransitionEffect.OPACITY)
            .id('audio-detail-next')
          Blank()
          PlayerControlButton({
            icon: $r('sys.symbol.list_badge_play'),
            label: $r('app.string.player_queue'),
            isEnabled: this.vm.waitingForUri.length === 0,
            onPress: () => { this.queueOpen = true; },
          })
            .transition(AUDIO_DETAIL_TRANSITION)
        }
        .width('100%')
        .padding({
          left: this.wideLayout ? 12 : 24,
          right: this.wideLayout ? 12 : 24,
          top: this.compactHeight ? 4 : 8,
          bottom: this.compactHeight ? 16 : 32
        })
        .alignItems(VerticalAlign.Center)
      }
      .width(this.wideLayout ? '50%' : '100%')
    }
    .width('100%')
    .height(LayoutPolicy.wrapContent)
  }

  build() {
    NavDestination() {
      Stack() {
        Column() {
          if (this.artworkBackdropVisible && this.vm.artworkPath.length > 0) {
            Image(this.vm.artworkPath)
              .width('100%')
              .height('100%')
              .sourceSize({ width: 160, height: 160 })
              .objectFit(ImageFit.Cover)
              .draggable(false)
              .blur(48)
              .scale({ x: 1.12, y: 1.12 })
              .opacity(0.25)
              .accessibilityLevel('no')
          }
        }
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.background_default'))
          .borderRadius(0)
          .clip(true)
          .hitTestBehavior(HitTestMode.None)
          .geometryTransition(this.fromMiniPlayer ? 'audio-player-surface' : '')
          // 列表只接收封面和文字，整页底图立即退场。
          .transition(!this.fromMiniPlayer && this.hasSharedEntry() ?
            AUDIO_LIST_SURFACE_TRANSITION : TransitionEffect.OPACITY)
          .id('audio-detail-surface')
        Column() {
          // 睡眠定时器指示灯
          if (this.sleepTimer !== -1) {
            Row() {
              Image($r('app.media.ic_sleep'))
                .width(20).height(20).fillColor('#FF8800').margin({ right: 6 })
              Text($r('app.string.sleep_timer_enabled'))
                .fontSize(12).fontColor('#FF8800')
            }
            .width('100%')
            .padding({
              left: 12,
              right: 12,
              top: 2,
              bottom: 2
            })
            .onClick(() => this.clearSleepTimer())
          }

          // 窄窗口横向翻页，宽窗口同时显示封面和歌词。
          Swiper(this.contentSwiper) {
            Column() {
              Stack() {
                Image(this.vm.artworkPath.length > 0 ? this.vm.artworkPath : $r('app.media.ic_song_big'))
                  .width('70%')
                  .aspectRatio(1)
                  .constraintSize({ maxHeight: '100%' })
                  .objectFit(ImageFit.Cover)
                  .autoResize(false)
                  .syncLoad(false)
                  .fillColor(this.vm.artworkPath.length > 0 ? Color.Transparent : $r('app.color.list_subtitle'))
                  .borderRadius(8)
                  .clip(true)
                  .shadow({ radius: 16, color: '#33000000', offsetY: 4 })
                  .geometryTransition(this.sharedElementId('cover'))
                  .transition(TransitionEffect.OPACITY)
                  .id('audio-detail-cover')
              }
              .width('100%')
              .layoutWeight(1)
              .clip(false)

              if (!this.wideLayout) {
                this.compactLyricsView()
              }
            }
            .width('100%')
            .height('100%')
            .clip(false)
            // 只在封面页接管竖向拖动，不给歌词 List 或进度条挂全屏手势。
            .gesture(
              PanGesture({ direction: PanDirection.Vertical, distance: 8 })
                .onActionStart((event: GestureEvent) => this.startDismissDrag(event.offsetY))
                .onActionUpdate((event: GestureEvent) => this.updateDismissDrag(event.offsetY))
                .onActionEnd((event: GestureEvent) => this.endDismissDrag(event.offsetY, event.velocityY))
                .onActionCancel(() => {
                  if (this.dismissDragging) {
                    this.reboundDismissDrag();
                  }
                })
            )

            Stack() {
              this.lyricsView()
            }
            .width('100%')
            .height('100%')
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ top: this.compactHeight && !this.wideLayout ? 4 : 12, bottom: this.compactHeight ? 4 : 12 })
          .displayCount(this.wideLayout ? 2 : 1)
          .index(!this.wideLayout && this.showLyrics ? 1 : 0)
          .vertical(false)
          .loop(false)
          .indicator(false)
          .cachedCount(1)
          .duration(300)
          // 共享封面需要跨出 Swiper 的最终边界，不能在入场时被父容器裁掉。
          .clip(false)
          .disableSwipe(this.wideLayout || this.vm.locked || this.dismissDragging)
          .onChange((index: number) => {
            if (this.wideLayout || this.closing) {
              return;
            }
            this.showLyrics = index === 1;
            if (this.showLyrics) {
              this.lastLyricsTouch = 1;
            }
          })

          this.playbackFooter()
        }
        .width('100%')
        .height('100%')
        .padding({ top: this.wideLayout ? 0 : this.compactHeight ? 24 : 44 })

        // 锁定遮罩：全屏拦截触摸 + 最左侧锁图标
        if (this.vm.locked) {
          Column()
            .width('100%').height('100%')
            .backgroundColor('#33000000')
            .hitTestBehavior(HitTestMode.Block)
          Row() {
            Image($r('app.media.ic_lock_player'))
              .width(28).height(28)
              .fillColor('#FFFFFF')
          }
          .width(52)
          .height(52)
          .borderRadius(26)
          .backgroundColor(Color.Transparent)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .hitTestBehavior(HitTestMode.Default)
          .position({ x: 16, y: '50%' })
          .translate({ x: 0, y: -26 })
          .onClick(() => {
            this.vm.toggleLock();
          })
        }

        // 书签覆盖层
        if (this.bookmarkOpen) {
          Column() {
            Column()
              .width('100%').layoutWeight(1)
              .backgroundColor(Color.Transparent)
              .onClick(() => this.animateClose(() => {
                this.bookmarkOpen = false;
              }))
            BookmarkDialog({
              bookmarks: this.bookmarks,
              currentTimeMs: this.vm.position,
              durationMs: this.vm.duration,
              onClose: () => this.animateClose(() => {
                this.bookmarkOpen = false;
              }),
              onSeek: (timeMs: number) => PlaybackService.seek(timeMs),
              onAddAtCurrent: () => this.addBookmarkAtCurrent(),
              onDelete: (id: number) => this.deleteBookmark(id),
              onRename: (id: number) => this.renameBookmark(id),
            })
              .width('100%')
              .height('66.66%')
              .borderRadius(BOTTOM_SHEET_TOP_CORNERS)
              .clip(true)
          }
          .width('100%')
          .height('100%')
          .transition(TransitionEffect.translate({ y: '100%' }).animation({ duration: 300, curve: Curve.EaseOut }))
        }

        // 播放速度弹框
        if (this.speedOpen) {
          Column() {
            Column()
              .width('100%').layoutWeight(1)
              .backgroundColor(Color.Transparent)
              .onClick(() => this.animateClose(() => {
                this.speedOpen = false;
              }))
            PlaybackSpeedDialog({
              currentSpeed: this.vm.speed,
              mediaKind: 'audio',
              currentScope: this.vm.globalSpeedEnabled ? 'all' : 'this',
              onClose: () => this.animateClose(() => {
                this.speedOpen = false;
              }),
              onConfirm: (action: PlaybackSpeedAction) => this.onSpeedConfirm(action),
            }).width('100%').height('50%')
              .borderRadius(BOTTOM_SHEET_TOP_CORNERS)
              .clip(true)
          }
          .width('100%')
          .height('100%')
          .transition(TransitionEffect.translate({ y: '100%' }).animation({ duration: 300, curve: Curve.EaseOut }))
        }

        if (this.audioEffectsOpen) {
          Column() {
            Column()
              .width('100%').layoutWeight(1)
              .backgroundColor(Color.Transparent)
              .onClick(() => this.animateClose(() => this.audioEffectsOpen = false))
            AudioEffectsDialog({
              fillHeight: this.compactHeight,
              onClose: () => this.animateClose(() => this.audioEffectsOpen = false)
            })
              .height(this.compactHeight ? '94%' : LayoutPolicy.wrapContent)
              .borderRadius(BOTTOM_SHEET_TOP_CORNERS)
              .clip(true)
          }
          .width('100%')
          .height('100%')
          .transition(TransitionEffect.translate({ y: '100%' }).animation({ duration: 300, curve: Curve.EaseOut }))
        }

        // 睡眠定时器弹框
        if (this.sleepOpen) {
          Column() {
            Column()
              .width('100%').layoutWeight(1)
              .backgroundColor(Color.Transparent)
              .onClick(() => this.animateClose(() => {
                this.sleepOpen = false;
              }))
            SleepTimerDialog({
              initialMillis: this.sleepMillis,
              onClose: () => this.animateClose(() => {
                this.sleepOpen = false;
              }),
              onConfirm: (millis: number, waitForMediaEnd: boolean, resetOnInteraction: boolean) => {
                this.onSleepConfirm(millis, waitForMediaEnd, resetOnInteraction);
              },
            }).width('100%')
              .borderRadius(BOTTOM_SHEET_TOP_CORNERS)
              .clip(true)
          }
          .width('100%')
          .height('100%')
          .transition(TransitionEffect.translate({ y: '100%' }).animation({ duration: 300, curve: Curve.EaseOut }))
        }

        // 跳转至时间弹框
        if (this.jumpOpen) {
          Column() {
            Column()
              .width('100%').layoutWeight(1)
              .backgroundColor(Color.Transparent)
              .onClick(() => this.animateClose(() => {
                this.jumpOpen = false;
              }))
            JumpToTimeDialog({
              onClose: () => this.animateClose(() => {
                this.jumpOpen = false;
              }),
              onConfirm: (timeMs: number) => this.onJumpConfirm(timeMs),
            }).width('100%')
              .borderRadius(BOTTOM_SHEET_TOP_CORNERS)
              .clip(true)
          }
          .width('100%')
          .height('100%')
          .transition(TransitionEffect.translate({ y: '100%' }).animation({ duration: 300, curve: Curve.EaseOut }))
        }

        // 保存到播放列表弹框
        if (this.savePlaylistOpen) {
          Column() {
            Column()
              .width('100%').layoutWeight(1)
              .backgroundColor(Color.Transparent)
              .onClick(() => this.animateClose(() => {
                this.savePlaylistOpen = false;
              }))
            AddToPlaylistDialog({
              mediaCount: 1,
              onClose: () => this.animateClose(() => {
                this.savePlaylistOpen = false;
              }),
              onConfirm: (action: AddToPlaylistAction) => {
                void this.onSavePlaylistConfirm(action);
              },
            }).width('100%').height('50%')
              .borderRadius(BOTTOM_SHEET_TOP_CORNERS)
              .clip(true)
          }
          .width('100%')
          .height('100%')
          .transition(TransitionEffect.translate({ y: '100%' }).animation({ duration: 300, curve: Curve.EaseOut }))
        }

        // 信息展示弹框
        if (this.infoOpen) {
          Column() {
            Column()
              .width('100%').layoutWeight(1)
              .backgroundColor(Color.Transparent)
              .onClick(() => this.animateClose(() => {
                this.infoOpen = false;
              }))
            AudioInfoDialog({
              title: this.infoParams.title,
              artist: this.infoParams.artist,
              album: this.infoParams.album,
              genre: this.infoParams.genre,
              trackNumber: this.infoParams.trackNumber,
              year: this.infoParams.year,
              durationMs: this.infoParams.durationMs,
              uri: this.infoParams.uri,
              fileSize: this.infoParams.fileSize,
              onClose: () => this.animateClose(() => {
                this.infoOpen = false;
              }),
            }).width('100%').height('60%')
              .borderRadius(BOTTOM_SHEET_TOP_CORNERS)
              .clip(true)
          }
          .width('100%')
          .height('100%')
          .transition(TransitionEffect.translate({ y: '100%' }).animation({ duration: 300, curve: Curve.EaseOut }))
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Color.Transparent)
      .borderRadius(Math.min(24, this.dismissOffset / 8))
      .clip(this.dismissDragging)
      .translate({ y: this.dismissOffset })
      .enabled(!this.closing)
    }
    .hideTitleBar(true)
    .backgroundColor(this.hasSharedEntry() ? Color.Transparent : $r('app.color.background_default'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .onBackPressed(() => {
      if (this.queueOpen) {
        this.queueOpen = false;
        return true;
      }
      if (this.audioEffectsOpen) {
        this.animateClose(() => this.audioEffectsOpen = false);
        return true;
      }
      if (this.vm.locked) {
        return true;
      }
      this.closePlayer();
      return true;
    })
    .bindSheet(this.queueOpen, this.queuePanel(), {
      radius: NATIVE_BOTTOM_SHEET_RADIUS,
      height: '65%',
      dragBar: true,
      showClose: true,
      onDisappear: () => {
        this.queueOpen = false;
      },
    })
  }

  @Builder
  queuePanel() {
    PlayerQueuePanel()
  }

  /** 当前激活选项 id（对齐视频播放器激活态高亮）。 */
  advancedActiveIds(): PlayerAdvancedOptionId[] {
    const ids: PlayerAdvancedOptionId[] = [];
    if (this.vm.locked) {
      ids.push('lock');
    }
    return ids;
  }

  @Builder
  advancedOptionsMenu() {
    PlayerAdvancedOptions({
      items: buildPlayerAdvancedOptions('audio'),
      activeIds: this.advancedActiveIds(),
      maxHeight: this.viewportHeight > 0 ? Math.max(40, this.viewportHeight - (this.wideLayout ? 112 : 168)) : undefined,
      onSelect: (id: PlayerAdvancedOptionId): void => {
        this.pendingAdvancedAction = id;
        this.advancedOptionsOpen = false;
        this.runPendingAdvancedAction();
      },
    })
  }

  /** 菜单消失后执行暂存的动作（对齐视频播放器 bindMenu 模式）。 */
  runPendingAdvancedAction(): void {
    const id: PlayerAdvancedOptionId | null = this.pendingAdvancedAction;
    this.pendingAdvancedAction = null;
    if (id === null) {
      return;
    }
    if (id === 'lock') {
      this.vm.toggleLock();
      return;
    }
    if (id === 'sleep') {
      this.animateOpen(() => {
        this.sleepOpen = true;
      });
      return;
    }
    if (id === 'speed') {
      this.animateOpen(() => {
        this.speedOpen = true;
      });
      return;
    }
    if (id === 'jumpToTime') {
      this.animateOpen(() => {
        this.jumpOpen = true;
      });
      return;
    }
    if (id === 'audioEffects') {
      this.animateOpen(() => this.audioEffectsOpen = true);
      return;
    }
    if (id === 'bookmark') {
      this.animateOpen(() => {
        this.bookmarkOpen = true;
      });
      return;
    }
    if (id === 'abRepeat') {
      if (this.abActive) {
        this.resetAb();
      } else if (this.abPointA < 0) {
        this.abPointA = Math.max(0, Math.floor(this.vm.position));
        this.abPointB = -1;
        this.abActive = false;
        UiFeedback.showToast({ message: $r('app.string.ab_repeat_set_a') });
      } else {
        this.setAbPointB();
      }
      return;
    }
    if (id === 'savePlaylist') {
      this.animateOpen(() => {
        this.savePlaylistOpen = true;
      });
      return;
    }
    if (id === 'audioInfo') {
      this.infoParams = this.buildInfoParams();
      this.animateOpen(() => {
        this.infoOpen = true;
      });
      return;
    }
    if (id === 'goToArtist') {
      // 对齐 Android CTX_GO_TO_ARTIST:回到音频浏览器的"艺术家"Tab 并定位到对应歌手。
      // 写入请求 → 弹回 Main(Main.onShown 切音频 tab 并派发给 AudioBrowserPage)。
      const cur = PlaybackService.getCurrent();
      if (cur !== null && cur.artistName.length > 0) {
        AudioBrowserRequest.requestGoToArtist(cur.artistName);
        NavController.popToMain();
      } else {
        UiFeedback.showToast({ message: $r('app.string.no_artist_info') });
      }
      return;
    }
    UiFeedback.showToast({ message: $r('app.string.feature_not_implemented') });
  }

  /**
   * 组装「信息展示」弹窗数据:当前曲目(MediaWrapper)字段 + 媒体库 Track 反查
   * (流派/音轨号/年份只有 Track 上有,MediaWrapper 没有)。文件大小尽量用 fs 实取,
   * 取不到(如 datashare:// 临时授权 URI)则回落 0 → 弹窗显示 '—'。
   */
  buildInfoParams(): AudioInfoParams {
    const p = new AudioInfoParams();
    const cur = PlaybackService.getInstance().getCurrent();
    if (cur !== null) {
      p.title = cur.title;
      p.artist = cur.artistName;
      p.album = cur.albumName;
      p.durationMs = cur.length > 0 ? cur.length : this.vm.duration;
      p.uri = cur.uri;
      p.fileSize = this.resolveFileSize(cur.uri);
      // 按 URI 反查 Track,补齐流派/音轨号/年份。
      const t = MediaLibrary.getAudios().find((x: Track) => x.uri === cur.uri);
      if (t !== undefined) {
        p.genre = t.genre;
        p.trackNumber = t.trackNumber;
        p.year = t.year;
      }
    }
    return p;
  }

  /**
   * 「回放速度」确认回调。
   * - scope=all:所有曲目统一速度(开全局开关 + 持久化 + 清空独立速度)。
   * - scope=this:仅当前曲目生效(关全局开关 + 该 URI 独立速度持久化)。
   */
  onSpeedConfirm(action: PlaybackSpeedAction): void {
    const cur = PlaybackService.getCurrent();
    if (action.scope === 'all') {
      PlaybackService.setGlobalSpeed(action.speed);
    } else if (cur !== null) {
      PlaybackService.setTrackSpeed(cur.uri, action.speed);
    } else {
      PlaybackService.getInstance().setSpeed(action.speed);
    }
    UiFeedback.showToast({ message: $r('app.string.speed_set_to', action.speed.toFixed(2)) });
    this.animateClose(() => {
      this.speedOpen = false;
    });
  }

  /** 标记终点 B(仿视频端 setAbPointB)。B 必须在 A 之后,否则忽略。 */
  setAbPointB(): void {
    if (this.abPointA < 0) {
      return;
    }
    const b: number = Math.max(0, Math.floor(this.vm.position));
    if (b <= this.abPointA) {
      UiFeedback.showToast({ message: $r('app.string.ab_repeat_b_after_a') });
      return;
    }
    this.abPointB = b;
    this.abActive = true;
    UiFeedback.showToast({ message: $r('app.string.ab_repeat_enabled') });
  }

  /** 关闭并重置 A-B 循环(仿视频端 resetAb)。 */
  resetAb(): void {
    this.abPointA = -1;
    this.abPointB = -1;
    this.abActive = false;
    UiFeedback.showToast({ message: $r('app.string.ab_repeat_closed') });
  }

  fmtAbPoint(ms: number): string {
    const safe = ms > 0 ? ms : 0;
    const totalSec = Math.floor(safe / 1000);
    const h = Math.floor(totalSec / 3600);
    const m = Math.floor((totalSec % 3600) / 60);
    const s = totalSec % 60;
    const mm = m < 10 ? `0${m}` : `${m}`;
    const ss = s < 10 ? `0${s}` : `${s}`;
    return h > 0 ? `${h}:${mm}:${ss}` : `${mm}:${ss}`;
  }

  onSleepConfirm(millis: number, _waitForMediaEnd: boolean, _resetOnInteraction: boolean): void {
    this.clearSleepTimer();
    this.sleepMillis = millis;
    if (this.sleepMillis <= 0) {
      return;
    }
    this.sleepTimer = setTimeout(() => {
      this.sleepTimer = -1;
      PlaybackService.pause();
      UiFeedback.showToast({ message: $r('app.string.sleep_timer_paused') });
    }, this.sleepMillis);
    const totalMin = Math.floor(millis / 60000);
    const h = Math.floor(totalMin / 60);
    const m = totalMin % 60;
    const span = h > 0 && m > 0 ? `${h}小时${m}分` : (h > 0 ? `${h}小时` : `${m}分钟`);
    UiFeedback.showToast({ message: $r('app.string.sleep_timer_set', span) });
    this.animateClose(() => {
      this.sleepOpen = false;
    });
  }

  clearSleepTimer(): void {
    if (this.sleepTimer !== -1) {
      clearTimeout(this.sleepTimer);
      this.sleepTimer = -1;
    }
  }

  onJumpConfirm(timeMs: number): void {
    PlaybackService.seek(timeMs);
    this.animateClose(() => {
      this.jumpOpen = false;
    });
  }

  addBookmarkAtCurrent(): void {
    const timeMs = Math.max(0, Math.floor(this.vm.position));
    const bm = new BookMark(this.bookmarkIdSeq++, -1, timeMs, '');
    this.bookmarks = [...this.bookmarks, bm].sort((a, b) => a.timeMs - b.timeMs);
    UiFeedback.showToast({ message: $r('app.string.bookmark_saved') });
  }

  deleteBookmark(id: number): void {
    this.bookmarks = this.bookmarks.filter((b) => b.id !== id);
  }

  renameBookmark(_id: number): void {
    UiFeedback.showToast({ message: $r('app.string.bookmark_rename_dev') });
  }

  async onSavePlaylistConfirm(action: AddToPlaylistAction): Promise<void> {
    const svc = PlaybackService.getInstance();
    const cur = svc.getCurrent();
    const uri = cur?.uri ?? '';
    if (uri.length === 0) {
      UiFeedback.showToast({ message: $r('app.string.no_track_to_save') });
      this.animateClose(() => {
        this.savePlaylistOpen = false;
      });
      return;
    }
    await MediaLibrary.initPlaylistCache();
    for (const playlistId of action.selectedIds) {
      if (action.replace) {
        await MediaLibrary.replacePlaylist(playlistId, [uri]);
      } else {
        await MediaLibrary.addToPlaylist(playlistId, uri);
      }
    }
    const count = action.selectedIds.length;
    UiFeedback.showToast({
      message: count === 1 ? $r('app.string.saved_to_playlist') :
        $r('app.string.saved_to_playlist_count', count)
    });
    this.animateClose(() => {
      this.savePlaylistOpen = false;
    });
  }

  private updateLyrics(): void {
    if (!AppContext.isForeground || this.vm.waitingForUri.length > 0) {
      return;
    }
    const uri: string = this.vm.uri;
    if (uri !== this.lyricUri) {
      this.abPointA = -1;
      this.abPointB = -1;
      this.abActive = false;
      this.lyricUri = uri;
      this.lyrics = new LyricsDocument();
      this.lyricIndex = -1;
      this.lastLyricsTouch = 0;
      const version: number = ++this.lyricVersion;
      this.lyricsLoading = uri.length > 0;
      if (uri.length > 0) { void this.loadLyrics(uri, version); }
    }
    const index: number = EmbeddedLyrics.activeLine(this.lyrics, this.vm.position);
    const changed: boolean = index !== this.lyricIndex;
    this.lyricIndex = index;
    if (this.lyricsVisible && index >= 0 && (changed || this.lastLyricsTouch > 0)
      && Date.now() - this.lastLyricsTouch > 4000) {
      this.lastLyricsTouch = 0;
      this.lyricScroller.scrollToIndex(index, !this.snapLyricsOnReturn, ScrollAlign.CENTER);
      this.snapLyricsOnReturn = false;
    }
  }

  private async loadLyrics(uri: string, version: number): Promise<void> {
    const document: LyricsDocument = await EmbeddedLyrics.load(uri);
    if (version !== this.lyricVersion || !AppContext.isForeground || uri !== this.vm.uri) {
      return;
    }
    this.lyrics = document;
    this.lyricsLoading = false;
    this.lyricIndex = EmbeddedLyrics.activeLine(document, this.vm.position);
    // 待 List 完成构建后才定位，避免切歌时使用旧列表的布局。
    if (this.lyricsVisible) {
      this.lastLyricsTouch = 1;
    }
  }

  private selectContentPage(index: number): void {
    if (!this.vm.locked && !this.dismissDragging) {
      this.contentSwiper.changeIndex(index, true);
    }
  }

  private adjacentLyricText(offset: number): string {
    return this.lyrics.lines[this.coverLyricIndex + offset]?.text.trim() ?? '';
  }

  private hasSharedEntry(): boolean {
    return this.fromMiniPlayer || (this.sourceRoute !== null
      && (this.sourceRoute.sourcePrefix.length > 0 || this.sourceRoute.artistSourceId.length > 0)
      && this.vm.uri === this.sourceRoute.uri);
  }

  // ── A-B 循环 ──

  private sharedElementId(element: string): string {
    if (this.fromMiniPlayer) {
      return `audio-player-${element}`;
    }
    if (this.hasSharedEntry() && this.sourceRoute !== null) {
      if (element === 'artist' && this.sourceRoute.artist.length > 0 && this.sourceRoute.artistSourceId.length > 0) {
        return this.sourceRoute.artistSourceId;
      }
      if (this.sourceRoute.sourcePrefix.length > 0 && (element === 'cover' || element === 'title'
        || (element === 'artist' && this.sourceRoute.artist.length > 0))) {
        return `${this.sourceRoute.sourcePrefix}-${element}`;
      }
    }
    return '';
  }

  private clearClosingLayoutWait(): void {
    if (this.closingLayoutCallback !== null) {
      this.getUIContext().getUIObserver().off('didLayout', this.closingLayoutCallback);
      this.closingLayoutCallback = null;
    }
    if (this.closingLayoutTimer !== -1) {
      clearTimeout(this.closingLayoutTimer);
      this.closingLayoutTimer = -1;
    }
  }

  private closePlayer(): void {
    if (this.closing) {
      return;
    }
    const shared: boolean = this.hasSharedEntry();
    const restoreCover: boolean = shared && !this.wideLayout && this.showLyrics;
    const removeBackdrop: boolean = shared && !this.fromMiniPlayer && this.vm.artworkPath.length > 0;
    this.dismissDragging = false;
    this.closing = true;
    this.vm.detach();
    if (restoreCover || removeBackdrop) {
      // 等模糊层移除、共享封面就位，再开始回退动画。
      const context = this.getUIContext();
      const callback: () => void = () => {
        if (this.closingLayoutCallback !== callback) {
          return;
        }
        this.clearClosingLayoutWait();
        NavController.closeAudioPlayer(context, shared, this.sourceRoute?.releaseSource);
      };
      this.closingLayoutCallback = callback;
      context.getUIObserver().on('didLayout', callback);
      this.closingLayoutTimer = setTimeout(callback, 100);
      if (removeBackdrop) {
        this.artworkBackdropVisible = false;
      }
      if (restoreCover) {
        this.contentSwiper.changeIndex(0, false);
      }
      this.showLyrics = false;
      return;
    }
    this.showLyrics = false;
    NavController.closeAudioPlayer(this.getUIContext(), shared, this.sourceRoute?.releaseSource);
  }

  // ── 格式化 ──

  private canDismissDrag(): boolean {
    return !this.closing && !this.vm.locked && !this.advancedOptionsOpen && !this.bookmarkOpen
      && !this.speedOpen && !this.audioEffectsOpen && !this.sleepOpen && !this.jumpOpen
      && !this.savePlaylistOpen && !this.infoOpen && !this.queueOpen;
  }

  // ── 睡眠定时器 ──

  private startDismissDrag(offsetY: number): void {
    this.dismissDragging = this.canDismissDrag() && offsetY > 0;
  }

  private updateDismissDrag(offsetY: number): void {
    if (this.dismissDragging && this.canDismissDrag()) {
      this.dismissOffset = AudioPlayerDismissDrag.offset(offsetY);
    }
  }

  // ── 跳转至时间 ──

  private reboundDismissDrag(): void {
    if (this.closing) {
      return;
    }
    this.dismissDragging = false;
    this.getUIContext().animateTo({ curve: curves.interpolatingSpring(0, 1, 342, 38) }, () => {
      this.dismissOffset = 0;
    });
  }

  // ── 书签 ──

  private endDismissDrag(offsetY: number, velocityY: number): void {
    if (!this.dismissDragging || this.closing) {
      return;
    }
    if (!this.canDismissDrag()) {
      this.reboundDismissDrag();
      return;
    }
    this.dismissOffset = AudioPlayerDismissDrag.offset(offsetY);
    this.dismissDragging = false;
    if (AudioPlayerDismissDrag.shouldClose(offsetY, velocityY)) {
      // 从手指松开时的位置反向共享转场，不先把页面复位，以免收回前跳一下。
      this.closePlayer();
    } else {
      this.reboundDismissDrag();
    }
  }

  /** 带动画打开覆盖层。 */
  private animateOpen(fn: () => void): void {
    this.getUIContext().animateTo({ duration: 300, curve: Curve.EaseOut }, fn);
  }

  /** 带动画关闭覆盖层。 */
  private animateClose(fn: () => void): void {
    this.getUIContext().animateTo({ duration: 250, curve: Curve.EaseIn }, fn);
  }

  // ── 保存到播放列表 ──

  /** 解析本地文件大小(file:// 沙箱路径可直接 stat;其它 URI 返回 0)。 */
  private resolveFileSize(uri: string): number {
    if (uri.length === 0) {
      return 0;
    }
    let p = uri;
    if (p.startsWith('file://')) {
      p = p.slice('file://'.length);
    }
    try {
      const st = fs.statSync(p);
      return st.size;
    } catch (e) {
      return 0;
    }
  }
}
