// 同步与互联页里带输入框的对话框（安卓 IntervalDialog / FieldDialog / 加入组对话框 / ImageMaxDialog /
// JoinCodeDialog / SpecifyDialog）。开合以纯逻辑里的状态为准（intervalEditing、fieldEdit、joinPick、clip.imageEditing、
// clip.codeOpen、key.dialogOpen），SyncDialogs 监听后开关对应的 CustomDialogController；点框外、返回键走 cancel，
// 与「取消」同效。纯确认框不在这里，由 SyncPlatform.confirm 弹。
import {
  CLIP_IMAGE_MAX_MB, EditField, INTERVAL_DESC, joinConfirmText, SyncFlow,
} from '../sync/SyncModel';
import { codeOk, IMAGE_MAX } from '../sync/ClipSyncModel';
import { CHANGE_BTN, DIALOG_HINT } from '../sync/SyncKeyModel';
import { specifyDialogTitle } from '../sync/KeyUiState';
import { JOIN_CODE_HINT, JOIN_SIDE_LABEL, joinTitle } from '../sync/SyncPageModel';
import { ROW_PAD } from './SettingsChrome';
import { ObservedClipUi, ObservedKeyUi, ObservedSyncUi, SyncHolder } from './SyncHost';
import { Btn, Choice, ErrLine, Field, KeyInput, Muted } from './SyncParts';

@Component
struct DialogTitle {
  @Prop text: string = '';

  build() {
    Text(this.text).fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.s_title')).width('100%')
  }
}

@Component
struct DialogButtons {
  @Prop okText: string = '';
  @Prop okEnabled: boolean = true;
  onCancel: () => void = (): void => {};
  onOk: () => void = (): void => {};

  build() {
    Row({ space: 8 }) {
      Btn({ text: '取消', onTap: (): void => this.onCancel() }).layoutWeight(1)
      Btn({ text: this.okText, primary: true, enabledBtn: this.okEnabled, onTap: (): void => this.onOk() })
        .layoutWeight(1)
    }
    .width('100%')
  }
}

/** 同步间隔：一个数字框 + 范围说明 */
@CustomDialog
struct IntervalDialog {
  controller?: CustomDialogController;
  @State ui: ObservedSyncUi = SyncHolder.current();
  @State draft: string = String(SyncHolder.current().saved.intervalMin);

  build() {
    Column({ space: 12 }) {
      DialogTitle({ text: '同步间隔' })
      Field({ label: '分钟', value: this.draft, numeric: true, fieldId: 'sync-interval', onChange: (v: string): void => {
        this.draft = v;
      } })
      Muted({ text: INTERVAL_DESC })
      DialogButtons({
        okText: '保存',
        okEnabled: !this.ui.busy,
        onCancel: (): void => this.ui.closeInterval(),
        onOk: (): void => this.ui.saveInterval(this.draft),
      })
    }
    .padding(20)
  }
}

/** 改一个值（显示名称、设备号、新建组、重命名组）：错误在框内，确定即生效 */
@CustomDialog
struct FieldDialog {
  controller?: CustomDialogController;
  @State ui: ObservedSyncUi = SyncHolder.current();
  // 关闭动画期间状态已清空，标题等用打开时的那一份
  private field: EditField = SyncHolder.current().fieldEdit ?? EditField.NAME;

  build() {
    Column({ space: 12 }) {
      DialogTitle({ text: this.field.title })
      Muted({ text: this.field.hint })
      Field({ label: this.field.label, value: this.ui.fieldText, fieldId: 'sync-field',
        onChange: (v: string): void => this.ui.editFieldText(v) })
      ErrLine({ text: this.ui.fieldErr })
      DialogButtons({
        okText: '确定',
        okEnabled: !this.ui.busy,
        onCancel: (): void => this.ui.closeField(),
        onOk: (): void => this.ui.submitField(),
      })
    }
    .padding(20)
  }
}

/** 加入其他组：选以哪边的设置为准 */
@CustomDialog
struct GroupJoinDialog {
  controller?: CustomDialogController;
  @State ui: ObservedSyncUi = SyncHolder.current();
  private groupName: string = SyncHolder.current().joinPick?.second ?? '';

