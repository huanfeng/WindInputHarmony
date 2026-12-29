// 同步与互联页的子页（安卓 settings/SyncSection.kt 的 SyncFlowScreen 与各 *Flow，SyncKeyCard.kt 的 KeyViewFlow）：
// 配置向导（每步一页）、配置文本导入导出、确认身份、同步组、同步密钥、重置远端、设备列表、清除、空间占用；
// 设备互联的子页在 SyncClipCards.ets，互传记录在 TransferScreens.ets。
// 页顶说明、底部按钮的文案与可用性在 SyncPageModel 的 flowView；按钮栏由 SyncParts 的 SyncPageBar 画。
import { BackendKind, currentGroupLine, EditField, isHttpsUrl, joinableSummary, KEY_PLACEHOLDER, LINK_PASS_HINT, LINK_WARN_SHORT,
  LoginPhase, OFFICIAL_SHORT, OWN_KEY_DESC, PURGE_LINE, SKIP_CERT_LABEL, SKIP_CERT_ON, SKIP_CERT_WARN, SyncFlow,
  WIZ_LINK_KEY_NOTE, WIZ_TEST_FAILED, WizStep, KeyState } from '../sync/SyncModel';
import {
  ChangeRow, changeRows, CHANGE_TITLE, CIRCLE_ROW, COPY_ROW, GENERATE_DESC, GENERATE_ROW, OWN_KEY, OWN_TITLE,
  RESET_KEY_LABEL, RESET_ROW, RESET_ROW_DESC, SAVE_NOTE,
} from '../sync/SyncKeyModel';
import { specifyTitle } from '../sync/KeyUiState';
import {
  canJoinGroup, deviceGroups, DeviceGroupRows, DeviceRow, DEVICES_FAILED, editStorageField, FlowView, flowView,
  IDENTITY_LOADING, IdentityRow, identityRows, joinGroupRows, JoinGroupRow, joinGroupSummary, KeyBody, keyBody,
  LoginView, loginView, PageRow, PATH_STYLE_DESC, PATH_STYLE_TITLE, pickIdentitySub, purgeRow, RESET_TYPED_LABEL,
  resetKeyNote, StorageField, storageFields, TestBody, testBody, UsageDetailRow, usageDetailRows,
} from '../sync/SyncPageModel';
import { ScreenChrome } from './ManifestScreens';
import { NavRow, SCard, SmallTitle, SUMMARY_FP, ToggleLine } from './SettingsChrome';
import { SettingsNav } from './SettingsNav';
import { ClipOptionsFlow, PairFlow, PairHostFlow } from './SyncClipCards';
import { SyncDialogs } from './SyncDialogs';
import { ObservedKeyUi, ObservedSyncUi, openHttps, SyncHolder } from './SyncHost';
import {
  AreaField, BusyNote, Choice, ContentSwitches, ErrLine, Field, FootNote, InfoRow, KeyInput, KeyRow, ListRow,
  MessageLine, MiniButton, Muted, NewKeyBlock, PageIntro, PageRowView, PrimaryLine, rowKey, TitleWithAction,
} from './SyncParts';
import { TransferRecords } from './TransferScreens';

/** 子页入口：进出的收尾、返回拦截、页顶说明，中间按子页分派 */
@Component
export struct SyncFlowPage {
  flowTitle: string = '';
  @State ui: ObservedSyncUi = SyncHolder.obtain();
  @Consume('screenChrome') chrome: ScreenChrome;
  private pageId: number = 0;

  aboutToAppear(): void {
    SyncHolder.bindUi(this.getUIContext());
    this.pageId = SyncHolder.enterFlow(this.flowTitle, this.getUIContext());
    // 关不得时拦下返回并说明原因（安卓 BackHandler(enabled = ui.closeBlocked) { ui.closeFlow() }）
    this.chrome.backGuard = (): boolean => {
      if (this.ui.closeBlocked) {
        this.ui.closeFlow();
        return true;
      }
      return false;
    };
    // 子页的草稿不跨重建：直达或恢复到子页（不是从上一层打开的）时退回上一层；互传记录没有草稿，可以直达
    const f = this.flowNow();
    if (f === null || !this.ui.adoptFlow(f)) {
      setTimeout((): void => SettingsNav.back(), 0);
    }
  }

