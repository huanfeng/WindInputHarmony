// 代码画的小区块（不在清单里，挂在注册点上）：
// - ResetSection：高级页底部「恢复默认」三档（安卓 ResetSection.kt）
// - AssocLearningSection：联想输入页底「学习数据」（AssocLearningSection.kt）
// - TouchHabitSection：纠错与提示页底「学习数据」（TouchHabitSection.kt）
// - TooltipSectionsSection：外观页「长按候选提示」逐段开关（TooltipSectionsSection.kt）
// - EmojiModulesSection：Emoji/OpenCC 页「附加模块」（EmojiModulesSection.kt）
// - KeymapStatusNote：键位页的 keymap.toml 状态提示（KeymapStatusNote.kt）
// - PendingSection：后续分区任务还没接上的代码画页的占位
//
// 对核心的调用全部经 RPC（SettingsSession.callCore），安卓是同进程直调。
import { RpcTextFile, RpcSchemeFormIo } from '../../ipc/RpcBackends';
import { FileText, ROOT_MOBILE, ROOT_USER } from '../../ipc/RpcMethods';
import { KeymapParser } from '../../keyboard/keymap/KeymapParser';
import { resetKeyboard, resetEngine } from '../SettingsReset';
import { resetAllSchemes } from '../SchemesReset';
import {
  EMOJI_ENABLED_KEY, RESET_TIERS, ResetTier, ResetTierText, TOOLTIP_HIDDEN, assocLearningSummary, keymapStatusText,
  resetDoneText, tooltipSummary, touchHabitSummary,
} from '../SettingsScreens';
import { SettingItem } from '../SettingsManifest';
import { NavRow, NoteCard, SCard, SmallTitle, ToggleLine, showConfirmDialog } from './SettingsChrome';
import { SettingsSession, SettingsState, errText, parseToml, slog } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

class InstalledRow {
  id: string = '';
}

class TooltipRow {
  label: string = '';
  title: string = '';
  enabled: boolean = false;
}

class EmojiRow {
  id: string = '';
  label: string = '';
  description: string = '';
  user: boolean = false;
  enabled: boolean = false;
}

// ── 恢复默认（高级页） ─────────────────────────────────────────

async function runReset(tier: ResetTier): Promise<string> {
  const s = SettingsSession.get();
  // 先把排着的写入做完，免得恢复之后又被旧提交改回去
  await s.flushAll();
  switch (tier) {
    case ResetTier.KEYBOARD: {
      const n = resetKeyboard(s.userConfig);
      const err = await s.kbFile.flush();
      if (err !== null) {
        throw new Error(err);
      }
      s.bump();
      return resetDoneText(tier, n);
    }
    case ResetTier.ENGINE: {
      // 改写输入法沙箱里的 user/config.toml（只留 version / schema.* / extensions.*），再让核心重读
      const file = new RpcTextFile(s.rpc, ROOT_USER, 'config.toml');
      await file.load();
      const n = resetEngine(file, parseToml);
      const err = await file.flush();
      if (err !== null) {
        throw new Error(err);
      }
      await s.reloadConfig();
      await s.backend.refresh();
      s.values.load();
      s.bump();
      return resetDoneText(tier, n);
    }
    default: {
      const ids = (await s.callCore<InstalledRow[]>('installedSchemas', [])).map((r: InstalledRow) => r.id);
      const io = new RpcSchemeFormIo(s.rpc, parseToml);
      for (const id of ids) {
        await io.prefetch(id);
      }
      // 自定义行为（标点 / 短语）的清除是异步 RPC：收集起来一并等
      const pending: Promise<void>[] = [];
      const n = resetAllSchemes(ids, io, (id: string): void => {
        pending.push(s.callCore<null>('resetSchemaSettings', [id]).then((): void => {}));
      }, (m: string): void => slog(m));
      await Promise.all(pending);
      const err = await io.flush();
      if (err !== null) {
        throw new Error(err);
      }
      s.bump();
      return resetDoneText(tier, n);
    }
  }
}

/**
 * 「高级」页底部的恢复默认设置。用户把配置改乱了，此前只能清数据，词库也跟着丢。三档分开恢复，都不动词库、
 * 扩展词库开关与导入的方案。点了先弹确认框。
 */
