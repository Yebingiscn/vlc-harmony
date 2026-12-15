import { NATIVE_BOTTOM_SHEET_RADIUS } from '../common/constants/BottomSheetStyle';
import { UiFeedback } from '../common/utils/UiFeedback';
import { MiniPlayer } from '../common/components/MiniPlayer';
import { VideoGridPage } from './VideoGridPage';
import { AudioBrowserPage, AudioBrowserVM } from './AudioBrowserPage';
import { MainBrowserPage } from './MainBrowserPage';
import { PlaylistsPage } from './PlaylistsPage';
import { MorePage } from './MorePage';
import { Settings } from '../common/data/Settings';
import { MediaLibrary } from '../common/data/MediaLibrary';
import { NavController } from '../common/data/NavController';
import { AudioBrowserRequest } from '../common/data/AudioBrowserRequest';
import { AppColors, TabItem, VLC_TABS } from '../common/constants/AppConstants';
import { DisplaySettingsDialog } from './DisplaySettingsDialog';
import { AudioDisplaySettingsDialog } from './AudioDisplaySettingsDialog';
import { NetworkServerDialog } from './NetworkServerDialog';
import { PlaybackHistory } from '../common/data/PlaybackHistory';
import { PlaybackService } from '../common/data/PlaybackService';
import { HistoryPlayback } from '../common/data/HistoryPlayback';
import { CapsuleSegmentButtonV2, ColorMetrics, LengthMetrics, SegmentButtonV2Items, uiMaterial } from '@kit.ArkUI';
import {
  DividerMode,
  DividerShowType,
  hdsMaterial,
  HdsNavDestination,
  HdsNavDestinationTitleMode,
  HdsNavigationMenuItemOptions,
  HdsTabs,
  HdsTabsController,
  HideMode,
  ScrollEffectType
} from '@kit.UIDesignKit';

const SEARCH_ROW_HEIGHT: number = 56;
const AUDIO_SEGMENT_ROW_HEIGHT: number = 52;

/**
 * MainPage —— MainActivity(透明 5-Tab 宿主)。
 * HDS 动态标题栏 + 5 个 HdsTabs 内容页 + 扫描进度条 + FAB + 悬浮底栏。
 * 默认 Tab=Video。状态保留用 Stack+visibility(非条件渲染)。
 */
@ComponentV2
export struct MainPage {
  private tabsController: HdsTabsController = new HdsTabsController();
  private audioTabsController: TabsController = new TabsController();
  @Local audioBrowser: AudioBrowserVM = new AudioBrowserVM();
  private audioSegmentItems: SegmentButtonV2Items = new SegmentButtonV2Items([
    { text: $r('app.string.artists') },
    { text: $r('app.string.albums') },
    { text: $r('app.string.tracks') },
    { text: $r('app.string.genres') },
  ]);
  @Local audioSegmentSelectedBackground: ColorMetrics | undefined = undefined;
  @Local audioSegmentSelectedText: ColorMetrics | undefined = undefined;
  @Local miniPlayerExpansionHeight: number = 420;
  private videoScroller: Scroller = new Scroller();
  private audioArtistScroller: Scroller = new Scroller();
  private audioAlbumListScroller: Scroller = new Scroller();
  private audioAlbumGridScroller: Scroller = new Scroller();
  private audioTrackListScroller: Scroller = new Scroller();
  private audioTrackGridScroller: Scroller = new Scroller();
  private audioGenreListScroller: Scroller = new Scroller();
  private audioGenreGridScroller: Scroller = new Scroller();
  private browseScroller: Scroller = new Scroller();
  private playlistsScroller: Scroller = new Scroller();
  private moreScroller: Scroller = new Scroller();
  private resumingPlayback: boolean = false;
  private refreshingCurrentTab: boolean = false;
  @Local currentTab: string = 'video';
  @Local currentTabIndex: number = 0;
  @Local pageShown: boolean = false;
  @Local scanning: boolean = false;
  @Local showFab: boolean = false;
  @Local showDisplaySettings: boolean = false;
  @Local showFavoriteServer: boolean = false;
  @Local displaySettingsVersion: number = 0;
  @Local incognitoMode: boolean = false;
  @Local showAudioDisplaySettings: boolean = false;
  @Local audioSettingsVersion: number = 0;
  @Local searchMode: boolean = false;
  @Local searchQuery: string = '';
  /** 自增用于通知 PlaylistsPage 重新拉取数据(NavDestination 重新可见时 +1)。 */
  @Local playlistsVersion: number = 0;
  /** "转到艺人"定位目标(传给 AudioBrowserPage,配合 goToArtistVersion 触发 @Monitor)。 */
  @Local goToArtistName: string = '';
  /** "转到艺人"定位请求版本号:自增保证同名艺人连续定位也会触发 @Monitor。 */
  @Local goToArtistVersion: number = 0;
  @Local selectionMode: boolean = false;
  @Local selectionCount: number = 0;
  @Local selectionActionVersion: number = 0;
  @Local selectionActionType: string = '';
  @Local audioSelectionActionVersion: number = 0;
  @Local audioSelectionActionType: string = '';
  @Local audioSelectionAll: boolean = false;

