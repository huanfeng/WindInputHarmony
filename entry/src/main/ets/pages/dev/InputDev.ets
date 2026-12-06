// 开发期调试页：输入法中枢的宿主——一个单行框、一个多行框、一个密码框、一个数字框，
// 内容一变就打 hilog（tag WindDev，「InputDev <框名>=<内容>」），模拟器实打时据此断言上屏结果。
// 打开：aa start -a EntryAbility -b com.windinput.ime --ps page pages/dev/InputDev
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { window } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { RpcClient } from '../../ipc/RpcClient';

function log(name: string, text: string): void {
  hilog.info(0x0057, 'WindDev', 'InputDev %{public}s=%{public}s', name, JSON.stringify(text));
}

/**
 * 测试配置通道：输入法进程沙箱 hdc shell 读写不了，emu-test 经本页的按钮走设置 App ↔ 输入法 RPC（docs/ipc.md）
 * 写 / 删 mobile/keyboard.toml、切方案。内容对应安卓 emu-test 的基线：候选编码灰字关（tap_candidate 按固定步长点）、
 * 「123」先进全键盘数字页（用例按此写）。
 */
const TEST_CFG: string = '[ui.android]\ncandidate_comment = false\nnumber_page = "full"\n';

class FileWriteArgs {
  root: string = 'mobile';
  path: string = 'keyboard.toml';
  text: string = '';
}

class FileDeleteArgs {
  root: string = 'mobile';
  path: string = 'keyboard.toml';
}

class SchemaRow {
  id: string = '';
}

class EngineCmd {
  kind: number;
  index: number;
  id: string = '';

  constructor(kind: number, index: number) {
    this.kind = kind;
    this.index = index;
  }
}

async function setTestCfg(on: boolean): Promise<void> {
  try {
    const rpc = RpcClient.get();
    if (on) {
      const a = new FileWriteArgs();
      a.text = TEST_CFG;
      await rpc.call('file.write', JSON.stringify(a));
    } else {
      await rpc.call('file.delete', JSON.stringify(new FileDeleteArgs()));
    }
    hilog.info(0x0057, 'WindDev', 'InputDev cfg=%{public}s', on ? 'on' : 'off');
  } catch (e) {
    hilog.error(0x0057, 'WindDev', 'InputDev cfg 失败 %{public}s', (e as Error).message);
  }
}

/** 经 RPC 切到某方案（core.runCommand SelectSchema，kind 1 = 按下标选） */
async function selectSchema(id: string): Promise<void> {
  try {
    const rpc = RpcClient.get();
    const list = await rpc.callCore<SchemaRow[]>('schemas', []);
    let idx = -1;
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === id) {
        idx = i;
      }
    }
    const ok = await rpc.callCore<boolean>('runCommand', [new EngineCmd(1, idx)]);
    hilog.info(0x0057, 'WindDev', 'InputDev schema=%{public}s idx=%{public}d ok=%{public}s', id, idx, `${ok}`);
  } catch (e) {
    hilog.error(0x0057, 'WindDev', 'InputDev schema 失败 %{public}s', (e as Error).message);
  }
}


/**
 * 框里看得见的文字：正式文本 + 输入法的预览文本（内联编码）。ArkUI 的 onChange 把预览单独作第二个参数给，
 * 安卓的组合文本则就在 EditText 内容里；记日志按安卓口径拼回去
 */
function withPreview(v: string, pv?: PreviewText): string {
  if (pv === undefined || pv.value.length === 0 || pv.offset < 0) {
    return v;
  }
  return v.slice(0, pv.offset) + pv.value + v.slice(pv.offset);
}

