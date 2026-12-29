// wind-harmony（rust/wind-harmony/src/napi.rs）的 ArkTS 类型声明。**手写**：napi-ohos 不生成声明，
// 改了 Rust 导出必须同步改这里。napi 宏把 snake_case 转成 camelCase（key_down → keyDown）。

/** 编辑指令：kind 0=Commit 1=SetComposition 2=DeleteBackward 3=ReplaceBackward 4=MoveCursor */
export interface EditOp {
  kind: number;
  text: string;
  /** SetComposition 的插入符；DeleteBackward/ReplaceBackward 的字符（码点）数 */
  count: number;
  /** MoveCursor 的位移（正右负左） */
  delta: number;
}

export interface KeyResult {
  /** false = 宿主执行默认行为 */
  consumed: boolean;
  ops: EditOp[];
  modeChanged: boolean;
}

export interface CandidateUpdate {
  preedit: string;
  /** preedit 内的字节偏移 */
  preeditCaret: number;
  modeLabel: string;
  composing: boolean;
  hasCandidates: boolean;
  selected: number;
  page: number;
  totalPages: number;
}

export interface InputStatus {
  chineseMode: boolean;
  /** 键按拉丁字母直出（英文方案 / 英文模式 / 不可输入） */
  latinInput: boolean;
  iconLabel: string;
  fullWidth: boolean;
  chinesePunct: boolean;
  s2tEnabled: boolean;
  s2tShown: boolean;
}

export interface SchemaInfo {
  id: string;
  name: string;
  iconLabel: string;
  active: boolean;
}

export interface LayoutInfo {
  id: string;
  name: string;
  active: boolean;
}

export interface TextSegment {
  text: string;
  role?: string;
}

export interface CandidateWindow {
  items: string[];
  offset: number;
  total: number;
  /** 高亮候选的绝对下标 */
  selected: number;
  comments: string[];
  textSegments: TextSegment[][];
  rebuilt: boolean;
}

/** kind 0=字符（ch 取唯一字符）1=空格 2=退格 3=回车 4=九宫格编码键 */
export interface PressKey {
  kind: number;
  ch: string;
  shifted: boolean;
}

/** 触屏键盘上的一个编码键：字符、中心坐标与尺寸（vp，与 pressAt 的触点同一坐标系） */
export interface TouchKey {
  ch: string;
  cx: number;
  cy: number;
  w: number;
  h: number;
}

/** kind 0=切英文 1=选方案(index) 2=中英标点 3=全半角 4=简繁 5=重载配置 6=设双拼布局(id) */
export interface EngineCommand {
  kind: number;
  index: number;
  id: string;
}

export interface ConfigField {
  key: string;
  ty: string;
  options: string[];
}

/** kind 0=bool(b) 1=int(i) 2=float(f) 3=str(s) 4=str_list(list) */
export interface ConfigValue {
  kind: number;
  b?: boolean;
  i?: number;
  f?: number;
  s?: string;
  list?: string[];
}

export interface InstalledSchemaInfo {
  id: string;
  name: string;
  enabled: boolean;
  /** 关不掉（英文是中英键切换的目标） */
  locked: boolean;
  /** 用户层有同名方案文件（用户导入的，或覆盖了自带方案的）：可删除 / 恢复自带版本 */
  user: boolean;
  /** 随包自带层也有同名方案：user && builtin = 覆盖了自带，!user && builtin = 纯自带（不给删除） */
  builtin: boolean;
}

export interface CandidateMenuItemInfo {
  label: string;
  action: string;
  enabled: boolean;
}

export interface CandidateTooltipInfo {
  title?: string;
  inline: boolean;
  lines: string[];
}

/** 首单元的一种读法：label 是左栏显示的文字（双拼下是拼音），head 是写进查询的首单元形态（回传时原样带上） */
export interface LeadingReadingInfo {
  label: string;
  head: string;
  /** 占原始编码的字节数 */
  origLen: number;
  selected: boolean;
}

/** 方案的一个附加词库；id 原样回传给 setSchemaDictEnabled */
export interface SchemaDictItem {
  id: string;
  label: string;
  description: string;
  enabled: boolean;
}