  async aboutToAppear(): Promise<void> {
    PlaybackService.preloadLibrary();
    this.incognitoMode = Settings.incognitoMode;
    try {
      this.audioSegmentSelectedBackground = ColorMetrics.resourceColor($r('app.color.orange500'));
      this.audioSegmentSelectedText = ColorMetrics.resourceColor($r('app.color.colorOnPrimary'));
    } catch (_error) {
      // Fall back to the system segment colors if theme resources cannot be loaded.
    }
    this.scanning = MediaLibrary.isScanning() || !MediaLibrary.hasScanned();
    await MediaLibrary.scan();
    this.scanning = false;
    this.displaySettingsVersion++;
    this.audioSettingsVersion++;
  }

  onTabChange(id: string): void {
    // Exit on the old tab before switching, so its selection is not left behind.
    if (this.selectionMode) {
      this.requestSelectionAction('exit');
      this.updateSelection(this.currentTab, false, 0);
    }
    this.currentTab = id;
    this.currentTabIndex = this.indexOfTab(id);
    // 切换 Tab 时退出搜索和选择模式
    this.searchMode = false;
    this.searchQuery = '';
    Settings.put(Settings.KEY_FRAGMENT_ID, this.indexOfTab(id));
    this.showFab = id === 'video';
  }

  onTabIndexChange(index: number): void {
    const tab: TabItem | undefined = VLC_TABS[index];
    if (tab) {
      this.onTabChange(tab.id);
    }
  }

  tabBarStyle(tab: TabItem): BottomTabBarStyle {
    return BottomTabBarStyle.of(tab.icon, tab.label)
      .labelStyle({
        font: { size: 12 },
        selectedColor: AppColors.orange500,
        unselectedColor: $r('app.color.list_subtitle'),
      })
      .iconStyle({
        selectedColor: AppColors.orange500,
        unselectedColor: $r('app.color.list_subtitle'),
      });
  }

  indexOfTab(id: string): number {
    const map: Record<string, number> = {
      'video': 0,
      'audio': 1,
      'browse': 2,
      'playlists': 3,
      'more': 4
    };
    return map[id] ?? 0;
  }

  openDisplaySettings(): void {
    this.showDisplaySettings = true;
  }

  openAudioDisplaySettings(): void {
    this.showAudioDisplaySettings = true;
  }

  async resumePlayback(): Promise<void> {
    if (this.resumingPlayback) {
      return;
    }
    this.resumingPlayback = true;
    try {
      const entries = await PlaybackHistory.load();
      if (entries.length === 0) {
        UiFeedback.showToast({ message: $r('app.string.playback_history_empty') });
        return;
      }
      await HistoryPlayback.open(entries[0], true);
    } catch (error) {
      UiFeedback.showToast({ message: $r('app.string.playback_history_open_failed') });
    } finally {
      this.resumingPlayback = false;
    }
  }