// ── 通用测试命令通道（emu-test 用）──────────────────────────────────────────────
// 输入法沙箱与 Entry 沙箱 hdc shell 都进不去、公共事件对 shell 发的收不到，所以命令经 `uitest uiInput inputText` 灌进 cmd 框
// （框类型是新密码 NEW_PASSWORD：输入法对它直出字符，不走五笔——普通框 / 关掉软键盘的框都会被转成汉字，实测）、回车执行。命令之间用「,」隔开，
// 参数里不出现空格 / 引号（hdc 远端是 Windows cmd shell），载荷一律 base64。
//   kb:<键>=<值>                 往 mobile/keyboard.toml 的 [ui.android] 加一项（值：true/false/数字照原样，其余按字符串；值里的「~」换成「,」）
//   kbs:<节>:<键>=<值>           同上，指定节（如 ui.labels）
//   kbdrop:<键>                  去掉 [ui.android] 里的某一项（含基线里的 number_page 等）
//   kbreset                      keyboard.toml 回到测试基线（TEST_CFG）
//   kbdel                        删 keyboard.toml
//   cfg:<点分键>=<值>            核心配置（config_set，值 true/false/数字照原样，其余字符串）并发 ReloadConfig
//   cfgs:<点分键>=<base64>       字符串配置（值含非 ASCII 时用）
//   cfglist:<点分键>=<a~b~c>     字符串列表配置
//   f64:<根>/<路径>=<base64>     写文件（file.write）；f64 空载荷 = 写空文件
//   fdel:<根>/<路径>             删文件
//   reload                       ReloadConfig（改了方案覆盖等文件后让核心重读）
//   fread:<根>/<路径>            读文件，hilog「InputDev fread=<JSON>」（hilog 一行约 4KB，大文件会截断，判存在用 fstat）
//   fstat:<根>/<路径>            文件状态，hilog「InputDev fstat=<JSON stat>」（只有存在与否 / 大小，不受文件大小影响）
//   rot:land / rot:port          宿主窗口的方向（横屏 / 竖屏；hdc 没有旋转命令，靠宿主页自己申请）
//   schema:<id>                  切方案
//   rpc:<方法>:<base64(JSON 参数)>  通用 RPC，结果打「InputDev rpc=<JSON>」
// 全部执行完打「InputDev cmd done <序号>」（序号 = 本页第几次 run）。
const SEC_ANDROID: string = 'ui.android';
function kbBase(): Map<string, string[]> {
  const m: Map<string, string[]> = new Map<string, string[]>();
  m.set(SEC_ANDROID, ['candidate_comment = false', 'number_page = "full"']);
  return m;
}
let kbExtra: Map<string, string[]> = kbBase();
let cmdSeq: number = 0;
let hostCtx: common.UIAbilityContext | null = null;

class CfgKeyValue {
  kind: number = 0;
  b?: boolean;
  i?: number;
  f?: number;
  s?: string;
  list?: string[];
}

function tomlValue(v: string): string {
  if (v === 'true' || v === 'false' || /^-?[0-9]+(\.[0-9]+)?$/.test(v)) {
    return v;
  }
  return JSON.stringify(v);
}

function composeKb(): string {
  let out: string = '[' + SEC_ANDROID + ']\n';
  const base: string[] | undefined = kbExtra.get(SEC_ANDROID);
  if (base !== undefined) {
    out += base.join('\n') + '\n';
  }
  kbExtra.forEach((lines: string[], sec: string) => {
    if (sec !== SEC_ANDROID) {
      out += '\n[' + sec + ']\n' + lines.join('\n') + '\n';
    }
  });
  return out;
}

function decodeB64(b64: string): string {
  if (b64.length === 0) {
    return '';
  }
  const bytes: Uint8Array = new util.Base64Helper().decodeSync(b64);
  return util.TextDecoder.create('utf-8').decodeToString(bytes);
}

function splitRoot(p: string): string[] {
  const i: number = p.indexOf('/');
  return [p.substring(0, i), p.substring(i + 1)];
}

class FileReadArgs {
  root: string = '';
  path: string = '';
}

class FileWriteAny {
  root: string = '';
  path: string = '';
  text: string = '';
}

function cfgValueOf(v: string): CfgKeyValue {
  const c: CfgKeyValue = new CfgKeyValue();
  if (v === 'true' || v === 'false') {
    c.kind = 0;
    c.b = v === 'true';
  } else if (/^-?[0-9]+$/.test(v)) {
    c.kind = 1;
    c.i = parseInt(v);
  } else if (/^-?[0-9]+\.[0-9]+$/.test(v)) {
    c.kind = 2;
    c.f = parseFloat(v);
  } else {
    c.kind = 3;
    c.s = v;
  }
  return c;
}