/** 一项方案设置；group 取 0=基础 1=自定义行为 2=码表覆盖 3=辅助码 4=实验性，kind 取 0=bool 1=int 2=choice（值在 options 里） */
export interface SchemaSettingItem {
  /** 覆盖层点分路径，原样回传给 setSchemaSetting */
  key: string;
  group: number;
  kind: number;
  /** 当前生效值（一律字符串："true" / "3" / "english"） */
  value: string;
  /** 恢复后的值 */
  defaultValue: string;
  /** 用户覆盖层里有这个键 */
  overridden: boolean;
  options: string[];
}

/** engineType ∈ pinyin / shuangpin / codetable / mixed / english */
export interface SchemaSettingsInfo {
  id: string;
  name: string;
  engineType: string;
  version: string;
  author: string;
  description: string;
  items: SchemaSettingItem[];
}

/** 方案的完整设置表单：三张表都是 TOML 文本，顶层键为完整点分键 */
export interface SchemeFormInfo {
  /** 生效值 */
  effective: string;
  /** 方案默认值（恢复默认后的值） */
  defaultValues: string;
  /** 方案文件改过的项在类型内置默认里的值 */
  builtin: string;
  /** 混输：[主成员, 次成员]；其它方案为空 */
  members: string[];
}

/** 表单的一项写入 */
export interface SchemeFormSet {
  key: string;
  value: ConfigValue;
}

/** emoji 附加模块；user = 用户自己放进 emoji/ 目录的表 */
export interface EmojiModuleInfo {
  id: string;
  label: string;
  description: string;
  user: boolean;
  enabled: boolean;
}

/** 方案包预览（只读，不落盘）；列表里的路径都是 schemas 根相对路径 */
export interface SchemePreviewInfo {
  /** 分发者提供的任意文本，只能当纯文本渲染 */
  title: string;
  description: string;
  /** 包内的方案 id */
  schemaIds: string[];
  /** 将新增的文件 */
  willAdd: string[];
  /** 用户层已有同名文件（replace=false 时跳过） */
  conflicts: string[];
  /** 引用的系统资源（包里没带，运行时取自带的） */
  systemRefs: string[];
  /** 缺失的引用：装上也可能用不了，要醒目提示 */
  missing: string[];
  /** 包内方案 id 与自带方案同名：导入会覆盖自带方案，需二次确认 */
  overridesBuiltin: string[];
  /** 会遮住自带同路径资源的文件（不含方案文件本身） */
  overridesBuiltinFiles: string[];
  /** 包带 config_patch.toml：本版本不应用 */
  ignoredConfigPatch: boolean;
}

export interface SchemeImportInfo {
  /** 实际写入的文件 */
  imported: string[];
  /** 因已存在而跳过的文件（replace=false） */
  conflicts: string[];
  /** 包内的方案 id */
  schemaIds: string[];
}

export interface SchemeDeleteInfo {
  deleted: string[];
  /** 被其它方案共享而保留的文件 */
  keptShared: string[];
  /** 因只读层有同路径副本而删掉的用户层文件（被遮住的自带资源因此恢复可见） */
  restoredBuiltin: string[];
  schemaIds: string[];
}

/** 候选提示的一段：label 是段名原文（开关时回传），title 是给人看的名字 */
export interface TooltipSectionStateInfo {
  label: string;
  title: string;
  enabled: boolean;
}

/** 快捷输入候选来源；found=false：配置里没有 quick_mix 实例（current 为空） */
export interface QuickMixMembersInfo {
  found: boolean;
  current: string[];
  defaults: string[];
}

/** 统计概览，速度单位：字/分钟。原 u64 的计数投成 number（f64） */
export interface StatsSummaryInfo {
  todayChars: number;
  todayChinese: number;
  todayEnglish: number;
  totalChars: number;
  activeDays: number;
  dailyAvg: number;
  streakCurrent: number;
  streakMax: number;
  weekChars: number;
  monthChars: number;
  maxDayChars: number;
  maxDayDate: string;
  avgCodeLen: number;
  firstSelectRate: number;
  todaySpeed: number;
  overallSpeed: number;
  maxSpeed: number;
}

export interface DailyTotalInfo {
  /** YYYY-MM-DD */
  date: string;
  total: number;
  chinese: number;
  english: number;
}