  build() {
    Column({ space: 8 }) {
      Column({ space: 8 }) {
        DialogTitle({ text: joinTitle(this.groupName) })
        Muted({ text: JOIN_SIDE_LABEL })
      }
      .padding({ left: ROW_PAD, right: ROW_PAD })

      Column() {
        Choice({ title: '用组内设置替换本机', selected: this.ui.joinTheirs, onTap: (): void => {
          this.ui.joinTheirs = true;
        } })
        Choice({ title: '用本机设置替换组内', selected: !this.ui.joinTheirs, onTap: (): void => {
          this.ui.joinTheirs = false;
        } })
      }

      Column({ space: 12 }) {
        Muted({ text: joinConfirmText(this.ui.joinTheirs) })
        ErrLine({ text: this.ui.joinErr })
        DialogButtons({
          okText: '加入',
          okEnabled: !this.ui.busy,
          onCancel: (): void => this.ui.closeJoin(),
          onOk: (): void => this.ui.join(),
        })
      }
      .padding({ left: ROW_PAD, right: ROW_PAD })
    }
    .padding({ top: 20, bottom: 20 })
  }
}

/** 单张图片上限：一个数字框，范围写在标签里 */
@CustomDialog
struct ImageMaxDialog {
  controller?: CustomDialogController;
  @State ui: ObservedSyncUi = SyncHolder.current();
  @State clipUi: ObservedClipUi = SyncHolder.currentClip();
  @State draft: string = String(SyncHolder.current().saved.clip.imageMaxMb);

  build() {
    Column({ space: 12 }) {
      DialogTitle({ text: IMAGE_MAX })
      Field({ label: 'MB（1–' + CLIP_IMAGE_MAX_MB + '）', value: this.draft, numeric: true, fieldId: 'sync-image-max',
        onChange: (v: string): void => {
          this.draft = v;
        } })
      DialogButtons({
        okText: '确定',
        okEnabled: !this.ui.busy,
        onCancel: (): void => this.clipUi.closeImageMax(),
        onOk: (): void => this.clipUi.saveImageMax(this.draft),
      })
    }
    .padding(20)
  }
}

/** 点了附近的某台设备：只输 6 位码 */
@CustomDialog
struct JoinCodeDialog {
  controller?: CustomDialogController;
  @State ui: ObservedSyncUi = SyncHolder.current();
  @State clipUi: ObservedClipUi = SyncHolder.currentClip();

  build() {
    Column({ space: 12 }) {
      DialogTitle({ text: joinTitle(this.clipUi.title(this.clipUi.joinDev)) })
      Muted({ text: JOIN_CODE_HINT })
      TextInput({ text: this.clipUi.joinCode, placeholder: '000000' })
        .type(InputType.Number)
        .maxLength(6)
        .fontSize(36)
        .fontFamily('monospace')
        .fontWeight(FontWeight.Medium)
        .letterSpacing(6)
        .placeholderFont({ size: 36, family: 'monospace' })
        .textAlign(TextAlign.Center)
        .fontColor($r('app.color.s_title'))
        .caretColor($r('app.color.s_primary'))
        .backgroundColor($r('app.color.s_field_bg'))
        .borderRadius(16)
        .width('100%')
        .height(84)
        .enableAutoFill(false)
        .defaultFocus(true)
        .id('sync-join-code')
        .onChange((v: string): void => {
          if (v !== this.clipUi.joinCode) {
            this.clipUi.editCode(v);
          }
        })
      ErrLine({ text: this.clipUi.joinErr })
      DialogButtons({
        okText: '加入',
        okEnabled: !this.ui.busy && codeOk(this.clipUi.joinCode),
        onCancel: (): void => this.clipUi.closeCode(),
        onOk: (): void => this.clipUi.requestJoin(),
      })
    }
    .padding(20)
  }
}

