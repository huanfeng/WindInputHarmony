// 移植自安卓 app/src/test/.../core/ClipImagesTest.kt（用例一一对应）
// 同步来的图片在剪贴板历史里的纯逻辑，以及读图 / 插图的判定。
import { describe, expect, it } from 'vitest';
import { ClipEntries, ClipEntry } from '../../../entry/src/main/ets/core/ClipEntries';
import {
  CachedImage, ClipByteInput, ClipImageDecision, ClipImageRead, ClipImageReadKind, ClipImages, EditorToken,
} from '../../../entry/src/main/ets/core/ClipImages';
import { IMAGE_MAX_HINT, IMAGES_DESC } from '../../../entry/src/main/ets/settings/sync/ClipSyncModel';
import { clampImageMb, CLIP_IMAGE_MAX_MB, ClipNotify } from '../../../entry/src/main/ets/settings/sync/SyncModel';

const MAX = ClipImages.maxBytes(50);
const thumb = new Uint8Array([0x89, 0x50]);

class BytesInput implements ClipByteInput {
  private pos = 0;
  private readonly data: Uint8Array;

  constructor(data: Uint8Array) {
    this.data = data;
  }

  read(buf: Uint8Array): number {
    const part = this.data.subarray(this.pos, this.pos + buf.length);
    buf.set(part);
    this.pos += part.length;
    return part.length;
  }
}

class ThrowingInput implements ClipByteInput {
  private readonly error: Error;

  constructor(error: Error) {
    this.error = error;
  }

  read(_buf: Uint8Array): number {
    throw this.error;
  }
}

function bytes(n: number): Uint8Array {
  return new Uint8Array(n).map((_v, i) => i % 251);
}

function sameBytes(r: ClipImageRead, b: Uint8Array): boolean {
  return r.kind === ClipImageReadKind.OK && Buffer.compare(r.png, b) === 0;
}

/** 恰好只有一条时取它（同 Kotlin 的 list().single()） */
function single(c: ClipEntries): ClipEntry {
  const l = c.list();
  expect(l.length).toBe(1);
  return l[0];
}