/** 一条用户词；code 是显示码：拼音带音节空格（ni hao），码表原样 */
export interface UserWordInfo {
  code: string;
  text: string;
  weight: number;
}

export interface UserWordPageInfo {
  items: UserWordInfo[];
  /** 命中总数 */
  total: number;
}

/** 一条命令短语：系统短语只能开关，用户短语可删 */
export interface PhraseInfo {
  code: string;
  text: string;
  enabled: boolean;
  isSystem: boolean;
  /** 候选上显示的样子；求值落空为空串 */
  preview: string;
  /** 所属系统短语组的 id；用户短语为空串 */
  group: string;
}

/** 一个系统短语组：只读，可整组开关 */
export interface PhraseGroupInfo {
  id: string;
  label: string;
  builtin: boolean;
  enabled: boolean;
  entries: number;
  /** 不生效的方案 id */
  offSchemas: string[];
  broken: boolean;
}

/** 一个用户短语分库；name 为空串的是「默认」库 */
export interface PhraseLibInfo {
  name: string;
  enabled: boolean;
  entries: number;
  offSchemas: string[];
  broken: boolean;
}

/** 词库导入结果的一段：用户词段（key='userWords'）看 added/updated/unchanged，其余段看 imported */
export interface DictImportSectionInfo {
  key: string;
  added: number;
  updated: number;
  unchanged: number;
  imported: number;
  /** 未导入的总数 */
  skipped: number;
  /** skipped 中被拼音准入判为不合法的 */
  rejected: number;
}

export interface DictImportInfo {
  sections: DictImportSectionInfo[];
}

/** 反向通道事件：kind 0=候选帧(candidates) 1=隐藏候选 2=状态(status) 3=提示(text, noticeKind) */
export interface UiEvent {
  kind: number;
  candidates?: CandidateUpdate;
  status?: InputStatus;
  text?: string;
  /** 提示的类别（核心给）：0=当前输入状态 1=一般 2=成功 3=出错 */
  noticeKind?: number;
}

export const initLogging: (filter: string) => void;

/**
 * 异步构造核心（深栈工作线程里建），参数同 `new WindCore(...)`。
 * 首次构造含配置加载与词库编译，同步做会卡住面板首帧——输入法进程一律用它（同安卓 DeferredSession）。
 */
export const createWindCore: (dataDir: string, userRoot: string, localRoot: string, schema: string,
  listener: (ev: UiEvent) => void) => Promise<WindCore>;

/** TOML 文本 → JSON 文本（日期时间转 RFC 3339 字符串）；语法错抛 Error。读取见 ets/common/Toml.ets */
export const tomlToJson: (text: string) => string;

export class WindCore {
  /** listener 在 JS 线程上被调用（Rust 侧经 ThreadsafeFunction 投递） */
  constructor(dataDir: string, userRoot: string, localRoot: string, schema: string,
    listener: (ev: UiEvent) => void);
  keyDown(vk: number, modifiers: number): KeyResult;
  press(key: PressKey, source: number): KeyResult;
  /** 同 press，另把触点交给邻键纠错（坐标系同 setKeyGeometry） */
  pressAt(key: PressKey, source: number, x: number, y: number): KeyResult;
  /** 报当前键盘各编码键（小写字母、九宫格数字键）的位置；布局或尺寸变了重报，空表 = 清除 */
  setKeyGeometry(keys: TouchKey[]): void;
  pressLiteral(text: string): KeyResult;
  setAutoSpace(on: boolean): void;
  setTouchKeyBindings(spec: string): void;
  focusGained(): void;
  focusLost(): void;
  setPrecedingText(text: string): void;
  /** 光标变动后报光标前后的正文；核心分辨是不是自己上屏的回声，返回是否出了联想 */
  cursorMoved(before: string, after: string, selection: boolean): boolean;
  setLearningSuspended(on: boolean): void;
  runCommand(cmd: EngineCommand): boolean;
  /** 同 runCommand，在深栈工作线程里执行：切方案 / 切英文 / 重载配置 / 换双拼布局这类可能现编词库的命令用它 */
  runCommandAsync(cmd: EngineCommand): Promise<boolean>;
  schemas(): SchemaInfo[];
  separatorKey(): string | null;
  candidates(offset: number, limit: number): CandidateWindow;
  candidatesWithComments(offset: number, limit: number): CandidateWindow;
  /** 当前视图页的候选（与候选帧的 page / selected 同一页；offset 为页首绝对下标）。电脑形态候选窗用 */
  pageCandidates(withComments: boolean): CandidateWindow;
  /** 鼠标点候选窗翻页箭头：只翻页不上屏，新页经候选帧推送 */
  pageClick(down: boolean): void;
  selectCandidate(index: number): KeyResult;
  selectCandidatePlain(index: number): KeyResult;
  candidateMenu(index: number): CandidateMenuItemInfo[];
  candidateTooltip(index: number): CandidateTooltipInfo[];
  /** 当前方案的字根字体文件（绝对路径），显示提示里的拆字段用；方案没配时为 null */
  chaiziFont(): string | null;
  candidateMenuRun(index: number, action: string): boolean;
  shuangpinLayouts(): LayoutInfo[];
  configSnapshot(): string;
  configDefaults(): string;
  configRegistry(): ConfigField[];
  /** 失败抛 Error（message 为核心给的中文原因） */
  configSet(key: string, value: ConfigValue): void;
  installedSchemas(): InstalledSchemaInfo[];
  setSchemaEnabled(id: string, on: boolean): void;
  setSchemaOrder(order: string[]): void;