/** 粘贴另一把密钥：校验错误显示在框内，确定即更换（在互通圈里先问一次） */
@CustomDialog
struct SpecifyDialog {
  controller?: CustomDialogController;
  @State ui: ObservedSyncUi = SyncHolder.current();
  @State keyUi: ObservedKeyUi = SyncHolder.currentKey();

  build() {
    Column({ space: 12 }) {
      DialogTitle({ text: specifyDialogTitle(this.ui.status.keyState) })
      Muted({ text: DIALOG_HINT })
      KeyInput({ value: this.keyUi.input, fieldId: 'sync-specify-key',
        onChange: (v: string): void => this.keyUi.edit(v) })
      ErrLine({ text: this.keyUi.err })
      DialogButtons({
        okText: CHANGE_BTN,
        okEnabled: !this.ui.busy && this.keyUi.input.trim().length > 0,
        onCancel: (): void => this.keyUi.reset(),
        onOk: (): void => this.keyUi.submit(),
      })
    }
    .padding(20)
  }
}

/**
 * 对话框的宿主，主页面与每个子页各放一个（不占地方）。导航栈里主页面与子页同时活着，所以只有 pageFlow
 * 是当前子页的那个宿主才开框
 */
@Component
export struct SyncDialogs {
  /** 所在的子页；null = 主页面 */
  pageFlow: SyncFlow | null = null;
  @State @Watch('refresh') ui: ObservedSyncUi = SyncHolder.current();
  @State @Watch('refresh') clipUi: ObservedClipUi = SyncHolder.currentClip();
  @State @Watch('refresh') keyUi: ObservedKeyUi = SyncHolder.currentKey();
  private intervalOn: boolean = false;
  private fieldOn: boolean = false;
  private joinOn: boolean = false;
  private imageOn: boolean = false;
  private codeOn: boolean = false;
  private specifyOn: boolean = false;
  private intervalDlg: CustomDialogController = new CustomDialogController({
    builder: IntervalDialog(),
    autoCancel: true,
    cancel: (): void => this.ui.closeInterval(),
  });
  private fieldDlg: CustomDialogController = new CustomDialogController({
    builder: FieldDialog(),
    autoCancel: true,
    cancel: (): void => this.ui.closeField(),
  });
  private joinDlg: CustomDialogController = new CustomDialogController({
    builder: GroupJoinDialog(),
    autoCancel: true,
    cancel: (): void => this.ui.closeJoin(),
  });
  private imageDlg: CustomDialogController = new CustomDialogController({
    builder: ImageMaxDialog(),
    autoCancel: true,
    cancel: (): void => this.clipUi.closeImageMax(),
  });
  private codeDlg: CustomDialogController = new CustomDialogController({
    builder: JoinCodeDialog(),
    autoCancel: true,
    cancel: (): void => this.clipUi.closeCode(),
  });
  private specifyDlg: CustomDialogController = new CustomDialogController({
    builder: SpecifyDialog(),
    autoCancel: true,
    cancel: (): void => this.keyUi.reset(),
  });

  aboutToDisappear(): void {
    this.apply(false);
  }

  refresh(): void {
    this.apply(this.ui.activeFlow === this.pageFlow);
  }

  private apply(mine: boolean): void {
    this.intervalOn = this.turn(this.intervalDlg, this.intervalOn, mine && this.ui.intervalEditing);
    this.fieldOn = this.turn(this.fieldDlg, this.fieldOn, mine && this.ui.fieldEdit !== null);
    this.joinOn = this.turn(this.joinDlg, this.joinOn, mine && this.ui.joinPick !== null);
    this.imageOn = this.turn(this.imageDlg, this.imageOn, mine && this.clipUi.imageEditing);
    this.codeOn = this.turn(this.codeDlg, this.codeOn, mine && this.clipUi.codeOpen);
    this.specifyOn = this.turn(this.specifyDlg, this.specifyOn, mine && this.keyUi.dialogOpen);
  }

  private turn(dlg: CustomDialogController, on: boolean, want: boolean): boolean {
    if (want && !on) {
      dlg.open();
    } else if (!want && on) {
      dlg.close();
    }
    return want;
  }

  build() {
    Column() {
    }
    .width(0)
    .height(0)
  }
}