async function runOne(cmd: string): Promise<void> {
  const rpc = RpcClient.get();
  const colon: number = cmd.indexOf(':');
  const op: string = colon < 0 ? cmd : cmd.substring(0, colon);
  const rest: string = colon < 0 ? '' : cmd.substring(colon + 1);
  if (op === 'kb' || op === 'kbs') {
    let sec: string = SEC_ANDROID;
    let kv: string = rest;
    if (op === 'kbs') {
      const c2: number = rest.indexOf(':');
      sec = rest.substring(0, c2);
      kv = rest.substring(c2 + 1);
    }
    const eq: number = kv.indexOf('=');
    const key: string = kv.substring(0, eq);
    const val: string = kv.substring(eq + 1).split('~').join(',');
    let lines: string[] = kbExtra.get(sec) ?? [];
    lines = lines.filter((l: string): boolean => !l.startsWith(key + ' ='));
    lines.push(key + ' = ' + tomlValue(val));
    kbExtra.set(sec, lines);
    const a = new FileWriteArgs();
    a.text = composeKb();
    await rpc.call('file.write', JSON.stringify(a));
  } else if (op === 'kbdrop') {
    const lines: string[] = kbExtra.get(SEC_ANDROID) ?? [];
    kbExtra.set(SEC_ANDROID, lines.filter((l: string): boolean => !l.startsWith(rest + ' =')));
    const a = new FileWriteArgs();
    a.text = composeKb();
    await rpc.call('file.write', JSON.stringify(a));
  } else if (op === 'kbreset') {
    kbExtra = kbBase();
    const a = new FileWriteArgs();
    a.text = composeKb();
    await rpc.call('file.write', JSON.stringify(a));
  } else if (op === 'kbdel') {
    kbExtra = kbBase();
    await rpc.call('file.delete', JSON.stringify(new FileDeleteArgs()));
  } else if (op === 'cfg' || op === 'cfglist' || op === 'cfgs') {
    const eq: number = rest.indexOf('=');
    const key: string = rest.substring(0, eq);
    const val: string = rest.substring(eq + 1);
    let cv: CfgKeyValue;
    if (op === 'cfgs') {
      cv = new CfgKeyValue();
      cv.kind = 3;
      cv.s = decodeB64(val);
    } else if (op === 'cfglist') {
      cv = new CfgKeyValue();
      cv.kind = 4;
      cv.list = val.length === 0 ? [] : val.split('~');
    } else {
      cv = cfgValueOf(val);
    }
    await rpc.callCore<void>('configSet', [key, cv]);
    await rpc.callCore<boolean>('runCommand', [new EngineCmd(5, 0)]);
  } else if (op === 'f64') {
    const eq: number = rest.indexOf('=');
    const rp: string[] = splitRoot(rest.substring(0, eq));
    const a = new FileWriteAny();
    a.root = rp[0];
    a.path = rp[1];
    a.text = decodeB64(rest.substring(eq + 1));
    await rpc.call('file.write', JSON.stringify(a));
  } else if (op === 'fdel') {
    const rp: string[] = splitRoot(rest);
    const a = new FileReadArgs();
    a.root = rp[0];
    a.path = rp[1];
    await rpc.call('file.delete', JSON.stringify(a));
  } else if (op === 'fread') {
    const rp: string[] = splitRoot(rest);
    const a = new FileReadArgs();
    a.root = rp[0];
    a.path = rp[1];
    const r: string = await rpc.call('file.read', JSON.stringify(a));
    hilog.info(0x0057, 'WindDev', 'InputDev fread=%{public}s', r);
  } else if (op === 'fstat') {
    const rp: string[] = splitRoot(rest);
    const a = new FileReadArgs();
    a.root = rp[0];
    a.path = rp[1];
    const r: string = await rpc.call('file.read', JSON.stringify(a));
    const st: Object = (JSON.parse(r) as Record<string, Object>)['stat'];
    hilog.info(0x0057, 'WindDev', 'InputDev fstat=%{public}s', JSON.stringify(st));
  } else if (op === 'rot') {
    const ctx = hostCtx;
    if (ctx !== null) {
      const w: window.Window = await window.getLastWindow(ctx);
      await w.setPreferredOrientation(rest === 'land' ? window.Orientation.LANDSCAPE : window.Orientation.PORTRAIT);
    }
  } else if (op === 'reload') {
    await rpc.callCore<boolean>('runCommand', [new EngineCmd(5, 0)]);
  } else if (op === 'schema') {
    await selectSchema(rest);
  } else if (op === 'rpc') {
    const c2: number = rest.indexOf(':');
    const method: string = rest.substring(0, c2);
    const r: string = await rpc.call(method, decodeB64(rest.substring(c2 + 1)));
    hilog.info(0x0057, 'WindDev', 'InputDev rpc=%{public}s', r);
  } else {
    hilog.error(0x0057, 'WindDev', 'InputDev cmd 未知 %{public}s', cmd);
  }
}

async function runCmds(text: string): Promise<void> {
  cmdSeq++;
  const seq: number = cmdSeq;
  const list: string[] = text.split(',').filter((s: string): boolean => s.length > 0);
  for (const c of list) {
    try {
      await runOne(c);
    } catch (e) {
      hilog.error(0x0057, 'WindDev', 'InputDev cmd 失败 %{public}s: %{public}s', c, (e as Error).message);
    }
  }
  hilog.info(0x0057, 'WindDev', 'InputDev cmd done %{public}d', seq);
}

@Entry
@Component
struct InputDev {
  @State cmd: string = '';

  @State single: string = '';
  @State multi: string = '';
  @State sentence: string = '';
  // 受控文本（清空 / 预填都经它，onChange 照常打 hilog，emu-test 靠这条读结果）
  @State pw: string = '';
  @State num: string = '';
  @State search: string = '';
  singleCtl: TextInputController = new TextInputController();
  multiCtl: TextAreaController = new TextAreaController();

  aboutToAppear(): void {
    hostCtx = getContext(this) as common.UIAbilityContext;
  }