  setKeypad(on: boolean): KeyResult;
  keypadSupported(schemaId: string): boolean;
  keypadActive(): boolean;
  setTouchQuickTrigger(on: boolean): void;
  leadingReadings(): LeadingReadingInfo[];
  /** 读法已过期（编码变了）时返回 null */
  setLeadingReading(head: string, origLen: number): KeyResult | null;

  schemaDicts(schemaId: string): SchemaDictItem[];
  setSchemaDictEnabled(schemaId: string, dictId: string, on: boolean): void;
  /** 未知方案抛 Error */
  schemaSettings(schemaId: string): SchemaSettingsInfo;
  /** 值一律字符串；写完使该方案引擎失效并重载配置。只接受 schemaSettings 列出的键 */
  setSchemaSetting(schemaId: string, key: string, value: string): void;
  resetSchemaSetting(schemaId: string, key: string): void;
  resetSchemaSettings(schemaId: string): void;
  schemeForm(schemaId: string): SchemeFormInfo;
  /** sets 写入、resets 恢复方案默认；一项不合格整批不写。写完重载配置 */
  applySchemeForm(schemaId: string, sets: SchemeFormSet[], resets: string[]): void;
  emojiModules(): EmojiModuleInfo[];
  setEmojiModule(id: string, on: boolean): void;

  /** path 是应用沙箱里的文件路径，不是 URI */
  schemePreview(path: string): SchemePreviewInfo;
  schemeImport(path: string, replace: boolean): SchemeImportInfo;
  schemeDelete(id: string): SchemeDeleteInfo;

  tooltipSections(): TooltipSectionStateInfo[];
  setTooltipSectionEnabled(label: string, on: boolean): void;
  quickMixMembers(): QuickMixMembersInfo;
  setQuickMixMembers(members: string[]): void;

  statsSummary(): StatsSummaryInfo | null;
  statsDaily(from: string, to: string): DailyTotalInfo[];
  statsDevices(): string[];
  /** device 取 all / self / 设备号，未知设备抛 Error */
  statsSummaryFor(device: string): StatsSummaryInfo | null;
  statsDailyFor(from: string, to: string, device: string): DailyTotalInfo[];
  statsClear(): void;

