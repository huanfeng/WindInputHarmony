// 系统输入法列表里「当前方案」的子类型标识（同安卓 service/SchemaSubtypes.kt 的纯逻辑部分）。
//
// 每个启用的方案注册成一个附加子类型，系统切换器里看到的是「清风输入法 · 全拼」。
// 这里只移植子类型 id / extraValue / 方案认回 / 语言标签的换算；向系统注册子类型、
// 防回环（pendingSelfSwitches）依赖 InputMethodManager，留给 UI / 平台层（鸿蒙是否有等价 API 另议）。

/** 英文方案的子类型报英文语言：系统、别的应用（拼写检查、语音）据此知道在打英文 */
const ENGLISH_ID: string = 'english';
const EXTRA_PREFIX: string = 'schema=';

/** Java String.hashCode：逐 UTF-16 单元 h = 31h + c，按 32 位有符号回绕 */
export function javaStringHashCode(s: string): number {
  let h = 0;
  for (let i = 0; i < s.length; i++) {
    h = (h * 31 + s.charCodeAt(i)) | 0;
  }
  return h;
}

export class SchemaSubtypes {
  /**
   * 子类型 id：方案 id 的稳定哈希（String.hashCode 由语言规范定死，跨版本、跨进程不变）。
   * 系统按它记住用户选的是哪个子类型，变了就对不上；0 表示「没设 id」，避开。
   */
  static subtypeId(schemaId: string): number {
    const h = javaStringHashCode('wind-schema:' + schemaId);
    return h === 0 ? 1 : h;
  }

  static extraValue(schemaId: string): string {
    return EXTRA_PREFIX + schemaId;
  }

  /** 从子类型的 extraValue 认出方案 id；兜底子类型（method.xml 那个）没有，返回 null */
  static schemaOf(extraValue: string | null): string | null {
    if (extraValue === null) {
      return null;
    }
    const parts = extraValue.split(',');
    for (let i = 0; i < parts.length; i++) {
      if (parts[i].startsWith(EXTRA_PREFIX)) {
        const id = parts[i].substring(EXTRA_PREFIX.length);
        return id.length > 0 ? id : null;
      }
    }
    return null;
  }

  static subtypeLocale(schemaId: string): string {
    return schemaId === ENGLISH_ID ? 'en_US' : 'zh_CN';
  }

  static languageTag(schemaId: string): string {
    return schemaId === ENGLISH_ID ? 'en-US' : 'zh-CN';
  }
}
