// 隐私政策全文：关于页的「隐私政策」与首次使用的提示页共用。
import { PRIVACY_POLICY, PolicySection } from '../PrivacySection';
import { ROW_PAD, SCard, SmallTitle } from './SettingsChrome';

@Component
export struct PolicyBody {
  build() {
    Column({ space: 12 }) {
      ForEach(PRIVACY_POLICY, (p: PolicySection) => {
        SmallTitle({ text: p.title })
        SCard() {
          Text(p.body)
            .fontSize(14)
            .lineHeight(22)
            .fontColor($r('app.color.s_summary'))
            .padding(ROW_PAD)
            .width('100%')
        }
      }, (p: PolicySection): string => p.title)
    }
    .width('100%')
  }
}
