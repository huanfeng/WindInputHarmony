// 图标源的纯逻辑（移植自安卓 keyboard/IconSet.kt）：语义名 → 可画的图标。
//
// 查找顺序（先到先得，同名整体替代，与数据文件的「用户目录覆盖出厂」同一套规矩）：
//   1. 覆盖目录，按给定顺序——用户自定义放 <用户根>/mobile/icons/，日后主题包挂自己的 icons/ 也走这里；
//   2. 内置 rawfile/data/icons/<名>.svg。
// 覆盖文件解析不了就退回内置，不让一个坏文件把图标画没。
//
// 留给 UI 层的平台部分：把 SvgIcon 的形状建成可画路径（安卓 toPath / PathParser）、
// 读内置资源（安卓 AssetManager，鸿蒙 resourceManager.getRawFileContent）、写日志。
// 这里用泛型 IconSetCore<T> 抽出缓存与查找逻辑：T = UI 层建好的路径对象，build 由 UI 层注入。
import { SvgIcon, parseSvgIcon } from './SvgIcon';

/** 一个覆盖图标文件的戳 */
export class IconFileStamp {
  readonly name: string;
  readonly modified: number;
  readonly length: number;

  constructor(name: string, modified: number, length: number) {
    this.name = name;
    this.modified = modified;
    this.length = length;
  }
}

/** 目录里一个条目的信息（UI 层从 fs.listFile / stat 取） */
export class IconDirEntry {
  readonly name: string;
  readonly isFile: boolean;
  readonly modified: number;
  readonly length: number;

  constructor(name: string, isFile: boolean, modified: number, length: number) {
    this.name = name;
    this.isFile = isFile;
    this.modified = modified;
    this.length = length;
  }
}

/** 覆盖目录的访问抽象；目录不存在返回 null */
export interface IconOverlayFs {
  listEntries(dir: string): IconDirEntry[] | null;
  isFile(path: string): boolean;
  readText(path: string): string;
}

/** 各覆盖目录下 *.svg 的戳，按名排序；目录不存在算空 */
export function overlayStamp(dirs: string[], fs: IconOverlayFs): IconFileStamp[][] {
  return dirs.map((dir: string): IconFileStamp[] => {
    const entries = fs.listEntries(dir);
    if (entries === null) {
      return [];
    }
    return entries
      .filter((e: IconDirEntry) => e.isFile && e.name.endsWith('.svg'))
      .map((e: IconDirEntry) => new IconFileStamp(e.name, e.modified, e.length))
      .sort((a: IconFileStamp, b: IconFileStamp) => (a.name < b.name ? -1 : (a.name > b.name ? 1 : 0)));
  });
}

function stampsEqual(a: IconFileStamp[][], b: IconFileStamp[][]): boolean {
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    if (a[i].length !== b[i].length) {
      return false;
    }
    for (let j = 0; j < a[i].length; j++) {
      const x = a[i][j];
      const y = b[i][j];
      if (x.name !== y.name || x.modified !== y.modified || x.length !== y.length) {
        return false;
      }
    }
  }
  return true;
}

/** 解析好并建好路径的图标：icon 是 SVG 模型，built 是 UI 层建的可画对象 */
export class LoadedIcon<T> {
  readonly icon: SvgIcon;
  readonly built: T;

  constructor(icon: SvgIcon, built: T) {
    this.icon = icon;
    this.built = built;
  }
}

export class IconSetCore<T> {
  private readonly fs: IconOverlayFs;
  /** UI 层建路径；建不出（全部形状失败）返回 null */
  private readonly build: (icon: SvgIcon) => T | null;
  /** 读内置图标文本；读不到返回 null */
  private readonly readBundled: (name: string) => string | null;
  private overlayDirs: string[];
  private readonly cache: Map<string, LoadedIcon<T> | null> = new Map<string, LoadedIcon<T> | null>();
  private stamp: IconFileStamp[][] = [];

  constructor(fs: IconOverlayFs, build: (icon: SvgIcon) => T | null,
    readBundled: (name: string) => string | null, overlayDirs: string[] = []) {
    this.fs = fs;
    this.build = build;
    this.readBundled = readBundled;
    this.overlayDirs = overlayDirs;
    this.stamp = overlayStamp(overlayDirs, fs);
  }

  /** 服务启动与换主题 / 改了覆盖目录后调用；清缓存，下一次取图标重新找 */
  init(overlayDirs: string[]): void {
    this.overlayDirs = overlayDirs;
    this.stamp = overlayStamp(overlayDirs, this.fs);
    this.cache.clear();
  }

  /** 覆盖目录里的图标变了（同步写入、用户手放）就清缓存，返回 true */
  refreshIfChanged(): boolean {
    const now = overlayStamp(this.overlayDirs, this.fs);
    if (stampsEqual(now, this.stamp)) {
      return false;
    }
    this.stamp = now;
    this.cache.clear();
    return true;
  }

  get(name: string): LoadedIcon<T> | null {
    if (this.cache.has(name)) {
      return this.cache.get(name) as LoadedIcon<T> | null;
    }
    const loaded = this.load(name);
    this.cache.set(name, loaded);
    return loaded;
  }

  private load(name: string): LoadedIcon<T> | null {
    for (const dir of this.overlayDirs) {
      const path = `${dir}/${name}.svg`;
      if (!this.fs.isFile(path)) {
        continue;
      }
      let loaded: LoadedIcon<T> | null = null;
      try {
        loaded = this.assemble(parseSvgIcon(this.fs.readText(path)));
      } catch (e) {
        loaded = null;
      }
      if (loaded !== null) {
        return loaded;
      }
      // 覆盖图标解析不了：退回内置（安卓在此写一条 warn 日志）
    }
    try {
      const text = this.readBundled(name);
      return text === null ? null : this.assemble(parseSvgIcon(text));
    } catch (e) {
      return null;
    }
  }

  private assemble(icon: SvgIcon | null): LoadedIcon<T> | null {
    if (icon === null) {
      return null;
    }
    const built = this.build(icon);
    return built === null ? null : new LoadedIcon<T>(icon, built);
  }
}