  aboutToDisappear(): void {
    this.chrome.backGuard = null;
    const f = this.flowNow();
    if (SyncHolder.leaveFlow(this.flowTitle, this.pageId, this.getUIContext()) && f !== null) {
      this.ui.flowLeftBy(f);
    }
    SyncHolder.release();
  }

  private flowNow(): SyncFlow | null {
    return SyncFlow.of(this.flowTitle);
  }

  private head(): FlowView {
    const f = this.flowNow();
    return f !== null ? flowView(this.ui, f) : new FlowView();
  }

  build() {
    Column({ space: 12 }) {
      if (this.head().heading.length > 0 || this.head().intro.length > 0) {
        PageIntro({
          heading: this.head().heading,
          intro: this.head().intro,
          info: this.head().info,
          infoTitle: this.head().infoTitle,
        })
      }
      if (this.flowNow() === SyncFlow.WIZARD) {
        WizardFlow()
      } else if (this.flowNow() === SyncFlow.LINK_IMPORT) {
        LinkImportFlow()
      } else if (this.flowNow() === SyncFlow.LINK_EXPORT) {
        LinkExportFlow()
      } else if (this.flowNow() === SyncFlow.IDENTITY) {
        SCard() {
          IdentityOptions()
        }
        MessageLine()
      } else if (this.flowNow() === SyncFlow.GROUP) {
        GroupFlow()
      } else if (this.flowNow() === SyncFlow.GROUP_JOIN) {
        GroupJoinFlow()
      } else if (this.flowNow() === SyncFlow.KEY_VIEW) {
        KeyViewFlow()
      } else if (this.flowNow() === SyncFlow.RESET) {
        ResetFlow()
      } else if (this.flowNow() === SyncFlow.PURGE) {
        PurgeFlow()
      } else if (this.flowNow() === SyncFlow.USAGE) {
        UsageFlow()
      } else if (this.flowNow() === SyncFlow.DEVICES) {
        DevicesFlow()
      } else if (this.flowNow() === SyncFlow.PAIR) {
        PairFlow()
      } else if (this.flowNow() === SyncFlow.PAIR_HOST) {
        PairHostFlow()
      } else if (this.flowNow() === SyncFlow.CLIP_OPTIONS) {
        ClipOptionsFlow()
      } else if (this.flowNow() === SyncFlow.TRANSFER) {
        TransferRecords()
      }
      SyncDialogs({ pageFlow: this.flowNow() })
    }
    .width('100%')
  }
}

// ───────────────────────────── 向导 ─────────────────────────────

/** 设置数据同步：存储 → 测试连接 → 同步密钥与同步内容（云端为空时先选内容） → 本机身份 → 完成 */
@Component
struct WizardFlow {
  @State ui: ObservedSyncUi = SyncHolder.current();

  build() {
    Column({ space: 12 }) {
      if (this.ui.wizStep === WizStep.STORAGE) {
        StorageStep()
      } else if (this.ui.wizStep === WizStep.LOGIN) {
        SCard() {
          LoginBlock()
        }
      } else if (this.ui.wizStep === WizStep.TEST) {
        this.testStep()
      } else if (this.ui.wizStep === WizStep.CONTENT) {
        SCard() {
          if (this.ui.wizContentHint.length > 0) {
            Column() {
              PrimaryLine({ text: this.ui.wizContentHint })
            }
            .padding(12)
          }
          ContentSwitches({ wizard: true })
        }
      } else if (this.ui.wizStep === WizStep.KEY) {
        this.keyStep()
      } else if (this.ui.wizStep === WizStep.IDENTITY) {
        SCard() {
          IdentityOptions()
        }
      } else {
        SCard() {
          Text(this.ui.wizDone).fontSize(SUMMARY_FP).fontColor($r('app.color.s_title')).width('100%').padding(12)
            .id('sync-wiz-done')
        }
      }
      MessageLine()
    }
    .width('100%')
  }