  toggleIncognito(): void {
    const next = !Settings.incognitoMode;
    Settings.put(Settings.KEY_INCOGNITO, next);
    this.incognitoMode = next;
    UiFeedback.showToast({
      message: next ? $r('app.string.menu_incognito_on') : $r('app.string.menu_incognito_off'),
    });
  }

  async refreshCurrentTab(): Promise<void> {
    if (this.refreshingCurrentTab) {
      return;
    }
    this.refreshingCurrentTab = true;
    const refreshHistory = this.currentTab === 'more';
    try {
      if (refreshHistory) {
        // PlaybackHistory.refresh 会通知更多页和已打开的历史页。
        await PlaybackHistory.refresh();
        UiFeedback.showToast({ message: $r('app.string.playback_history_refreshed') });
      } else {
        this.scanning = true;
        await MediaLibrary.rescan();
        this.displaySettingsVersion++;
        this.audioSettingsVersion++;
      }
    } catch (error) {
      UiFeedback.showToast({ message: $r('app.string.menu_refresh_failed') });
    } finally {
      if (!refreshHistory) {
        this.scanning = false;
      }
      this.refreshingCurrentTab = false;
    }
  }

  async toggleDisplayAsList(): Promise<void> {
    const next = !(await Settings.getBoolean(Settings.KEY_DISPLAY_AS_LIST, false));
    Settings.put(Settings.KEY_DISPLAY_AS_LIST, next);
    UiFeedback.showToast({
      message: next ? $r('app.string.menu_display_list_on') : $r('app.string.menu_display_list_off'),
    });
  }

  openFavoriteServer(): void {
    this.showFavoriteServer = true;
  }

  private createTitleMenuItem(icon: ResourceStr, label: ResourceStr,
    action: () => void): HdsNavigationMenuItemOptions {
    return {
      content: {
        icon: icon,
        label: label,
        action: action
      }
    };
  }

  private updateSelection(tab: string, active: boolean, count: number, allSelected: boolean = false): void {
    if (tab !== this.currentTab) {
      return;
    }
    this.selectionMode = active;
    this.selectionCount = active ? count : 0;
    this.audioSelectionAll = tab === 'audio' && active && allSelected;
  }

  private requestSelectionAction(action: string): void {
    if (this.currentTab === 'audio') {
      this.audioSelectionActionType = action;
      this.audioSelectionActionVersion++;
    } else if (this.currentTab === 'video') {
      this.selectionActionType = action;
      this.selectionActionVersion++;
    }
  }

