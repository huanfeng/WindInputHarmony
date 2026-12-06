// 开发期调试页：设置 App ↔ 输入法进程 RPC 通道自检（docs/ipc.md）。每个按钮的结果打 hilog
// （tag WindDev，「RpcDev <动作> ...」），模拟器上据此断言。
// 打开：aa start -a EntryAbility -b com.windinput.ime --ps page pages/dev/RpcDev
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { tomlToJson } from 'libwind_harmony.so';
import { TomlTable } from '../../common/Toml';
import { UserConfig } from '../../core/UserConfig';
import { RpcClient } from '../../ipc/RpcClient';
import { RpcConfigBackend, RpcTextFile } from '../../ipc/RpcBackends';
import { DATA_GROUP_ID, FileStat, ROOT_GROUP, ROOT_MOBILE, ROOT_TMP, ImeStatus, FileText } from '../../ipc/RpcMethods';
import { ConfigValue } from '../../settings/ItemValues';
import { flattenConfig } from '../../settings/ConfigSnapshot';

const ENGINE_KEY = 'schema.pinyin.single_char';
const KB_KEY = 'ui.android.one_hand';

function log(msg: string): void {
  hilog.info(0x0057, 'WindDev', 'RpcDev %{public}s', msg);
}

function parseToml(text: string): TomlTable {
  return JSON.parse(tomlToJson(text)) as TomlTable;
}

function errOf(e: Object): string {
  return (e as Error).message;
}

class SchemaRow {
  id: string = '';
  enabled: boolean = false;
}

/** n 字节的 ASCII 串（或 n 个汉字） */
function bigString(n: number, cjk: boolean): string {
  const unit = cjk ? '清风输入法测试通道分片一二三四' : 'abcdefghijklmnopqrstuvwxyz012345';
  const parts: string[] = [];
  let len = 0;
  while (len < n) {
    parts.push(unit);
    len += unit.length;
  }
  return parts.join('').substring(0, n);
}

class ActiveRow {
  id: string = '';
  active: boolean = false;
}

class EngineCmdArg {
  kind: number;
  index: number;
  id: string = '';

  constructor(kind: number, index: number) {
    this.kind = kind;
    this.index = index;
  }
}

class TailArgs {
  root: string;
  path: string;
  offset: number;
  length: number;

  constructor(root: string, path: string, offset: number, length: number) {
    this.root = root;
    this.path = path;
    this.offset = offset;
    this.length = length;
  }
}

class EchoArgs {
  data: string;

  constructor(data: string) {
    this.data = data;
  }
}

@Entry
@Component
struct RpcDev {
  @State status: string = '';
  @State text: string = '';
  private rpc: RpcClient = RpcClient.get();
  private backend: RpcConfigBackend = new RpcConfigBackend(RpcClient.get(), parseToml);

  private show(msg: string): void {
    this.status = msg;
    log(msg);
  }

  private async ping(): Promise<void> {
    const t0 = Date.now();
    try {
      const st: ImeStatus = await this.rpc.ping();
      this.show('ping ok rtt=' + (Date.now() - t0) + ' pid=' + st.pid + ' ready=' + st.coreReady + ' busy=' +
        st.coreBusy + ' handled=' + st.handled + ' bad=' + st.badFrames + ' group=' + st.groupDir);
    } catch (e) {
      this.show('ping fail ' + errOf(e) + ' after=' + (Date.now() - t0));
    }
  }

  private async ensure(hold: boolean): Promise<void> {
    const t0 = Date.now();
    const s = await this.rpc.ensureImeProcess(hold);
    this.show('ensure hold=' + hold + ' state=' + s + ' ms=' + (Date.now() - t0));
  }

  private async readConfig(): Promise<void> {
    try {
      const t0 = Date.now();
      await this.backend.refresh();
      const v = flattenConfig(this.backend.configSnapshot()).get(ENGINE_KEY);
      this.show('readConfig ' + ENGINE_KEY + '=' + String(v) + ' registry=' + this.backend.configRegistry().length +
        ' ms=' + (Date.now() - t0));
    } catch (e) {
      this.show('readConfig fail ' + errOf(e));
    }
  }