  @Builder
  testStep() {
    if (testBody(this.ui) === TestBody.OK) {
      SCard() {
        Column() {
          PrimaryLine({ text: this.ui.wizTestText })
        }
        .padding(12)
      }
    } else if (testBody(this.ui) === TestBody.FAILED) {
      SCard() {
        Column() {
          Muted({ text: WIZ_TEST_FAILED })
        }
        .padding(12)
        if (this.ui.wizCanRetry) {
          ListRow({ title: '重新测试', tappable: true, onTap: (): void => this.ui.retryTest() })
        }
      }
    }
  }

  @Builder
  plainKey() {
    KeyInput({ value: this.ui.importKey, fieldId: 'sync-import-key', onChange: (v: string): void => {
      this.ui.importKey = v;
    } })
  }

  /** 配置文本预填的密钥：默认遮住，框尾眼睛切换显示，也可重输 */
  @Builder
  hiddenKey() {
    Field({ label: KEY_PLACEHOLDER, value: this.ui.importKey, secret: true, fieldId: 'sync-import-key',
      onChange: (v: string): void => {
        this.ui.importKey = v;
      } })
  }

  @Builder
  keyStep() {
    if (keyBody(this.ui) === KeyBody.NEW_KEY) {
      NewKeyBlock()
    } else if (keyBody(this.ui) === KeyBody.CREATE) {
      SCard() {
        ToggleLine({
          title: OWN_KEY,
          summary: OWN_KEY_DESC,
          checked: this.ui.wizOwnKey,
          enabledRow: !this.ui.busy,
          onChange: (on: boolean): void => this.ui.setOwnKey(on),
        })
        if (this.ui.wizOwnKey) {
          Column() {
            this.plainKey()
          }
          .padding(12)
        }
      }
    } else {
      SCard() {
        Column({ space: 8 }) {
          if (keyBody(this.ui) === KeyBody.JOIN) {
            this.plainKey()
          } else {
            if (keyBody(this.ui) === KeyBody.CREATE_PREFILLED) {
              Muted({ text: WIZ_LINK_KEY_NOTE })
            }
            this.hiddenKey()
          }
        }
        .padding(12)
      }
    }
  }
}

/** 向导第 1 步：存储类型（纵向单选）与存储参数。改了已保存的存储位置又没填密码时，密码框下就地提示 */
@Component
struct StorageStep {
  @State ui: ObservedSyncUi = SyncHolder.current();

  /** 输入框按键名建一次，值、标签、警示都现取：每敲一个字符就重建的话会丢焦点 */
  private field(fieldKey: string): StorageField {
    for (const f of storageFields(this.ui)) {
      if (f.key === fieldKey) {
        return f;
      }
    }
    return new StorageField(fieldKey, '', '');
  }

