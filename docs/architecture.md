# WindInput Harmony 架构设计

> 状态：初稿（2026-12-06）
> 参照：安卓版 [WindInputAndroid/docs/architecture.md](https://github.com/huanfeng/WindInputAndroid/blob/main/docs/architecture.md)。
> 安卓版已论证过的决策（Rust 核心复用、词库 yaml 原文端上编译、配置三端同格式、
> 重编辑功能走 Web 工具站等）本仓**原样继承**，这里只写鸿蒙上不同的部分。

## 0. 总体决策

**Rust 核心复用 + ArkTS 原生壳**，与安卓版同构，只把两头换掉：

| 层 | 安卓版 | 鸿蒙版 |
|---|---|---|
| 宿主框架 | `InputMethodService` | `InputMethodExtensionAbility`（`@kit.IMEKit`） |
| 编辑接口 | `InputConnection` | `InputClient`（`insertText` / `setPreviewText` / `deleteBackward`…） |
| 键盘 UI | 自定义 View + Canvas | ArkUI 声明式组件，挂在 `Panel.setUiContent` 的页面上 |
| 设置 App | Compose + miuix | ArkUI（`EntryAbility` 页面） |
| FFI | UniFFI → Kotlin（JNI） | **napi-ohos** → ArkTS（N-API） |
| 绑定层 crate | `rust/wind-android` | `rust/wind-harmony` |
| 出厂数据 | `assets/data` | `resources/rawfile/data`，首启拷到应用沙箱 |
| ABI | arm64-v8a（+ x86_64 模拟器） | arm64-v8a（真机）+ x86_64（Windows 上的模拟器） |

## 1. 分层

```
┌──────────────────────────────────────────────────┐
│ 设置 App（ArkTS，EntryAbility）                     │
│   方案选择、基础开关 → 用户层 config.toml             │
├──────────────────────────────────────────────────┤
│ IME 层（ArkTS，InputMethodExtensionAbility）         │
│   inputStart/inputStop、InputClient 执行编辑指令、     │
│   EditorAttribute 场景感知（密码框直出、回车键动作）      │
├──────────────────────────────────────────────────┤
│ 键盘 UI（ArkUI 组件，软键盘面板页面）                   │
│   26 键 / 123 层、候选栏、编码栏、方案切换              │
├──────────────── N-API（napi-ohos）────────────────┤
│ wind-harmony（本仓 rust/，cdylib → libwind_harmony.so）│
│   类型投影 + 回调转 ThreadsafeFunction + hilog         │
├──────────────── 唯一一条依赖边 ────────────────────┤
│ wind-mobile（主仓门面，与安卓共用）                      │
└──────────────────────────────────────────────────┘
```

## 2. 绑定层 `wind-harmony`

- 对外形状**照抄** `wind-android` 的 `WindCore`：`press(PressKey, KeySource) → KeyResult`、
  `candidates(offset, limit)`、`select_candidate(index)`、`run_command(...)`、`focus_gained/lost`，
  反向通道 `on_candidates / on_hide_candidates / on_status / on_toast`。
  两端 ArkTS/Kotlin 壳的调用序列因此可以互相对照，`key_flow` 一类测试可以移植。
- N-API 表达不了带载荷的枚举，`PressKey`、`EngineCommand` 摊平成带 `kind` 的对象
  （安卓侧 `EditOp` 早已这么做）。
- 反向通道：核心的泵线程**不在 JS 线程上**，回调经 `ThreadsafeFunction`（NonBlocking）投回
  ArkTS 主线程，ArkTS 侧收到即可直接改 UI 状态，不必再 post。
- **host 可测**：投影类型与会话包装是纯 Rust；napi 宏与 `ThreadsafeFunction` 只在
  `cfg(target_env = "ohos")` 下编译。`cargo test -p wind-harmony` 在 Linux 主机上跑，
  数据取主仓 `build_dev/data`（同安卓）。
- 日志：tracing → hilog（domain `0x0057`，tag `WindRust`）。

## 3. IME 层要点（与安卓的差异）

- **组合态**：鸿蒙 API 12+ 的 `InputClient.setPreviewText(text, range)` 对应安卓
  `setComposingText`，`finishTextPreview()` 对应 `finishComposingText`。核心的
  `EditOp.SetComposition` 映射到前者；不支持预览文本的编辑框（`setPreviewText` 抛错）退化为只在
  编码栏显示、不写进编辑框——安卓上编码栏本就是浮层，用户体验一致。
- **面板**：`createPanel(SOFT_KEYBOARD, FLG_FIXED)` → `setUiContent('pages/Keyboard')`；
  面板高度由键盘页按屏宽与键行高算好后设定。
- **气泡不能出面板（实测）**：安卓的长按气泡、上滑气泡、候选提示卡是 PopupWindow，能画到键盘上沿以外；
  鸿蒙面板里 `bindPopup({ showInSubWindow: true })` 建子窗被拒（WMS：`create system window or modal
  subwindow permission denied`），所有绘制只能在面板窗口内。对策：面板顶部多留一条透明「气泡余量」，用
  `adjustPanelRect(FLG_FIXED, EnhancedPanelRect)`（API 15+）设 `portraitAvoidY`/`landscapeAvoidY` = 余量
  （宿主只避让真正的键盘区）、`portraitInputRegion` = 键盘区（余量区的触摸穿透给宿主）；气泡、提示卡
  画在面板内的覆盖层上。需把 compatibleSdkVersion 提到 15，Stage 5 实现时实机验证穿透与避让。
- **进程与沙箱隔离（实测，2026-12-06，DevEco 模拟器 API 26）**：输入法扩展跑在独立进程
  `com.windinput.ime:inputMethod`，且有**独立的数据沙箱**——两边 `context.filesDir` 路径字符串相同
  （`/data/storage/el2/base/haps/entry/files`），内容不同：设置页写的文件扩展看不到，扩展拷出的
  `data/ user/ local/` 设置页也看不到。所以安卓「设置页与服务同进程、共用一个核心」与旧设想
  「设置页写 config.toml、键盘按 mtime 重载」**都不成立**。
- **设置页不持核心**：核心以 `<local_root>/state/lock` 做单写者锁，先起的进程持锁、后起的降为只读
  （不学习、不存词频），且不会自动让位；即便沙箱共享，两个核心也会互相冻结视图、统计清除后被写回复活。
  定案：**唯一的核心在输入法进程**，设置页的读写（配置、方案、词库、短语、统计、方案包导入…）全部
  以请求/应答转发给输入法进程执行，对应 PC 端 wind-setting → 服务进程的 JSON-RPC。
  传输：本包限定的 CommonEvent（发布带 `bundleName`、订阅带 `publisherBundleName`）。实测（模拟器）：
  - 输入法进程在时往返 6–13 ms（1 KB、60 KB 同量级）；
  - `data` 超过 64 KB **不报错、被静默截断到 65535**——协议必须分片并校验长度/序号；
  - 输入法进程不在时事件**直接丢失**——请求一律带超时，超时提示「请先弹出一次清风键盘」之类；
  - 输入法进程**不常驻**：没有输入客户端绑定时十几秒内被系统回收。设置页用
    `InputMethodController.attach(showKeyboard=false)` 拉起并在可见期间保持绑定（实测约 2.6 s 拉起）。
  大文件走 `dataGroupIds` 共享目录（调试签名已带 data-group-ids，实测 10 MB 写 12 ms），分片上传兜底。
  协议、方法表与实测数据见 [ipc.md](ipc.md)。
- **物理键盘**：`KeyboardDelegate.on('keyEvent')` → `key_down(vk)`，与安卓 `onKeyDown` 同路。

## 4. 数据目录

| 用途 | 路径（应用沙箱） | 对应安卓 |
|---|---|---|
| 出厂数据（rawfile 拷出） | `filesDir/data` | `filesDir/data` |
| 用户层 | `filesDir/user` | `Android/data/<pkg>/files` |
| 编译缓存与日志 | `filesDir/local` | `filesDir/rust/data/WindInput` |

rawfile 拷出按**应用版本号**判断：版本变了才重拷，未变时首屏零 IO。

## 5. 首轮范围

能用的拼音 / 五笔键盘为止：绑定层、输入法扩展、26 键 + 123 层、候选栏（横滑）、编码栏、
方案切换、中英切换、基础设置页。剪贴板、表情、九宫格、同步、方案导入、统计等后续阶段照安卓版补。

## 6. 设备互联（局域网剪贴板、互传文件）

安卓的做法是设置页与输入法同进程、共用一个同步句柄；鸿蒙是两个进程、两个沙箱，且系统对输入法扩展另有约束。
下面先列查清的平台事实（来源：SDK API 26 的 d.ts、IME Kit / 剪贴板 / 文件管理开发指南、OpenHarmony 剪贴板服务源码），
再写据此定的方案。标「未实测」的要在模拟器或真机上确认。

### 6.1 平台事实

| 问题 | 结论 |
|---|---|
| 输入法扩展能否联网 | 官方指南要求输入法「严格遵从基础访问模式的功能约束」：只提供基础打字，不提供与网络交互的功能，系统会逐步收紧（独立沙箱、禁子进程、进程间通信与网络）。`inputMethodEngine.SecurityMode` 分 BASIC（网络受限）与 FULL（不受限），由用户在系统的输入法页开启，应用只能读（`getSecurityMode`）不能改。**所以局域网互联与已有的云同步都依赖 FULL 模式**；BASIC 下能否联网随系统版本而定，未实测 |
| 键盘收起后的进程 | 没有输入客户端绑定十几秒后被系统回收（见 §3 与 ipc.md 实测）。扩展不能申请长时任务（`backgroundTaskManager` 只给 UIAbility），也没有安卓前台服务那种保活 |
| 读系统剪贴板 | API 12 起 `getData*` 要 `ohos.permission.READ_PASTEBOARD`：级别 system_basic、用户授权、**受限权限**，须先在 AppGallery Connect 申请 ACL，批下来的发布 Profile 里才有。剪贴板服务的权限校验只认该权限、粘贴安全控件的临时授权和 Ctrl+V，**对输入法没有豁免**。未获批就声明，包过不了校验。写剪贴板不要权限，`on('update')` 只告知变了、不给内容 |
| 局域网发现与监听 | TCP 监听、UDP 组播只要 `INTERNET`（normal，已声明）；判断有没有 Wi-Fi / 以太网要 `GET_NETWORK_INFO`（normal，系统授予）。SDK 没有公开的 Wi-Fi 组播锁接口。看不到本机热点的网卡 |
| 收到的文件放哪 | 应用不能直接写公共目录（`READ_WRITE_DOWNLOAD_DIRECTORY` 是受限权限）。`DocumentViewPicker.save` 的 DOWNLOAD 模式不弹文件列表，返回「下载/包名」目录的 URI，授权可持久；但要 UIAbility 的上下文，**扩展里做不了** |
| 分享入口 | 系统分享的目标可以是 UIAbility 或 ShareExtensionAbility，在 `skills` 里声明 `ohos.want.action.sendData` 与 utd，用 `systemShare.getSharedData(want)` 取内容。入口是静态声明，没有安卓那种运行时停用组件的接口 |
| 通知 | `notificationManager.requestEnableNotification` 要 UIAbility 上下文；授权后同应用的扩展进程可以发 |
| 两进程传大文件 | `dataGroupIds` 共享目录要 Profile 里有 `data-group-ids`；没有时只能经公共事件分片（约 2.2 MB/s，见 ipc.md） |

### 6.2 方案

**局域网引擎只在输入法进程里跑**，与核心、同步句柄在一起（核心是单写者，设置进程起不了第二份）。

- `ipc/LinkHub.ets`（对应安卓 `core/SyncHub.kt` 的互联部分）：引擎启停的判定仍是 `core/ClipGate`——键盘显示、亮屏、有局域网时跑，
  收起 15 秒后停。进程先被系统回收时等于提前停，行为上没有差别。
- **「互传记录」页或「发送到」页开着时**（设置的其他页面不算）：设置进程用 `attach(showKeyboard=false)` 让输入法进程活着
  （§3 已有做法），再经 RPC `link.*` 让引擎运行。设置进程可能随时被杀，所以都有期限：互传记录靠轮询 `link.transfers` 续命，
  `LINK_LEASE_MS` 内没再来就收；分享会话最长 5 分钟，由页面续。
- 状态往设置页的方向没有推送通道（RPC 只有请求 / 应答），这两个页面开着时定时来取。
- **键盘收起且没有页面开着时不收发**。进行中的传输没有前台服务可保活：键盘收起后进程被回收，传输就中断，
  界面文案如实说明，请用户留在「互传记录」页。
- **本机复制的发送**：运行时查 `READ_PASTEBOARD` 是否已授权。已授权走剪贴板变化监听（同安卓）；没有时剪贴板面板给系统的
  粘贴安全控件，用户点一下读一次，入历史并发给同圈设备。授权框只能由设置进程弹：「工具栏与剪贴板」页底部的
  「读取剪贴板」、打开「同步剪贴板」时申请，拒绝过的改开系统权限设置（`settings/ui/ClipAccessSection.ets`）。
- **系统剪贴板的写入**不要权限：同步来的图片解码后以位图写入，并在 `PasteDataProperty.tag` 打标记，
  读回来时跳过，免得重新编码后被当成新图片发回去。
- **收到的文件**先落在输入法进程私有的 `filesDir/transfer`，登记进 `received.json`（进程随时被回收，不能只留在内存），
  发一条通知；点通知或在「互传记录」里点「保存」，由设置进程写进「下载/包名」。共享目录可用时经它转手，否则分片拉。
- **发送文件**由设置进程读出（分享来的 URI 只授权给收到它的 Ability），经共享目录或分片上传到输入法进程，
  再由绑定层按路径打开（不传 fd：ArkTS 的 `File` 回收时会关描述符，与核心接管的约定冲突）。
- **分享入口**是独立的 `ShareAbility`（UIAbility，与设置页同进程，共用 RpcClient）。不用 ShareExtensionAbility：
  拉起输入法进程要窗口有焦点才能 `attach`，分享扩展另起进程、另有沙箱，徒增一次转手。
- 引擎的回调在同步线程上，`writeClipboard` / `writeImage` 要 ArkTS 侧的结果：绑定层发事件带应答号，同步线程最多等 3 秒。
