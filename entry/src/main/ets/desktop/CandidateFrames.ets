// 电脑形态候选窗：渲染器的建立与帧 → PixelMap。
import { image } from '@kit.ImageKit';
import { DesktopCandidateRenderer } from 'libwind_harmony.so';
import type { DesktopCandidateFrame, HostGlyphs } from 'libwind_harmony.so';
import { HostCanvas } from './HostCanvas';

/** 建渲染器：量宽、画字回调同一块宿主画布 */
export function createDesktopRenderer(): DesktopCandidateRenderer {
  const host = new HostCanvas();
  return new DesktopCandidateRenderer(
    (text: string, font: string): number[] => host.measure(text, font),
    (text: string, font: string, x0: number, x1: number, ink: number): HostGlyphs =>
      host.draw(text, font, x0, x1, ink));
}

/** 一帧（直通 alpha RGBA）→ PixelMap */
export function frameToPixelMap(f: DesktopCandidateFrame): image.PixelMap {
  const bytes = f.rgba;
  const buf = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
  const opts: image.InitializationOptions = {
    size: { width: f.width, height: f.height },
    srcPixelFormat: image.PixelMapFormat.RGBA_8888,
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    alphaType: image.AlphaType.UNPREMUL,
    editable: false,
  };
  return image.createPixelMapSync(buf, opts);
}
