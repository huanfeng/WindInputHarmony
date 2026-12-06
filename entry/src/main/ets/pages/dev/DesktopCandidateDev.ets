// 开发期调试页：电脑形态候选窗（wind-scene 管线 + 宿主画布）出图，横排 / 竖排各一帧。
// 打开：aa start -a EntryAbility -b com.windinput.ime --ps page pages/dev/DesktopCandidateDev
import { hilog } from '@kit.PerformanceAnalysisKit';
import { image } from '@kit.ImageKit';
import { display } from '@kit.ArkUI';
import { createDesktopRenderer, frameToPixelMap } from '../../desktop/CandidateFrames';
import { CandidateOpt, CandidateRenderOpts } from '../../desktop/CandidateRenderOpts';

const DOMAIN: number = 0x0057;
const TAG: string = 'WindDev';

@Entry
@Component
struct DesktopCandidateDev {
  @State horizontal: image.PixelMap | undefined = undefined;
  @State vertical: image.PixelMap | undefined = undefined;
  @State info: string = '';

  aboutToAppear(): void {
    const scale = display.getDefaultDisplaySync().densityPixels;
    try {
      const r = createDesktopRenderer();
      const base = new CandidateRenderOpts();
      base.preedit = 'nihao';
      base.candidates = [new CandidateOpt('你好'), new CandidateOpt('拟好'), new CandidateOpt('你'),
        new CandidateOpt('尼'), new CandidateOpt('泥', 'ni')];
      base.total_pages = 3;
      base.scale = scale;
      base.mode_label = '中';
      const t0 = Date.now();
      const h = r.render(JSON.stringify(base));
      base.vertical = true;
      const v = r.render(JSON.stringify(base));
      this.info = `横 ${h.width}×${h.height}，竖 ${v.width}×${v.height}，${Date.now() - t0} ms`;
      hilog.info(DOMAIN, TAG, 'desktop candidate %{public}s', this.info);
      this.horizontal = frameToPixelMap(h);
      this.vertical = frameToPixelMap(v);
    } catch (e) {
      this.info = `失败：${(e as Error).message}`;
      hilog.error(DOMAIN, TAG, 'desktop candidate %{public}s', this.info);
    }
  }

  build() {
    Column({ space: 16 }) {
      Text(this.info).fontSize(14)
      if (this.horizontal !== undefined) {
        Image(this.horizontal).objectFit(ImageFit.None).interpolation(ImageInterpolation.None)
      }
      if (this.vertical !== undefined) {
        Image(this.vertical).objectFit(ImageFit.None).interpolation(ImageInterpolation.None)
      }
    }
    .padding(24)
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .height('100%')
    .backgroundColor('#5b8fd6')
  }
}
