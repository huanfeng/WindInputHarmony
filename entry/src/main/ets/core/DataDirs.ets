// 数据目录三棵树（同安卓 DataDirs）：出厂数据 data/、用户层 user/、可再生缓存 local/。
//
// 出厂数据随包放在 rawfile/data，核心要真实文件路径（mmap、词库编译），首启拷到沙箱。
// 拷贝按清单 rawfile/data_manifest.txt 走（scripts/sync-data.sh 生成）：rawfile 只能按路径
// 取内容，没有可靠的「是不是目录」判断，逐层探测既慢又脆。清单首行是内容指纹，
// 与上次拷出时记下的不同才重拷——包没变时首屏零 IO，数据变了即使版本号没改也会更新。

import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0057;
const TAG = 'WindData';
const MANIFEST = 'data_manifest.txt';
const STAMP = '.manifest_stamp';

export interface DataDirs {
  /** 出厂数据（schemas/、config.toml…），每次数据更新整树重拷，不要往里写 */
  dataDir: string;
  /** 用户层：config.toml、用户词库、用户方案 */
  userRoot: string;
  /** 词库编译缓存与日志（可再生） */
  localRoot: string;
}

function ensureDir(path: string): void {
  if (!fs.accessSync(path)) {
    fs.mkdirSync(path, true);
  }
}

function readText(path: string): string {
  if (!fs.accessSync(path)) {
    return '';
  }
  return fs.readTextSync(path);
}

function writeText(path: string, text: string): void {
  const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(file.fd, text);
  } finally {
    fs.closeSync(file);
  }
}

function writeBytes(path: string, bytes: Uint8Array): void {
  const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(file.fd, bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
  } finally {
    fs.closeSync(file);
  }
}

function parentOf(path: string): string {
  const i = path.lastIndexOf('/');
  return i > 0 ? path.substring(0, i) : path;
}

/** 清单：首行 `# <指纹>`，其后每行一个相对 data/ 的文件路径 */
function readManifest(ctx: common.Context): string[] {
  const bytes = ctx.resourceManager.getRawFileContentSync(MANIFEST);
  const text = util.TextDecoder.create('utf-8').decodeToString(bytes);
  return text.split('\n').filter((l: string) => l.length > 0);
}

function copyRawData(ctx: common.Context, lines: string[], dataDir: string): void {
  if (fs.accessSync(dataDir)) {
    // 整树删掉再拷：新包删掉的文件不能残留（残留的旧方案会被当成已装方案扫出来）
    fs.rmdirSync(dataDir);
  }
  ensureDir(dataDir);
  const made = new Set<string>();
  const start = Date.now();
  for (const rel of lines) {
    if (rel.startsWith('#')) {
      continue;
    }
    const dst = dataDir + '/' + rel;
    const dir = parentOf(dst);
    if (!made.has(dir)) {
      ensureDir(dir);
      made.add(dir);
    }
    writeBytes(dst, ctx.resourceManager.getRawFileContentSync('data/' + rel));
  }
  hilog.info(DOMAIN, TAG, 'rawfile 数据拷出 %{public}d 个文件，%{public}d ms',
    lines.length - 1, Date.now() - start);
}

/** 准备三棵目录树；出厂数据有变化时同步重拷（首启数百毫秒到数秒，之后零 IO）。 */
export function prepareDataDirs(ctx: common.Context): DataDirs {
  const files = ctx.filesDir;
  const dirs: DataDirs = {
    dataDir: files + '/data',
    userRoot: files + '/user',
    localRoot: files + '/local',
  };
  ensureDir(dirs.userRoot);
  ensureDir(dirs.localRoot);

  const lines = readManifest(ctx);
  const fingerprint = lines.length > 0 ? lines[0] : '';
  const stampPath = files + '/' + STAMP;
  if (readText(stampPath) !== fingerprint || !fs.accessSync(dirs.dataDir)) {
    copyRawData(ctx, lines, dirs.dataDir);
    // 拷完才写指纹：中途被杀，下次启动会整树重拷而不是用半截数据
    writeText(stampPath, fingerprint);
  }
  return dirs;
}
