// 「关于」里的反馈与诊断的纯文本部分（移植自安卓 settings/Diagnostics.kt）。
//
// 诊断信息 = 版本、系统、机型 + 本应用最近的日志尾部 + 最近一次崩溃栈。**不含用户文字**：
// - 日志只取 INFO 及以上（核心的约定是 info 及以上不记用户输入；带文字的逐键日志是 DEBUG），
// - 测试台（设置首页「试一试」）把输入框原文记在 WindTestPad 标签下，整个排除。
// 发不发、发给谁都由用户在系统分享面板里选，本应用自己不联网。
//
// 留给 UI 层：收集系统信息（Build.*）、起子进程读 logcat / hilog、打 zip、FileProvider 分享、
// 打开 issue 页、开调试日志。下面 logcat 命令构造与两份 README 的文案是安卓特有的，原样移植，
// 鸿蒙上（hilog、分享方式）需要逐句改写后才能直接用。

export const ISSUE_URL: string = 'https://github.com/huanfeng/WindInputHarmony/issues/new';

/** 日志尾部取几行：够看清出错前后，又不至于贴进 issue 里一大屏 */
export const LOG_LINES: number = 300;

/** 压缩包里的日志取几行：跨进程（含崩溃前的那次运行），比分享文本里的尾部大得多 */
export const ZIP_LOG_LINES: number = 5000;

/** 完整日志包里的行数（调试级别很啰嗦，要取多些） */
export const FULL_LOG_LINES: number = 30000;

/** 一个「标题 → 内容」项（诊断信息的头部项与额外段） */
export class DiagPair {
  first: string;
  second: string;

  constructor(first: string, second: string) {
    this.first = first;
    this.second = second;
  }
}

/** 额外段的取文本函数；抛错的段会被跳过 */
export type ExtraProvider = () => string;

class ExtraSection {
  title: string;
  provider: ExtraProvider;

  constructor(title: string, provider: ExtraProvider) {
    this.title = title;
    this.provider = provider;
  }
}

/**
 * 额外的诊断段：别的模块（如触摸丢键统计）在这里登记一个标题与取文本的函数，导出诊断时各自成段追加。
 * 这样诊断类不必依赖那些模块，也不用每加一类数据就改一遍 collect。
 */
const extraSections: ExtraSection[] = [];

export function registerExtraSection(title: string, provider: ExtraProvider): void {
  for (let i = extraSections.length - 1; i >= 0; i--) {
    if (extraSections[i].title === title) {
      extraSections.splice(i, 1);
    }
  }
  extraSections.push(new ExtraSection(title, provider));
}

/** 取各额外段的文本；取文本抛错的段跳过，不影响其余内容 */
export function collectExtraSections(): DiagPair[] {
  const out: DiagPair[] = [];
  for (const s of extraSections) {
    try {
      out.push(new DiagPair(s.title, s.provider()));
    } catch (e) {
      // 单段失败不连累整份诊断
    }
  }
  return out;
}

/**
 * 与键盘空白 / 尺寸相关的用户设置，一行写完。读不到的项写 ?：空白可能是用户自己设了留空，
 * 光看合成后的避让值分不出来。只含数值，不含任何输入内容。
 * readInt 返回 null 表示读不到；avoidMode 是当前避让方式名（安卓取自 InputRootView.avoidMode，
 * 由键盘视图层提供）。
 */
export function keyboardSettingsLine(readInt: (key: string, defaultValue: number) => number | null,
  avoidMode: string): string {
  const v = (key: string, defaultValue: number): string => {
    const r = readInt(key, defaultValue);
    return r === null ? '?' : r.toString();
  };
  return '竖屏键行高 ' + v('ui.android.row_height_portrait', 60) + 'dp  横屏键行高 ' +
    v('ui.android.row_height_landscape', 44) + 'dp  ' +
    '底部留空 ' + v('ui.android.keyboard_bottom_gap', 0) + 'dp  侧边留空 ' + v('ui.android.keyboard_side_gap', 0) +
    'dp  ' + '避让方式 ' + avoidMode;
}

