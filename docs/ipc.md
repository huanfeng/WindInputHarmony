# 设置 App ↔ 输入法进程 RPC

鸿蒙上设置 App（EntryAbility，主进程）与输入法扩展（`com.windinput.ime:inputMethod`）是两个进程、
两个数据沙箱（实测见 architecture.md §3）。核心（WindCore）与全部用户数据只在输入法进程，
**设置页不持核心**，所有读写经本通道转发。对应安卓：`settings/CoreAccess.kt`（同进程直调核心）；
对应 PC：wind-setting → 服务进程的 JSON-RPC。

代码：

| 文件 | 内容 | host 测试 |
|---|---|---|
| `ipc/RpcProtocol.ets` | 帧格式、分片 / 重组、发送队列、客户端（超时 / 认领）与服务端协议核心 | `tests/host/ipc/RpcProtocol.test.ts` |
| `ipc/RpcMethods.ets` | 方法表：`core.*` 白名单分派、`file.*`、`rpc.*`、`diag.*`、`sync.*`、`link.*` | `RpcMethods.test.ts` |
| `ipc/LinkHub.ets` | 设备互联的引擎启停、收件登记与 `link.*` 分派（平台经 `LinkPlatformIo.ets` 注入） | `LinkHub.test.ts` |
| `ipc/SyncRpc.ets` | 输入法进程里的同步句柄持有与 `sync.*` 分派、键盘弹出时的 syncIfDue 闸门 | `SyncRpc.test.ts` |
| `ipc/RpcBackends.ets` | 设置纯逻辑注入接口的 RPC 实现（ConfigBackend / SchemeFormIo / TextFile / 同步代理） | `RpcBackends.test.ts` |
| `ipc/RpcServer.ets` | 输入法进程侧：CommonEvent 订阅、fileIo 实现、宿主（DeferredSession）接线 | 模拟器 |
| `ipc/RpcClient.ets` | 设置 App 侧单例：Promise API、ensureImeProcess、文件与大文件分段 | 模拟器 |
| `pages/dev/RpcDev.ets` | 调试页（按钮 + hilog `RpcDev …`） | 模拟器 |
| `core/DeferredSession.ets` | 新增 `whenReady()` / `submit()`：RPC 对核心的调用与按键共用保序语义 | `DeferredSession.test.ts` |

## 协议

传输：本包限定的 CommonEvent。请求事件 `com.windinput.ime.rpc.request`（设置 → 输入法），应答事件
`com.windinput.ime.rpc.response`（输入法 → 设置）；发布带 `bundleName = com.windinput.ime`，
订阅带 `publisherBundleName = com.windinput.ime`，别的应用既收不到也发不进来。

消息（JSON）：

```
请求  { id, method, argsJson }            id = <客户端本次启动的随机前缀>-<序号>
应答  { id, ok, resultJson, error }       error = { code, message }，ok 时为 null
```

`core.*` 的 argsJson 是位置参数数组，其余方法是具名参数对象；resultJson 一律 JSON 文本（void 为 `null`）。

帧（每条 CommonEvent 的 data，纯文本、不再嵌套 JSON，免得转义撑大）：

```
W1|<Q|A>|<id>|<seq>|<total>|<sliceLen>|<片段>
```

- 一条消息按 **UTF-8 字节**切成每帧 ≤ 60000 字节（实测截断点 65535，留余量；汉字 3 字节，按字符数切会超），
  只在码点边界切（切开的代理对过 C++ 会变成替换字符）。
- `sliceLen` 是片段的 UTF-16 长度：对不上 = 被截断，整帧作废。
- 接收端按 `kind+id` 重组：乱序照收；同片重复丢弃；已完成 id 记最近 512 个，迟到的重复帧不再派发；
  同一 id 两种总片数整条作废；30 秒没有新片的残缺消息清掉；单条最多 1024 片（≈60 MB）。
