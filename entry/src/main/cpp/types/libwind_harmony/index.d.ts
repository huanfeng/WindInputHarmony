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
  locked: boolean;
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

/** 反向通道事件：kind 0=候选帧(candidates) 1=隐藏候选 2=状态(status) 3=提示(text) */
export interface UiEvent {
  kind: number;
  candidates?: CandidateUpdate;
  status?: InputStatus;
  text?: string;
}

export const initLogging: (filter: string) => void;

export class WindCore {
  /** listener 在 JS 线程上被调用（Rust 侧经 ThreadsafeFunction 投递） */
  constructor(dataDir: string, userRoot: string, localRoot: string, schema: string,
    listener: (ev: UiEvent) => void);
  keyDown(vk: number, modifiers: number): KeyResult;
  press(key: PressKey, source: number): KeyResult;
  pressLiteral(text: string): KeyResult;
  setAutoSpace(on: boolean): void;
  focusGained(): void;
  focusLost(): void;
  setPrecedingText(text: string): void;
  setLearningSuspended(on: boolean): void;
  runCommand(cmd: EngineCommand): boolean;
  schemas(): SchemaInfo[];
  separatorKey(): string | null;
  candidates(offset: number, limit: number): CandidateWindow;
  candidatesWithComments(offset: number, limit: number): CandidateWindow;
  selectCandidate(index: number): KeyResult;
  selectCandidatePlain(index: number): KeyResult;
  candidateMenu(index: number): CandidateMenuItemInfo[];
  candidateTooltip(index: number): CandidateTooltipInfo[];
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
}