@Component
export struct ResetSection {
  build() {
    Column({ space: 12 }) {
      SmallTitle({ text: '恢复默认' })
      SCard() {
        ForEach(RESET_TIERS, (t: ResetTierText) => {
          NavRow({
            title: t.title,
            summary: t.summary,
            icon: SettingsSymbols.reset,
            onTap: (): void => {
              showConfirmDialog(this.getUIContext(), t.title, t.summary + '。词库不受影响。', '恢复', (): void => {
                runReset(t.tier).then((msg: string): void => SettingsSession.get().toast(msg))
                  .catch((e: Error): void => {
                    slog('恢复默认设置失败：' + t.tier + ' ' + errText(e));
                    SettingsSession.get().toast('恢复失败：' + errText(e));
                  });
              });
            },
          })
        }, (t: ResetTierText): string => t.title)
      }
    }
    .width('100%')
  }
}

// ── 联想学习（联想输入页底） ───────────────────────────────────

/**
 * 「联想输入」页底部的学习数据：联想里选过的词、相邻上屏学到的「下一词」，共几条，可清空。联想被自己的输入
 * 带偏时（学了一对不想要的搭配），用户只想重置这一项——词频、个人词不动。清空跨全部方案。
 */
@Component
export struct AssocLearningSection {
  @State private count: number = -1;

  aboutToAppear(): void {
    this.reload();
  }

  private reload(): void {
    SettingsSession.get().callCore<number>('assocHistoryCount', []).then((n: number): void => {
      this.count = n;
    }).catch((e: Error): void => slog('读联想学习条数失败：' + errText(e)));
  }

  build() {
    if (this.count >= 0) {
      Column({ space: 12 }) {
        SmallTitle({ text: '学习数据' })
        SCard() {
          NavRow({
            title: '清空联想学习',
            summary: assocLearningSummary(this.count),
            icon: SettingsSymbols.clear,
            onTap: (): void => {
              if (this.count <= 0) {
                return;
              }
              showConfirmDialog(this.getUIContext(), '清空联想学习',
                this.count + ' 条联想学习全部删除，不能恢复。词频、个人词不受影响。', '清空', (): void => {
                  const s = SettingsSession.get();
                  s.callCore<number>('assocHistoryClear', []).then((n: number): void => {
                    s.toast('已清空 ' + n + ' 条');
                  }).catch((e: Error): void => s.toast(errText(e))).finally((): void => this.reload());
                });
            },
          })
        }
      }
      .width('100%')
    }
  }
}

// ── 按键习惯（纠错与提示页底） ─────────────────────────────────

/**
 * 「纠错与提示」页底部的学习数据：「适应我的按键习惯」记下的落点，可清空。换了握姿、换了人用，或觉得纠错
 * 被学偏了，用户只想重置这一项——词库、词频、联想不动。写法同 AssocLearningSection。
 */
@Component
export struct TouchHabitSection {
  @State private count: number = -1;

  aboutToAppear(): void {
    this.reload();
  }

  private reload(): void {
    SettingsSession.get().callCore<number>('touchHabitCount', []).then((n: number): void => {
      this.count = n;
    }).catch((e: Error): void => slog('读按键习惯条数失败：' + errText(e)));
  }

  build() {
    if (this.count >= 0) {
      Column({ space: 12 }) {
        SmallTitle({ text: '学习数据' })
        SCard() {
          NavRow({
            title: '清空按键习惯',
            summary: touchHabitSummary(this.count),
            icon: SettingsSymbols.clear,
            onTap: (): void => {
              if (this.count <= 0) {
                return;
              }
              showConfirmDialog(this.getUIContext(), '清空按键习惯',
                '记下的按键落点全部删除，之后从头学起，不能恢复。词库、词频、联想不受影响。', '清空', (): void => {
                  const s = SettingsSession.get();
                  s.callCore<number>('touchHabitClear', []).then((): void => {
                    s.toast('已清空按键习惯');
                  }).catch((e: Error): void => s.toast(errText(e))).finally((): void => this.reload());
                });
            },
          })
        }
      }
      .width('100%')
    }
  }
}

// ── 长按候选提示（外观页） ─────────────────────────────────────

/**
 * 外观 →「候选字体」底下的「长按候选提示」：长按候选弹出的提示卡显示哪几段，逐段开关。段列表就是电脑版候选
 * 悬停气泡的 `ui.tooltip.sections`（两端共用一份配置），条数与名字由核心给，所以不进设置清单。
 */
@Component
export struct TooltipSectionsSection {
  @State private sections: TooltipRow[] = [];

  aboutToAppear(): void {
    this.reload();
  }