  build() {
    Column({ space: 12 }) {
      SCard() {
        ForEach(BackendKind.selectable, (k: BackendKind) => {
          Choice({
            title: k.label,
            summary: k.desc,
            selected: this.ui.edit.kind === k,
            onTap: (): void => this.ui.editStorage(this.ui.edit.copy({ kind: k })),
          })
        }, (k: BackendKind): string => k.type)
      }
      SCard() {
        if (this.ui.edit.kind === BackendKind.OFFICIAL) {
          Column() {
            Muted({ text: OFFICIAL_SHORT })
          }
          .padding(12)
        } else {
          Column({ space: 8 }) {
            ForEach(storageFields(this.ui), (f: StorageField) => {
              Field({
                label: this.field(f.key).label,
                value: this.field(f.key).value,
                secret: f.secret,
                fieldId: 'sync-' + f.key,
                onChange: (v: string): void => editStorageField(this.ui, f.key, v),
              })
              if (this.field(f.key).warn.length > 0) {
                ErrLine({ text: this.field(f.key).warn })
              }
            }, (f: StorageField): string => f.key)
          }
          .padding(12)

          if (this.ui.edit.s3) {
            ToggleLine({
              title: PATH_STYLE_TITLE,
              summary: PATH_STYLE_DESC,
              checked: this.ui.edit.s3PathStyle,
              onChange: (on: boolean): void => this.ui.editStorage(this.ui.edit.copy({ s3PathStyle: on })),
            })
          }
          ToggleLine({
            title: SKIP_CERT_LABEL,
            detail: SKIP_CERT_WARN,
            checked: this.ui.edit.skipCertVerify,
            onChange: (on: boolean): void => this.ui.editStorage(this.ui.edit.copy({ skipCertVerify: on })),
          })
          if (this.ui.edit.skipCertVerify) {
            Column() {
              ErrLine({ text: SKIP_CERT_ON })
            }
            .padding(12)
          }
        }
      }
    }
    .width('100%')
  }
}

/**
 * 官方同步的登录进度：回跳方式提示回到这里，可重新打开或改用验证码；验证码方式显示码与输入页。
 * 失败给「重试」，重新配置登录到另一个账号时错误下方另有说明
 */
@Component
struct LoginBlock {
  @State ui: ObservedSyncUi = SyncHolder.current();

  private view(): LoginView {
    return loginView(this.ui);
  }

  build() {
    Column() {
      if (this.view().hint.length > 0) {
        Column({ space: 8 }) {
          Muted({ text: this.view().hint })
          if (this.view().code.length > 0) {
            Row({ space: 12 }) {
              Text(this.view().code).fontFamily('monospace').fontSize(26).fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.s_title')).id('sync-login-code')
              MiniButton({ text: '复制', onTap: (): void => this.ui.copyLoginCode() })
            }
            .width('100%')
          }
        }
        .padding(12)
      }
      if (this.view().browserRows) {
        ListRow({ title: '重新打开授权页', tappable: true, enabledRow: this.view().canReopen,
          onTap: (): void => this.ui.reopenAuthPage() })
        ListRow({ title: '改用验证码登录', tappable: true, enabledRow: this.view().canUseCode,
          onTap: (): void => this.ui.startLogin('device') })
      }
      if (this.view().uri.length > 0) {
        if (isHttpsUrl(this.view().uri)) {
          NavRow({ title: this.view().uri, onTap: (): void => openHttps(this.view().uri) })
        } else {
          Text(this.view().uri).fontSize(SUMMARY_FP).fontColor($r('app.color.s_title')).width('100%').padding(12)
        }
      }
      if (this.ui.loginErr.length > 0) {
        Column() {
          ErrLine({ text: this.ui.loginErr })
        }
        .padding(12)
      }
      if (this.ui.loginPhase === LoginPhase.FAILED) {
        ListRow({ title: '重试', tappable: true, enabledRow: this.view().canRetry,
          onTap: (): void => this.ui.retryLogin() })
      }
      if (this.ui.loginHint.length > 0) {
        Column() {
          Muted({ text: this.ui.loginHint })
        }
        .padding(12)
      }
    }
    .width('100%')
  }
}

/** 身份选项（向导第 4 步与确认身份共用） */
@Component
struct IdentityOptions {
  @State ui: ObservedSyncUi = SyncHolder.current();

