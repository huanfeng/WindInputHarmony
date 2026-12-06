// 无安卓对应单测：按 core/ClipboardStore.kt 的行为逐条写（排序、入库规则、50 条上限、置顶不受限、
// clipboard.json 先 .tmp 再改名、读盘前不写盘）。文件访问用内存实现注入。
import { describe, expect, it } from 'vitest';
import {
  CLIP_SENSITIVE_TAG, ClipboardEntry, ClipboardFs, ClipboardStore, isSensitiveClipTag,
} from '../../../entry/src/main/ets/core/ClipboardStore';

class MemFs implements ClipboardFs {
  files: Map<string, string> = new Map();
  /** 写入 / 改名的流水，核对「先 .tmp 再改名」 */
  ops: string[] = [];
  renameOk = true;

  isFile(path: string): boolean {
    return this.files.has(path);
  }

  readText(path: string): string {
    const v = this.files.get(path);
    if (v === undefined) {
      throw new Error('不存在');
    }
    return v;
  }

  writeText(path: string, text: string): void {
    this.ops.push('write ' + path);
    this.files.set(path, text);
  }

  rename(from: string, to: string): boolean {
    this.ops.push(`rename ${from} -> ${to}`);
    if (!this.renameOk) {
      return false;
    }
    const v = this.files.get(from);
    if (v === undefined) {
      return false;
    }
    this.files.delete(from);
    this.files.set(to, v);
    return true;
  }
}

const PATH = '/data/clipboard.json';

function make(fs: MemFs, start = 1000): { store: ClipboardStore; tick: () => number } {
  let t = start;
  const tick = (): number => ++t;
  const store = new ClipboardStore(PATH, fs, tick);
  store.load(); // 空盘：读完才允许写
  return { store, tick };
}

function texts(store: ClipboardStore): string[] {
  return store.list().map((e: ClipboardEntry): string => e.text);
}

describe('ClipboardStore 排序', () => {
  it('最新在前', () => {
    const { store } = make(new MemFs());
    store.add('a');
    store.add('b');
    store.add('c');
    expect(texts(store)).toEqual(['c', 'b', 'a']);
  });

  it('置顶优先，同组内新的在前', () => {
    const { store } = make(new MemFs());
    store.add('a');
    store.add('b');
    store.add('c');
    store.setPinned('a', true);
    expect(texts(store)).toEqual(['a', 'c', 'b']);
    store.setPinned('c', true);
    expect(texts(store)).toEqual(['c', 'a', 'b']);
  });
});

describe('ClipboardStore 入库', () => {
  it('同文重复只刷新时间并保留置顶态', () => {
    const { store } = make(new MemFs());
    store.add('a');
    store.add('b');
    store.setPinned('a', true);
    store.add('a');
    const a = store.list().find((e: ClipboardEntry): boolean => e.text === 'a') as ClipboardEntry;
    expect(a.pinned).toBe(true);
    expect(store.list().length).toBe(2);
    store.setPinned('a', false);
    expect(texts(store)).toEqual(['a', 'b']); // 时间被刷新，排到了 b 前
  });

  it('纯空白、超长、敏感内容丢弃', () => {
    const { store } = make(new MemFs());
    expect(store.offerClip('  \n\t　 ', false)).toBe(false);
    expect(store.offerClip('x'.repeat(100001), false)).toBe(false);
    expect(store.offerClip('密码', true)).toBe(false);
    expect(store.offerClip(null, false)).toBe(false);
    expect(store.list().length).toBe(0);
    expect(store.offerClip('x'.repeat(100000), false)).toBe(true);
    expect(store.offerClip('正常', false)).toBe(true);
    expect(store.list().length).toBe(2);
  });

  it('新复制内容才触发 onNewClip，被丢弃的不触发', () => {
    const { store } = make(new MemFs());
    const got: string[] = [];
    store.onNewClip = (t: string): void => {
      got.push(t);
    };
    store.offerClip('   ', false);
    store.offerClip('hello', false);
    expect(got).toEqual(['hello']);
  });

  it('未置顶最多 50 条，超出淘汰最旧的', () => {
    const { store } = make(new MemFs());
    for (let i = 0; i < 55; i++) {
      store.add('t' + i);
    }
    const list = store.list();
    expect(list.length).toBe(50);
    expect(list[0].text).toBe('t54');
    expect(list[49].text).toBe('t5');
  });

  it('置顶项不受 50 条上限约束，也不被淘汰', () => {
    const { store } = make(new MemFs());
    for (let i = 0; i < 3; i++) {
      store.add('pin' + i);
      store.setPinned('pin' + i, true);
    }
    for (let i = 0; i < 60; i++) {
      store.add('t' + i);
    }
    const list = store.list();
    expect(list.filter((e: ClipboardEntry): boolean => e.pinned).length).toBe(3);
    expect(list.filter((e: ClipboardEntry): boolean => !e.pinned).length).toBe(50);
  });
});

describe('ClipboardStore 删除与清空', () => {
  it('remove 删一条；不存在的不触发变更通知', () => {
    const { store } = make(new MemFs());
    store.add('a');
    store.add('b');
    let n = 0;
    store.onChanged = (): void => {
      n++;
    };
    store.remove('zzz');
    expect(n).toBe(0);
    store.remove('a');
    expect(n).toBe(1);
    expect(texts(store)).toEqual(['b']);
  });

  it('clearUnpinned 保留置顶项', () => {
    const { store } = make(new MemFs());
    store.add('a');
    store.add('b');
    store.add('c');
    store.setPinned('b', true);
    store.clearUnpinned();
    expect(texts(store)).toEqual(['b']);
  });

  it('setPinned 对不存在的文本无动作', () => {
    const { store } = make(new MemFs());
    let n = 0;
    store.onChanged = (): void => {
      n++;
    };
    store.setPinned('nope', true);
    expect(n).toBe(0);
  });
});