  private titleMenuItems(): HdsNavigationMenuItemOptions[] {
    const items: HdsNavigationMenuItemOptions[] = [];
    if (this.selectionMode) {
      items.push(this.createTitleMenuItem($r('app.media.ic_play_player'), $r('app.string.play'),
        () => this.requestSelectionAction('play')));
      if (this.currentTab === 'audio') {
        items.push(this.createTitleMenuItem(
          this.audioSelectionAll ? $r('app.media.ic_checkbox_false') : $r('app.media.ic_checkbox_true_normal'),
          this.audioSelectionAll ? $r('app.string.audio_unselect_all') : $r('app.string.audio_select_all'),
          () => this.requestSelectionAction('all')));
        items.push(this.createTitleMenuItem($r('app.media.ic_delete'), $r('app.string.audio_remove_from_library'),
          () => this.requestSelectionAction('delete')));
      } else {
        items.push(this.createTitleMenuItem($r('app.media.ic_fav_add'), '收藏',
          () => this.requestSelectionAction('fav')));
        items.push(this.createTitleMenuItem($r('app.media.ic_delete'), '删除',
          () => this.requestSelectionAction('delete')));
      }
      return items;
    }
    if (this.searchMode) {
      return items;
    }
    if (this.currentTab === 'video' || this.currentTab === 'audio' || this.currentTab === 'playlists') {
      items.push(this.createTitleMenuItem($r('app.media.ic_search'), '搜索', () => {
        this.searchMode = true;
        this.searchQuery = '';
      }));
    }
    if (this.currentTab === 'video') {
      items.push(this.createTitleMenuItem($r('app.media.ic_resume_playback'), $r('app.string.resume'), () => {
        void this.resumePlayback();
      }));
      items.push(this.createTitleMenuItem($r('app.media.ic_display_settings'),
        $r('app.string.menu_display_settings'), () => this.openDisplaySettings()));
    } else if (this.currentTab === 'audio') {
      items.push(this.createTitleMenuItem($r('app.media.ic_display_settings'), '音频显示设置',
        () => this.openAudioDisplaySettings()));
    } else if (this.currentTab === 'browse') {
      items.push(this.createTitleMenuItem($r('app.media.ic_view_list'), $r('app.string.menu_display_as_list'), () => {
        void this.toggleDisplayAsList();
      }));
      items.push(this.createTitleMenuItem($r('app.media.ic_network_big'), $r('app.string.menu_browse_network'),
        () => NavController.pushSecondary('NETWORK')));
      items.push(this.createTitleMenuItem($r('app.media.ic_favorite'), $r('app.string.menu_favorite_server'),
        () => this.openFavoriteServer()));
    }
    items.push(this.createTitleMenuItem($r('app.media.ic_incognito'), $r('app.string.incognito_mode'),
      () => this.toggleIncognito()));
    items.push(this.createTitleMenuItem($r('app.media.ic_refresh'),
      this.currentTab === 'more' ? $r('app.string.menu_refresh_history') : $r('app.string.menu_refresh'), () => {
        void this.refreshCurrentTab();
      }));
    return items;
  }

  private boundScrollers(): Scroller[] {
    return [
      this.videoScroller,
      this.audioArtistScroller,
      this.audioAlbumListScroller,
      this.audioAlbumGridScroller,
      this.audioTrackListScroller,
      this.audioTrackGridScroller,
      this.audioGenreListScroller,
      this.audioGenreGridScroller,
      this.browseScroller,
      this.playlistsScroller,
      this.moreScroller
    ];
  }

  private closeTransientMode(): void {
    if (this.selectionMode) {
      this.requestSelectionAction('exit');
      return;
    }
    this.searchMode = false;
    this.searchQuery = '';
  }