  build() {
    Column() {
      if (!this.ui.idLoaded) {
        if (this.ui.busy || this.ui.idErr.length > 0) {
          Column({ space: 8 }) {
            if (this.ui.busy) {
              Muted({ text: IDENTITY_LOADING })
            }
            ErrLine({ text: this.ui.idErr })
          }
          .padding(12)
        }
        if (!this.ui.busy) {
          ListRow({ title: '重新读取', tappable: true, onTap: (): void => this.ui.loadIdentity() })
        }
      } else {
        ForEach(identityRows(this.ui), (r: IdentityRow) => {
          Choice({ title: r.title, summary: r.summary, selected: r.selected, onTap: (): void => {
            this.ui.idMode = r.mode;
          } })
          ForEach(r.subs, (label: string, i: number) => {
            Choice({ title: label, selected: r.subPick === i, indent: true,
              onTap: (): void => pickIdentitySub(this.ui, r.mode, i) })
          }, (label: string, i: number): string => i + '|' + label)
        }, (r: IdentityRow): string => r.mode + '|' + r.title + '|' + r.summary + '|' + r.selected + '|' + r.subPick +
          '|' + r.subs.join('\n'))
        if (this.ui.idErr.length > 0) {
          Column() {
            ErrLine({ text: this.ui.idErr })
          }
          .padding(12)
        }
      }
    }
    .width('100%')
  }
}

// ───────────────────────────── 配置文本 ─────────────────────────────

/** 从配置文本导入：粘贴 →（口令）→ 核对存储位置 → 进配置向导，之后逐步确认。不读剪贴板，只收用户粘贴的 */
@Component
struct LinkImportFlow {
  @State ui: ObservedSyncUi = SyncHolder.current();

  build() {
    Column({ space: 12 }) {
      SCard() {
        Column({ space: 8 }) {
          AreaField({ label: '粘贴配置文本', value: this.ui.linkText, fieldId: 'sync-link-text',
            onChange: (v: string): void => this.ui.editLinkText(v) })
          if (this.ui.linkPassVisible) {
            Field({ label: '口令', value: this.ui.linkPass, secret: true, fieldId: 'sync-link-pass',
              onChange: (v: string): void => {
                this.ui.linkPass = v;
              } })
          }
        }
        .padding(12)
      }
      MessageLine()
    }
    .width('100%')
  }
}

/** 导出配置文本：填口令（可空）后点底部「复制配置文本」 */
@Component
struct LinkExportFlow {
  @State ui: ObservedSyncUi = SyncHolder.current();

  build() {
    Column({ space: 12 }) {
      SCard() {
        Column() {
          Field({ label: LINK_PASS_HINT, value: this.ui.linkPass, secret: true, fieldId: 'sync-export-pass',
            onChange: (v: string): void => {
              this.ui.linkPass = v;
              this.ui.exportErr = '';
            } })
        }
        .padding(12)
      }
      FootNote({ text: LINK_WARN_SHORT })
      MessageLine()
    }
    .width('100%')
  }
}

// ───────────────────────────── 同步组与设备 ─────────────────────────────

/** 同步组：顶部当前组，下面加入其他组（二级子页）、新建独立组、重命名本组（对话框） */
@Component
struct GroupFlow {
  @State ui: ObservedSyncUi = SyncHolder.current();

  build() {
    Column({ space: 12 }) {
      SmallTitle({ text: '当前组' })
      SCard() {
        ListRow({ title: currentGroupLine(this.ui.status.group, this.ui.status.groupName, this.ui.devices) })
      }
      SCard() {
        ListRow({
          title: SyncFlow.GROUP_JOIN.title,
          summary: joinGroupSummary(this.ui),
          tappable: canJoinGroup(this.ui),
          arrow: canJoinGroup(this.ui),
          onTap: (): void => {
            if (!this.ui.busy) {
              this.ui.openSub(SyncFlow.GROUP_JOIN);
            }
          },
        })
        ForEach([EditField.GROUP_NEW, EditField.GROUP_RENAME], (f: EditField) => {
          ListRow({ title: f.title + '…', summary: f.hint, tappable: true, enabledRow: !this.ui.busy,
            onTap: (): void => this.ui.openField(f) })
        }, (f: EditField): string => f.title)
      }
      BusyNote()
      MessageLine()
    }
    .width('100%')
  }
}