describe('ClipboardStore 持久化', () => {
  it('先写 .tmp 再改名到 clipboard.json，格式为 {text,time,pinned} 数组', () => {
    const fs = new MemFs();
    const { store } = make(fs);
    store.add('你好');
    store.setPinned('你好', true);
    expect(fs.ops.slice(0, 2)).toEqual([`write ${PATH}.tmp`, `rename ${PATH}.tmp -> ${PATH}`]);
    expect(fs.files.has(PATH + '.tmp')).toBe(false);
    const arr = JSON.parse(fs.files.get(PATH) as string) as Object[];
    expect(arr).toEqual([{ text: '你好', time: 1001, pinned: true }]);
  });

  it('重启后读回：内容、置顶、时间都在', () => {
    const fs = new MemFs();
    const first = make(fs);
    first.store.add('a');
    first.store.add('b');
    first.store.setPinned('a', true);
    const second = make(fs, 5000);
    expect(second.store.list().map((e: ClipboardEntry): string => `${e.text}:${e.pinned}`)).toEqual(['a:true', 'b:false']);
  });

  it('读盘完成前不写盘；读完合并后补写，内存里新复制的优先', () => {
    const fs = new MemFs();
    fs.files.set(PATH, JSON.stringify([
      { text: 'old', time: 10, pinned: false },
      { text: 'same', time: 20, pinned: true },
    ]));
    let t = 100;
    const store = new ClipboardStore(PATH, fs, (): number => ++t);
    store.add('new'); // 还没读盘
    store.add('same'); // 与盘上同文
    expect(fs.ops.length).toBe(0); // 读盘前一个字节都不写
    store.merge(store.readFromDisk());
    expect(fs.ops.length).toBe(2); // 合并后把攒下的补写一次（.tmp + 改名）
    const list = store.list();
    expect(list.map((e: ClipboardEntry): string => e.text).sort()).toEqual(['new', 'old', 'same']);
    const same = list.find((e: ClipboardEntry): boolean => e.text === 'same') as ClipboardEntry;
    expect(same.pinned).toBe(false); // 同文以内存里的为准
    expect(same.time).toBe(102);
  });

  it('读盘前没有改动则合并后不写盘，只通知刷新', () => {
    const fs = new MemFs();
    fs.files.set(PATH, JSON.stringify([{ text: 'old', time: 10, pinned: false }]));
    const store = new ClipboardStore(PATH, fs);
    let n = 0;
    store.onChanged = (): void => {
      n++;
    };
    store.load();
    expect(n).toBe(1);
    expect(fs.ops.length).toBe(0);
    expect(texts(store)).toEqual(['old']);
  });

  it('坏文件按空历史处理，不抛', () => {
    const fs = new MemFs();
    fs.files.set(PATH, '{"half');
    const warns: string[] = [];
    const store = new ClipboardStore(PATH, fs, (): number => 1, (task: () => void): void => task(),
      (m: string): void => {
        warns.push(m);
      });
    store.load();
    expect(store.list().length).toBe(0);
    expect(warns.length).toBe(1);
  });

  it('任何一条缺字段整份按空处理（同安卓 getString 抛错）', () => {
    const fs = new MemFs();
    fs.files.set(PATH, JSON.stringify([{ text: 'ok', time: 1, pinned: false }, { text: 'bad' }]));
    const store = new ClipboardStore(PATH, fs);
    store.load();
    expect(store.list().length).toBe(0);
  });

  it('改名失败只告警，不抛', () => {
    const fs = new MemFs();
    fs.renameOk = false;
    const warns: string[] = [];
    const store = new ClipboardStore(PATH, fs, (): number => 1, (task: () => void): void => task(),
      (m: string): void => {
        warns.push(m);
      });
    store.load();
    store.add('a');
    expect(warns).toEqual(['replace clipboard.json failed']);
  });

  it('写盘执行器可注入（服务丢给工作线程），写的是当时的快照', () => {
    const fs = new MemFs();
    const queued: Array<() => void> = [];
    const store = new ClipboardStore(PATH, fs, (): number => 7, (task: () => void): void => {
      queued.push(task);
    });
    store.load();
    store.add('a');
    store.add('b');
    expect(fs.ops.length).toBe(0);
    queued[0]();
    expect((JSON.parse(fs.files.get(PATH) as string) as Object[]).length).toBe(1);
    queued[1]();
    expect((JSON.parse(fs.files.get(PATH) as string) as Object[]).length).toBe(2);
  });
});

describe('敏感标记（鸿蒙剪贴板 tag 约定）', () => {
  it('只认本包约定的 tag', () => {
    expect(isSensitiveClipTag(CLIP_SENSITIVE_TAG)).toBe(true);
    expect(isSensitiveClipTag('')).toBe(false);
    expect(isSensitiveClipTag(undefined)).toBe(false);
    expect(isSensitiveClipTag(null)).toBe(false);
    expect(isSensitiveClipTag('other')).toBe(false);
  });
});