/** 压缩包里的 README：让收到包的人（和导出包的用户）知道里面是什么、怎么复现 */
export function readme(versionName: string): string {
  return '清风输入法诊断包（版本 ' + versionName + '）\n' +
    '\n' +
    '反馈键盘显示问题（如下方空白）时的操作：\n' +
    '1. 打开出问题的界面，让键盘弹出并停留约 2 秒；\n' +
    '2. 设置 → 关于 → 诊断信息 → 诊断包，发给开发者；\n' +
    '3. 另附一张截图，标出空白的位置。\n' +
    '\n' +
    '包内文件：\n' +
    '- diagnostics.txt  版本、系统、机型、键盘设置、窗口与 insets 数值、界面诊断轨迹、最近日志\n' +
    '- logcat.txt / logcat-crash.txt  INFO 及以上日志（含崩溃前一次运行）与系统崩溃缓冲区\n' +
    '- crash.txt  最近一次崩溃栈\n' +
    '\n' +
    '隐私：只含数值、开关、应用包名与输入类型位，不含输入的文字；\n' +
    '不含设备序列号、IMEI 或账号。本应用不联网，发给谁由你在系统分享面板里选。\n';
}

/** 完整日志包的 README：说明含输入内容，以及怎么复现 */
export function readmeFull(versionName: string): string {
  return '清风输入法完整日志包（版本 ' + versionName + '）\n' +
    '\n' +
    '⚠ 本包含调试级别日志，**包含你输入的文字**（上屏内容、自造词、逐键记录等）。\n' +
    '只发给你信任的人；导出后建议在 设置 → 高级 → 调试 把日志级别改回「警告」。\n' +
    '\n' +
    '包内文件：\n' +
    '- diagnostics.txt  版本、系统、机型、键盘设置、窗口与 insets 数值、界面诊断轨迹、最近日志\n' +
    '- logcat-full.txt  全部级别日志（含输入内容与测试台输入框原文）\n' +
    '- logcat-crash.txt / crash.txt  系统崩溃缓冲区与最近一次崩溃栈\n';
}

/** 完整日志命令：全部级别、不静音任何标签、不按 pid 过滤 */
export function fullLogcatCommand(): string[] {
  return ['logcat', '-d', '-t', FULL_LOG_LINES.toString(), '-v', 'threadtime', '*:V'];
}

/** 只读本进程的日志（应用读不到别的进程），过滤见文件头注释 */
export function logcatCommand(pid: number): string[] {
  return ['logcat', '-d', '-t', LOG_LINES.toString(), '--pid', pid.toString(), '-v', 'time',
    'WindTestPad:S', '*:I'];
}

/**
 * 压缩包用的日志命令：不按 pid 过滤。应用读 logcat 本来就只能读到自己 uid 的日志，去掉 pid 过滤后能带上
 * 崩溃前那次运行（旧进程）的日志——按 pid 取的话重启后全是新进程的。
 * 过滤规则同 logcatCommand（INFO 及以上，测试台标签静音）。crashBuffer 读系统的 crash 缓冲区。
 */
export function zipLogcatCommand(crashBuffer: boolean): string[] {
  const out: string[] = ['logcat', '-d'];
  if (crashBuffer) {
    out.push('-b');
    out.push('crash');
  }
  return out.concat(['-t', ZIP_LOG_LINES.toString(), '-v', 'threadtime', 'WindTestPad:S', '*:I']);
}

/** 拼成最终文本 */
export function composeDiagnostics(header: DiagPair[], logTail: string[], crash: string | null,
  ui: string[] = [], extra: DiagPair[] = []): string {
  let sb = '清风输入法诊断信息\n';
  for (const h of header) {
    sb += h.first + '：' + h.second + '\n';
  }
  sb += '\n── 最近一次崩溃 ──\n';
  sb += (crash !== null ? crash.replace(/\s+$/, '') : '（无）') + '\n';
  if (ui.length > 0) {
    sb += '\n── 界面诊断（键盘避让/insets，不含用户输入）──\n';
    for (const line of ui) {
      sb += line + '\n';
    }
  }
  for (const e of extra) {
    sb += '\n── ' + e.first + ' ──\n';
    sb += e.second.replace(/\s+$/, '') + '\n';
  }
  sb += '\n── 最近日志（INFO 及以上，' + logTail.length + ' 行）──\n';
  if (logTail.length === 0) {
    sb += '（读不到日志）\n';
  }
  for (const line of logTail) {
    sb += line + '\n';
  }
  return sb;
}