/** 加入其他组：列出可加入的组，点一个弹框选以哪边设置为准，确认即加入 */
@Component
struct GroupJoinFlow {
  @State ui: ObservedSyncUi = SyncHolder.current();

  build() {
    Column({ space: 12 }) {
      SCard() {
        if (!canJoinGroup(this.ui)) {
          Column() {
            Muted({ text: joinableSummary(0) })
          }
          .padding(16)
        }
        ForEach(joinGroupRows(this.ui), (g: JoinGroupRow) => {
          ListRow({ title: g.name, summary: g.summary, tappable: true, enabledRow: !this.ui.busy,
            onTap: (): void => this.ui.openJoin(g.id, g.name) })
        }, (g: JoinGroupRow): string => g.id + '|' + g.name + '|' + g.summary)
      }
      BusyNote()
      MessageLine()
    }
    .width('100%')
  }
}

/** 设备列表：按组列出，首组标题旁「刷新」；可移除的设备行尾「移除」，末尾清除已移除设备的数据 */
@Component
struct DevicesFlow {
  @State ui: ObservedSyncUi = SyncHolder.current();

  private groups(): DeviceGroupRows[] {
    return deviceGroups(this.ui);
  }

  private purge(): PageRow[] {
    const r = purgeRow(this.ui);
    return r !== null ? [r] : [];
  }

  private groupKey(g: DeviceGroupRows, i: number): string {
    return i + '|' + g.title + '|' + g.rows.map((d: DeviceRow): string =>
      d.id + ',' + d.title + ',' + d.summary + ',' + d.removable).join('\n');
  }

  build() {
    Column({ space: 12 }) {
      if (this.ui.devicesErr.length > 0) {
        SCard() {
          NavRow({ title: DEVICES_FAILED, summary: this.ui.devicesErr, highlight: true })
        }
      }
      if (this.groups().length === 0) {
        TitleWithAction({ title: '设备', action: '刷新', onTap: (): void => this.ui.loadDevices() })
        if (this.ui.devicesErr.length === 0) {
          SCard() {
            Column() {
              Muted({ text: '读取中…' })
            }
            .padding(12)
          }
        }
      }
      ForEach(this.groups(), (g: DeviceGroupRows, i: number) => {
        Column({ space: 12 }) {
          if (i === 0) {
            TitleWithAction({ title: g.title, action: '刷新', onTap: (): void => this.ui.loadDevices() })
          } else {
            SmallTitle({ text: g.title })
          }
          SCard() {
            ForEach(g.rows, (d: DeviceRow) => {
              if (d.removable) {
                InfoRow({ title: d.title, summary: d.summary }) {
                  MiniButton({ text: '移除', enabledBtn: !this.ui.busy, danger: true,
                    onTap: (): void => this.ui.askRemoveDevice(d.id) })
                }
              } else {
                NavRow({ title: d.title, summary: d.summary })
              }
            }, (d: DeviceRow): string => d.id)
          }
        }
        .width('100%')
      }, (g: DeviceGroupRows, i: number): string => this.groupKey(g, i))
      ForEach(this.purge(), (r: PageRow) => {
        SCard() {
          PageRowView({ row: r })
        }
      }, (r: PageRow): string => rowKey(r))
      MessageLine()
    }
    .width('100%')
  }
}

// ───────────────────────────── 密钥、重置、清除、占用 ─────────────────────────────

/** 同步密钥：本机密钥（显示 / 隐藏、复制、圈号）与更换 */
@Component
struct KeyViewFlow {
  @State ui: ObservedSyncUi = SyncHolder.current();
  @State keyUi: ObservedKeyUi = SyncHolder.currentKey();

