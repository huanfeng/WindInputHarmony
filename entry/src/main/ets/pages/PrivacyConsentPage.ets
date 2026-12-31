// 首次使用的隐私提示（见 settings/ui/ConsentGate）：弹窗样式，可点开隐私政策全文；同意才进入应用，不同意即退出。
import {
  CONSENT_AGREE, CONSENT_DECLINE, CONSENT_LEAD, CONSENT_POINTS, CONSENT_POLICY, CONSENT_TITLE,
} from '../settings/PrivacyConsent';
import { SUB_PRIVACY } from '../settings/SettingsActivity';
import { ConsentGate, GATE_KEY } from '../settings/ui/ConsentGate';
import { PolicyBody } from '../settings/ui/PolicyBody';
import { TitleBar } from '../settings/ui/SettingsChrome';

@Entry
@Component
struct PrivacyConsentPage {
  @State private reading: boolean = false;

  private gate(): ConsentGate | undefined {
    return this.getUIContext().getSharedLocalStorage()?.get<ConsentGate>(GATE_KEY);
  }

  onBackPress(): boolean {
    if (this.reading) {
      this.reading = false;
      return true;
    }
    return false;
  }

  @Builder
  policy() {
    Column() {
      TitleBar({ title: SUB_PRIVACY, onBack: (): void => {
        this.reading = false;
      } })
      Scroll() {
        PolicyBody().padding({ left: 12, right: 12, top: 4, bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.s_page_bg'))
  }

  @Builder
  dialog() {
    Column({ space: 16 }) {
      Image($r('app.media.windinput_logo')).width(56).height(56)
      Text(CONSENT_TITLE).fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.s_title'))
      Scroll() {
        Column({ space: 12 }) {
          Text() {
            Span(CONSENT_LEAD)
            Span(CONSENT_POLICY)
              .fontColor($r('app.color.s_primary'))
          }
          .fontSize(16)
          .lineHeight(24)
          .fontColor($r('app.color.s_title'))
          .width('100%')
          .id('consent-policy')
          .onClick((): void => {
            this.reading = true;
          })
          ForEach(CONSENT_POINTS, (t: string) => {
            Text('· ' + t).fontSize(14).lineHeight(22).fontColor($r('app.color.s_summary')).width('100%')
          }, (t: string): string => t)
        }
      }
      .constraintSize({ maxHeight: '50%' })
      .scrollBar(BarState.Auto)
      Column({ space: 8 }) {
        Button(CONSENT_AGREE)
          .width('100%').height(44).fontSize(16)
          .fontColor($r('app.color.s_on_primary'))
          .backgroundColor($r('app.color.s_primary'))
          .onClick((): void => this.gate()?.agree())
        Button(CONSENT_DECLINE)
          .width('100%').height(44).fontSize(16)
          .fontColor($r('app.color.s_title'))
          .backgroundColor($r('app.color.s_chip_bg'))
          .onClick((): void => this.gate()?.decline())
      }
    }
    .width('88%')
    .constraintSize({ maxWidth: 420 })
    .padding(24)
    .backgroundColor($r('app.color.s_card_bg'))
    .borderRadius(24)
  }

  build() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor('#66000000')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      this.dialog()
      if (this.reading) {
        this.policy()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.s_page_bg'))
  }
}
