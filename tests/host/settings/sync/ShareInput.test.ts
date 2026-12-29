// 移植自安卓 app/src/test/java/com/windinput/ime/settings/ShareInputTest.kt（29 例全部移植）。
// 安卓的流是 content://<FileProvider authority>，鸿蒙是 file://<包名>，自家判定的用例按此改了写法；
// readExtras 在鸿蒙是 readItems（一次给出整批记录）。末尾「系统分享面板的记录」是鸿蒙自己的换算，另加。
import { describe, expect, it } from 'vitest';
import * as ShareInput from '../../../../entry/src/main/ets/settings/sync/ShareInput';
import {
  CopyEnd, CopyResult, FileStep, ImageStep, PlanFiles, PlanImages, PlanReject, PlanText, ShareKind, ShareReject,
  ShareRetry, StreamRef,
} from '../../../../entry/src/main/ets/settings/sync/ShareInput';
import type { ByteSource, ShareItem } from '../../../../entry/src/main/ets/settings/sync/ShareInput';

const pkg = 'com.windinput.ime';
const reject = (r: ShareReject): PlanReject => new PlanReject(r);
const bytes = (...b: number[]): Uint8Array => Uint8Array.from(b);
const ascii = (s: string): Uint8Array => Uint8Array.from([...s].map((c) => c.charCodeAt(0)));
const heic = Uint8Array.from([0, 0, 0, 0x18, ...ascii('ftypheic')]);
const times = <T>(n: number, v: T): T[] => new Array<T>(n).fill(v);

/** 分块给出 data */
function source(data: Uint8Array, chunk: number = 256): ByteSource {
  let at = 0;
  return {
    read: async () => {
      const c = data.slice(at, at + chunk);
      at += c.length;
      return c;
    },
  };
}

class Sink {
  got: number[] = [];
  async write(c: Uint8Array): Promise<void> {
    this.got.push(...c);
  }
}