- 发送端逐帧等 publish 回调再发下一帧（背压）。
- 超时从最后一帧发出后开始计：普通调用 12 s（服务端等核心就绪最多 8 s），O(全表) 的
  `dictStats / dictImport / dictExport / schemeImport / schemePreview / statsClear / userWordsClear` 120 s，
  `sync.command` 70 s，探活 1.5 s。超时一律报 `not_running`「清风输入法未运行，请先弹出一次清风键盘再试」。

错误码：`timeout`（内部）/ `not_running` / `not_ready`（核心构造中，「输入法正在准备词库」）/ `no_method` /
`bad_args` / `conflict`（文件被输入法进程改过）/ `unavailable` / `send_failed` / `failed`（核心或 IO 的原因原文）。

核心未就绪：服务端 `await session.whenReady()`（最多 8 s）再做；核心忙（切方案现编词库）时经
`DeferredSession.submit` 排到队尾，不在 JS 线程上抢核心的锁。`core.runCommand` 里可能现编词库的命令
（切方案 / 切英文 / 重载配置 / 双拼布局）进工作线程，期间中枢算「忙」（按键直通），做完 onBusyChanged 重读方案与状态
——设置页改了配置，键盘下次弹出即生效。

## 方法表

通用三类，不为单个设置项开方法。

### `core.<方法名>`（WindCore 白名单，位置参数同 index.d.ts）

逐项对照安卓 `settings/*.kt` 对核心的每一处调用：

| 安卓调用点 | 方法 |
|---|---|
| SettingsValues（全局设置页取值 / 写入 / 恢复默认） | configRegistry、configSnapshot、configDefaults、configSet、runCommand(ReloadConfig) |
| SettingsActivity（方案列表、启用 / 排序、切方案、双拼布局、首页今日字数） | schemas、installedSchemas、setSchemaEnabled、setSchemaOrder、shuangpinLayouts、runCommand、statsSummary |
| SchemeSettingsScreen / SchemaDetailSection | installedSchemas、schemaSettings、setSchemaSetting、resetSchemaSetting、resetSchemaSettings、shuangpinLayouts、keypadSupported、schemaDicts |
| SchemeFormValues | schemeForm、applySchemeForm |
| SchemaDictsSection | schemaDicts、setSchemaDictEnabled |
| EmojiModulesSection | emojiModules、setEmojiModule、runCommand(ReloadConfig) |
| TooltipSectionsSection | tooltipSections、setTooltipSectionEnabled、runCommand(ReloadConfig) |
| QuickSourcesSection | quickMixMembers、setQuickMixMembers、runCommand(ReloadConfig) |
| SchemeImport（方案包预览 / 导入 / 删除） | schemePreview、schemeImport、schemeDelete、installedSchemas、setSchemaEnabled、runCommand(ReloadConfig) |
| ResetSection（恢复默认） | installedSchemas、resetSchemaSettings、runCommand(ReloadConfig) |
| StatsSection | statsDevices、statsSummaryFor、statsDailyFor、statsClear（另有 statsSummary、statsDaily） |
| DictSection（用户词、导入导出） | schemas、userWords、userWordAdd、userWordRemove、userWordsClear、dictExport、dictImport |
| DictStatsSection | schemas、dictStats |
| PhrasesSection | phrases、phraseSetEnabled、phraseAdd、phraseRemove、phrasesRestoreDefaults |
| AssocLearningSection | assocHistoryCount、assocHistoryClear |
| TouchHabitSection | touchHabitCount、touchHabitClear |
| Diagnostics（开调试日志） | configSet(log.level) |

不开放输入链路（press / candidates / selectCandidate…）：那会和键盘抢组合状态。
`schemePreview / schemeImport` 的路径参数是 `tmp` 根下的相对路径（先 `file.writeBytes` 上传），服务端改写成绝对路径。

### `file.*`（输入法沙箱里的文件）

参数 `{ root, path }`，`path` 为相对路径（拒绝绝对路径、`..`、`.`、空段、反斜杠）。根：

