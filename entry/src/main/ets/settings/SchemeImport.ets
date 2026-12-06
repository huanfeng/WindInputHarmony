// 方案包（.wpkg / .zip）导入的纯状态部分（移植自安卓 settings/SchemeImport.kt）。
//
// 包的格式、解压守卫、限额、版本门禁全在核心（`scheme_preview` / `scheme_import`），这里只放：
// 复制限额、缓存文件登记、全局互斥、导入流程的界面状态（含「实际会遮住自带方案」的判定）。
// 留给 UI 层：SchemeImportController（ViewModel + 协程 + 调核心 + 缓存目录）、对话框、
// SchemeRemovalCard / deleteScheme（调核心与 Toast）。

import { ByteSource } from './DictBackup';
import { InstalledSchemaInfo } from './SchemaDetailSection';

/** 方案包大小上限（压缩后）。核心另有解压后 256MB 的硬限；这里先在复制时就挡住误选的大文件 */
export const MAX_PACKAGE_BYTES: number = 128 * 1024 * 1024;

/** 字节去向（安卓的 File.outputStream）：超限时 delete 掉半截文件 */
export interface ByteSink {
  write(buf: Uint8Array, off: number, len: number): void;
  close(): void;
  /** 删掉目标文件（超限时用） */
  delete(): void;
}

/**
 * 流式复制 input 到 dest，超过 max 字节就停下、删掉半截文件并返回 false。
 * 不信描述符报的长度（网盘一类提供方常报未知），与 readLimited 同一思路，但落盘而不进内存。
 */
export function copyLimited(input: ByteSource, dest: ByteSink, max: number = MAX_PACKAGE_BYTES): boolean {
  let total = 0;
  let ok = true;
  const buf = new Uint8Array(64 * 1024);
  try {
    while (true) {
      const n = input.read(buf);
      if (n < 0) {
        break;
      }
      total += n;
      if (total > max) {
        ok = false;
        break;
      }
      dest.write(buf, 0, n);
    }
  } finally {
    dest.close();
  }
  if (!ok) {
    dest.delete();
  }
  return ok;
}

/** 缓存目录里的一个文件（供 staleCacheNames 判断） */
export class CacheFileInfo {
  name: string;
  lastModifiedMs: number;

  constructor(name: string, lastModifiedMs: number) {
    this.name = name;
    this.lastModifiedMs = lastModifiedMs;
  }
}

/** 正在使用的缓存文件名（进程内登记）；staleCacheNames 不碰它们 */
const inUse: Set<string> = new Set<string>();

export function markInUse(name: string): void {
  inUse.add(name);
}

export function releaseInUse(name: string): void {
  inUse.delete(name);
}

/**
 * 上次异常退出（进程被杀）可能留下、该清掉的缓存文件名。只清早于 olderThanMs 的：
 * 设置页与文件关联页可能同时有一次导入在进行，不能把对方正在用的文件删了。
 */
export function staleCacheNames(files: CacheFileInfo[], nowMs: number, olderThanMs: number = 10 * 60000): string[] {
  return files
    .filter((f: CacheFileInfo) => !inUse.has(f.name) && nowMs - f.lastModifiedMs > olderThanMs)
    .map((f: CacheFileInfo) => f.name);
}

/**
 * 方案导入 / 删除的全局互斥（设置页入口、文件关联页、删除共用）。核心里也有一把锁串行化落盘，
 * 这里是界面层的：进行中禁止再开始别的操作，并让列表置灰，而不是让第二个操作悄悄排队或被丢弃。
 */
export class SchemeBusy {
  static busy: boolean = false;
  static readonly MESSAGE: string = '正在进行另一个方案导入或删除，请稍候';

  static tryAcquire(): boolean {
    if (SchemeBusy.busy) {
      return false;
    }
    SchemeBusy.busy = true;
    return true;
  }

  static release(): void {
    SchemeBusy.busy = false;
  }
}

/** 方案包预览（对应绑定层 SchemePreviewInfo，只读，不落盘）；列表里的路径都是 schemas 根相对路径 */
export class SchemePreviewInfo {
  /** 分发者提供的任意文本，只能当纯文本渲染 */
  title: string;
  description: string;
  schemaIds: string[];
  /** 将新增的文件 */
  willAdd: string[];
  /** 用户层已有同名文件（replace=false 时跳过） */
  conflicts: string[];
  systemRefs: string[];
  /** 缺失的引用：装上也可能用不了，要醒目提示 */
  missing: string[];
  /** 包内方案 id 与自带方案同名：导入会覆盖自带方案，需二次确认 */
  overridesBuiltin: string[];
  /** 会遮住自带同路径资源的文件（不含方案文件本身） */
  overridesBuiltinFiles: string[];
  /** 包带 config_patch.toml：本版本不应用 */
  ignoredConfigPatch: boolean;

