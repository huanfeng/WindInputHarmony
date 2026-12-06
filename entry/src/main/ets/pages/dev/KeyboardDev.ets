// 开发期调试页（占位）：独立承载一个视图、用假 Listener 打 hilog（tag WindDev），供模拟器上截屏 / 点击验证。
// 打开：aa start -a EntryAbility -b com.windinput.ime --ps page pages/dev/KeyboardDev

@Entry
@Component
struct KeyboardDev {
  build() {
    Column() {
      Text('KeyboardDev').fontSize(20)
    }
    .width('100%')
    .height('100%')
  }
}