describe('ClipImages', () => {
  it('imageOfferIsListedOnceAndNeverPersisted', () => {
    const c = new ClipEntries();
    c.add('本机', 1);
    expect(c.addImageFromSync('desk-1-0001', '书房', 2048, thumb, 2)).toBe(true);
    expect(c.addImageFromSync('desk-1-0001', '书房', 2048, thumb, 3), '同 id 不重复收').toBe(false);
    const img = c.list()[0];
    expect(img.syncId).toEqual('desk-1-0001');
    expect(img.imageSize).toEqual(2048);
    expect(img.from).toEqual('书房');
    expect(c.persistable().map((i) => i.text)).toEqual(['本机']);
  });

  it('imageEntriesAreRemovedByIdAndCannotBePinned', () => {
    const c = new ClipEntries();
    c.addImageFromSync('a', '书房', 10, thumb, 1);
    c.addImageFromSync('b', '书房', 10, thumb, 2);
    expect(c.setPinned('', true), '图片不能置顶（原图不在本机）').toBe(false);
    expect(c.removeSync('a')).toBe(true);
    expect(c.list().map((i) => i.syncId)).toEqual(['b']);
    expect(c.removeSync('a')).toBe(false);
  });

  it('imagesCountTowardsTheCap', () => {
    const c = new ClipEntries(2);
    c.addImageFromSync('a', 'x', 1, thumb, 1);
    c.add('t', 2);
    c.addImageFromSync('b', 'x', 1, thumb, 3);
    expect(c.list().map((i) => i.syncId)).toEqual(['b', null]);
  });

  it('labelNamesDeviceAndSize', () => {
    expect(ClipImages.label('书房', 1572864)).toEqual('[图片] 来自 书房（1.5 MB）');
    expect(ClipImages.label('', 2048)).toEqual('[图片] 来自 其他设备（2 KB）');
    expect(ClipImages.label('手机', 300)).toEqual('[图片] 来自 手机（300 B）');
  });

  it('readDecisionNeedsImagesSwitchAndImageMime', () => {
    expect(ClipImages.readDecision(false, ['image/png'], 10, MAX)).toEqual(ClipImageDecision.SKIP);
    expect(ClipImages.readDecision(true, ['text/plain'], 10, MAX)).toEqual(ClipImageDecision.SKIP);
    expect(ClipImages.readDecision(true, ['image/png'], 10, MAX)).toEqual(ClipImageDecision.PNG);
    expect(ClipImages.readDecision(true, ['image/jpeg'], 10, MAX)).toEqual(ClipImageDecision.CONVERT);
    expect(ClipImages.readDecision(true, ['image/png'], MAX + 1, MAX)).toEqual(ClipImageDecision.TOO_LARGE);
    // 大小未知（-1）先读，读时再按上限截
    expect(ClipImages.readDecision(true, ['image/png'], -1, MAX)).toEqual(ClipImageDecision.PNG);
  });

  it('commitContentOnlyWhenEditorAcceptsPng', () => {
    expect(ClipImages.editorAcceptsPng(['image/*'])).toBe(true);
    expect(ClipImages.editorAcceptsPng(['image/gif', 'image/png'])).toBe(true);
    expect(ClipImages.editorAcceptsPng(['*/*'])).toBe(true);
    expect(ClipImages.editorAcceptsPng(['image/gif'])).toBe(false);
    expect(ClipImages.editorAcceptsPng([])).toBe(false);
    expect(ClipImages.editorAcceptsPng(null)).toBe(false);
  });

  it('textEntryHasNoImage', () => {
    const c = new ClipEntries();
    c.add('t', 1);
    expect(single(c).imageSize).toBeNull();
  });

  it('settingsSwitchTextMatchesDesktop', () => {
    expect(IMAGES_DESC).toEqual('同步复制的图片');
  });

  // ---- 取回的明文图片在 cacheDir 里的留存（至多 1 张、至多 2 分钟） ----

  it('cachedImageExpiresAfterTwoMinutes', () => {
    const now = 1000000;
    const files = [
      new CachedImage('young', now - ClipImages.MAX_KEEP_MS + 1), new CachedImage('old', now - ClipImages.MAX_KEEP_MS),
    ];
    expect(ClipImages.expiredImages(files, now, ClipImages.KEEP_IMAGES)).toEqual(['old']);
  });

  it('atMostOneCachedImageIsKept', () => {
    const now = 1000000;
    const files = [new CachedImage('a', now - 3), new CachedImage('c', now - 1), new CachedImage('b', now - 2)];
    expect(ClipImages.expiredImages(files, now, ClipImages.KEEP_IMAGES)).toEqual(['b', 'a']);
  });

  it('startupStopAndNextFetchClearEveryCachedImage', () => {
    const now = 1000000;
    const files = [new CachedImage('a', now), new CachedImage('b', now - 1)];
    // 进程启动、键盘收起、下一次取图前都按「一张不留」清
    expect(new Set(ClipImages.expiredImages(files, now, 0))).toEqual(new Set(['a', 'b']));
  });

  // ---- 读本机剪贴板图片失败与超限分开提示 ----

  it('readFailureIsNotReportedAsTooLarge', () => {
    expect(ClipImages.readNotice(ClipImageRead.failed(), 2)).toEqual(ClipImages.READ_FAILED);
    expect(ClipImages.readNotice(ClipImageRead.tooLarge(), 2)).toEqual('图片超过 2 MB，未同步');
    const big = new Uint8Array(2 * 1024 * 1024 + 1);
    expect(ClipImages.readNotice(ClipImageRead.ok(big), 2)).toEqual(ClipImages.tooLarge(2));
    expect(ClipImages.readNotice(ClipImageRead.ok(big), 3), '上限随设置').toBeNull();
    expect(ClipImages.readNotice(ClipImageRead.ok(new Uint8Array([1])), 2)).toBeNull();
  });

  // 取图要几十秒：点选时记下的输入框与完成时的不同（换了应用 / 输入框），不能插进去
  it('commitOnlyIntoTheEditorTappedFrom', () => {
    const tapped = new EditorToken(3, 'com.chat', 7);
    expect(ClipImages.sameEditor(tapped, new EditorToken(3, 'com.chat', 7))).toBe(true);
    expect(ClipImages.sameEditor(tapped, new EditorToken(4, 'com.other', 2)), '换了应用').toBe(false);
    expect(ClipImages.sameEditor(tapped, new EditorToken(3, 'com.chat', 8)), '同应用换了输入框').toBe(false);
    expect(ClipImages.sameEditor(tapped, new EditorToken(5, 'com.chat', 7)), '切走又切回来也算换过').toBe(false);
    expect(ClipImages.sameEditor(null, new EditorToken(3, 'com.chat', 7)), '没记下就不插').toBe(false);
    expect(ClipImages.sameEditor(tapped, null), '键盘已收起').toBe(false);
  });

  // 缩略图先只读尺寸：过大拒绝，偏大按 2 的幂缩到 1024 内
  it('thumbnailDecodeIsBounded', () => {
    expect(ClipImages.thumbSampleSize(160, 90)).toEqual(1);
    expect(ClipImages.thumbSampleSize(1024, 1024)).toEqual(1);
    expect(ClipImages.thumbSampleSize(2048, 100)).toEqual(2);
    expect(ClipImages.thumbSampleSize(100, 4096)).toEqual(4);
    expect(ClipImages.thumbSampleSize(4097, 10), '太大直接不解').toBeNull();
    expect(ClipImages.thumbSampleSize(0, 10)).toBeNull();
    expect(ClipImages.thumbSampleSize(-1, -1)).toBeNull();
  });

  // ---- 读本机剪贴板图片：按已知大小预分配、不超过上限、OOM 不崩 ----

  it('readAllExactKnownSizeReturnsSameBytes', () => {
    const b = bytes(300000);
    const r = ClipImages.readAll(new BytesInput(b), b.length, 1000000);
    expect(sameBytes(r, b)).toBe(true);
  });

  it('readAllUnknownOrWrongSizeStillReadsEverything', () => {
    const b = bytes(200000);
    for (const declared of [-1, 10, 500000]) {
      const r = ClipImages.readAll(new BytesInput(b), declared, 1000000);
      expect(sameBytes(r, b), `declared=${declared}`).toBe(true);
    }
  });

  it('readAllStopsAtTheLimit', () => {
    const b = bytes(200001);
    expect(ClipImages.readAll(new BytesInput(b), -1, 200000)).toEqual(ClipImageRead.tooLarge());
    // 已知大小超限：不读
    const never = new ThrowingInput(new Error('不该读'));
    expect(ClipImages.readAll(never, 300000, 200000)).toEqual(ClipImageRead.tooLarge());
  });

  it('readAllTurnsOutOfMemoryIntoANotice', () => {
    const oom = new ThrowingInput(new RangeError('Array buffer allocation failed'));
    const r = ClipImages.readAll(oom, -1, 200000);
    expect(r).toEqual(ClipImageRead.tooBig());
    expect(ClipImages.readNotice(r, 50)).toEqual(ClipImages.OUT_OF_MEMORY);
  });

  it('phoneCapsImageLimitAt50Mb', () => {
    expect(CLIP_IMAGE_MAX_MB).toEqual(50);
    expect(clampImageMb(200)).toEqual(50);
    expect(clampImageMb(0)).toEqual(1);
    expect(IMAGE_MAX_HINT.includes('手机端最多 50 MB')).toBe(true);
  });

  // 鸿蒙补充：剪贴板位图的类型是 pixelMap，按需要转 PNG 的图片算
  it('pixelMapIsConverted', () => {
    expect(ClipImages.readDecision(true, ['pixelMap'], -1, MAX)).toBe(ClipImageDecision.CONVERT);
    expect(ClipImages.readDecision(false, ['pixelMap'], -1, MAX)).toBe(ClipImageDecision.SKIP);
  });

  // 鸿蒙补充：读错误不是内存不够，照抛给调用方
  it('readAllPassesOtherErrorsOn', () => {
    expect(() => ClipImages.readAll(new ThrowingInput(new Error('来源已失效')), -1, 100)).toThrow('来源已失效');
  });

  // 鸿蒙补充：收到图片的两种文案（安卓没有单测）
  it('receivedTexts', () => {
    expect(ClipImages.receivedToast('书房', ClipNotify.OFF)).toBeNull();
    expect(ClipImages.receivedToast('书房', ClipNotify.BRIEF)).toBe('收到来自 书房 的图片');
    expect(ClipImages.receivedToast(' ', ClipNotify.FULL)).toBe('收到来自 其他设备 的图片，可在剪贴板面板取用');
    expect(ClipImages.receivedLine('书房', ClipNotify.FULL, 1)).toBe('收到图片 · 书房 · 在剪贴板面板');
    expect(ClipImages.receivedLine('', ClipNotify.BRIEF, 3)).toBe('收到 3 张图片 · 其他设备');
  });
});
