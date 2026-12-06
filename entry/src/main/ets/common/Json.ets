// JSON 文本的类型化读取与改写。
//
// 绑定层（同步、核心命令）都是「JSON 文本进出」。ArkTS 里 `JSON.parse` 得到 Object，不能直接点属性，
// 这里给一组与安卓 `org.json` 的 optXxx 同味的读取助手：缺字段 / 类型不对返回缺省值，从不抛。
// 与 `org.json` 的差别：不做「字符串转数字 / 布尔」的宽松换算（核心给的 JSON 类型是确定的）；
// JSON null 与字段缺失同样处理（org.json 的 `optString` 会把 null 读成 "null"，调用方都先用 isNull 绕开了）。

export type JsonObject = Record<string, Object>;

/** 解析 JSON 文本为对象；不是合法 JSON、或顶层不是对象时返回 null（对应安卓 `JSONObject(text)` 抛 JSONException） */
export function parseJsonObject(text: string): JsonObject | null {
  let v: Object | null = null;
  try {
    v = JSON.parse(text) as Object;
  } catch (e) {
    return null;
  }
  return asJsonObject(v);
}

export function asJsonObject(v: Object | null | undefined): JsonObject | null {
  if (v === null || v === undefined || typeof v !== 'object' || Array.isArray(v)) {
    return null;
  }
  return v as JsonObject;
}

function raw(o: JsonObject, key: string): Object | null {
  const v: Object | undefined = o[key];
  return v === undefined ? null : v;
}

/** 字段存在（含值为 null，同 `JSONObject.has`） */
export function jsonHas(o: JsonObject, key: string): boolean {
  return o[key] !== undefined;
}

/** 字段缺失或为 null（同 `JSONObject.isNull`） */
export function jsonIsNull(o: JsonObject, key: string): boolean {
  return raw(o, key) === null;
}

export function jsonString(o: JsonObject, key: string, fallback: string = ''): string {
  const v = raw(o, key);
  return typeof v === 'string' ? v as string : fallback;
}

export function jsonBool(o: JsonObject, key: string, fallback: boolean = false): boolean {
  const v = raw(o, key);
  return typeof v === 'boolean' ? v as boolean : fallback;
}

/** 整数（小数向零取整，同 `optInt` / `optLong`） */
export function jsonInt(o: JsonObject, key: string, fallback: number = 0): number {
  const v = raw(o, key);
  return typeof v === 'number' ? Math.trunc(v as number) : fallback;
}

/** 缺失或为 null 返回 null，其余同 jsonInt */
export function jsonIntOrNull(o: JsonObject, key: string): number | null {
  const v = raw(o, key);
  return typeof v === 'number' ? Math.trunc(v as number) : null;
}

export function jsonObject(o: JsonObject, key: string): JsonObject | null {
  return asJsonObject(raw(o, key));
}

/** 数组字段；不是数组返回 null */
export function jsonArray(o: JsonObject, key: string): Object[] | null {
  const v = raw(o, key);
  return Array.isArray(v) ? v as Object[] : null;
}

/** 数组项当字符串读；不是字符串返回 ''（同 `JSONArray.optString`） */
export function itemString(item: Object | null | undefined): string {
  return typeof item === 'string' ? item as string : '';
}

/** 复制一份并去掉某个键（ArkTS 没有 `delete`），保持其余键的顺序 */
export function jsonWithout(o: JsonObject, key: string): JsonObject {
  const out: JsonObject = {};
  const keys = Object.keys(o);
  for (let i = 0; i < keys.length; i++) {
    if (keys[i] !== key) {
      out[keys[i]] = o[keys[i]];
    }
  }
  return out;
}

/** 浅复制 */
export function jsonCopy(o: JsonObject): JsonObject {
  const out: JsonObject = {};
  const keys = Object.keys(o);
  for (let i = 0; i < keys.length; i++) {
    out[keys[i]] = o[keys[i]];
  }
  return out;
}