describe('ShareInputTest', () => {
  it('mimeKinds', () => {
    expect(ShareInput.kindOf('image/jpeg')).toBe(ShareKind.IMAGE);
    expect(ShareInput.kindOf('IMAGE/PNG')).toBe(ShareKind.IMAGE);
    expect(ShareInput.kindOf('image/*')).toBe(ShareKind.IMAGE);
    expect(ShareInput.kindOf('text/plain')).toBe(ShareKind.TEXT);
    expect(ShareInput.kindOf('text/plain; charset=utf-8')).toBe(ShareKind.TEXT);
    expect(ShareInput.kindOf('application/pdf')).toBe(ShareKind.OTHER);
    expect(ShareInput.kindOf(null)).toBe(ShareKind.OTHER);
  });

  it('textPlan', () => {
    expect(ShareInput.plan('text/plain', '你好', [])).toEqual(new PlanText('你好'));
    expect(ShareInput.plan('text/plain', '  \n', [])).toEqual(reject(ShareReject.EMPTY));
    expect(ShareInput.plan('text/plain', null, [])).toEqual(reject(ShareReject.EMPTY));
  });

  it('textTooLongCountsUtf8Bytes', () => {
    const ok = 'a'.repeat(ShareInput.MAX_TEXT_BYTES);
    expect(ShareInput.plan('text/plain', ok, [])).toEqual(new PlanText(ok));
    expect(ShareInput.plan('text/plain', ok + 'a', [])).toEqual(reject(ShareReject.TEXT_TOO_LONG));
    // 汉字 3 字节：6000 个汉字 18000 字节超限，字符数却没超
    expect(ShareInput.plan('text/plain', '中'.repeat(6000), [])).toEqual(reject(ShareReject.TEXT_TOO_LONG));
  });

  it('imagePlanSingleAndMultiple', () => {
    expect(ShareInput.plan('image/jpeg', null, ['image/jpeg'])).toEqual(new PlanImages(1));
    expect(ShareInput.plan('image/*', null, ['image/png', 'image/webp', null])).toEqual(new PlanImages(3));
  });

  it('imagePlanRejectsNonImageStreams', () => {
    expect(ShareInput.plan('image/*', null, ['image/png', 'application/pdf'])).toEqual(reject(ShareReject.UNSUPPORTED));
  });

  it('imagePlanWithoutStreamIsEmpty', () => {
    expect(ShareInput.plan('image/png', null, [])).toEqual(reject(ShareReject.EMPTY));
  });

  it('imageIntentWithTextFallsBackToStreamOnly', () => {
    // 图片分享常附带文字（标题、链接），以图片为准
    expect(ShareInput.plan('image/png', '标题', ['image/png'])).toEqual(new PlanImages(1));
  });

  it('otherMimeIsUnsupported', () => {
    expect(ShareInput.plan('video/mp4', null, ['video/mp4'])).toEqual(reject(ShareReject.UNSUPPORTED));
    expect(ShareInput.plan(null, null, [])).toEqual(reject(ShareReject.UNSUPPORTED));
  });

  it('textWithStreamPrefersText', () => {
    expect(ShareInput.plan('text/plain', 'x', ['text/plain'])).toEqual(new PlanText('x'));
  });

  it('sniffImageMagic', () => {
    const sniff = ShareInput.sniffImageMime;
    expect(sniff(bytes(0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0))).toBe('image/png');
    expect(sniff(bytes(0xFF, 0xD8, 0xFF, 0xE0))).toBe('image/jpeg');
    expect(sniff(ascii('GIF89a..'))).toBe('image/gif');
    expect(sniff(ascii('GIF87a'))).toBe('image/gif');
    expect(sniff(ascii('RIFF\0\0\0\0WEBPVP8 '))).toBe('image/webp');
    expect(sniff(ascii('BM\0\0'))).toBe('image/bmp');
    // HEIC（ftypheic）不认：要转 PNG
    expect(sniff(heic)).toBeNull();
    // RIFF 但不是 WEBP（如 WAV）
    expect(sniff(ascii('RIFF\0\0\0\0WAVE'))).toBeNull();
    expect(sniff(bytes(0xFF, 0xD8))).toBeNull();
    expect(sniff(bytes())).toBeNull();
  });

  it('jpegPassesThroughHeicConverts', () => {
    const jpeg = ShareInput.sniffImageMime(bytes(0xFF, 0xD8, 0xFF, 0xE1));
    expect(ShareInput.imageStep(jpeg, 10, 10)).toBe(ImageStep.PASS);
    expect(ShareInput.imageStep(ShareInput.sniffImageMime(heic), 5, 10)).toBe(ImageStep.CONVERT);
  });

  it('imageDecisionRespectsSizeLimit', () => {
    expect(ShareInput.imageStep('image/png', 10, 10)).toBe(ImageStep.PASS);
    expect(ShareInput.imageStep('image/jpeg', 11, 10)).toBe(ImageStep.TOO_LARGE);
    // 要转码的源文件已经超限：转出来的 PNG 只会更大，直接拒绝
    expect(ShareInput.imageStep(null, 11, 10)).toBe(ImageStep.TOO_LARGE);
    // 大小未知
    expect(ShareInput.imageStep(null, -1, 10)).toBe(ImageStep.CONVERT);
  });

  it('sampleSizeKeepsPixelsUnderBudget', () => {
    expect(ShareInput.sampleSize(1000, 1000)).toBe(1);
    expect(ShareInput.sampleSize(4000, 3000)).toBe(1);
    // 12 MP 以内不缩，超过按 2 的幂缩
    expect(ShareInput.sampleSize(8000, 6000)).toBe(2);
    expect(ShareInput.sampleSize(16000, 12000)).toBe(4);
    expect(ShareInput.sampleSize(0, 100)).toBeNull();
    expect(ShareInput.sampleSize(-1, -1)).toBeNull();
    // 声明尺寸大到离谱：不解
    expect(ShareInput.sampleSize(200000, 200000)).toBeNull();
  });

  it('ownAuthorityDetection', () => {
    // 大小写、用户号前缀、userinfo 伪装、端口、结尾点都归一
    for (const a of [pkg, 'COM.WindInput.IME', `10@${pkg}`, `evil@${pkg}`, `${pkg}:80`, `${pkg}.`, ` ${pkg} `,
      `+clone-1+${pkg}`]) {
      expect(ShareInput.isOwnAuthority(a, pkg), a).toBe(true);
    }
  });

  it('foreignAuthorityIsNotOwn', () => {
    // 倒数第二个：userinfo 里写自家名字，真正的 authority 是 @ 后面的；最后一个：包名以本包名为前缀的另一个应用
    for (const a of ['media', null, '', `${pkg}@evil.example`, `${pkg}.dev`]) {
      expect(ShareInput.isOwnAuthority(a, pkg), `${a}`).toBe(false);
    }
  });

  it('screenKeepsOnlyContentStreams', () => {
    const s = ShareInput.screen([
      new StreamRef('file', 'media'), new StreamRef('file', ''), new StreamRef('http', 'example.com'),
      new StreamRef(null, null), new StreamRef('FILE', 'docs'),
    ], pkg);
    expect(s.reject).toBeNull();
    expect(s.keep).toEqual([0, 4]);
  });

  it('screenRejectsOwnProviderWholesale', () => {
    expect(ShareInput.screen([new StreamRef('file', 'media'), new StreamRef('file', pkg)], pkg).reject)
      .toBe(ShareReject.UNSUPPORTED);
  });

  it('screenCapsStreamCount', () => {
    const ok = times(ShareInput.MAX_IMAGES, new StreamRef('file', 'media'));
    expect(ShareInput.screen(ok, pkg).reject).toBeNull();
    const over = ShareInput.screen([...ok, ok[0]], pkg);
    expect(over.reject).toBe(ShareReject.TOO_MANY);
    expect(over.keep).toEqual([]);
  });

  it('planRejectsTooManyImages', () => {
    const mimes = times(ShareInput.MAX_IMAGES + 1, 'image/png');
    expect(ShareInput.plan('image/*', null, mimes)).toEqual(reject(ShareReject.TOO_MANY));
    expect(ShareInput.plan('image/*', null, mimes.slice(1))).toEqual(new PlanImages(ShareInput.MAX_IMAGES));
  });

  // 取分享内容时抛异常（坏包裹、类型不符）当没有可分享内容
  it('readExtrasSwallowsBadParcel', () => {
    expect(ShareInput.readItems(() => {
      throw new Error('bad parcel');
    })).toEqual([]);
    expect(ShareInput.readItems(() => [item({ text: 'hi' })])).toEqual([item({ text: 'hi' })]);
  });

  // 原样直通也要在像素预算内，超了走转码缩小
  it('passThroughRespectsPixelBudget', () => {
    expect(ShareInput.passThrough(4000, 3000)).toBe(true); // 恰 1200 万
    expect(ShareInput.passThrough(4001, 3000)).toBe(false);
    expect(ShareInput.passThrough(30000, 30000)).toBe(false);
    expect(ShareInput.passThrough(0, 100)).toBe(false);
  });

  // 发送被拒后等会话与引擎就绪：就绪即重发，没就绪等到上限才放弃
  it('retryDecisionWaitsThenGivesUp', () => {
    expect(ShareInput.retryDecision(0, true)).toBe(ShareRetry.SEND);
    expect(ShareInput.retryDecision(0, false)).toBe(ShareRetry.WAIT);
    expect(ShareInput.retryDecision(ShareInput.RETRY_WAIT_MS - 1, false)).toBe(ShareRetry.WAIT);
    expect(ShareInput.retryDecision(ShareInput.RETRY_WAIT_MS, false)).toBe(ShareRetry.GIVE_UP);
    // 恰在上限时就绪：仍发
    expect(ShareInput.retryDecision(ShareInput.RETRY_WAIT_MS, true)).toBe(ShareRetry.SEND);
  });

  // ── 任意文件 ──

  // 有流且不全是图片按文件发；全是图片仍走图片；纯文字仍走文字；超过 20 个整体拒绝
  it('anyFilePlan', () => {
    const plan = (m: string | null, t: string | null, s: (string | null)[]) => ShareInput.plan(m, t, s, true);
    expect(plan('application/pdf', null, ['application/pdf'])).toEqual(new PlanFiles(1));
    expect(plan('*/*', null, ['image/png', 'application/zip'])).toEqual(new PlanFiles(2));
    // 文件管理器分享 .txt：类型 text/plain 但带流，按文件发
    expect(plan('text/plain', null, ['text/plain'])).toEqual(new PlanFiles(1));
    // 类型取不到的流也按文件
    expect(plan(null, null, [null])).toEqual(new PlanFiles(1));
    expect(plan('image/*', null, ['image/png', null])).toEqual(new PlanImages(2));
    expect(plan('text/plain', '你好', [])).toEqual(new PlanText('你好'));
    expect(plan('*/*', null, times(ShareInput.MAX_IMAGES + 1, 'application/zip'))).toEqual(reject(ShareReject.TOO_MANY));
    expect(plan('*/*', null, times(ShareInput.MAX_IMAGES, null))).toEqual(new PlanFiles(ShareInput.MAX_IMAGES));
  });

  // 开关关：非图片的流整体拒绝
  it('anyFileOffKeepsStepOneRules', () => {
    expect(ShareInput.plan('application/pdf', null, ['application/pdf'])).toEqual(reject(ShareReject.UNSUPPORTED));
    expect(ShareInput.plan('image/*', null, ['image/png', 'application/zip'])).toEqual(reject(ShareReject.UNSUPPORTED));
    expect(ShareInput.plan('text/plain', null, ['text/plain'])).toEqual(reject(ShareReject.EMPTY));
  });

  // 任意文件同样只收带来源标识的流、拒绝自家的
  it('anyFileStreamsScreenedLikeImages', () => {
    expect(ShareInput.screen([new StreamRef('file', 'docs'), new StreamRef('http', null)], pkg).keep).toEqual([0]);
    expect(ShareInput.screen([new StreamRef('file', 'x@COM.WINDINPUT.IME:1')], pkg).reject).toBe(ShareReject.UNSUPPORTED);
  });

  it('fileNameFallsBack', () => {
    expect(ShareInput.fileName('  报告.pdf ', '123')).toBe('报告.pdf');
    expect(ShareInput.fileName('', 'files/doc.pdf')).toBe('doc.pdf');
    expect(ShareInput.fileName(null, 'doc.pdf')).toBe('doc.pdf');
    expect(ShareInput.fileName(' ', null)).toBe('file');
    expect(ShareInput.fileName(null, 'a/')).toBe('file');
  });

  // 普通文件以描述符长度为准（提供方给的可能不准）；管道只能信提供方
  it('fileSizeResolution', () => {
    expect(ShareInput.fileSize(99, 10, true)).toBe(10);
    expect(ShareInput.fileSize(99, 0, false)).toBe(99);
    expect(ShareInput.fileSize(null, 10, true)).toBe(10);
    expect(ShareInput.fileSize(null, 0, false)).toBe(-1);
    expect(ShareInput.fileSize(-5, null, false)).toBe(-1);
  });

  it('fileStepDecides', () => {
    const max = ShareInput.maxFileBytes(10);
    expect(max).toBe(10 * 1024 * 1024);
    expect(ShareInput.fileStep(true, max, max)).toBe(FileStep.DIRECT);
    expect(ShareInput.fileStep(true, max + 1, max)).toBe(FileStep.TOO_LARGE);
    expect(ShareInput.fileStep(false, -1, max)).toBe(FileStep.COPY);
    expect(ShareInput.fileStep(false, max + 1, max)).toBe(FileStep.TOO_LARGE);
    // 设置上限封顶 2 GiB，下限 1 MB
    expect(ShareInput.maxFileBytes(4096)).toBe(ShareInput.MAX_FILE_BYTES);
    expect(ShareInput.maxFileBytes(0)).toBe(1024 * 1024);
  });

  it('copyCappedStopsAtLimitAndOnCancel', async () => {
    const data = Uint8Array.from({ length: 1000 }, (_, i) => i & 0xff);
    const out = new Sink();
    expect(await ShareInput.copyCapped(source(data), out, 1000)).toEqual(new CopyResult(CopyEnd.OK, 1000));
    expect(out.got).toEqual([...data]);
    expect((await ShareInput.copyCapped(source(data), new Sink(), 999)).end).toBe(CopyEnd.TOO_LARGE);
    expect(await ShareInput.copyCapped(source(bytes()), new Sink(), 0)).toEqual(new CopyResult(CopyEnd.OK, 0));
    let reads = 0;
    const slow: ByteSource = {
      read: async () => {
        reads++;
        return bytes(0);
      },
    };
    expect((await ShareInput.copyCapped(slow, new Sink(), 100, () => reads >= 3)).end).toBe(CopyEnd.CANCELLED);
    expect(reads).toBe(3);
  });
});