| root | 输入法进程里的位置 | 用途 |
|---|---|---|
| `user` | `<files>/user` | 引擎用户配置 config.toml（恢复默认）、方案 / 词库目录大小（同步页） |
| `mobile` | `<files>/user/mobile` | keyboard.toml、keymap.toml、keymap_editor.toml、skin_prefs.toml、skins/、icons/、符号页覆盖 |
| `local` | `<files>/local` | sync/settings.toml 是否存在（统计页）、缓存 |
| `data` | `<files>/data` | 出厂数据，**只读**（布局 / 符号页 / 皮肤的内置版本、LogLevel 的出厂配置） |
| `tmp` | `<files>/rpc-tmp` | 方案包、词库导入文件、导出文件的暂存；`link-out/` 下是要发给别的设备的文件，发完即删 |
| `receive` | `<files>/transfer` | 互传收到、等用户保存的文件，**只读**（保存后由 `link.saved` 删） |

| 方法 | 参数 | 结果 |
|---|---|---|
| `file.stat` | root, path | FileStat {exists, dir, size, mtime(ms)} |
| `file.read` | root, path | {text, stat}；不存在时 exists=false、text 空 |
| `file.write` | root, path, text, ifMtime? | FileStat。原子写（临时文件 + 改名）。ifMtime：-1 不查；0 要求不存在；否则要求当前 mtime 相同，不同报 `conflict` |
| `file.readBytes` | root, path, offset, length | base64 |
| `file.writeBytes` | root, path, base64, append | FileStat |
| `file.list` | root, path | FileEntry[] {name, dir, size, mtime} |
| `file.delete` | root, path | 是否删了（目录递归）；不许删根本身 |
| `file.resolveData` | path | {root: mobile/data/'', text}：mobile/ 覆盖优先、data/ 兜底（同 MobilePaths.resolveDataFile） |

安卓设置页直接读写的文件：keyboard.toml（SettingsActivity、SchemeListUi、NumpadSymbolsSection、GeometrySection、
UpdateSection、ResetSection、Diagnostics）、keymap.toml（KeymapStatusNote、KeymapEditorSection 只读）、
keymap_editor.toml（KeymapEditorSection 读写）、user/config.toml（ResetSection 恢复引擎默认、LogLevel 读）、
skin_prefs.toml 与 skins/（SkinSection 经 SkinStore）、local/sync/settings.toml（StatsSection 判存在）、
user/schemas、themes、extensions、mobile/skins 的目录大小（SyncModel.localSizes）——全部落在上表的根里。

### 专用

| 方法 | 结果 |
|---|---|
| `rpc.ping` | ImeStatus {pid, coreReady, coreBusy, uptimeMs, handled} |
| `rpc.echo` | {data} 原样返回（通道自检 / 测速） |
| `diag.info` | 输入法进程侧诊断文本（进程、核心状态、丢键统计、extra 段）。hilog 应用读不到，日志尾部另议 |
| `sync.<op>` | 同步句柄 WindSync 的 getSettings / setSettings / status / command / syncIfDue（位置参数数组，`ipc/SyncRpc.ets`）。句柄在输入法进程里第一次用到时建（等核心就绪，进程内唯一）；`command` 走绑定层 `commandAsync`（工作线程等回执，最长 60 s，不占按键线程）；键盘弹出时 `RpcServer.kickSync` 到期起一轮（同安卓 SyncHub.syncIfDue，没有 sync/settings.toml 时不建句柄）；输入法进程退出时 shutdown，之后回 `unavailable` |

### `link.<op>`（设备互联，对象参数，`ipc/LinkHub.ets`）

| op | 参数 | 结果 |
|---|---|---|
| `status` | — | {basicMode, groupDir, readClipboard}：输入法是否在基础访问模式、共享目录是否可用、能否直接读系统剪贴板 |
| `transfers` | — | {items, received, reason}：互传列表、收到未保存的、引擎没起来的原因（ShareReason）。**取一次就算接收页开着**，8 秒没再来取自动收；页面关时发 `pageClose` |
| `accept` / `reject` / `cancel` | id | 失败原因或 null |
| `clearEnded` | — | 清掉几条 |
| `export` | id | 收到的那份拷进共享目录后的相对路径；没有共享目录为 null（改用 `file.readBytes` 从 `receive` 根分段读） |
| `saved` / `discard` | id（, uri） | 已存进公共目录 / 不要了：删私有的那份、去掉登记 |
| `shareStart` / `shareEnd` | — | 「发送到」会话；最长 5 分钟，页面自己续 |
| `shareStatus` / `shareReady` / `peers` | — | ShareReason / 布尔 / SharePeer[] |
| `sendText` | key, text | {kind, limit}；会话不在或正在发时 null |
| `sendImage` / `sendFile` | key, root, path（, peer, name, size） | 同上（文件另有 id）。path 须在 tmp / group 根的 `link-out/` 下；暂存文件发完即删；`sendFile` 回 null 时留着，页面可直接重发，`sendImage` 不论结果都删 |
| `transfer` | id | 列表里的一份或 null |