  private reload(): void {
    SettingsSession.get().callCore<TooltipRow[]>('tooltipSections', []).then((list: TooltipRow[]): void => {
      this.sections = list.filter((t: TooltipRow) => t.title.length > 0 && !TOOLTIP_HIDDEN.has(t.title));
    }).catch((e: Error): void => slog('读提示分段失败：' + errText(e)));
  }

  private async set(t: TooltipRow, on: boolean): Promise<void> {
    const s = SettingsSession.get();
    try {
      await s.callCore<null>('setTooltipSectionEnabled', [t.label, on]);
      await s.reloadConfig();
    } catch (e) {
      s.toast(errText(e));
    }
    this.reload();
  }

  build() {
    if (this.sections.length > 0) {
      Column({ space: 12 }) {
        SmallTitle({ text: '长按候选提示' })
        SCard() {
          ForEach(this.sections, (t: TooltipRow) => {
            ToggleLine({
              title: t.title,
              summary: tooltipSummary(t.title) ?? '',
              checked: t.enabled,
              onChange: (on: boolean): void => {
                this.set(t, on);
              },
            })
          }, (t: TooltipRow): string => t.label + ':' + t.enabled)
        }
      }
      .width('100%')
    }
  }
}

// ── Emoji 附加模块（Emoji/OpenCC 页） ──────────────────────────

/**
 * 输入页「Emoji/OpenCC」下的「附加模块」：白霜的 emoji / 偏旁 / 希腊字母等表，逐个开关。条数不定（用户能往
 * `emoji/` 目录放自己的 OpenCC 表），所以不进设置清单，列表由核心给。Emoji 开着才列（同电脑版的 enabled_when）。
 */
@Component
export struct EmojiModulesSection {
  @Consume('settings') st: SettingsState;
  @State private modules: EmojiRow[] = [];

  aboutToAppear(): void {
    this.reload();
  }

  private reload(): void {
    SettingsSession.get().callCore<EmojiRow[]>('emojiModules', []).then((list: EmojiRow[]): void => {
      this.modules = list;
    }).catch((e: Error): void => slog('读附加模块失败：' + errText(e)));
  }

  private emojiOn(): boolean {
    const s = SettingsSession.get();
    if (this.st.version < 0) {
      return false;
    }
    for (const it of s.manifest.items) {
      if (it.key === EMOJI_ENABLED_KEY) {
        return s.values.bool(it as SettingItem);
      }
    }
    return false;
  }

  private async set(m: EmojiRow, on: boolean): Promise<void> {
    const s = SettingsSession.get();
    try {
      await s.callCore<null>('setEmojiModule', [m.id, on]);
      await s.reloadConfig();
    } catch (e) {
      s.toast(errText(e));
    }
    this.reload();
  }

  build() {
    if (this.emojiOn() && this.modules.length > 0) {
      Column({ space: 12 }) {
        SmallTitle({ text: '附加模块' })
        SCard() {
          ForEach(this.modules, (m: EmojiRow) => {
            ToggleLine({
              title: m.user ? m.label + '（自己放的表）' : m.label,
              summary: m.description,
              checked: m.enabled,
              onChange: (on: boolean): void => {
                this.set(m, on);
              },
            })
          }, (m: EmojiRow): string => m.id + ':' + m.enabled)
        }
      }
      .width('100%')
    }
  }
}

// ── 键位文件状态（键盘布局 → 键位） ─────────────────────────────

/** 用户键位文件的状态提示：版本过高 / 有被跳过的项才显示，正常时什么都不占 */
@Component
export struct KeymapStatusNote {
  @State private text: string = '';

  aboutToAppear(): void {
    SettingsSession.get().rpc.readText(ROOT_MOBILE, 'keymap.toml').then((f: FileText): void => {
      if (!f.stat.exists) {
        return;
      }
      const r = KeymapParser.parseText(f.text, parseToml);
      this.text = keymapStatusText(r.tooNew, r.version, r.warnings.length) ?? '';
    }).catch((e: Error): void => slog('读 keymap.toml 失败：' + errText(e)));
  }

  build() {
    if (this.text.length > 0) {
      NoteCard({ text: this.text })
    }
  }
}

// ── 占位 ───────────────────────────────────────────────────────

/** 后续分区任务还没接上的代码画页（方案列表、词库、统计、键位编辑、皮肤、同步…）：只说明一句 */
@Component
export struct PendingSection {
  @Prop what: string = '';

  build() {
    NoteCard({ text: this.what + '：鸿蒙版尚未移植。' })
  }
}