function item(init: Partial<ShareItem>): ShareItem {
  return { text: '', uri: '', mime: '', utd: '', name: '', size: -1, ...init };
}

describe('系统分享面板的记录', () => {
  const plan = (items: ShareItem[], anyFile = true) => ShareInput.planItems(items, pkg, anyFile);
  const jpg = item({ uri: 'file://media/Photo/1/a.jpg', utd: 'general.jpeg' });
  const pdf = item({ uri: 'file://docs/storage/Users/currentUser/a.pdf', utd: 'com.adobe.pdf' });

  it('URI 取出处：编码写法先解开', () => {
    expect(StreamRef.of('file://media/Photo/1')).toEqual(new StreamRef('file', 'media'));
    expect(StreamRef.of('file:///data/x')).toEqual(new StreamRef('file', ''));
    expect(StreamRef.of('/data/storage/x')).toEqual(new StreamRef(null, null));
    expect(ShareInput.isOwnAuthority(StreamRef.of('file://com%2Ewindinput.ime/x').authority, pkg)).toBe(true);
  });

  it('全是图片走图片，混了别的按文件，类型未知的单个按文件', () => {
    expect(plan([jpg, item({ uri: 'file://media/2', utd: 'general.file' })]).plan).toEqual(new PlanImages(2));
    expect(plan([jpg, pdf]).plan).toEqual(new PlanFiles(2));
    expect(plan([item({ uri: 'file://docs/x' })]).plan).toEqual(new PlanFiles(1));
    expect(plan([jpg, pdf], false).plan).toEqual(reject(ShareReject.UNSUPPORTED));
  });

  it('有文件以文件为准；只有文字按行拼起来；什么都没有报空', () => {
    const r = plan([item({ text: '标题' }), jpg]);
    expect(r.plan).toEqual(new PlanImages(1));
    expect(r.files).toEqual([jpg]);
    expect(plan([item({ text: 'a' }), item({ text: 'b' })]).plan).toEqual(new PlanText('a\nb'));
    expect(plan([]).plan).toEqual(reject(ShareReject.EMPTY));
    expect(plan([item({ text: ' ' })]).plan).toEqual(reject(ShareReject.EMPTY));
  });

  it('指向本应用沙箱的整体拒绝；没有来源标识的丢掉', () => {
    const own = item({ uri: `file://${pkg}/data/storage/el2/base/files/x` });
    expect(plan([jpg, own]).plan).toEqual(reject(ShareReject.UNSUPPORTED));
    const bare = item({ uri: '/data/storage/el2/base/files/x' });
    expect(plan([bare]).plan).toEqual(reject(ShareReject.UNSUPPORTED));
    expect(plan([bare, jpg]).files).toEqual([jpg]);
  });

  it('lastSegmentOf', () => {
    expect(ShareInput.lastSegmentOf('file://docs/a/%E6%8A%A5%E5%91%8A.pdf?x=1')).toBe('报告.pdf');
    expect(ShareInput.lastSegmentOf('file://docs')).toBeNull();
  });
});
