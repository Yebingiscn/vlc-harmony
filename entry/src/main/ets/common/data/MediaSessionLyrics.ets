import { util } from '@kit.ArkTS';
import { LyricsDocument } from './EmbeddedLyrics';

const MAX_LYRIC_BYTES: number = 40959; // AVMetadata requires fewer than 40960 UTF-8 bytes.

export class MediaSessionLyrics {
  private static readonly encoder: util.TextEncoder = new util.TextEncoder();

  static toLrc(document: LyricsDocument): string {
    if (!document.timed) {
      return '';
    }
    const rows: string[] = [];
    let bytes: number = 0;
    for (const line of document.lines) {
      const centiseconds: number = Math.floor(line.time / 10);
      const minutes: string = Math.floor(centiseconds / 6000).toString().padStart(2, '0');
      const seconds: string = Math.floor(centiseconds / 100 % 60).toString().padStart(2, '0');
      const fraction: string = (centiseconds % 100).toString().padStart(2, '0');
      const row: string = `[${minutes}:${seconds}.${fraction}]${MediaSessionLyrics.flatten(line.text)}`;
      const rowBytes: number = MediaSessionLyrics.encoder.encodeInto(row).length + (rows.length > 0 ? 2 : 0);
      if (bytes + rowBytes > MAX_LYRIC_BYTES) {
        break;
      }
      rows.push(row);
      bytes += rowBytes;
    }
    return rows.join('\r\n');
  }

  static singleLine(text: string): string {
    const line: string = MediaSessionLyrics.flatten(text);
    if (line.length === 0) {
      return '';
    }
    const bytes: Uint8Array = MediaSessionLyrics.encoder.encodeInto(line);
    if (bytes.length <= MAX_LYRIC_BYTES) {
      return line;
    }
    let end: number = MAX_LYRIC_BYTES;
    while ((bytes[end] & 0xc0) === 0x80) {
      end--;
    }
    return util.TextDecoder.create('utf-8').decodeToString(bytes.subarray(0, end));
  }

  private static flatten(text: string): string {
    return text.replace(/[\r\n]+/g, ' / ').trim();
  }
}