  userWords(schemaId: string, query: string, offset: number, limit: number): UserWordPageInfo;
  userWordAdd(schemaId: string, code: string, text: string): void;
  userWordRemove(schemaId: string, code: string, text: string): void;
  /** 返回删掉的条数 */
  userWordsClear(schemaId: string): number;
  phrases(): PhraseInfo[];
  phraseGroups(): PhraseGroupInfo[];
  phraseGroupSetEnabled(id: string, enabled: boolean): void;
  /** 用户短语分库；第一个是「默认」库（name 为空串） */
  phraseLibs(): PhraseLibInfo[];
  phraseLibSetEnabled(name: string, enabled: boolean): void;
  phraseLibEntries(name: string): PhraseInfo[];
  phraseLibAdd(name: string, code: string, text: string): void;
  phraseLibRemove(name: string, code: string, text: string): void;
  phraseLibEntrySetEnabled(name: string, code: string, text: string, enabled: boolean): void;
  phraseSetEnabled(code: string, text: string, enabled: boolean): void;
  phraseAdd(code: string, text: string): void;
  phraseRemove(code: string, text: string): void;
  /** 返回改动条数 */
  phrasesRestoreDefaults(): number;

  assocHold(hold: boolean): void;
  assocHistoryCount(): number;
  /** 返回删掉的条数 */
  assocHistoryClear(): number;
  /** 个性化落点已记下的按键数（数到模型上限不再涨） */
  touchHabitCount(): number;
  /** 清空个性化落点，返回清掉的按键数 */
  touchHabitClear(): number;

  /** 导出 .wdict 文本，电脑版能直接导入 */
  dictExport(schemaId: string): string;
  /** 回包为 JSON 文本；O(全表)，须在后台线程调用 */
  dictStats(schemaId: string, topN: number, refresh: boolean): string;
  dictImport(schemaId: string, content: string, replace: boolean): DictImportInfo;
}

/** 数据同步句柄，与 WindCore 同生命周期；所有入参出参都是 JSON 字符串，失败抛 Error（中文原因） */
export class WindSync {
  /**
   * userDir / stateDir 与构造 WindCore 的 userRoot / localRoot 同一个；desktop = 电脑形态（PC / 二合一），
   * 名册平台名报 harmonyos_pc；receiveDir = 互传文件先落的应用私有目录
   */
  constructor(core: WindCore, userDir: string, stateDir: string, deviceName: string, deviceModel: string,
    desktop: boolean, receiveDir: string);
  getSettings(): string;
  setSettings(json: string): string;
  status(): string;
  /** 阻塞至有回执（最多 60 秒），必须放到 TaskPool / Worker，别在 UI 线程调。回执可能含密钥，不要记日志 */
  command(op: string, argsJson: string): string;
  /** 同 command，在工作线程里等回执（输入法进程用它：JS 线程同时在处理按键）。回执可能含密钥，不要记日志 */
  commandAsync(op: string, argsJson: string): Promise<string>;
  /** 到期则后台起一轮同步并立即返回 true */
  syncIfDue(minIntervalSecs: number): boolean;

  // 局域网剪贴板与互传。返回 Promise 的在工作线程里做；失败的 reject 带可展示的原因

  /** 接上剪贴板收件、写入与互传的事件（一个句柄只接一次），在 ArkTS 线程回调 */
  setClipListener(listener: (event: ClipEvent) => void): void;
  /** 应答 ask 不为 0 的事件：是否成功。3 秒内没应答算失败 */
  clipReply(ask: number, ok: boolean): void;
  /** 键盘显示 / 收起：起停局域网引擎 */
  clipStart(): void;
  clipStop(): void;
  /** 「发送到」页、互传记录页打开 / 关闭：键盘没显示也拉起引擎 */
  clipShareSessionStart(): void;
  clipShareSessionEnd(): void;
  /** 当前在线的同圈设备；引擎没在运行为空 */
  clipSharePeers(): SharePeer[];
  /** 已发出、对方还没取完的份数；答不上来为 -1 */
  clipSharePending(): Promise<number>;
  clipSendText(key: string, text: string): Promise<ShareResult>;
  /** 图片原文件的路径（PNG / JPEG / WebP / GIF / BMP） */
  clipSendImage(key: string, path: string): Promise<ShareResult>;
  /** 把 path 处的文件只发给 key；返回后即可删掉该路径。进度与结局经事件报告 */
  clipSendFile(key: string, path: string, name: string): Promise<ShareFileResult>;
  transferAccept(id: string): Promise<void>;
  transferReject(id: string): Promise<void>;
  transferCancel(id: string): Promise<void>;
  /** 本机复制了文本；excluded = 来源标了敏感，不发送 */
  onLocalCopy(text: string, excluded: boolean): void;
  /** 本机复制了图片（PNG） */
  onLocalImageCopy(png: Uint8Array): void;
  /** 向来源设备取原图，成功后经 CLIP_WRITE_IMAGE 事件交回（最多 60 秒） */
  fetchImage(id: string): Promise<void>;
  /** 把同步来的文本写进系统剪贴板之前调：随后的复制回调不发出 */
  writtenByUs(text: string): void;