  /** 翻转单字模式：configSet + ReloadConfig，flush 后重拉确认 */
  private async toggleConfig(): Promise<void> {
    try {
      await this.backend.refresh();
      const cur = flattenConfig(this.backend.configSnapshot()).get(ENGINE_KEY) === true;
      const t0 = Date.now();
      this.backend.configSet(ENGINE_KEY, ConfigValue.bool(!cur));
      this.backend.reloadConfig();
      const err = await this.backend.flush();
      await this.backend.refresh();
      const v = flattenConfig(this.backend.configSnapshot()).get(ENGINE_KEY);
      this.show('writeConfig ' + ENGINE_KEY + '=' + String(v) + ' err=' + String(err) + ' ms=' + (Date.now() - t0));
    } catch (e) {
      this.show('writeConfig fail ' + errOf(e));
    }
  }

  /** 经 RPC 切到某方案（core.runCommand SelectSchema，走输入法进程的会话队列） */
  private async selectSchema(id: string): Promise<void> {
    try {
      const list = await this.rpc.callCore<SchemaRow[]>('schemas', []);
      let idx = -1;
      for (let i = 0; i < list.length; i++) {
        if (list[i].id === id) {
          idx = i;
        }
      }
      const cmd = new EngineCmdArg(1, idx);
      const ok = await this.rpc.callCore<boolean>('runCommand', [cmd]);
      const after = await this.rpc.callCore<ActiveRow[]>('schemas', []);
      let active = '';
      for (const s of after) {
        if (s.active) {
          active = s.id;
        }
      }
      this.show('select ' + id + ' idx=' + idx + ' ok=' + ok + ' active=' + active);
    } catch (e) {
      this.show('select fail ' + errOf(e));
    }
  }

  private async listSchemas(): Promise<void> {
    try {
      const list = await this.rpc.callCore<SchemaRow[]>('installedSchemas', []);
      const ids: string[] = [];
      for (const s of list) {
        ids.push(s.id + (s.enabled ? '' : '(off)'));
      }
      this.show('schemas ' + ids.join(','));
    } catch (e) {
      this.show('schemas fail ' + errOf(e));
    }
  }

  private async readKeyboardToml(): Promise<void> {
    try {
      const f: FileText = await this.rpc.readText(ROOT_MOBILE, 'keyboard.toml');
      this.show('keyboard.toml exists=' + f.stat.exists + ' bytes=' + f.stat.size + ' mtime=' + f.stat.mtime +
        ' lines=' + (f.text.length === 0 ? 0 : f.text.split('\n').length));
    } catch (e) {
      this.show('keyboard.toml fail ' + errOf(e));
    }
  }

  /** 经 RpcTextFile + UserConfig 翻转单手模式（键盘项），键盘再弹出时可见 */
  private async toggleOneHand(): Promise<void> {
    try {
      const file = new RpcTextFile(this.rpc, ROOT_MOBILE, 'keyboard.toml');
      await file.load();
      const cfg = new UserConfig(file, parseToml);
      const cur = cfg.getString(KB_KEY, 'off');
      const next = cur === 'off' ? 'left' : 'off';
      cfg.put(KB_KEY, next);
      const err = await file.flush();
      const back = await this.rpc.readText(ROOT_MOBILE, 'keyboard.toml');
      const ok = back.text.indexOf('one_hand = "' + next + '"') >= 0;
      this.show('oneHand ' + cur + '->' + next + ' err=' + String(err) + ' persisted=' + ok);
    } catch (e) {
      this.show('oneHand fail ' + errOf(e));
    }
  }

  private async echo(n: number, cjk: boolean): Promise<void> {
    const data = bigString(n, cjk);
    const t0 = Date.now();
    try {
      const back = await this.rpc.callWithTimeout('rpc.echo', JSON.stringify(new EchoArgs(data)), 60000);
      const same = (JSON.parse(back) as string) === data;
      this.show('echo n=' + n + ' cjk=' + cjk + ' same=' + same + ' ms=' + (Date.now() - t0));
    } catch (e) {
      this.show('echo fail n=' + n + ' ' + errOf(e) + ' ms=' + (Date.now() - t0));
    }
  }