  @Builder
  titleSearchBuilder() {
    Row({ space: 8 }) {
      Search({ value: this.searchQuery, placeholder: $r('app.string.search_in_current_list') })
        .height(40)
        .layoutWeight(1)
        .fontColor($r('app.color.list_title'))
        .placeholderColor($r('app.color.list_subtitle'))
        .backgroundColor($r('app.color.card_background'))
        .defaultFocus(true)
        .onChange((value: string) => {
          this.searchQuery = value;
        })
      if (this.searchQuery.length > 0) {
        Image($r('app.media.ic_close_small'))
          .width(24)
          .height(24)
          .fillColor($r('app.color.list_subtitle'))
          .onClick(() => {
            this.searchQuery = '';
          })
      }
    }
    .width('100%')
    .height(SEARCH_ROW_HEIGHT)
    .padding({ left: 12, right: 12, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  titleBottomBuilder() {
    Column() {
      if (this.searchMode && !this.selectionMode) {
        this.titleSearchBuilder()
      }
      if (this.currentTab === 'audio') {
        Row() {
          CapsuleSegmentButtonV2({
            items: this.audioSegmentItems,
            selectedIndex: this.audioBrowser.tabIndex,
            $selectedIndex: (index: number) => this.audioTabsController.changeIndex(index),
            itemSelectedBackgroundColor: this.audioSegmentSelectedBackground,
            itemSelectedFontColor: this.audioSegmentSelectedText,
            enableStateAnimation: true,
            backgroundSystemMaterial: new uiMaterial.ImmersiveMaterial({
              style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
              colorInvert: true,
              interactive: true,
              lightEffect: { color: $r('app.color.orange500') },
            }),
          })
            .width('100%')
        }
        .width('100%')
        .height(AUDIO_SEGMENT_ROW_HEIGHT)
        .padding({ left: 12, right: 12 })
        .alignItems(VerticalAlign.Center)
      }
    }
    .width('100%')
  }

  /** 显示设置 BottomSheet(自定义组件 builder 必须 .width('100%'))。 */
  @Builder
  displaySettingsSheet() {
    DisplaySettingsDialog({
      onClose: () => this.showDisplaySettings = false,
      onDisplayModeChange: () => this.displaySettingsVersion++,
    })
      .width('100%')
  }

  /** 音频显示设置 BottomSheet。 */
  @Builder
  audioDisplaySettingsSheet() {
    AudioDisplaySettingsDialog({
      onClose: () => this.showAudioDisplaySettings = false,
      onDisplayModeChange: () => this.audioSettingsVersion++,
    })
      .width('100%')
  }

  build() {
    HdsNavDestination() {
      Column() {
        if (this.scanning) {
          Row() {
            Progress({ value: 50, total: 100, type: ProgressType.Linear })
              .layoutWeight(1)
              .height(4)
              .color(AppColors.orange500)
          }
          .width('100%').padding(8)
        }

        Stack({ alignContent: Alignment.Bottom }) {
          HdsTabs({
            controller: this.tabsController,
            barPosition: BarPosition.End,
            index: this.currentTabIndex,
          }) {
            TabContent() {
              VideoGridPage({
                contentScroller: this.videoScroller,
                settingsVersion: this.displaySettingsVersion,
                searchMode: this.searchMode,
                searchQuery: this.searchQuery,
                selectionActionVersion: this.selectionActionVersion,
                selectionActionType: this.selectionActionType,
                onSearchGlobal: () => {
                  this.searchMode = false;
                  this.searchQuery = '';
                  NavController.push('Search');
                },
                onSelectionChange: (active: boolean, count: number) => {
                  this.updateSelection('video', active, count);
                },
              })
            }
            .tabBar(this.tabBarStyle(VLC_TABS[0]))

            TabContent() {
              AudioBrowserPage({
                vm: this.audioBrowser,
                controller: this.audioTabsController,
                active: this.pageShown && this.currentTab === 'audio',
                artistScroller: this.audioArtistScroller,
                albumListScroller: this.audioAlbumListScroller,
                albumGridScroller: this.audioAlbumGridScroller,
                trackListScroller: this.audioTrackListScroller,
                trackGridScroller: this.audioTrackGridScroller,
                genreListScroller: this.audioGenreListScroller,
                genreGridScroller: this.audioGenreGridScroller,
                settingsVersion: this.audioSettingsVersion,
                searchMode: this.searchMode,
                searchQuery: this.searchQuery,
                goToArtistName: this.goToArtistName,
                goToArtistVersion: this.goToArtistVersion,
                selectionActionVersion: this.audioSelectionActionVersion,
                selectionActionType: this.audioSelectionActionType,
                onSelectionChange: (active: boolean, count: number, allSelected: boolean) => {
                  this.updateSelection('audio', active, count, allSelected);
                },
                onSearchGlobal: () => {
                  this.searchMode = false;
                  this.searchQuery = '';
                  NavController.push('Search');
                },
              })
            }
            .tabBar(this.tabBarStyle(VLC_TABS[1]))

            TabContent() {
              MainBrowserPage({ contentScroller: this.browseScroller })
            }
            .tabBar(this.tabBarStyle(VLC_TABS[2]))

            TabContent() {
              PlaylistsPage({
                contentScroller: this.playlistsScroller,
                searchMode: this.searchMode,
                searchQuery: this.searchQuery,
                currentTab: this.currentTab,
                playlistsVersion: this.playlistsVersion,
                onSearchGlobal: () => {
                  this.searchMode = false;
                  this.searchQuery = '';
                  NavController.push('Search');
                },
              })
            }
            .tabBar(this.tabBarStyle(VLC_TABS[3]))

            TabContent() {
              MorePage({ contentScroller: this.moreScroller })
            }
            .tabBar(this.tabBarStyle(VLC_TABS[4]))
          }
          .width('100%')
          .height('100%')
          .barWidth(328)
          .barHeight(64)
          .divider({ mode: DividerMode.NONE })
          .vertical(false)
          .barPosition(BarPosition.End)
          .barOverlap(true)
          .barFloatingStyle({
            barBottomMargin: 28,
            systemMaterialEffect: {
              materialType: hdsMaterial.MaterialType.ADAPTIVE,
              materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE,
            },
            lightColor: $r('app.color.orange500')
          })
          .scrollable(false)
          .cachedMaxCount(VLC_TABS.length, TabsCacheMode.CACHE_BOTH_SIDE)
          .onChange((index: number) => this.onTabIndexChange(index))
          .bindSheet(this.showFavoriteServer, this.favoriteServerSheet(), {
            radius: NATIVE_BOTTOM_SHEET_RADIUS,
            height: SheetSize.FIT_CONTENT,
            dragBar: true,

            showClose: false,
            onDisappear: () => this.showFavoriteServer = false,
          })

          MiniPlayer({ expansionHeight: this.miniPlayerExpansionHeight })
            .width('100%')
            .margin({ bottom: 100 })
        }.borderRadius(16)
        .onAreaChange((_oldArea: Area, area: Area) => {
          this.miniPlayerExpansionHeight = Math.max(160, Number(area.height) - 108);
        })
        .layoutWeight(1)
        .width('100%')

      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.background_default'))
      .bindSheet(this.showDisplaySettings, this.displaySettingsSheet(), {
        radius: NATIVE_BOTTOM_SHEET_RADIUS,
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        dragBar: false,
        backgroundColor: $r('app.color.bottom_sheet_background'),
        showClose: false,
        scrollSizeMode: ScrollSizeMode.CONTINUOUS,
        onDisappear: () => {
          this.showDisplaySettings = false;
          this.displaySettingsVersion++;
        },
      })
    }
    .titleBar({
      avoidLayoutSafeArea: true,
      enableComponentSafeArea: true,
      padding: {
        start: LengthMetrics.vp(5),
        end: LengthMetrics.vp(5)
      },
      style: {
        scrollEffectOpts: {
          enableScrollEffect: true,
          scrollEffectType: ScrollEffectType.IMMERSIVE_GRADIENT_BLUR,
          blurEffectiveStartOffset: LengthMetrics.vp(0),
          blurEffectiveEndOffset: LengthMetrics.vp(20)
        },
        systemMaterialEffect: {
          materialType: hdsMaterial.MaterialType.ADAPTIVE,
          materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE
        },
        originalStyle: {
          backgroundStyle: {
            backgroundColor: $r('sys.color.ohos_id_color_background')
          },
          contentStyle: {
            titleStyle: {
              mainTitleColor: $r('sys.color.font_primary'),
              subTitleColor: $r('sys.color.font_secondary')
            },
            menuStyle: {
              backgroundColor: $r('sys.color.comp_background_tertiary'),
              iconColor: $r('sys.color.icon_primary')
            },
            backIconStyle: {
              backgroundColor: $r('sys.color.comp_background_tertiary'),
              iconColor: $r('sys.color.icon_primary')
            }
          }
        },
        scrollEffectStyle: {
          backgroundStyle: {
            backgroundColor: $r('sys.color.ohos_id_color_background_transparent')
          },
          contentStyle: {
            titleStyle: {
              mainTitleColor: $r('sys.color.font_primary'),
              subTitleColor: $r('sys.color.font_secondary')
            },
            menuStyle: {
              backgroundColor: $r('sys.color.comp_background_tertiary'),
              iconColor: $r('sys.color.icon_primary')
            },
            backIconStyle: {
              backgroundColor: $r('sys.color.comp_background_tertiary'),
              iconColor: $r('sys.color.icon_primary')
            }
          }
        }
      },
      content: {
        title: {
          mainTitle: this.selectionMode ? $r('app.string.library_selection_count', this.selectionCount) :
            $r('app.string.app_name')
        },
        subIcon: {
          content: {
            icon: this.incognitoMode ? $r('app.media.ic_incognito') : $r('app.media.Layer1'),
            label: $r('app.string.app_name'),
            isEnabled: false
          }
        },
        backIcon: {
          icon: $r('app.media.ic_arrow_back'),
          label: '退出',
          action: () => this.closeTransientMode()
        },
        menu: {
          value: this.titleMenuItems(),
          maxCount: 3
        },
        bottomBuilder: this.currentTab === 'audio' || (this.searchMode && !this.selectionMode) ? {
          builder: (): void => this.titleBottomBuilder(),
          height: (this.currentTab === 'audio' ? AUDIO_SEGMENT_ROW_HEIGHT : 0) +
            (this.searchMode && !this.selectionMode ? SEARCH_ROW_HEIGHT : 0)
        } : undefined,
        divider: {
          showType: DividerShowType.AUTO
        }
      }
    })
    .titleMode(HdsNavDestinationTitleMode.MINI)
    .hideBackButton(!this.searchMode && !this.selectionMode)
    .hideToolBar(true)
    .bindToScrollable(this.boundScrollers())
    .dynamicHideTitleBar({
      hideTitleArea: false,
      hideBottomBuilder: this.currentTab !== 'audio',
      hideStatusBar: false,
      mode: HideMode.SCROLL_UP
    })
    .onShown(() => {
      this.pageShown = true;
      // 从 VideoPlayer/AudioPlayer 等子页面返回时触发,
      // 自增版本号让 PlaylistsPage 通过 @Monitor('playlistsVersion') 重新拉数据。
      this.playlistsVersion++;
      // 消费 AudioPlayer "转到艺人"请求:切到音频 tab,派发给 AudioBrowserPage 定位到该艺人。
      const artist = AudioBrowserRequest.consumeArtist();
      if (artist.length > 0) {
        this.onTabChange('audio');
        this.goToArtistName = artist;
        this.goToArtistVersion++;
      }
    })
    .onHidden(() => {
      this.pageShown = false;
    })
    .onBackPressed(() => {
      // 选择模式优先退出选择,搜索模式其次退出搜索,最后交给系统
      if (this.selectionMode) {
        this.requestSelectionAction('exit');
        return true;
      }
      if (this.searchMode) {
        this.searchMode = false;
        this.searchQuery = '';
        return true;
      }
      return false;
    })
    .bindSheet(this.showAudioDisplaySettings, this.audioDisplaySettingsSheet(), {
      radius: NATIVE_BOTTOM_SHEET_RADIUS,
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      dragBar: false,
      backgroundColor: $r('app.color.bottom_sheet_background'),
      showClose: false,
      scrollSizeMode: ScrollSizeMode.CONTINUOUS,
      onDisappear: () => {
        this.showAudioDisplaySettings = false;
        this.audioSettingsVersion++;
      },
    })
  }

  /** 收藏服务器 BottomSheet(复用 NetworkServerDialog)。 */
  @Builder
  favoriteServerSheet() {
    Column() {
      NetworkServerDialog({
        title: '收藏服务器',
        onClose: () => this.showFavoriteServer = false,
      }).width('100%')
    }
    .width('100%')
    .backgroundColor($r('sys.color.background_primary'))
  }
}
