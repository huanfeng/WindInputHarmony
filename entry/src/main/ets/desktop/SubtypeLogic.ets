// 输入法子类型（任务栏输入法指示与它的菜单，见 resources/base/profile/input_method_config.json）与方案的对应。
// 鸿蒙子类型只能静态声明，所以只列内置方案；导入的方案没有对应子类型，指示停在上一个。

/** 声明了子类型的方案（id 即子类型 id，须与 input_method_config.json 一致） */
export const SUBTYPE_SCHEMA_IDS: string[] = ['wubi86', 'pinyin', 'shuangpin', 'wubi86_pinyin', 'stroke', 'english'];

export const ENGLISH_SUBTYPE_ID = 'english';

/**
 * 当前状态该显示哪个子类型：英文模式（中文方案下按拉丁直出）也显示「英」；当前方案没有对应子类型返回 null
 */
export function subtypeIdFor(activeSchemaId: string | null, latinInput: boolean): string | null {
  if (latinInput) {
    return ENGLISH_SUBTYPE_ID;
  }
  if (activeSchemaId === null) {
    return null;
  }
  return SUBTYPE_SCHEMA_IDS.includes(activeSchemaId) ? activeSchemaId : null;
}