  /** 二进制上传 + 下载往返（1 MB 分段） */
  private async blob(n: number): Promise<void> {
    const bytes = new Uint8Array(n);
    for (let i = 0; i < n; i++) {
      bytes[i] = (i * 31 + 7) & 0xff;
    }
    try {
      const t0 = Date.now();
      const st = await this.rpc.upload(bytes, ROOT_TMP, 'blob.bin', (sent: number, total: number) => {
        log('blob progress ' + sent + '/' + total + ' ms=' + (Date.now() - t0));
      });
      const t1 = Date.now();
      const back = await this.rpc.download(ROOT_TMP, 'blob.bin');
      const t2 = Date.now();
      let same = back.length === n;
      for (let i = 0; same && i < n; i++) {
        same = back[i] === bytes[i];
      }
      await this.rpc.remove(ROOT_TMP, 'blob.bin');
      this.show('blob n=' + n + ' size=' + st.size + ' same=' + same + ' upMs=' + (t1 - t0) + ' downMs=' + (t2 - t1));
    } catch (e) {
      this.show('blob fail n=' + n + ' ' + errOf(e));
    }
  }

  /** dataGroupIds 共享目录：设置 App 直接写 n 字节，输入法进程 stat / 读回首尾校验 */
  private async group(n: number): Promise<void> {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      const dir = await ctx.getGroupDir(DATA_GROUP_ID);
      if (dir === undefined || dir === null || dir.length === 0) {
        this.show('group none');
        return;
      }
      const bytes = new Uint8Array(n);
      for (let i = 0; i < n; i++) {
        bytes[i] = (i * 31 + 7) & 0xff;
      }
      const t0 = Date.now();
      const path = dir + '/probe.bin';
      const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, bytes.buffer);
      fs.closeSync(f);
      const t1 = Date.now();
      const st: FileStat = await this.rpc.stat(ROOT_GROUP, 'probe.bin');
      const tail = await this.rpc.call('file.readBytes',
        JSON.stringify(new TailArgs(ROOT_GROUP, 'probe.bin', n - 3, 3)));
      const t2 = Date.now();
      this.show('group dir=' + dir + ' n=' + n + ' imeSize=' + st.size + ' tail=' + (JSON.parse(tail) as string) +
        ' writeMs=' + (t1 - t0) + ' rpcMs=' + (t2 - t1));
    } catch (e) {
      this.show('group fail ' + errOf(e));
    }
  }

  build() {
    Column({ space: 6 }) {
      Text(this.status).fontSize(12).height(60).width('100%').id('status')
      TextInput({ placeholder: 'type here', text: this.text })
        .id('input')
        .onChange((v: string) => {
          this.text = v;
          log('input=' + JSON.stringify(v));
        })
      Flex({ wrap: FlexWrap.Wrap }) {
        Button('ping').id('ping').margin(4).onClick(() => {
          this.ping();
        })
        Button('ensure').id('ensure').margin(4).onClick(() => {
          this.ensure(false);
        })
        Button('hold').id('hold').margin(4).onClick(() => {
          this.ensure(true);
        })
        Button('release').id('release').margin(4).onClick(() => {
          this.rpc.releaseImeProcess().then(() => log('release done'));
        })
        Button('读配置').id('readConfig').margin(4).onClick(() => {
          this.readConfig();
        })
        Button('写配置').id('writeConfig').margin(4).onClick(() => {
          this.toggleConfig();
        })
        Button('切拼音').id('selPinyin').margin(4).onClick(() => {
          this.selectSchema('pinyin');
        })
        Button('清空').id('clear').margin(4).onClick(() => {
          this.text = '';
          log('input=""');
        })
        Button('列方案').id('schemas').margin(4).onClick(() => {
          this.listSchemas();
        })
        Button('读 keyboard.toml').id('kbToml').margin(4).onClick(() => {
          this.readKeyboardToml();
        })
        Button('单手切换').id('oneHand').margin(4).onClick(() => {
          this.toggleOneHand();
        })
        Button('echo 1MB').id('echo1').margin(4).onClick(() => {
          this.echo(1024 * 1024, false);
        })
        Button('echo 1M汉字').id('echoCjk').margin(4).onClick(() => {
          this.echo(1024 * 1024, true);
        })
        Button('echo 20K汉字').id('echoCjkS').margin(4).onClick(() => {
          this.echo(20000, true);
        })
        Button('echo 100K汉字').id('echoCjkM').margin(4).onClick(() => {
          this.echo(100000, true);
        })
        Button('group 10MB').id('group').margin(4).onClick(() => {
          this.group(10 * 1024 * 1024);
        })
        Button('blob 1MB').id('blob1').margin(4).onClick(() => {
          this.blob(1024 * 1024);
        })
        Button('blob 10MB').id('blob10').margin(4).onClick(() => {
          this.blob(10 * 1024 * 1024);
        })
      }
    }
    .padding(12)
    .width('100%')
  }
}