  constructor(title: string, description: string, schemaIds: string[], willAdd: string[], conflicts: string[],
    systemRefs: string[], missing: string[], overridesBuiltin: string[], overridesBuiltinFiles: string[],
    ignoredConfigPatch: boolean) {
    this.title = title;
    this.description = description;
    this.schemaIds = schemaIds;
    this.willAdd = willAdd;
    this.conflicts = conflicts;
    this.systemRefs = systemRefs;
    this.missing = missing;
    this.overridesBuiltin = overridesBuiltin;
    this.overridesBuiltinFiles = overridesBuiltinFiles;
    this.ignoredConfigPatch = ignoredConfigPatch;
  }
}

/** 导入结果（对应绑定层 SchemeImportInfo） */
export class SchemeImportInfo {
  /** 实际写入的文件 */
  imported: string[];
  /** 因已存在而跳过的文件（replace=false） */
  conflicts: string[];
  /** 包内的方案 id */
  schemaIds: string[];

  constructor(imported: string[], conflicts: string[], schemaIds: string[]) {
    this.imported = imported;
    this.conflicts = conflicts;
    this.schemaIds = schemaIds;
  }
}

export enum SchemeImportKind {
  IDLE,
  WORKING,
  PREVIEW,
  DONE,
  FAILED,
}

/** 导入流程的界面状态：用 kind 判别，具体字段在各子类 */
export class SchemeImportState {
  kind: SchemeImportKind;

  constructor(kind: SchemeImportKind) {
    this.kind = kind;
  }
}

export class SchemeImportIdle extends SchemeImportState {
  constructor() {
    super(SchemeImportKind.IDLE);
  }
}

export class SchemeImportWorking extends SchemeImportState {
  text: string;

  constructor(text: string) {
    super(SchemeImportKind.WORKING);
    this.text = text;
  }
}

export class SchemeImportPreview extends SchemeImportState {
  /** 缓存里的方案包文件路径 */
  file: string;
  info: SchemePreviewInfo;
  /** 「覆盖已存在的文件」开关，默认关 */
  replace: boolean;
  /** 正在二次确认 */
  confirming: boolean;

  constructor(file: string, info: SchemePreviewInfo, replace: boolean = false, confirming: boolean = false) {
    super(SchemeImportKind.PREVIEW);
    this.file = file;
    this.info = info;
    this.replace = replace;
    this.confirming = confirming;
  }

  withReplace(on: boolean): SchemeImportPreview {
    return new SchemeImportPreview(this.file, this.info, on, this.confirming);
  }

  withConfirming(on: boolean): SchemeImportPreview {
    return new SchemeImportPreview(this.file, this.info, this.replace, on);
  }

  /**
   * 这次导入实际会遮住自带方案的方案 id / 资源文件：用户层已有同名文件且没开「覆盖」时，
   * 这些文件会被跳过，不算。
   */
  get effectiveOverrideSchemas(): string[] {
    return this.info.overridesBuiltin.filter(
      (id: string) => this.replace || !this.info.conflicts.includes(id + '.schema.toml'));
  }

  get effectiveOverrideFiles(): string[] {
    return this.info.overridesBuiltinFiles.filter((f: string) => this.replace || !this.info.conflicts.includes(f));
  }

  /** 要不要二次确认：会覆盖用户已有文件，或遮住自带方案 / 资源 */
  get needsConfirm(): boolean {
    return (this.replace && this.info.conflicts.length > 0) ||
      this.effectiveOverrideSchemas.length > 0 || this.effectiveOverrideFiles.length > 0;
  }
}

export class SchemeImportDone extends SchemeImportState {
  result: SchemeImportInfo;
  rows: InstalledSchemaInfo[];

  constructor(result: SchemeImportInfo, rows: InstalledSchemaInfo[]) {
    super(SchemeImportKind.DONE);
    this.result = result;
    this.rows = rows;
  }
}

export class SchemeImportFailed extends SchemeImportState {
  reason: string;

  constructor(reason: string) {
    super(SchemeImportKind.FAILED);
    this.reason = reason;
  }
}