  /** 停止同步线程，幂等 */
  shutdown(): void;
}

/**
 * 局域网剪贴板与互传的一条事件。kind：0 收到文本（id from text，flag 该提示）；1 写系统剪贴板（ask text）；
 * 2 图片预告（id from size，data 缩略图，flag 该提示）；3 写图片（ask，data PNG）；4 提示（text）；
 * 5 互传收妥（id from name size，code 0 文件 1 图片 2 文本，text 落地路径，flag 已写进剪贴板）；6 没收成（from text）；
 * 7 待确认（id from name size expiresAtMs，flag 可执行类）；8 进度（id done size outgoing）；
 * 9 状态（id code text name size from outgoing；code 0 待确认 1 进行中 2 完成 3 拒绝 4 取消 5 失败）
 */
export interface ClipEvent {
  kind: number;
  id: string;
  from: string;
  text: string;
  name: string;
  size: number;
  done: number;
  expiresAtMs: number;
  code: number;
  flag: boolean;
  outgoing: boolean;
  /** 不为 0 时要用 clipReply 应答 */
  ask: number;
  data: Uint8Array;
}

export interface SharePeer {
  /** 发送时原样传回 */
  key: string;
  name: string;
  online: boolean;
  /** 对方开着文件互传 */
  files: boolean;
  /** 版本兼容；false 需升级 */
  compat: boolean;
}

/**
 * kind：ok noPeer offline tooLarge tooLong disabled filesOff peerNoFiles peerIncompatible notRunning empty failed；
 * limit 只在 tooLarge（MB）与 tooLong（KB）时有值
 */
export interface ShareResult {
  kind: string;
  limit: number;
}

/** 发送文件的结果：成功时 id 为这次传输的 id，否则为空 */
export interface ShareFileResult {
  result: ShareResult;
  id: string;
}

// ── 电脑形态候选窗（鸿蒙 PC / 二合一） ──

/** 宿主画字结果：位图左上角在文字盒局部坐标 (x, y)，pixels 是 getImageData 的直通 alpha RGBA */
export interface HostGlyphs {
  x: number;
  y: number;
  w: number;
  h: number;
  pixels: Uint8ClampedArray;
}

/** 候选窗一帧：直通 alpha 的 RGBA（width × height × 4） */
export interface DesktopCandidateFrame {
  width: number;
  height: number;
  rgba: Uint8Array;
  /** 下一次换帧时刻（毫秒，同参数 t_ms 的时间轴）；缺省 = 画面静止 */
  nextMs?: number;
  warnings: string[];
  /** 命中矩形（设备像素）：tag = 候选页内序号，翻页 100000（上）/ 100001（下） */
  hits: DesktopHit[];
}

export interface DesktopHit {
  tag: number;
  x: number;
  y: number;
  w: number;
  h: number;
}

/**
 * 电脑版候选窗渲染器（同主题编辑器的 wind-scene 管线）。measure / draw 在 render、setTheme 调用期间被同步回调，
 * 语义同主题编辑器 js/text.js：font 是 CSS 简写（`700 16px 字族…`），单位设备像素
 */
export class DesktopCandidateRenderer {
  constructor(measure: (text: string, font: string) => number[],
    draw: (text: string, font: string, x0: number, x1: number, ink: number) => HostGlyphs);
  /** 换主题（TOML 原文、主题目录名）；返回皮肤告警，解析失败抛错 */
  setTheme(toml: string, id: string): string[];
  /** 换成内置主题（电脑版自带的 default / msime / jade / amber / violet …，按目录名）；未知 id 抛错 */
  setBuiltinTheme(id: string): string[];
  /** 画一帧（参数 JSON：preedit / caret / candidates[{text,comment,label}] / selected / page / total_pages / vertical / scale …） */
  render(optsJson: string): DesktopCandidateFrame;
}
