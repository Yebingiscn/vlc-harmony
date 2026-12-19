import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import test from 'node:test';

const read = path => readFileSync(new URL('../entry/src/main/ets/' + path, import.meta.url), 'utf8');
const page = read('pages/AudioPlayerPage.ets');
const app = read('common/data/AppContext.ets').replace(/^import .*$/gm, '').replace('export class', 'class');
const vm = page.slice(page.indexOf('class AudioPlayerViewModel'), page.indexOf('@ComponentV2'))
  .replaceAll('@Trace ', '');
const visibility = page.slice(page.indexOf('private readonly visibilityChanged'), page.indexOf('aboutToAppear():'));
const factory = new Function('PlaybackService', 'PlaybackHistory', 'PlayState', 'hilog', 'PlaybackMode',
  stripTypeScriptTypes(app + '\n' + vm + '\nclass Page {\n' + visibility + '\n}\n') +
  'return { AppContext, AudioPlayerViewModel, Page };');

test('background track changes preserve history and resume from the latest snapshot once', () => {
  let uri = 'first';
  let position = 1000;
  const history = [];
  const service = {
    getCurrent: () => ({ uri }),
    getInstance: () => ({ getAudioSeekTarget: () => -1 }),
    snapshot: () => ({ title: uri, artist: '', position, state: 1, artworkPath: uri + '.jpg' })
  };
  const { AppContext, AudioPlayerViewModel, Page } = factory(service,
    { record: id => history.push(id) }, { PLAYING: 1, IDLE: 0 }, { info() {}, warn() { assert.fail(); } },
    { Sequence: 0 });
  const model = new AudioPlayerViewModel();
  let updates = 0;
  model.onProgress = () => updates++;
  const screen = Object.assign(new Page(), { vm: model, lyricVersion: 1, lyricsVisible: true,
    stopLyricClock() {} });
  AppContext.onVisibility(screen.visibilityChanged);
  model.onChange(service.snapshot());
  AppContext.notifyAppBackground();
  for (uri of ['second', 'third']) model.onChange(service.snapshot());
  assert.equal(screen.lyricVersion, 2);
  assert.equal(updates, 1);
  assert.equal(model.title, 'first');
  position = 26544;
  AppContext.setForeground(true);
  AppContext.setForeground(true);
  assert.equal(updates, 2);
  assert.equal(model.title, 'third');
  assert.equal(model.position, 26544);
  assert.equal(model.artworkPath, 'third.jpg');
  assert.equal(screen.snapLyricsOnReturn, true);
  assert.deepEqual(history, ['first', 'second', 'third']);
  AppContext.offVisibility(screen.visibilityChanged);
  AppContext.notifyAppBackground();
  assert.equal(screen.lyricVersion, 2);
});