  private clearAll(): void {
    this.single = '';
    this.multi = '';
    this.sentence = '';
    this.pw = '';
    this.num = '';
    this.search = '';
    log('single', '');
    log('multi', '');
    log('sentence', '');
    log('password', '');
    log('number', '');
    log('search', '');
  }

  build() {
    Column({ space: 4 }) {
      TextInput({ placeholder: 'single', text: this.single, controller: this.singleCtl })
        .id('single')
        .enterKeyType(EnterKeyType.Search)
        .onChange((v: string, pv?: PreviewText) => {
          this.single = v;
          log('single', withPreview(v, pv));
        })
        .onTextSelectionChange((s: number, e: number) => {
          hilog.info(0x0057, 'WindDev', 'InputDev sel=%{public}d,%{public}d', s, e);
        })
      TextArea({ placeholder: 'multi', text: this.multi, controller: this.multiCtl })
        .id('multi')
        .height(70)
        .onChange((v: string, pv?: PreviewText) => {
          this.multi = v;
          log('multi', withPreview(v, pv));
        })
        .onTextSelectionChange((s: number, e: number) => {
          hilog.info(0x0057, 'WindDev', 'InputDev msel=%{public}d,%{public}d', s, e);
        })
      TextInput({ placeholder: 'password', text: this.pw })
        .id('password')
        .type(InputType.Password)
        .onChange((v: string) => {
          this.pw = v;
          log('password', v);
        })
      TextInput({ placeholder: 'number', text: this.num })
        .id('number')
        .type(InputType.Number)
        .onChange((v: string) => {
          this.num = v;
          log('number', v);
        })
      // 安卓 TestPad 的「句子」场景：英文句首自动大写（宿主侧的大小写模式由系统按框属性给）
      // 句首大写框（安卓 TYPE_TEXT_FLAG_CAP_SENTENCES）：API 20 起 ArkUI 才有 autoCapitalizationMode
      TextInput({ placeholder: 'sentence', text: this.sentence })
        .id('sentence')
        .autoCapitalizationMode(AutoCapitalizationMode.SENTENCES)
        .onChange((v: string) => {
          this.sentence = v;
          log('sentence', v);
        })
      // 回车键为「搜索」的框（安卓「搜索」场景）
      TextInput({ placeholder: 'search', text: this.search })
        .id('search')
        .enterKeyType(EnterKeyType.Search)
        .onChange((v: string) => {
          this.search = v;
          log('search', v);
        })
      // 通用测试命令通道（见文件头注释）：inputText 灌 cmd 框，回车执行。放在 clear 之上、键盘顶之上：
      // 框在键盘遮挡区里的话聚焦会把整页往上顶，后面按钮的坐标全变
      TextInput({ placeholder: 'cmd', text: this.cmd })
        .id('cmd')
        .type(InputType.NEW_PASSWORD)
        .height(30)
        .onChange((v: string) => {
          this.cmd = v;
        })
        .onSubmit(() => {
          const t: string = this.cmd;
          this.cmd = '';
          runCmds(t);
        })
      // 清空全部框并打 hilog；不抢焦点（focusOnTouch=false），点它键盘不收。
      // 放在面板透明余量之上的固定位置（y≈1280），emu-test 的 reset_pad 点它
      Button('clear')
        .id('clear')
        .focusOnTouch(false)
        .height(30)
        .width('100%')
        .margin({ top: 10 })
        .onClick(() => this.clearAll())
      // 预填：多行框（默认测试框，同安卓 TestPad「普通」场景）写入「前缀后缀」，光标落在两段之间（退格上滑 / 选区类用例的前置）
      Button('fill')
        .id('fill')
        .focusOnTouch(false)
        .height(30)
        .width('100%')
        .onClick(() => {
          this.multi = '前缀后缀';
          log('multi', this.multi);
          this.multiCtl.caretPosition(2);
        })
      // 测试配置 / 切五笔（经 RPC，见 TEST_CFG）；这几个按钮在键盘弹出前点
      Button('cfg-on').id('cfgon').focusOnTouch(false).height(30).width('100%')
        .onClick(() => {
          setTestCfg(true);
        })
      Button('cfg-off').id('cfgoff').focusOnTouch(false).height(30).width('100%')
        .onClick(() => {
          setTestCfg(false);
        })
      Button('wubi86').id('wubi').focusOnTouch(false).height(30).width('100%')
        .onClick(() => {
          selectSchema('wubi86');
        })
      // 探针：落在键盘面板顶部透明余量的高度上，点得到就说明余量区的触摸穿透到了宿主
      Button('probe')
        .id('probe')
        .margin({ top: 10 })
        .height(60)
        .width('100%')
        .onClick(() => log('probe', 'click'))
    }
    .padding({ left: 12, right: 12, top: 40 })
    .width('100%')
    .height('100%')
  }
}