方向只有「设置进程问、输入法进程答」，没有推送；页面开着时定时来取。

## 模拟器验证（pages/dev/RpcDev）

hilog `RpcDev …` 断言（DevEco 模拟器 API 26）：

- 拉起：force-stop 后 ping 1.5 s 超时 → ensure 2.6 s 拉起 → ping 往返 7–18 ms，`ready=true bad=0`；
- 读配置：refresh（registry 429 项 + 快照 + 默认）70–103 ms；列方案 `english,pinyin,shuangpin,wubi86,wubi86_pinyin,stroke(off)`；
- 切方案：`core.runCommand(SelectSchema)` 后 `active=pinyin`，键盘空格键显示「全拼」；
- 写配置并弹键盘：`schema.pinyin.single_char` false→true（configSet + ReloadConfig + 重拉 185–498 ms），键盘打
  nihao + 空格：false 时上屏「你好」，true 时只上「你」、编码行剩「你hao」、候选全是单字（截屏），改回 false 再打又是「你好」；
- keyboard.toml：RpcTextFile + UserConfig 写 `ui.android.one_hand` off→left→off，读回已落盘；
- 吞吐与大文件见上表；共享目录两进程互见。

## 设置纯逻辑的接口适配（ipc/RpcBackends.ets）

已移植的设置纯逻辑对后端是**同步**接口（安卓同进程直调）。不改接口与其单测，用「先拉快照、写时异步提交」：

| 接口 | RPC 实现 | 用法 |
|---|---|---|
| ConfigBackend（SettingsValues） | RpcConfigBackend | `await refresh()` → `values.load()`；`set` 乐观改本地快照，后台按序提交 configSet / ReloadConfig 并重拉快照，`onResync` 里 `values.load()` |
| SchemeFormIo（SchemeFormValues） | RpcSchemeFormIo | `await prefetch(id)` → `load()`；`apply` 乐观改生效值（恢复默认取方案默认值），提交后重拉 |
| TextFile（UserConfig / 键位 / 皮肤偏好） | RpcTextFile(root, path) | `await load()`；`writeText` 改本地并带 ifMtime 提交——输入法进程期间写过该文件（键盘里切单手、钉工具栏）就报冲突、重拉，不盲目覆盖 |
| SyncBackend（SyncModel） | RpcSyncClient（Promise 版） | SyncBackend 在纯逻辑里只有 SyncHub.kickSyncIfDue 一个调用点，Stage 8 界面层直接用异步版 |

提交失败（核心拒绝 / 冲突 / 输入法没了）经 `onError(msg)` 报出，`flush()` 等提交做完并取回期间首个错误。
与安卓的差异：核心拒绝写入时安卓在 `set()` 里同步拿到 ConfigException，这里晚一拍经 onError 到达。

## 拉起输入法进程（ensureImeProcess）

调研（SDK API 26 的 d.ts）：

- `startAbility` 不能拉起 InputMethodExtensionAbility（扩展类型不是 Service）；
- `inputMethod.switchInputMethod` 要求「调用方是当前输入法」，且只是切换，不保证起进程；
- **可行**：`inputMethod.getController().attach(showKeyboard = false, textConfig)`——设置 App 作为输入客户端
  绑定当前输入法，框架把输入法进程拉起来，但不弹键盘。要求本页窗口有焦点、清风是当前输入法。