  build() {
    Column({ space: 12 }) {
      if (this.ui.status.keyState !== KeyState.NONE) {
        SmallTitle({ text: OWN_TITLE })
        SCard() {
          KeyRow({ keyText: this.ui.exportedKey })
          ListRow({ title: COPY_ROW, tappable: true, enabledRow: this.ui.exportedKey.length > 0,
            onTap: (): void => this.ui.copyKey(this.ui.exportedKey) })
          if (this.ui.status.circle.length > 0) {
            ListRow({ title: CIRCLE_ROW, endText: this.ui.status.circle })
          }
        }
        FootNote({ text: SAVE_NOTE })
      }
      SmallTitle({ text: CHANGE_TITLE })
      SCard() {
        ForEach(changeRows(this.ui.status.keyState), (r: ChangeRow) => {
          if (r === ChangeRow.GENERATE) {
            ListRow({ title: GENERATE_ROW, summary: GENERATE_DESC, tappable: true, enabledRow: !this.ui.busy,
              onTap: (): void => this.keyUi.generate() })
          } else if (r === ChangeRow.SPECIFY) {
            ListRow({ title: specifyTitle(this.ui.status.keyState), tappable: true, enabledRow: !this.ui.busy,
              onTap: (): void => this.keyUi.open() })
          } else {
            NavRow({ title: RESET_ROW, summary: RESET_ROW_DESC, onTap: (): void => {
              if (!this.ui.busy) {
                this.ui.openReset();
              }
            } })
          }
        }, (r: ChangeRow): string => String(r))
      }
      BusyNote()
      MessageLine()
    }
    .width('100%')
  }
}

/** 重置远端：填确认词与可选的新密钥，点下再确认一次；成功后在同一页显示新密钥，勾选已保存才能完成 */
@Component
struct ResetFlow {
  @State ui: ObservedSyncUi = SyncHolder.current();

  build() {
    Column({ space: 12 }) {
      if (this.ui.newKey.length > 0) {
        NewKeyBlock()
      } else {
        SCard() {
          Column({ space: 8 }) {
            Field({ label: RESET_TYPED_LABEL, value: this.ui.resetTyped, fieldId: 'sync-reset-word',
              onChange: (v: string): void => {
                this.ui.resetTyped = v;
              } })
            Muted({ text: RESET_KEY_LABEL })
            KeyInput({ value: this.ui.resetKey, fieldId: 'sync-reset-key', onChange: (v: string): void => {
              this.ui.resetKey = v;
            } })
            if (resetKeyNote(this.ui).second) {
              ErrLine({ text: resetKeyNote(this.ui).first })
            } else if (resetKeyNote(this.ui).first.length > 0) {
              Muted({ text: resetKeyNote(this.ui).first })
            }
          }
          .padding(12)
        }
      }
      BusyNote()
      MessageLine()
    }
    .width('100%')
  }
}

/** 清除已移除设备的数据：列出设备号，点「清除」再确认 */
@Component
struct PurgeFlow {
  @State ui: ObservedSyncUi = SyncHolder.current();

  build() {
    Column({ space: 12 }) {
      SCard() {
        ForEach(this.ui.status.removedWithData, (d: string) => {
          ListRow({ title: d })
        }, (d: string): string => d)
      }
      FootNote({ text: PURGE_LINE, isError: true })
      BusyNote()
      MessageLine()
    }
    .width('100%')
  }
}

/** 空间占用明细：分类、各设备、存储服务给出的用量；纯展示，短的值在右侧 */
@Component
struct UsageFlow {
  @State ui: ObservedSyncUi = SyncHolder.current();

  build() {
    Column() {
      SCard() {
        if (this.ui.status.usage === null) {
          ListRow({ title: '未统计' })
        }
        ForEach(usageDetailRows(this.ui), (r: UsageDetailRow) => {
          ListRow({ title: r.label, summary: r.inline ? '' : r.value, endText: r.inline ? r.value : '' })
        }, (r: UsageDetailRow, i: number): string => i + '|' + r.label + '|' + r.value)
      }
    }
    .width('100%')
  }
}
