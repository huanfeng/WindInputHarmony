// 键位稳定 id（移植自安卓 keyboard/LayoutIds.kt）。
//
// 用户键位覆盖（keymap.toml）靠它定位到某个键。
//
// **规则（一经发布不改名）**——同一份布局内唯一，按下面顺序定：
// 1. 布局 TOML 里写了显式 `id = "…"` 的键用它（布局作者想钉住某个键时用，不受键面改动影响）；
// 2. 否则由键的内容派生 derive：
//    - 字母 / 数字字符键：字符本身（`a`、`z`、`7`），所以覆盖写作 `layer.letters.key.z`；
//    - 逗号 `comma`、句号 `period`（底行同一字符常有多处，靠下条去重）；
//    - 其它标点：`x` + 十六进制码点（`\` → `x5c`），避免 id 里出现 `.` 之类会被 TOML 当路径的字符；
//    - 原样上屏键（Commit）：`c_` + 同上写法（数字键盘的 `c_1`，123 层的半角句点 `c_period`）；
//    - 功能键：动作名；占位空白：`spacer`；
// 3. 同一布局内重复（含显式 id 与别的键撞了）：**先到先得**，后到的在派生 id 后加 `-2`、`-3`…（按出现顺序），
//    并经 warn 记一条日志。显式 id 撞了就丢弃显式值改用派生值。缺失 / 空白同样走派生。
//
// 纯函数、确定性：同一份布局任何时候都得到同一组 id。

import { KeyAction, KeyActionKind, KeyDef } from './KeyboardLayout';

export class LayoutIds {
  /** 给 rows 里的每个键补齐 / 去重 id，返回新列表（原键的其它字段不变） */
  static assign(rows: KeyDef[][], warn?: (msg: string) => void): KeyDef[][] {
    const taken = new Set<string>();
    // 第一遍：显式 id 先占位（先到先得），撞了的丢弃显式值
    const explicit: string[][] = [];
    for (const row of rows) {
      const ids: string[] = [];
      for (const key of row) {
        const want = key.id.trim();
        if (want.length === 0) {
          ids.push('');
        } else if (!taken.has(want)) {
          taken.add(want);
          ids.push(want);
        } else {
          if (warn !== undefined) {
            warn(`键位 id 重复：${want}，改用派生值`);
          }
          ids.push('');
        }
      }
      explicit.push(ids);
    }
    // 第二遍：其余键按内容派生，撞了加序号
    const out: KeyDef[][] = [];
    for (let r = 0; r < rows.length; r++) {
      const newRow: KeyDef[] = [];
      for (let c = 0; c < rows[r].length; c++) {
        const key = rows[r][c];
        const fixed = explicit[r][c];
        const copy = key.copy();
        if (fixed.length !== 0) {
          copy.id = fixed;
        } else {
          const base = LayoutIds.derive(key);
          let id = base;
          let n = 2;
          while (taken.has(id)) {
            id = `${base}-${n}`;
            n++;
          }
          taken.add(id);
          copy.id = id;
        }
        newRow.push(copy);
      }
      out.push(newRow);
    }
    return out;
  }

  /** 由键内容派生的基础 id（不含去重序号） */
  static derive(key: KeyDef): string {
    const a: KeyAction = key.action;
    switch (a.kind) {
      case KeyActionKind.TEXT:
        return charName(a.value);
      case KeyActionKind.COMMIT: {
        const parts: string[] = [];
        for (let i = 0; i < a.value.length; i++) {
          parts.push(charName(a.value.charAt(i)));
        }
        return 'c_' + parts.join('_');
      }
      case KeyActionKind.BACKSPACE:
        return 'backspace';
      case KeyActionKind.ENTER:
        return 'enter';
      case KeyActionKind.SPACE:
        return 'space';
      case KeyActionKind.SHIFT:
        return 'shift';
      case KeyActionKind.SWITCH_SYMBOLS:
        return 'switch_symbols';
      case KeyActionKind.SWITCH_LANG:
        return 'switch_lang';
      case KeyActionKind.EMOJI:
        return 'emoji';
      case KeyActionKind.SYMBOL_PAGE:
        return 'symbol_page';
      case KeyActionKind.NUMBER_PAD:
        return 'number_pad';
      case KeyActionKind.SPACER:
        return 'spacer';
      case KeyActionKind.KEYPAD:
        return a.value === '\'' ? 'kp_separator' : 'kp_' + a.value;
      default:
        return 'clear_input';
    }
  }
}

function charName(c: string): string {
  if (c === ',') {
    return 'comma';
  }
  if (c === '.') {
    return 'period';
  }
  if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) {
    return c;
  }
  if (c >= 'A' && c <= 'Z') {
    return 'u' + c.toLowerCase();
  }
  return 'x' + c.charCodeAt(0).toString(16);
}