实测（DevEco 模拟器 API 26，`aa force-stop` 后输入法进程不在）：

| 步骤 | 结果 |
|---|---|
| 直接 ping | 1.5 s 超时（请求被丢） |
| ensureImeProcess：attach(false) → 每 600 ms 探活 | 约 2.6 s 拉起（服务端订阅好在 attach 后约 2 s），之后 ping 往返 7–18 ms |
| attach 后立即 detach，空闲 25 s | **输入法进程被系统回收**（`onProcessDied`，约 14 s 内），之后请求全丢 |
| attach 后保持绑定（hold），空闲 25 s | 进程仍在，ping 正常 |

结论：输入法进程**不常驻**——没有输入客户端绑定时，框架会在十几秒内回收它。所以设置 App 的约定是：
设置页（Stage 7 的设置 Activity）可见期间 `ensureImeProcess(true)` 保持绑定，离开（onPageHide / onBackground）时
`releaseImeProcess()`；进入页面先 ensure，结果为 `NOT_CURRENT` 时提示「先启用并切换到清风输入法」，`FAILED`
时提示「请先弹出一次清风键盘」。

绑定会被抢走：设置页自己的输入框获得焦点时，输入框的绑定取代了 attach 的那个，键盘收起后就没有绑定了，
进程照样被回收（实测）。所以 `RpcClient.call` 超时后先探活：探不到 = 进程已回收、请求没人收，自动重新拉起
并重发一次（并发的几个调用共用一次拉起）；探得到 = 只是慢，不重发（写操作不做两遍）。实测进程已被回收时直接调
`readConfig`：16.3 s 后成功（12 s 超时 + 1.5 s 探活 + 2.6 s 拉起 + 重发）——页面进入时先 ensure 才能避免这段等待。

## 大文件

两条路都实测了（模拟器）：

| 方式 | 1 MB | 10 MB |
|---|---|---|
| `rpc.echo` 字符串往返（ASCII，18 帧 × 2） | 600–740 ms | — |
| `rpc.echo` 1M 汉字（3 MB UTF-8，约 53 帧 × 2） | 1147 ms | — |
| `upload` / `download`（1 MB 分段、base64） | 上传 453 ms / 下载 529 ms | 上传 4513 ms / 下载 4334 ms（逐字节校验一致） |
| **dataGroupIds 共享目录**：设置 App 直接写文件，输入法进程 `file.stat` + 读尾 3 字节校验 | — | 写 11–12 ms，RPC 校验 17–18 ms |

分片通道约 2.2 MB/s（单向），10 MB 级要 4–5 秒，且全程占输入法进程的 JS 线程做 base64 与拼接。

**选定：dataGroupIds 共享目录为主，分片上传为兜底。**

- `module.json5` 的输入法扩展声明 `dataGroupIds: ["group.1516753898738609188"]`；调试签名
  `scripts/sign-debug.sh` 在 profile 的 `bundle-info.data-group-ids` 里加同一个 id（已改，实测两进程
  `getGroupDir` 得到同一目录 `/data/storage/el2/group/<uuid>`，互相可见）。组号由 AGC 分配（开放能力「输入法应用内数据共享」），发布 Profile 里带同一个。
- 设置 App：`RpcClient.groupDir(ctx)` 有值就把方案包 / 词库导入文件直接写进去，核心方法传 `group:<相对路径>`
  （schemePreview / schemeImport），文件方法用 `root: 'group'`；互传收到的文件由输入法进程拷进
  group 根，设置 App 直接读。**基础访问模式下输入法对共享目录只读**，拷贝失败时返回 null，设置 App 改走分片下载。
- `groupDir` 为 null（签名没带共享组）时退回 `upload` / `download`（tmp 根，1 MB 一段）。互传文件用流式的
  `uploadFd` / `downloadFd`，不把整个文件读进内存；按约 2.2 MB/s 估算，100 MB 约 45 秒、1 GB 约 8 分钟，
  其间输入法进程的 JS 线程要做 base64，按键可能变慢（未实测）。
- 共享目录里的临时文件用完即删（调用方负责）。
