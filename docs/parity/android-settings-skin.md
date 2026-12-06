<!-- 安卓侧功能清单：读 WindInputAndroid b4a588a 代码整理（2026-12-06），行号以该提交为准。仅作对照参考，以安卓代码为准。 -->

# 清风输入法安卓版：设置 App 与皮肤功能清单

范围是设置 App 与皮肤，只读未改文件。所有文案取自代码和 `settings_manifest.toml`。行号以当前工作区为准，查不到的标「待确认」。

**未内联的内容**：全部设置项的 ⓘ 说明（detail）、select 选项和范围，我用脚本导出成了逐字全文：（略：直接看 `entry/src/main/resources/rawfile/data/settings_manifest.toml`，随 sync-data 从安卓仓同步）。下文设置项只列标题、副标题、控件和键，需要 ⓘ 全文时查这个文件。

---

## 0. 总体架构与存储

设置页由 `app/src/main/assets/data/settings_manifest.toml`（3009 行）驱动，另有一批代码画的专属区块。清单用 `SettingsManifest.load/parse` 读取（`SettingsManifest.kt:106/116`），直接读 APK assets，不走数据目录。

设置项分两种来源，对应两条读写路径：

| 来源 | 存储 | 读写 | 生效时机 |
|---|---|---|---|
| `source = engine` | 核心用户层 `<userRoot>/config.toml`（`DataDirs.engineConfigFile`），`userRoot` 即 `getExternalFilesDir(null)` | `WindCore.configSet(key, ConfigValue)` 后发 `EngineCommand.ReloadConfig`，随后重读 `configSnapshot()`。出厂默认来自 `configDefaults()`，键类型来自 `configRegistry()`（`SettingsValues.kt:72/165/191`） | 立即生效 |
| `source = android` | `<userRoot>/mobile/keyboard.toml`（`DataDirs.kt:59`），点分键 `ui.android.*`，由 `UserConfig`（`core/UserConfig.kt`）读写，进程内按文件戳缓存 | 默认值写在清单 `default`，值按默认值的类型存 | 下次弹出键盘时 Service 重读 |

补充说明：

- `SettingsManifest.kt` 头部和 toml 头部注释写的"filesDir/user/config.toml"已过时，实际路径以 `DataDirs.kt:59` 为准。
- 引擎项在核心未就绪或键不在核心注册表时不显示（`SettingsValues.available`）。
- 引擎项的 `enabled_when` 依赖开关关着时，设置页直接隐藏该项。电脑版是置灰，只有方案设置表单页保持置灰。
- `hardware = true` 的项要打开「高级 → 显示实体键盘设置」才显示。
- 二选一（`exclusive_with`）只用于引擎开关：先关对方再开本项，一次重载。
- 项类型有 toggle / select（下拉）/ int（滑块，松手才写）/ text（文本框加保存和还原）。
- 方案表单项键名形如 `schema.<类型>.<项>`，经 `core.schemeForm(id)` 和 `core.applySchemeForm(id, sets, resets)` 按方案读写（`SchemeFormValues.kt`），与电脑版方案对话框同口径。
- 方案属性（整句开关、标点、短语开关、双拼布局、辅助码来源）走 `schemaSettings / setSchemaSetting / resetSchemaSetting / resetSchemaSettings`。

其他存储位置：

| 存储 | 位置 |
|---|---|
| 皮肤选择与几何调节 | `<userRoot>/mobile/skin_prefs.toml` |
| 用户皮肤 | `<userRoot>/mobile/skins/<id>/skin.toml` |
| 内置皮肤 | `filesDir/data/skins/<id>.toml`（assets 随升级重放） |
| 键位自定义 | `<userRoot>/mobile/keymap_editor.toml`（手写的 `keymap.toml` 优先） |
| 同步设置与机密 | `filesDir/rust/data/WindInput/sync/`，不进备份 |

通用交互：

- 设置页每页标题栏右侧有「恢复默认」文字按钮（`SettingsChrome.kt` 的 `ResetInTitle`）。
- 没有任何改动时 Toast「本页都是默认设置」。
- 有改动时弹确认框「恢复默认」，正文「本页改过的 N 项回到默认值：…」，按钮「恢复」。
- ⓘ 按钮由 `WithTitleInfo`（`SettingsChrome.kt`）叠在标题后方。

AGENTS.md 文案规则：

1. 行副标题只用一句短话（约 20 字内），不写操作提示、括号补充、重复标题。
2. 长说明进 ⓘ。清单项写 `detail = "…"`，不超过 100 字（`SettingsManifestTest` 核对）。代码画的行用 `WithTitleInfo(title, detail){…}`，控件本身不再写 summary。
3. 状态结果句（"已是最新版本（x）"）可作副标题。
4. 确认框和隐私页等专门读长文的地方不受限。

---

## 1. 设置页导航树

### 1.0 路由与入口

- 路由是三层：页 → 二级页（sub）→ 详情（detail），外加 `via` 表示从「高级」二级页进入的方案设置（`SettingsActivity.kt:240`）。
- 输入法里可直达某页：Intent extra `page`、`sub`、`detail`（`SettingsActivity.kt:130-134`）。例如九宫格左列的「自定义」跳到「数字键盘符号」。
- 过渡动画是层叠式整页滑入（300ms），支持预测性返回（`PredictiveBackHandler`，`SettingsActivity.kt:446`）。
- 主题是 miuix 默认配色，深浅色跟随系统，不用莫奈取色（`SettingsActivity.kt:178`）。

### 1.1 首页（`HomeScreen`，`SettingsActivity.kt:639`）

**「开始使用」卡**，三行常驻，下一步用强调色标出：

| 标题 | 副标题（按状态） | 动作 |
|---|---|---|
| 启用输入法 | 已启用 ✓ / 下一步：在系统的输入法列表里打开「清风输入法」 | `Settings.ACTION_INPUT_METHOD_SETTINGS` |
| 切换输入法 | 当前正在使用清风输入法 ✓ / 下一步：在弹出的选择框里选「清风输入法」/ 启用后再切换 | `InputMethodManager.showInputMethodPicker()` |
| 试一试 | 普通 / 搜索 / 数字 / 密码 / 句子五种场景的输入框 | 打开 `TestPadActivity` |

- 状态判定用 `imm.enabledInputMethodList` 和 `Settings.Secure.DEFAULT_INPUT_METHOD`。
- 在 `onResume` 和 `onWindowFocusChanged` 时重查（`SettingsActivity.kt:147-163`）。

**分段（`SEGMENT_TITLES`，`:632`）**：清风引擎 / 手机键盘 / 其他。各页行的摘要如下：

| 页 | 摘要 |
|---|---|
| 方案 | 「正在使用：X · 已启用 N 个」，切换慢时「正在切换到「X」…」 |
| 统计 | 「今日已输入 N 字」，统计关闭时「统计已关闭」（`core.statsSummary()`） |
| 词库 | 我的词条 · 添加词条 · 命令短语 · 词库统计 |
| 数据同步 | WebDAV / S3 · 同步密钥加密 · 设备组 |
| 关于 | 「版本 x」，发现新版本时追加「 · 发现新版本 x」 |
| 其余 | 前 4 个 section 名用 `·` 连接 |

页面清单（id｜标题｜分段｜是否二级入口页）：

| id | 标题 | 分段 | 二级入口 |
|---|---|---|---|
| schema | 方案 | 清风引擎 | 是 |
| input | 输入 | 清风引擎 | 是 |
| ui | 外观 | 清风引擎 | |
| stats | 统计 | 清风引擎 | |
| dict | 词库 | 清风引擎 | |
| keyboard | 键盘布局 | 手机键盘 | |
| keys | 按键与手势 | 手机键盘 | |
| toolbar | 工具栏与剪贴板 | 手机键盘 | |
| advanced | 高级 | 其他 | |
| sync | 数据同步 | 其他 | 代码画 |
| about | 关于 | 其他 | 代码画 |
| scheme_form | 方案设置 | 隐藏（只从方案进） | |

### 1.2 「方案」页（`PageScreen` + `SchemaSection`，`SettingsActivity.kt:742 / :1029`）

页内从上到下：

**① 方案列表**
- 区块标题「输入方案 · 长按拖动排序」。
- 数据来自 `core.installedSchemas()`，排除被手机隐藏的方案（`ui.android.hidden_schemas`，逗号分隔的 id，`core/HiddenSchemas.kt:11`）。
- 每行：拖动条（仅已启用方案）、标题（方案名）、副标题、开关、竖线分隔、齿轮按钮（点行或齿轮都进该方案的设置）。
- 开关调用 `core.setSchemaEnabled(id,on)` 再 `ReloadConfig`。拖动排序用 `core.setSchemaOrder(order)` 再 `ReloadConfig`。隐藏的方案在合并顺序时留在原位（`HiddenSchemas.mergeVisibleOrder`）。
- 副标题由「正在使用」和「中英键切换要用，不能关」（`locked`）用 ` · ` 连接，没有则为空（`schemaRowSummary`，`:1227`）。
- 失败 Toast 显示核心给的原因，未就绪时为「输入法核心未就绪」。
- 长按拖动排序用 `DragReorderColumn`（`SchemeListUi.kt:89`），触觉反馈用 `HapticFeedbackType.LongPress`。

**② 二级入口卡**
- 区块标题「所有拼音方案共用」，内容是清单里 page=schema 的 section，每个一个二级入口。
- 副标题规则（`sectionSummary`，`:803`）：组首是与组同名的总开关时写「未开启」/「已开启」/ 已开项前 3 个标题。否则取前 3 项标题，用 ` · ` 连接。

| 二级入口（section） | 内容 |
|---|---|
| 模糊音 | 见下 |
| 临时拼音 | 见下 |
| 临时英文 | 见下 |

**③ 末尾单行**：「高级」，副标题「导入方案、已隐藏的方案」，进二级页（见下）。

**模糊音**（`manifest:128`）：

| 标题 | 副标题 | 控件 | 键 |
|---|---|---|---|
| 模糊音 | 下方勾选的拼音对互不区分，打错也能出字 | 开关 | `input.fuzzy.enabled` |

- 声母卡（两列勾选网格，依赖总开关）：`zh ↔ z`、`ch ↔ c`、`sh ↔ s`、`n ↔ l`、`f ↔ h`、`r ↔ l`，键为 `input.fuzzy.zh_z / ch_c / sh_s / n_l / f_h / r_l`。
- 韵母卡（同上）：`an ↔ ang`、`en ↔ eng`、`in ↔ ing`、`ian ↔ iang`、`uan ↔ uang`、`un ↔ ong`、`eng ↔ ong`，键为 `an_ang / en_eng / in_ing / ian_iang / uan_uang / un_ong / eng_ong`。

**临时拼音**（`:1845`）：

| 标题 | 副标题 | 控件 | 键 | 备注 |
|---|---|---|---|---|
| 临时拼音 | 码表方案里临时打一个拼音字 | 开关 | `input.temp_pinyin.enabled` | |
| 临时拼音触发键 | 空码时按这个符号键进入临时拼音 | 下拉：不用符号键 / \` 反引号 / ; 分号 / ' 单引号 / / 斜杠 | `input.temp_pinyin.trigger_keys` | hardware，依赖 enabled |

**临时英文**（`:1875`）：

| 标题 | 副标题 | 控件 | 键 | 备注 |
|---|---|---|---|---|
| 临时英文 | 中文里临时打一个英文词 | 开关 | `input.temp_english.enabled` | |
| Shift+字母行为 | 中文模式下按 Shift 加字母时做什么 | 下拉：进入临时英文 / 直接上屏大写字母 | `input.temp_english.shift_behavior` | |
| 显示英文候选 | 临时英文时查英文词库给出候选 | 开关 | `.show_candidates` | |
| 首候选为输入原文 | 把所打的字母原样放在首选 | 下拉：总是 / 仅词库词 / 不显示 | `.raw_candidate` | |
| 上屏后自动加空格 | 临时英文选词上屏后补一个空格 | 开关 | `.commit_space` | |

「更多设置」（advanced）：

| 标题 | 副标题 | 控件 | 键 |
|---|---|---|---|
| 生成大小写变形候选 | 补出全小写、首字母大写、全大写 | 开关 | `.case_variants` |
| 候选跟随输入的大小写 | 首字母大写时候选也首字母大写 | 开关 | `.case_follow_input` |
| 用 ' 分词打英文词组 | 用 ' 隔开各词，每段只打前缀 | 开关 | `.phrase_seg` |
| 允许输入符号与数字 | 数字符号留在编码里，便于打 C++、x64 | 开关 | `.allow_symbols` |
| 可输入的字符集 | 允许进入编码的符号和数字 | 文本 | `.symbol_chars` |
| 输入编码时按 Shift+字母 | 已有编码时按 Shift 加字母怎么处理 | 下拉：大写字母进入编码 / 上屏候选并进入临时英文 | `.shift_when_composing` |
| 临时英文触发键 | 空码时按这个符号键进入临时英文 | 下拉：不用符号键 / ' 单引号 / / 斜杠 / \ 反斜杠，hardware | `.trigger_keys` |

以上键前缀均为 `input.temp_english.`。

**方案「高级」二级页**（`SchemeAdvancedSection`，`SettingsActivity.kt:1108`）：

| 区块 | 标题 | 副标题 | 动作 |
|---|---|---|---|
| 卡 | 导入方案 | 安装电脑版或文档站分发的方案包（.wpkg / .zip） | SAF `OpenDocument`，MIME `application/zip`、`application/octet-stream` |
| 区块标题「已隐藏的方案」 | 没有隐藏的方案（无隐藏时） | 在方案的设置页最下方打开「在手机上隐藏」 | |
| 同上 | 被隐藏的方案行 | 与方案列表相同的行 | 进设置页把隐藏关掉就回到列表 |

**方案设置页**（`SchemeSettingsScreen.kt:177`）：

- 路由 `Route(page="schema", sub="scheme:<id>", detail=<组名>)`。标题是方案名（`props.name` 或 id）。
- 第一屏：
  - 信息卡：方案名，副标题为「类型 · 来源 · 版本 x · 作者 x」换行接描述。类型取自 `engineTypeLabel`（全拼 / 双拼 / 码表 / 混输 / 英文）。来源取自 `sourceLabel`（应用自带 / 用户导入 / 用户导入（覆盖了自带版本））。
  - 条件行「本方案预设」：列出方案文件改过的项，格式「标题 当前值，类型默认 值」。
  - 区块「设置」：每组一行 NavRow，副标题规则见 `groupSummary`（`:384` 前后）。
  - 条件卡「复制到其它方案」，副标题「把本方案的设置一次性写给同类方案（…）」，仅当有同类目标时出现。
  - `SchemeRemovalCard` 和「在手机上隐藏」卡（见 §2.1）。
- 标题栏「恢复默认」：第一屏恢复整个方案，分组页恢复本组。九宫格、扩展词库、成员方案三组没有恢复按钮。

方案分组（`schemeGroups`，`SchemeSettingsScreen.kt:79`；顺序为清单组、辅助码、整句、扩展词库、自定义行为、成员方案）：

- 全拼：基本、九宫格键盘（有九宫格能力时）、智能组词、词组补全、英文候选、调频、自动学习、辅助码、扩展词库、自定义行为。
- 双拼：同全拼，没有九宫格键盘一项的能力取决于 `keypadSupported`，另有「双拼布局」下拉。
- 码表：上屏、匹配、通配与 z 键、调频、自动造词、英文候选、整句输入（实验性）、扩展词库、自定义行为。
- 混输：基本、拼音部分、英文部分、成员方案。
- 英文：候选、调频、自动造词。

**1.2.1 方案表单项**（`scheme_form`，清单 `:287-1554`，以下为完整标题和副标题；pinyin 即全拼、shuangpin 即双拼）：

全拼与双拼：

| 组 | 标题 | 副标题 | 控件 | 键 `schema.pinyin.` + |
|---|---|---|---|---|
| 基本（仅双拼） | 双拼时允许全拼输入 | 双拼方案下也能按全拼打字 | 开关 | `shuangpin.allow_full_pinyin` |
| 基本 | 单字输入 | 候选只出单字，不出词组 | 开关 | `single_char` |
| 基本 | 启用简拼 | 只打声母也能出词 | 开关 | `abbrev.enabled` |
| 基本 | 拼音分隔符 | 手动切开音节用的符号 | 下拉：自动 / 单引号 ' / 反引号 \` / 不使用 | `separator` |
| 九宫格键盘 | 打字时左栏列拼音读法（仅全拼） | 左栏列出按键能拼成的读音 | 开关，android | `ui.android.t9.side_readings`，默认 true |
| 智能组词 | 智能组词 | 连打一串拼音时拼出整句候选 | 开关 | `use_smart_compose` |
| 智能组词 | 组词时使用自造词 | 整句里也认你造过的词 | 开关 | `sentence_uses_user_words` |
| 智能组词 | 智能组词显示条数 | 候选里同时列出几种整句 | 滑块 1–8 | `sentence_count` |
| 智能组词 | 智能组词备选条数 | 整句切换键可轮换的总条数 | 滑块 1–8 | `sentence_max_count` |
| 智能组词 | 整句语法模型 | 按上下文搭配挑选更通顺的整句 | 开关 | `grammar.enabled` |
| 词组补全 | 最少音节数 | 打够几个音节才给词组候选 | 滑块 1–6 个音节 | `completion.min_syllables` |
| 词组补全 | 最多超出音节数 | 词组最多比已打的多几个音节 | 滑块 0–10 个音节 | `completion.max_extra_syllables` |
| 英文候选 | 英文候选 | 拼音候选里混入英文单词 | 开关 | `english_merge.enable` |
| 英文候选 | 英文最小触发长度 | 有中文候选时，打够几码才查英文 | 滑块 0–10 | `.min_length` |
| 英文候选 | 英文补全最小码长 | 有中文候选时，打够几码补全英文 | 滑块 0–10 | `.complete_min_length` |
| 英文候选 | 英文单词最前位置 | 整串是英文单词时最靠前排第几 | 滑块 0–10 | `.exact_position` |
| 英文候选 | 英文补全最前位置 | 补全出的英文最靠前排第几 | 滑块 1–10 | `.complete_position` |
| 英文候选 | 英文最多条数 | 有中文候选时英文最多显示几条 | 滑块 1–10 | `.max_count` |
| 调频 | 词频调整 | 按使用次数调整候选顺序 | 开关 | `frequency.enabled` |
| 调频 | 仅记录次数 | 不改候选顺序，只记上屏次数 | 开关 | `.record_always` |
| 调频 | 补全词参与调频 | 只打半个音时补全的候选是否调频 | 下拉：不参与 / 仅单字 / 单词 / 全部 | `.promote_prefix` |
| 调频 | 热度衰减半衰期 | 多久不用，使用记录的分量减半 | 滑块 0–8760 小时，步长 12 | `.half_life` |
| 自动学习 | 自动学习 | 连续选词后自动组成新词 | 开关 | `auto_learn.enabled` |
| 自动学习 | 转入用户词库次数 | 用满几次后永久收进用户词库 | 滑块 0–20 | `.promote_count` |
| 自动学习 | 最短学习词长 | 至少几个字的词组才记录 | 滑块 2–10 | `.min_word_length` |
| 自动学习 | 最长学习词长 | 超过这个字数就不记录 | 滑块 2–20 | `.max_word_length` |
| 辅助码 | 辅助码 | 按触发键后用字形码筛选候选 | 开关 | `aux_code.enabled` |
| 辅助码 | 直接辅助码 | 拼音后直接敲字形码定字 | 开关 | `.direct` |
| 辅助码 | 连续辅助码 | 字形码可打在任一音节后 | 开关 | `.continuous` |
| 辅助码 | 参与筛选的最大词长 | 超过这个字数的词组不参与筛选 | 滑块 0–20 字 | `.max_phrase_len` |

「辅助码」组另有代码行「辅助码来源」，副标题「用哪张字形码表筛选；双拼多为小鹤 / 自然码 / 首右，全拼多为笔画」，下拉，键 `engine.aux_code.files`。选项显示名映射（`SchemaDetailSection.kt:65`）：

| 值 | 显示名 |
|---|---|
| `aux_code/flypy_full.txt` | 小鹤形码 |
| `aux_code/ZRM-wanxiang.txt` | 自然码形码 |
| `aux_code/shouyou.txt` | 首右辅助码 2.0 |
| `aux_code/shouyou_plus.txt` | 首右 Plus 辅助码 |
| `aux_code/stroke.txt` | 笔画码表 |
| `schema:stroke` | 笔画（码表方案） |
| `schema:wubi86` | 五笔 86（码表方案） |

码表（键 `schema.codetable.` + 项）：

| 组 | 标题 | 副标题 | 控件 | 项 |
|---|---|---|---|---|
| 上屏 | 全码唯一自动上屏 | 打满码且候选唯一时直接上屏 | 开关 | `auto_commit_at_full` |
| 上屏 | 自动上屏最短码长 | 打够几码，唯一候选就自动上屏 | 下拉：满码（跟随方案）/ 1–5 码 | `auto_commit_min_len` |
| 上屏 | 满码空码清空 | 打满码仍无候选时自动清空编码 | 开关 | `clear_on_empty_max` |
| 上屏 | 顶码上屏 | 超出码长时首选自动上屏 | 开关 | `top_code_commit` |
| 上屏 | 标点顶码上屏 | 打标点时先上屏首选 | 开关 | `punct_commit` |
| 上屏 | 出简让全 | 有简码的字在长码上让出首选 | 下拉：关闭 / 一、二级简码 / 全部简码 | `short_code_yield_level` |
| 上屏 | 单字输入 | 候选只出单字，不出词组 | 开关 | `single_char` |
| 上屏 | 显示编码提示 | 候选旁显示还要打的编码 | 开关 | `show_code_hint` |
| 匹配 | 精确匹配模式 | 只出编码完全相同的候选 | 开关 | `single_code_input` |
| 匹配 | 精确匹配空码补全 | 没有候选时取更长编码的首个候选 | 开关，依赖上一项 | `single_code_complete` |
| 通配与 z 键 | 通配输入 | 用通配键代替任意一个码元 | 开关 | `wildcard` |
| 通配与 z 键 | 通配键 | 符号键在第一码也能通配 | 下拉：z / ? / * / \` | `wildcard_key` |
| 通配与 z 键 | 通配仅出单字 | 通配和反查只列单字 | 开关 | `wildcard_single_only` |
| 通配与 z 键 | z 键重复输入 | 按 z 重复上一次上屏的内容 | 开关 | `z_key_repeat` |
| 通配与 z 键 | z 键引导功能 | 按 z 进入临时拼音或临时英文 | 下拉：不启用 / 临时拼音 / 临时英文 | `z_key_action` |
| 调频 | 词频调整 | 按使用次数调整候选顺序 | 开关 | `frequency.enabled` |
| 调频 | 调频策略 | 用过的字词怎样往前排 | 下拉：置顶 / 步进 / 位次渐进 | `.strategy` |
| 调频 | 仅记录次数 | 不改候选顺序，只记上屏次数 | 开关 | `.record_always` |
| 调频 | 补全词参与调频 | 前缀匹配出的候选是否也调频 | 下拉：不参与 / 仅单字 / 单词 / 全部 | `.promote_prefix` |
| 调频 | 热度衰减半衰期 | 多久不用，使用记录的分量减半 | 滑块 0–8760 小时，步长 12 | `.half_life` |
| 调频 | 一简位保护前 N 项 | 一码时词典前几项不参与调频 | 滑块 0–100 | `.protect_top_n_len1` |
| 调频 | 二简位保护前 N 项 | 两码时词典前几项不参与调频 | 滑块 0–100 | `.protect_top_n_len2` |
| 调频 | 三简位保护前 N 项 | 三码时词典前几项不参与调频 | 滑块 0–100 | `.protect_top_n_len3` |
| 调频 | 全码位保护前 N 项 | 四码及以上时词典前几项不调频 | 滑块 0–100 | `.protect_top_n` |
| 自动造词 | 自动造词 | 自动记下连续打出的词组 | 开关 | `auto_phrase.enabled` |
| 自动造词 | 转入用户词库次数 | 用满几次后永久收进用户词库 | 滑块 0–20 | `.promote_count` |
| 自动造词 | 最短造词长度 | 至少连续选几个字才记为词组 | 滑块 2–10 | `.min_phrase_len` |
| 自动造词 | 最长造词长度 | 最多记录几个字的词组 | 滑块 2–20 | `.max_phrase_len` |
| 英文候选 | 英文候选 | 码表候选里混入英文单词 | 开关 | `english_merge.enable` |
| 英文候选 | 英文最小触发长度 | 有中文候选时，打够几码才查英文 | 滑块 0–10 | `.min_length` |
| 英文候选 | 英文补全最小码长 | 有中文候选时，打够几码补全英文 | 滑块 0–10 | `.complete_min_length` |
| 英文候选 | 英文单词最前位置 | 整串是英文单词时最靠前排第几 | 滑块 1–10 | `.exact_position` |
| 英文候选 | 英文补全最前位置 | 补全出的英文最靠前排第几 | 滑块 1–10 | `.complete_position` |
| 英文候选 | 英文最多条数 | 有中文候选时英文最多显示几条 | 滑块 1–10 | `.max_count` |
| 英文候选 | 有英文候选时否决上屏 | 有英文词以此开头就不自动上屏 | 开关 | `.block_commit` |
| 英文候选 | 整串是英文单词时否决上屏 | 保留英文供选，不自动上屏或顶码 | 开关 | `.block_commit_on_word` |
| 整句输入（实验性） | 整句显示条数 | 候选里同时列出几种整句 | 滑块 1–8 | `sentence_count` |
| 整句输入（实验性） | 语法模型权重 | 整句挑通顺结果的力度（谨慎修改） | 下拉：0（不挂）/ 0.2 / 0.4 / 0.5（出厂）/ 0.6 / 0.8 / 1 | `sentence_grammar_weight` |

「整句输入」组另有代码行「启用整句输入」（方案属性 `engine.codetable.sentence_input`）。副标题：
> 实验性功能：超过码长的编码自动切分并组句。简码歧义下切分可能出错，需用分隔符（如 q'j）划定边界；开启后顶码上屏、全码唯一自动上屏、满码空码清空不再生效

混输（键 `schema.mix.` + 项）：

| 组 | 标题 | 副标题 | 控件 | 项 |
|---|---|---|---|---|
| 基本 | 显示候选来源标记 | 候选旁标出来自码表还是拼音 | 开关 | `show_source_hint` |
| 基本 | 顶码优先（覆盖拼音） | 顶码时优先上屏码表词而非拼音 | 开关 | `top_code_override_pinyin` |
| 拼音部分 | 启用拼音简拼 | 拼音部分只打声母也能出词 | 开关 | `enable_pinyin_abbrev` |
| 拼音部分 | 拼音最小触发长度 | 打够几码才查拼音候选 | 滑块 0–10 | `min_pinyin_length` |
| 拼音部分 | 显示拼音前缀匹配 | 编码只有开头像拼音时也出拼音候选 | 开关 | `pinyin_partial_candidates` |
| 拼音部分 | 超码长时显示拼音前缀匹配 | 超码长后也显示前半段的拼音候选 | 开关 | `pinyin_partial_candidates_overflow` |
| 拼音部分 | 超码长时仅查拼音 | 超码长后不再查码表 | 开关 | `pinyin_only_overflow` |
| 拼音部分 | 有拼音候选时否决上屏 | 还能查出拼音就不自动上屏 | 开关 | `auto_commit_block_on_pinyin` |
| 拼音部分 | 整串是拼音词时否决上屏 | 整串拼成真实词时保留拼音词 | 开关 | `block_commit_on_pinyin_word` |
| 英文部分 | 启用英文候选 | 混输候选里也列英文单词 | 开关 | `enable_english` |
| 英文部分 | 英文最小触发长度 | 打够几码才查英文候选 | 滑块 0–10 | `min_english_length` |
| 英文部分 | 英文补全最小码长 | 有中文候选时，打够几码补全英文 | 滑块 0–10 | `english_complete_min_length` |
| 英文部分 | 英文单词最前位置 | 整串是英文单词时最靠前排第几 | 滑块 1–10 | `english_exact_position` |
| 英文部分 | 英文补全最前位置 | 补全出的英文最靠前排第几 | 滑块 1–10 | `english_complete_position` |
| 英文部分 | 英文最多条数 | 有中文候选时英文最多显示几条 | 滑块 1–10 | `english_max_count` |
| 英文部分 | 有英文候选时否决上屏 | 有英文词以此开头就不自动上屏 | 开关 | `auto_commit_block_on_english` |
| 英文部分 | 整串是英文单词时否决上屏 | 保留英文供选，不自动上屏或顶码 | 开关 | `block_commit_on_english_word` |

英文方案：

| 组 | 标题 | 副标题 | 控件 | 键 |
|---|---|---|---|---|
| 候选 | 首候选为输入原文 | 何时把打的字母串排在首位 | 下拉：总是 / 仅词库词 / 不显示 | `schema.english.raw_candidate` |
| 候选 | 生成大小写变形候选 | 补出小写、首字母大写、全大写 | 开关 | `.case_variants` |
| 候选 | 候选跟随输入的大小写 | 打了大写字母，候选也跟着大写 | 开关 | `.case_follow_input` |
| 候选 | 用 ' 分词打英文词组 | 每段只打前缀就能出整个词组 | 开关 | `.phrase_seg` |
| 候选 | 上屏后自动加空格 | 上屏英文词后补一个空格 | 开关 | `.commit_space` |
| 候选 | 句首自动大写 | 句首和输入框开头自动切大写 | 开关，android | `ui.android.auto_cap`，默认 true |
| 候选 | 选词后自动加空格 | 上屏英文词后补空格 | 开关，android | `ui.android.auto_space`，默认 true |
| 调频 | 词频调整 | 按使用次数调整英文候选顺序 | 开关 | `schema.english.frequency.enabled` |
| 调频 | 仅记录次数 | 不改候选顺序，只记上屏次数 | 开关 | `.record_always` |
| 调频 | 调频策略 | 用过的词怎样往前排 | 下拉：位次渐进 / 一次到顶 / 逐次提升 | `.strategy` |
| 调频 | 补全词参与调频 | 前缀补全出的词是否也调频 | 下拉：全部 / 仅单词 / 不参与 | `.promote_prefix` |
| 调频 | 热度衰减半衰期 | 多久不用，使用记录的分量减半 | 滑块 0–8760 小时 | `.half_life` |
| 调频 | 调频记账方式 | 调频按整词还是按编码累计 | 下拉：按整词 / 按编码 | `.code_scope` |
| 自动造词 | 自动造词 | 上屏词库里没有的词就记下来 | 开关 | `schema.english.auto_learn.enabled` |
| 自动造词 | 转入用户词库次数 | 用满几次后永久收进用户词库 | 滑块 0–20 | `.promote_count` |

代码画的组：

| 组 | 标题 | 副标题 | 控件 | 键或 API |
|---|---|---|---|---|
| 九宫格键盘 | 启用九宫格键盘布局 | 开启后键盘选择、长按中英键菜单里多出「{方案名} · 九宫格」 | 开关 | 键盘配置 `ui.android.t9.enabled_schemas` / `ui.android.t9.disabled_schemas`（逗号分隔 id，`T9Availability`；未显式选择时全拼类开、双拼类关） |
| 九宫格键盘 | 九宫格标点（所有方案共用） | | 列表编辑器 | `ui.android.t9.side_symbols`，默认 `，。？！、：；…～“”@` |
| 扩展词库 | 开关列表（标题取词库 label，副标题取 description） | | 开关 | `core.schemaDicts(id)` / `setSchemaDictEnabled(id, dictId, on)`。拼音与双拼的细胞词库同步写入 |
| 自定义行为 | 标点 | 切到本方案时用中文还是英文标点；正在使用的方案要切走再切回才生效 | 下拉：跟随全局 / 中文标点 / 英文标点 | 方案属性 `punct.mode` |
| 自定义行为 | 加载命令短语 | 关掉后本方案不出短语候选（如 date、tel 这类码） | 开关 | 方案属性 `phrases.enabled` |
| 成员方案（混输） | 码表部分：{名} | 上屏、调频、造词等码表行为取自这个方案 | 导航 | 跳到成员方案设置页 |
| 成员方案（混输） | 拼音部分：{名} | 简拼、调频、自动学习等拼音行为取自这个方案 | 导航 | 同上 |
| 基本（双拼） | 双拼布局 | 决定声母韵母怎么落到键位上 | 下拉 | `engine.pinyin.shuangpin.layout`，选项来自 `shuangpinLayouts()` |

`BEHAVIOR_ROWS`（`SchemaDetailSection.kt:82`）不列 `candidate.layout`：手机候选条没有横竖排区分。

**方案设置页底部三张卡**：

| 卡 | 标题 | 副标题 | 动作 |
|---|---|---|---|
| 复制 | 复制到其它方案 | 把本方案的设置一次性写给同类方案（…） | 弹 `SchemeCopyDialog`（`SchemeCopyDialog.kt`），选分组和目标。逻辑见 `SchemeCopy.kt:47`，用 `applySchemeForm`，辅助码和键盘项不复制，全拼与双拼算同类 |
| 删除或恢复 | 删除方案 / 恢复自带版本（仅用户导入的方案出现，`SchemeImport.kt:508`） | 删除「x」及它的词库文件；覆盖自带时为「你导入的文件覆盖了自带方案，点此回到自带版本」；忙时为「正在处理其它方案操作，请稍候」 | 二次确认后调 `core.schemeDelete(id)`。确认框正文末尾会追加提示：「若开启了方案同步，其它设备上的这个方案也会随同步删除。」 |
| 隐藏 | 在手机上隐藏 | 不在方案列表和键盘切换里显示，可在方案页「高级」里找回；电脑端不受影响 | 开关，只写 `ui.android.hidden_schemas` |

### 1.3 「输入」页（`subpages`；入口卡标题「分类」）

section 顺序（清单首次出现序）：默认状态、字符与标点、标点配对、智能符号、快捷输入、联想输入、简繁转换、Emoji/OpenCC、纠错与提示、短语匹配、特殊输入。advanced 项收进每组底部的「更多设置」入口，进去的页标题也是「更多设置」，入口副标题为「前 3 项标题 等 N 项」。

**默认状态**（`:1580`）：

| 标题 | 副标题 | 控件 | 键 |
|---|---|---|---|
| 记忆前次状态 | 恢复上次的中英文、全半角和标点状态 | 开关 | `input.default.remember_last_state` |
| 初始语言模式 | 激活输入法时默认中文还是英文 | 下拉：中文 / 英文 | `input.default.chinese_mode` |
| 初始字符宽度 | 激活输入法时默认半角还是全角 | 下拉：半角 / 全角 | `input.default.full_width` |
| 初始标点模式 | 激活输入法时默认中文还是英文标点 | 下拉：中文标点 / 英文标点 | `input.default.chinese_punct` |

**字符与标点**（`:1632`）：

| 标题 | 副标题 | 控件 | 键 |
|---|---|---|---|
| 候选检索范围 | 控制候选里是否出现生僻字 | 下拉：智能 / 常用字 / 全部字符 | `input.filter_mode` |
| 智能档末尾显示生僻字 | 被过滤的生僻字放到候选最后 | 开关 | `input.scope_relax.always_append` |
| 数字后智能标点 | 数字后的句号、逗号保持英文形态 | 开关 | `input.punct.smart_after_digit` |
| 中英文自动加空格 | 汉字和英文相接处自动补一个空格 | 开关 | `input.spacing.cjk_latin` |
| 中文与数字自动加空格 | 汉字和数字相接处自动补一个空格 | 开关 | `input.spacing.cjk_digit` |
| 英文后智能标点 | 英文字母后的标点保持英文形态 | 开关 | `input.punct.smart_after_latin` |
| 数字后保持英文的标点（进阶） | 参与数字后智能标点的符号 | 文本 | `input.punct.smart_list` |
| 英文后保持英文的标点（进阶） | 参与英文后智能标点的符号 | 文本 | `input.punct.latin_smart_list` |

**标点配对**（`:1721`）：

| 标题 | 副标题 | 控件 | 键 |
|---|---|---|---|
| 中文标点自动配对 | 输入左括号类标点时自动补全右标点 | 开关 | `input.auto_pair.chinese` |
| 英文标点自动配对 | 英文标点下自动补上右括号 | 开关 | `input.auto_pair.english` |
| 中文配对字符（进阶） | 哪些中文标点对参与自动配对 | 文本 | `.chinese_pairs` |
| 英文配对字符（进阶） | 哪些英文括号参与自动配对 | 文本 | `.english_pairs` |
| 配对跳出键（进阶） | 按这些键跳到右半边符号之后 | 文本 | `.jump_out_keys` |

**智能符号**（`:1776`）：

| 标题 | 副标题 | 控件 | 键 |
|---|---|---|---|
| 中文标点智能符号 | 快速连按两次同一中文标点转成英文 | 开关 | `input.symbol.smart_mode` |
| 英文标点智能符号 | 英文标点下快速连按两次转成中文 | 开关 | `.english_punct_mode` |
| 英文模式智能符号 | 英文模式下连按两次标点转成中文 | 开关 | `.english_mode` |
| 智能符号时限 | 两次按键算连按的最长间隔 | 滑块 100–2000 ms，步长 50 | `.smart_timeout_ms` |
| 中文符号字符集（进阶） | 参与智能符号转换的中文标点 | 文本 | `.smart_chars` |
| 英文符号字符集（进阶） | 参与智能符号转换的英文标点 | 文本 | `.english_chars` |

**快捷输入**（`:2031`）：

| 标题 | 副标题 | 控件 | 键 | 默认 |
|---|---|---|---|---|
| 触摸键盘 ; 进快捷输入 | 没有编码时点 ; 进入快捷输入 | 开关，android | `ui.android.touch_quick_input` | false |
| 小数保留位数 | 快捷输入计算结果最多几位小数 | 滑块 0–6 | `schema.quick_input.decimal_places` | 引擎 6 |
| 快捷候选来源（代码入口，见 §2.6） | 开着的来源标题 | 详情页 | `quickMixMembers` | |

**联想输入**（`:2055`）：

| 标题 | 副标题 | 控件 | 键 |
|---|---|---|---|
| 联想类型 | 上屏后接着推荐下一个词 | 下拉：智能联想 / 词语联想 / 关闭 | `mobile.association.kind` |
| 连续联想 | 选了联想后是否接着往下联想 | 下拉：持续联想 / 一次性 | `mobile.association.mode` |
| 标点联想 | 联想里给出常接的标点 | 开关 | `mobile.association.punct` |
| 空格选首个联想 | 联想出现时按空格上屏首个联想 | 开关 | `mobile.association.space_commits` |
| 候选条数上限（进阶） | 联想候选最多显示几条 | 滑块 1–20 | `input.association.max_count` |
| 退格仅取消联想（进阶） | 联想出现时第一下退格只收起联想 | 开关 | `mobile.association.backspace_cancels_only` |
| 回车仅取消联想（进阶） | 联想出现时第一下回车只收起联想 | 开关 | `.enter_cancels_only` |
| 分号、单引号选联想（进阶） | 联想出现时按 ; ' 选第二、三个 | 开关 | `.select_keys_commit` |

页底代码区块「学习数据」→「清空联想学习」（`AssocLearningSection.kt:28`）：副标题为「还没有学到搭配」或「已学到 N 条搭配（联想里选过的词、常连着打的词）」。点了弹确认框「清空联想学习」，正文「N 条联想学习全部删除，不能恢复。词频、个人词不受影响。」，调用 `assocHistoryCount()` 和 `assocHistoryClear()`。

**简繁转换**（`:2149`）：

| 标题 | 副标题 | 控件 | 键 | 备注 |
|---|---|---|---|---|
| 启用简入繁出 | 候选和上屏都输出繁体 | 开关 | `input.s2t.enabled` | 与繁入简出二选一 |
| 转换变体 | 繁体的字形与用词风格 | 下拉：标准繁体 / 台湾繁体 / 台湾繁体（含词汇）/ 香港繁体 | `input.s2t.variant` | 值 `s2t / s2tw / s2twp / s2hk` |
| 启用繁入简出 | 繁体词库的候选上屏时转成简体 | 开关 | `input.t2s.enabled` | |

**Emoji/OpenCC**（`:2187`）：

| 标题 | 副标题 | 控件 | 键 |
|---|---|---|---|
| 启用 Emoji/OpenCC 候选 | 打出词语后在候选里追加 emoji | 开关 | `input.emoji.enabled` |
| 显示位置 | 追加的 emoji 放在哪里 | 下拉：紧随词后 / 列表末尾 | `.show_as` |
| 每词上限 | 一个词最多追加几个 emoji | 滑块 1–10 | `.max_per_word` |
| 启用分类词 | 「动物」「水果」等词带出整组 emoji | 开关 | `.categories` |
| 有追加时不自动上屏 | 追加了 emoji 时不触发自动上屏 | 开关 | `.block_auto_commit` |
| 适用范围（进阶） | 哪些候选会追加 emoji | 下拉：仅完整词 / 全部候选 / 不追加 | `.scope` |
| 最少字数（进阶） | 少于这个字数的候选不追加 | 滑块 1–8 | `.min_word_chars` |

Emoji 开着时页底出现代码区块「附加模块」（`EmojiModulesSection.kt:28`）：每个模块一个开关，标题取 label，用户自己放的表追加「（自己放的表）」，副标题取 description，调用 `emojiModules()` / `setEmojiModule(id,on)` 后 `ReloadConfig`。

**纠错与提示**（`:2280`）：

| 卡 | 标题 | 副标题 | 控件 | 键 |
|---|---|---|---|---|
| 头卡 | 拼写纠错 | 打错的拼音也能出正确候选 | 开关 | `input.correction.enabled` |
| 纠错规则 | ng 打成 gn（ogn→ong） | 冲突：简拼下 xign 也可是 xi+g+n | 开关 | `.rules.gn_ng` |
| 纠错规则 | 漏 g：on→ong | 冲突：lone 也可是 lo+ne | 开关 | `.rules.on_ong` |
| 纠错规则 | 韵母字母颠倒 | 如 ia↔ai、ie↔ei | 开关 | `.rules.vowel_swap` |
| 纠错规则 | 旧式拼写 uei/iou/uen | 冲突：liou 也可是 li+ou | 开关 | `.rules.legacy_spelling` |
| 纠错规则 | h 错位（hz→zh、zih→zhi） | 冲突：h+zi 是简拼 | 开关 | `.rules.h_misplaced` |
| 纠错规则 | ng 打成 mg | 冲突：m 是简拼首字母 | 开关 | `.rules.mg_ng` |
| 纠错规则 | ng 打成 nag 类 | 冲突：nage 也可是 na+ge | 开关 | `.rules.n_before_g` |
| 纠错规则 | 简拼冲突类 | 冲突：x'ai 喜爱 会被纠成 xia | 开关 | `.rules.ai_ia` |
| 正确拼音提示 | 显示正确拼音 | 在候选里内嵌标出正确拼音 | 开关 | `.hint.enabled` |
| 正确拼音提示 | 模糊音提示 | 模糊音匹配上的字标出正确拼音 | 开关 | `.hint.fuzzy` |
| 正确拼音提示 | 误读提示 | 易读错的词按误读音也能打出 | 开关 | `.hint.misread` |
| 正确拼音提示 | 纠错提示 | 拼写纠错得到的候选标出正确拼音 | 开关 | `.hint.correction` |
| 正确拼音提示 | 提示范围 | （无副标题） | 下拉：首个带提示的候选 / 全部带提示的候选 | `.hint.scope` |
| 正确拼音提示 | 提示带声调 | 正确拼音带上声调 | 开关 | `.hint.tone` |

规则项依赖「拼写纠错」；提示项依赖「显示正确拼音」。

**短语匹配**（`:2888`）：

| 标题 | 副标题 | 控件 | 键 |
|---|---|---|---|
| 短语前缀匹配 | 敲编码前几位就列出以它开头的短语 | 开关 | `input.phrase.prefix_match` |
| 前缀匹配最少键入（进阶） | 至少敲几位编码才列出前缀短语 | 滑块 1–8 位 | `input.phrase.min_prefix` |

**特殊输入**（`:2912`）：

| 标题 | 副标题 | 控件 | 键 |
|---|---|---|---|
| 通配与反查含扩展词库（进阶） | 反查和通配也查未启用的扩展词库 | 开关 | `input.reverse.lookup_disabled_dicts` |
| 网址输入模式 | 打出 http、www. 等前缀即可输入网址 | 开关 | `input.url.enabled` |
| 触发前缀（进阶） | 识别为网址开头的前缀 | 文本 | `input.url.prefixes` |
| 记住输入过的网址（进阶） | 下次打前几个字符即可补全网址 | 开关 | `input.url.history_enabled` |
| 历史条数上限（进阶） | 最多记住多少条网址 | 滑块 0–10000 条，步长 50 | `input.url.history_max` |
| 邮箱输入模式 | 打了字后按 @ 补全常用邮箱后缀 | 开关 | `input.email.enabled` |
| 邮箱后缀（进阶） | 候选里预置的邮箱后缀 | 文本 | `input.email.suffixes` |
| Unicode 输入模式 | 打 u+ 加十六进制码点出对应字符 | 开关 | `input.unicode.enabled` |
| 触发前缀（进阶） | 识别为码点输入的前缀 | 文本 | `input.unicode.prefixes` |

### 1.4 「外观」页（不分二级，卡片直接列出）

顺序：主题卡、候选字体卡、键盘皮肤、键盘几何、长按候选提示。标题栏「恢复默认」只管清单项（主题卡和候选字体卡）。

**主题**（`:2454`、`:2519`，同 section 合并成一张卡）：

| 标题 | 副标题 | 控件 | 键 | 默认 |
|---|---|---|---|---|
| 主题风格 | 键盘用浅色还是深色 | 下拉：跟随系统 / 浅色 / 深色（值 `system/light/dark`） | `ui.android.theme` | system |
| 工具栏图标圆底 | 空闲工具栏的图标衬一个白色圆底 | 开关 | `ui.android.toolbar_icon_chip` | false |

**候选字体**（`:2470`）：

| 标题 | 副标题 | 控件 | 键 | 默认 |
|---|---|---|---|---|
| 候选字号 | 候选栏里字的大小 | 滑块 15–24 sp，带一行候选文字预览 | `ui.android.candidate_text_sp` | 21 |
| 显示候选页码 | 编码行右侧显示「1/3」这样的页码 | 开关 | `ui.android.candidate_page_no` | false |
| 候选分隔线 | 候选词之间画一道淡色竖线 | 开关 | `ui.android.candidate_divider` | true |
| 候选编码提示 | 候选后面用小字显示编码 | 开关 | `ui.android.candidate_comment` | true |

**键盘皮肤**、**键盘几何**、**长按候选提示**：见 §2.9 和 §2.2。

### 1.5 「统计」页

先是代码区块（`StatsSection.kt:47`），再是清单卡「统计设置」。

代码区块：

| 区块 | 内容 |
|---|---|
| 设备下拉（卡标题「设备」） | 选项来自 `statsDevices()`，有同步名册时显示设备名，默认「全部设备」，不持久化。名册取自 `SyncHub.command("list_devices")` |
| 概览 | 今日输入「N 字」（中 x · 英 y）；累计输入「N 字」（N 天）；日均输入「N 字」（连续 x 天，最长 y 天）；本周 / 本月；打字速度「N 字/分钟」（平均 x · 历史最快 y） |
| 近 30 天 | 每日字数柱状图（Canvas），下方「最高一天 N 字」或「还没有输入记录」 |
| 数据 | 清空统计，点一次后变「再点一次确认清空」，副标题「所有日期的输入统计都会删除，不能恢复」，调用 `statsClear()` |

清单卡「统计设置」（`:2530`）：

| 标题 | 副标题 | 控件 | 键 |
|---|---|---|---|
| 启用输入统计 | 记录输入字数等数据，在统计页查看 | 开关 | `stats.enabled` |
| 统计英文输入 | 英文模式下打的字也计入统计 | 开关 | `stats.track_english` |

### 1.6 「词库」页（代码画，页内无清单项，`DictSection.kt`）

- 一级页区块标题「当前方案：{方案名}」，当前方案取 `session.schemas().first{active}`，只管当前方案。
- 一级页三张卡：
  - 当前方案卡：「我的词条」（共 N 条 · 搜索、删除、清空）、「添加词条」（手动加一个词和它的编码）、「词库统计」（系统词库的条目、码长、重码与字集覆盖）。
  - 命令短语卡：「命令短语」，副标题「打编码出固定文字：地址、常用回复、日期时间…」。
  - 备份卡：见 §2.2。
- 二级页路由名即标题：我的词条、添加词条、命令短语、词库统计。

### 1.7 「键盘布局」页（`keyboard`）

清单 section 顺序：键盘高度、边距、键位、编码与按键，其后追加两个代码入口。

**键盘高度**（`:2551`）：

| 标题 | 副标题 | 控件 | 键 | 默认 |
|---|---|---|---|---|
| 竖屏键盘高度 | 竖屏时每一行键的高度 | 滑块 40–72 dp，步长 2，带四行键预览 | `ui.android.row_height_portrait` | 60 |
| 横屏键盘高度 | 横屏时每一行键的高度 | 滑块 36–64 dp，步长 2 | `ui.android.row_height_landscape` | 44 |

**边距**（`:2581`）：

| 标题 | 副标题 | 控件 | 键 | 默认 |
|---|---|---|---|---|
| 底部留空 | 键盘离屏幕底部远一点，防止误触手势条 | 滑块 0–48 dp，步长 4 | `ui.android.keyboard_bottom_gap` | 0 |
| 导航条避让 | 键盘下方出现多余空白时，换一种避让方式 | 下拉：自动 / 手势导航不避让 / 完全不避让 / 垫满手势区 | `ui.android.nav_avoid` | auto |
| 左右留边 | 键盘两侧往中间收，适合大屏手机 | 滑块 0–32 dp，步长 2 | `ui.android.keyboard_side_gap` | 0 |
| 单手模式 | 键盘收窄靠向一侧，方便单手打字 | 下拉：关闭 / 右手 / 左手 | `ui.android.one_hand` | off |

导航条避让选项的值：`auto`、`gesture_none`、`none`、`gesture_full`。

**键位**（`:2642`）：

| 标题 | 副标题 | 控件 | 键 | 默认 |
|---|---|---|---|---|
| 「123」键先进哪一页 | 点「123」键时先打开的数字页 | 下拉：全键盘数字 / 九宫数字 | `ui.android.number_page` | pad9 |
| 字母页底行 | 逗号、句号和符号键的排法 | 下拉：逗句号键分开 / 数字符号键分开 / 数字符号键合并 | `ui.android.bottom_row` | split |
| 上滑 / 下滑符号方案 | 字母键上滑、下滑输入的内容 | 下拉：默认 / 中文书名号与引号 / 中文括号 / 下滑编辑（全选 / 剪切 / 复制 / 粘贴） | `ui.android.keymap_preset` | default |
| 空格上滑选第二候选 | 有编码时在空格键上滑，选第二候选 | 开关 | `ui.android.second_candidate_swipe` | false |
| 中英键上滑选第三候选 | 有编码时在中英键上滑，选第三候选 | 开关 | `ui.android.third_candidate_swipe` | false |

数字页选项值 `full` / `pad9`；底行选项值 `split` / `sym` / `merge`；符号方案对应 `assets/data/keymap_presets/{cn_marks,cn_brackets,edit_swipe_down}.toml`。

**编码与按键**（`:2711`）：

| 标题 | 副标题 | 控件 | 键 | 默认 |
|---|---|---|---|---|
| 嵌入编码 | 编码直接写进输入框，不单独占一行 | 开关 | `ui.android.inline_preedit` | false |
| 字母键显示上滑符号 | 字母键顶上用小字标出上滑能输入的内容 | 开关 | `ui.android.show_swipe_hints` | true |

页底代码区块：

| 区块标题 | 行 | 副标题 | 详情页 |
|---|---|---|---|
| 数字键盘 | 数字键盘符号 | 「数字框九宫格左列：{前 6 个符号} …」，清空后为「数字框九宫格左列：已清空」 | 见 §2.5，键 `ui.android.number_side_symbols`，默认 `+ - * / % = , : @ # ( )` |
| 自定义键位 | 自定义键位 | 「点选键盘上的键，改它的上滑 / 下滑 / 长按」或「已自定义 N 个键」 | 见 §2.5 |

### 1.8 「按键与手势」页（`keys`）

按键反馈（`:2734`）：

| 标题 | 副标题 | 控件 | 键 | 默认 |
|---|---|---|---|---|
| 按键振动 | （无） | 开关 | `ui.android.haptic` | true |
| 振动强度 | （无） | 滑块 5–100 %，步长 5，依赖「按键振动」 | `ui.android.haptic_strength` | 30 |
| 按键声音 | 按键时发出点按声 | 开关 | `ui.android.sound` | false |
| 按键气泡 | 点按时在手指上方显示放大的键 | 开关 | `ui.android.key_preview` | false |
| 长按速度 | 按住多久弹出符号、开始连续删除 | 下拉：快（200）/ 中（300）/ 慢（450）毫秒 | `ui.android.long_press_delay` | 300 |

手势（`:2794`）：

| 标题 | 副标题 | 控件 | 键 | 默认 |
|---|---|---|---|---|
| 空格左右滑动移光标 | 在空格键上左右滑，光标跟着移动 | 开关 | `ui.android.gesture_space_cursor` | true |
| 长按空格 | 按住空格键时做的事 | 下拉：不做什么 / 切换输入法 / 语音输入 | `ui.android.space_long_press` | none |
| 退格滑动删除 | 在退格键上滑动，一次删掉一段文字 | 开关 | `ui.android.gesture_backspace_select` | true |
| 字母键上滑/下滑出符号 | 在字母键上往上滑/下滑时，输入数字或符号 | 开关 | `ui.android.gesture_swipe_symbols` | true |

### 1.9 「工具栏与剪贴板」页（`toolbar`）

| 标题 | 副标题 | 控件 | 键 | 默认 |
|---|---|---|---|---|
| 复制后提示粘贴 | 复制新内容后，候选栏出现一条粘贴建议 | 开关 | `ui.android.clip_suggestion` | true |

### 1.10 「高级」页（`advanced`）

清单：

| 标题 | 副标题 | 控件 | 键 | 默认 |
|---|---|---|---|---|
| 显示实体键盘设置 | 显示只有外接键盘才用得上的设置项 | 开关 | `ui.android.show_hardware_options` | false |
| 输入法服务日志级别 | 日志记录的详细程度，排查问题时调高 | 下拉：关闭 / 错误 / 警告 / 信息 / 调试 / 跟踪 | `debug.log_level`（引擎） | |

代码区块「恢复默认」（`ResetSection.kt:35`）：三行，点后弹确认框，正文为「{副标题}。词库不受影响。」，按钮「恢复」。

| 行标题 | 副标题 | 行为 |
|---|---|---|
| 恢复键盘设置 | 键盘高度、振动与按键音、手势、工具栏等键盘侧设置回到出厂值 | 删 `keyboard.toml` 中所有 `ui.android.*`（`SettingsReset.resetKeyboard`），Toast「已恢复 N 项键盘设置，下次弹出键盘时生效」或「键盘设置已是出厂值」 |
| 恢复输入设置 | 输入页、外观、模糊音等全局输入设置回到出厂值；方案、扩展等共享数据不动 | `SettingsReset.resetEngine`（`SettingsReset.kt:38`）改写 `config.toml`，保留 `version`、`schema.*`、`extensions.*`，然后 `ReloadConfig`。Toast「已恢复 N 项输入设置」或「输入设置已是出厂值」 |
| 恢复所有方案设置 | 每个方案的设置回到方案默认；启用的方案、扩展词库保留 | `SchemesReset.resetAll`（`SchemesReset.kt:12`）逐方案 `applySchemeForm` 的 resets，再 `resetSchemaSettings`。Toast「已恢复 N 个方案的设置」或「各方案设置已是方案默认」 |

### 1.11 「数据同步」页

详见 §2.12。入口在首页，整页由 `SyncSection` 画，清单只登记入口。

### 1.12 「关于」页（`AboutSection`，`SettingsActivity.kt:1235`）

| 行 | 标题 | 副标题 | 动作 |
|---|---|---|---|
| 1 | 清风输入法 | 版本 {versionName} | 带 Logo，纯展示 |
| 2 | 隐私政策 | 数据只存本机，联网只有更新与同步 | 进二级页 |
| 3 | 检查更新 | 自动检查、更新通道（发现新版本时为「发现新版本 x」，强调色） | 进二级页 |
| 4 | 反馈问题 | 在 GitHub 提交问题或建议 | 浏览器打开 `https://github.com/huanfeng/WindInputAndroid/issues/new` |
| 5 | 诊断信息 | 导出日志，附在反馈里 | 弹对话框，见 §2.14 |
| 6 | 开源许可 ▾ / ▴ | 词库与程序库的来源和许可证 | 在本页展开，见 §2.16 |

---

## 2. 功能表

### 2.1 方案管理

| 功能 | 行为要点 | 实现位置 | 核心 API | 安卓特有依赖 |
|---|---|---|---|---|
| 方案列表、启用、排序 | 列表数据全来自核心，不在 K 侧写死。开关启用 / 停用，停用的方案也可进设置。英文方案和最后一个中文方案关不掉（`locked`，原因由核心给）。长按拖动排序，写入后 `ReloadConfig`。首次切到某方案时核心要编词库（约 5 秒），所以所有核心调用都在后台线程，超过 300ms 才显示「正在切换到「X」…」 | `SettingsActivity.kt:300`（`SchemaState`）、`:1029`、`:1149-1175`、`SchemeListUi.kt:89` | `installedSchemas()`、`schemas()`、`setSchemaEnabled`、`setSchemaOrder`、`runCommand(ReloadConfig/切换方案)` | 触觉反馈 |
| 方案详情 | 分组页，来源见 §1.2。第一屏显示类型、来源、版本、作者、描述、本方案预设 | `SchemeSettingsScreen.kt:79 / :132 / :177 / :314` | `schemaSettings(id)`、`schemeForm`、`applySchemeForm`、`setSchemaSetting` 等、`keypadSupported`、`shuangpinLayouts` | 无 |
| 导入方案（文件选择） | 设置页「高级 → 导入方案」走 SAF `OpenDocument`，选 `application/zip` 或 `application/octet-stream`。选中后复制到 `cacheDir/scheme-import/pkg-*.wpkg`，上限 128MB（`copyLimited`，流式、不信描述符长度），再 `schemePreview` | `SettingsActivity.kt:1108`、`SchemeImport.kt:177`（`SchemeImportController`，ViewModel） | `schemePreview(path)`、`schemeImport(path, replace)` | SAF；`cacheDir`；ViewModel |
| 导入方案（外部打开） | `SchemeImportActivity`（透明壳）接 VIEW 和 SEND：scheme `content`、`file`，MIME `application/zip`、`application/x-zip-compressed`、`application/octet-stream`，加 `pathPattern .*\.wpkg`（三条应对多点文件名）。`file://` 仅 debug 构建放行。导入进行中又来新文件会 Toast 提示忙 | `SchemeImportActivity.kt:23`、`AndroidManifest.xml` | 同上 | intent-filter 文件关联；`FLAG_DEBUGGABLE` 判断 |
| 导入预览与确认 | 对话框「导入方案」显示包标题、描述（可滚动）、包含方案、新增文件数、已存在同名文件数（默认跳过，可开「覆盖已存在的文件」）、将覆盖自带方案或自带资源的红字警告、缺少的资源、带配置片段的提示（本版本不应用）。会覆盖用户文件或遮住自带方案时再弹「确认覆盖」。完成对话框「导入完成」列出方案，未启用的有「立即启用」 | `SchemeImport.kt:385 / :426 / :452` | 同上，`setSchemaEnabled` | 无 |
| 全局互斥 | `SchemeBusy`：导入与删除共用，进行中禁止再开始。提示「正在进行另一个方案导入或删除，请稍候」 | `SchemeImport.kt:115` | | 无 |
| 复制方案设置 | 选组、选同类目标，一次性写覆盖层，与目标默认相同的项由核心删掉 | `SchemeCopy.kt:47`、`SchemeCopyDialog.kt` | `schemeForm`、`applySchemeForm` | 无 |
| 删除方案或恢复自带 | 用户层方案才有入口。被其它方案引用时核心保留文件并返回空，提示「仍被其它方案使用，未删除」。成功提示「已删除」或「已恢复自带版本」，可附「同时恢复了 N 个被遮住的自带文件」「N 个共享文件因被其它方案使用而保留」 | `SchemeImport.kt:508 / :554` | `schemeDelete(id)` | 无 |
| 重置方案设置 | 页面标题栏「恢复默认」或「高级 → 恢复所有方案设置」。发 `applySchemeForm` 的 resets 和 `resetSchemaSettings`；扩展词库开关不动 | `SchemeSettingsScreen.kt` 的 `resetScope`、`SchemesReset.kt:12` | 同上 | 无 |
| 在手机上隐藏 | 只写键盘配置，不动核心；当前正在用的方案不会被藏 | `SchemeListUi.kt:53 / :71`、`core/HiddenSchemas.kt` | 无 | 无 |

### 2.2 词库

| 功能 | 行为要点 | 位置 | 核心 API | 系统依赖 |
|---|---|---|---|---|
| 我的词条 | 搜索（防抖 250ms，输入「按编码或词搜索」）、分页（每次 50，「显示更多」，副标题「已显示 N / M 条」）。点一条露出「删除」。「数据 → 清空个人词」二次确认「清空个人词」，正文「「X」的个人词全部删除，不能恢复。」 | `DictSection.kt:85 / :337` | `userWords(schemaId, query, offset, limit)`、`userWordRemove`、`userWordsClear` | 无 |
| 添加词条 | 两个输入框「词」「编码（拼音可用空格分音节，如 ni hao）」；都要填，成功才清空，Toast「已添加「X」」 | `DictSection.kt` | `userWordAdd(schemaId, code, text)` | 无 |
| 词库导出 | SAF `CreateDocument("application/x-yaml")`，文件名 `<方案id>-yyyyMMdd-HHmmss.wdict.yaml`（`DictBackup.fileName`）。任何一步失败都删掉已建的文件（`DocumentsContract.deleteDocument`）。标题「导出词库」，副标题「存成文件，电脑版「词库 → 导入」也认」 | `DictSection.kt:254 / :277`、`DictBackup.kt` | `dictExport(schemaId)` | SAF；`ContentResolver` |
| 词库导入 | SAF `OpenDocument("*/*")`，上限 32MB（`readLimited`，不信描述符长度）。只合并，不提供覆盖。标题「导入词库」，副标题「合并电脑版或本机导出的词库文件，也认 Rime / 文本词表」。结果文案例如「已导入：个人词新增 3、更新 1；词频 120 条」；全空时「导入完成，没有新内容」；全被跳过时「没有导入任何词条：N 行认不出。文本词表每行写「编码<Tab>词」」 | `DictSection.kt:296`、`DictBackup.kt` | `dictImport(schemaId, content, replace=false)`，段键 `userWords/tempWords/freq/shadow` | SAF |
| 词库统计 | 当前方案的系统词库统计，核心返回 JSON 字符串，K 侧解析并格式化。区块依次为概览、各词库、码长分布、同码或重码、重码最多的编码、字集覆盖，重码 Top 默认折叠 5 组，按钮「重新统计」绕过缓存 | `DictStatsSection.kt:36`、`DictStatsFormat.kt` | `dictStats(schemaId, topN=20, refresh)` | 无 |
| 备份（系统） | `allowBackup=true`；备份规则排除剪贴板、出厂数据、缓存、日志、同步机密等，见 `res/xml/backup_rules.xml` 和 `data_extraction_rules.xml` | `AndroidManifest.xml` | 无 | Android Auto Backup |

### 2.3 命令短语

`PhrasesSection`（`PhrasesSection.kt:45`）：

- 区块依次为：添加短语（输入框「内容（如地址、常用回复）」「编码（打这个编码时出现在候选里）」，按钮「添加」）、搜索框「按编码或内容搜索」、「我的短语 · N 条」、「系统短语 · N 条」。
- 每行显示编码、预览（`phrase.preview`，例如模板展开后的日期）、模板原文（与预览不同时用小字附在下面）。
- 每行右侧有开关；用户短语点一下露出「删除」；系统短语只能开关。
- 「系统短语恢复默认」副标题「开关回到出厂设定（出厂关闭的仍关闭），自己加的不动」，弹确认框。
- 核心 API：`phrases()`、`phraseAdd`、`phraseRemove`、`phraseSetEnabled(code, text, enabled)`、`phrasesRestoreDefaults()`。后者返回 0 表示失败，提示「恢复失败，系统短语没有改动」。

### 2.4 联想与学习、提示 tooltip、Emoji 模块

| 功能 | 行为 | 位置 | 核心 API |
|---|---|---|---|
| 联想设置 | 见 §1.3 联想输入 | 清单 | 引擎 `mobile.association.*`、`input.association.max_count` |
| 联想学习清空 | 见 §1.3 | `AssocLearningSection.kt:28` | `assocHistoryCount()`、`assocHistoryClear()` |
| 长按候选提示（tooltip 分段） | 在「外观」页，区块标题「长按候选提示」，逐段开关。段名与顺序由核心给（同电脑版 `ui.tooltip.sections`）；隐藏「完整原文」和「调试」两段（`TooltipSectionsSection.kt:74`）；已有副标题：编码「这个词在码表方案里怎么打」、拼音「逐字读音」、拆字「五笔字根拆分（逐字）」、释义「注释库里的解释」、Unicode「逐字码位」。「拆字」出厂关闭 | `TooltipSectionsSection.kt:32` | `tooltipSections()`、`setTooltipSectionEnabled(label, on)` 后 `ReloadConfig` |
| Emoji 附加模块 | 见 §1.3 | `EmojiModulesSection.kt:28` | `emojiModules()`、`setEmojiModule(id, on)` |

### 2.5 快捷输入源、数字键盘符号、键位编辑

**快捷候选来源**（`QuickSourcesSection.kt:97`，详情页「快捷候选来源」）：

- 区块标题「关掉的来源不再出候选 · 顺序即优先级」。每行一个开关加右侧拖动手柄，抬手保存。
- 写入走 `core.setQuickMixMembers(list)` 后 `ReloadConfig`。读取走 `core.quickMixMembers()`，返回 `found`、`current`、`defaults`。找不到实例时显示「没有快捷输入」「配置里找不到快捷输入（quick_mix）实例，或输入法核心未就绪」。
- 界面行序以配置为准，缺的按声明序补位（显示为关）。写回时保留界面不认识的成员（`QuickSources.kt:28`）。

来源目录（`QuickSources.CATALOG`，`:28`）：

| id | 标题 | 说明 |
|---|---|---|
| `quick_input.calc` | 计算 | 算式求值，如 1+2*3、5^2、(1+2)/4 |
| `quick_input.number` | 数字 / 金额 | 中文数字、财务大写、千分位；算式结果也会转换 |
| `quick_input.date` | 日期 / 年月 | 如 2026.3.5 → 2026年3月5日；12.25 → 12月25日。只有一个点时数字候选在前，多打一个点（12.25.）使日期优先 |
| `quick_input.repeat` | 重复上次上屏 | 仅在刚进入、尚未输入时出现，空格即再上屏一次 |
| `$primary_pinyin` | 拼音 | 跟随主拼音方案（全拼/双拼） |
| `english` | 英文 | 英文词库候选 |
| `quick_input.history` | 快捷输入历史 | 按前缀补全以前在快捷输入里上屏过的文本，如 ${reset_time}、RESET_TIME。所打内容带符号或大写时，历史排在原文之前；回车仍上屏原文。出厂不启用 |
| `$rare_char` | 生僻字 | 用当前方案的编码打生僻字，只出单字。排在拼音之后时，同一个字会先被拼音取走；需要优先显示则前移 |

- 历史来源开着时多一张区块「快捷输入历史」，含「历史条数上限」（滑块 0–10000 条，步长 50，键 `schema.quick_input.history_max`；副标题「快捷输入历史最多保留的条数，超出后按「用得少、用得旧」自动清理。0 = 不限」）。
- 底部「恢复默认」，副标题为出厂来源列表，弹确认框。
- 入口行副标题为前 4 个开着的标题，超过 4 个写「等 N 项」，全关为「全部关闭」。

**数字键盘符号与九宫格标点**（`NumpadSymbolsSection.kt:83 SideSymbolsEditor`）：

- 区块「左列符号 · N 个」，每行有符号、删除图标、拖动手柄；「添加符号」（输入框「符号（最多 4 个字符）」，按钮「添加」，重复拒绝）；底部「恢复默认」。
- 数字键盘页对应 `ui.android.number_side_symbols`，默认 `+ - * / % = , : @ # ( )`。九宫格页（内嵌在方案设置的九宫格组）对应 `ui.android.t9.side_symbols`，默认 `，。？！、：；…～“”@`。
- 写入有后台锁，离开页面后排队的写入照常完成。

**自定义键位**（`KeymapEditorSection.kt:80`）：

- 只编辑字母层 `letters`。键盘缩略图点选一个键，退格键和占位键不可选。已自定义的键右上角有圆点。
- 每键可改「上滑」「下滑」（类型：不改 / 字符 / 文本 / 日期时间 / 短语 / 功能）和「长按气泡」。
  - 日期时间模板写法：`{date}`、`{date_cn}`、`{time}`、`{datetime}`、`{weekday}`。
  - 功能白名单：`select_all, cut, copy, paste, undo, redo, para_start, para_end, clipboard, symbol_page, punct_toggle, one_hand, candidate_2, candidate_3`。
  - 常用符号条：`《》〔〕「」『』·—…（）、`。
- 改动在内存，离开页面才原子写入 `mobile/keymap_editor.toml`（tmp 加 rename，`persist`，`:199`）；没有覆盖就删文件。手写的 `keymap.toml` 优先，显示「keymap.toml 里手写了这一项，优先于本页的设置」。
- 「全部恢复默认」确认框「本页自定义的 N 个键都回到出厂 / 预设。手写的 keymap.toml 不受影响。」
- 键位解析器 `KeymapParser` 在 `keyboard` 包，不在本范围。
- 状态提示 `KeymapStatusNote`（`KeymapStatusNote.kt`）：keymap.toml 版本过高或有被跳过的项时才显示。待确认：它只在 `SubScreen` 的 else 分支、且 section 名为「键位」时画，而「键盘布局」页不是二级入口页，所以疑似不可达。

### 2.6 几何（键高、边距等）

| 参数 | 位置 | 范围、默认 | 存储 |
|---|---|---|---|
| 竖屏、横屏键盘高度、底部留空、导航条避让、左右留边、单手模式 | 「键盘布局」页，见 §1.7 | 见 §1.7 | `keyboard.toml` |
| 键间距 / 行间距 / 键帽圆角 / 键面字号 | 「外观 → 键盘几何」（`GeometrySection.kt:47`） | 键间距 2–10 dp（步 0.2），行间距 2–16 dp（步 1），圆角 0–20 dp（步 1），字号 80%–130%（步 0.05）。出厂：键间距 5.4（半值 2.7），键帽高 51，行间距 9（行高 60 = 51 + 9），圆角 8，边距 3.4（`SkinGeometry`，`SkinRuntime.kt:86`） | `skin_prefs.toml` 的 `[geometry]`（`key_gap_h`、`row_gap`、`key_radius`、`label_scale`） |

- 几何页的区块标题「键盘几何」，内含按真实尺寸画的 Canvas 预览，随拖动实时变。
- 四个滑块的标题和副标题：键间距「左右两键之间的空隙」；行间距「上下两行之间的空隙；键盘总高度不变，键帽随之变矮或变高」；键帽圆角「0 是直角，越大越圆」；键面字号「按键上的字与角标一起放大缩小」。每个滑块被调过后旁边出现「恢复默认」。
- 页尾「全部恢复默认」，副标题「四项都回到出厂值」，弹确认框。
- 松手才写盘，Service 弹键盘时发现 `effectiveGeometry()` 变了就重建输入视图（`WindInputImeService.kt:546 / :605-612`）。
- 行间距固定后键帽高等于行高减间隙（不低于 36dp）；没固定时沿用旧推导「行高 − 键帽高」。

### 2.7 皮肤

见 §3。设置页入口在「外观 → 键盘皮肤」，列出内置和用户皮肤（单选）、「重新载入」。

### 2.8 统计

见 §1.5。核心 API：`statsSummary()`、`statsSummaryFor(device)`、`statsDaily` / `statsDailyFor(from,to,device)`（日期用 `LocalDate.toString()` 的 ISO 格式）、`statsDevices()`、`statsClear()`。设备名册走同步命令 `list_devices`，前提是存在 `localRoot/sync/settings.toml`。

### 2.9 同步

**同步命令桥**：核心经 `MobileSyncHandle`（UniFFI 句柄）暴露。K 侧只有 `command(op: String, argsJson: String): String`、`getSettings()`、`setSettings(json)`、`status()`、`syncIfDue(minIntervalSecs)`、`shutdown()`。所有同步逻辑在 Rust 核心，K 侧只是界面和命令序列（`SyncModel.kt` 是纯逻辑，翻译自桌面 `wind-setting/src/pages/sync`）。

使用到的 `command` op：`claim_device`、`clear_config`、`confirm_identity`、`confirm_mass_delete`、`create_key`、`export_key`、`export_link`、`import_key`、`import_link`、`inspect_link`、`join_group`、`leave_group`、`list_devices`、`login_callback`、`login_cancel`、`login_start`、`purge_device`、`refresh_usage`、`remove_device`、`rename_device`、`reset_remote`、`set_group_name`、`set_secret`、`sync_now`、`test_connection`。

**触发时机**（`core/SyncHub.kt:43`）：

- 键盘弹出时 `syncIfDue(context)`：没有 `sync/settings.toml` 就零开销返回；否则在后台线程调 `syncIfDue(intervalSecs)`，距上次满设置的间隔才同步。
- 打开同步页时 `pollLoop` 轮询 `status()`。
- 没有 WorkManager、AlarmManager、通知、前台服务（grep 确认）。

**存储后端**（`SyncModel.BackendKind`，`:568`）：

| type | 标题 | 说明 |
|---|---|---|
| `official` | 官方同步 | 用清风账号登录，空间由清风托管 |
| `webdav` | WebDAV | 坚果云、群晖、Nextcloud 等网盘或自建服务 |
| `s3` | S3 兼容存储 | Cloudflare R2、阿里云 OSS、腾讯云 COS、MinIO 等对象存储 |
| 未知 | 未知存储类型 | （需要更新版本），只读，只能重新配置或清除 |

- WebDAV 字段：「WebDAV 地址（如 https://dav.example.com/dav/）」「用户名」「密码（…）」。
- S3 字段：「Endpoint（如 https://s3.example.com）」「Bucket」「Region（如 auto，可留空）」「Access Key ID」「Secret（…）」「路径前缀（可留空）」，开关「Path-style 寻址」（MinIO 等自建服务通常要开）。
- 另有开关「不校验存储服务的 HTTPS 证书」，选中后红字警告（自签名证书）。
- 同步设置 JSON 字段：`enabled`、`interval_min`（默认 15，范围 1–1440）、`device_name`、`skip_cert_verify`、`content{learned, completion, stats, schemas, themes, extensions}`、`backend{…}`。

**页面结构**（`SyncSection.kt:181`）：

- 未配置：卡「服务器」含「开始配置」（副标题 `SyncModel.INTRO`：「用官方同步、WebDAV 或 S3 在多台设备间同步，数据先在本机加密」）和「从配置文本导入」（副标题「粘贴另一台设备复制的配置文本，存储与同步密钥一次填好」）。有残留配置时多一行「清除同步配置…」。
- 已配置，卡依次为：
  - 「服务器」：存储信息、「账号中心」（仅官方且为 https）、「重新配置…」；官方登录失效时「需要登录」加「重新登录」；「已用空间」加「刷新」「明细」；「同步密钥」（副标题「其他设备加入时要粘贴它；请离线保存」）；「导出配置文本」（副标题「其他设备导入后即可加入同步」）；「从配置文本导入」（副标题「换成另一台设备的存储与同步密钥」）；「清除同步配置…」（副标题「本机回到未配置；不动词库与远端数据」）。
  - 「状态」：开关「数据同步」（副标题「关闭后暂停同步，配置都保留」）；「同步状态」加按钮「立即同步」；「同步间隔」（弹框，说明「1 到 1440 分钟（24 小时）；本机有改动时会很快同步；学习数据最多每 30 分钟同步一次」）；按需出现「需要确认本机身份」（副标题「确认之前本机不会同步」）、错误行（出错、提示、同步已暂停及「确认删除…」）、冲突行（有 N 个冲突副本，另存为文件名含 .conflict- 的副本，需手动比对保留）。
  - 「本机」：「名称与设备号」「同步组」。
  - 「设备」：按组列设备，可「移除」，「刷新」，「已移除设备的数据：N 台」可清除。
  - 「同步内容」：开关「学习数据」（临时词、选词计数、联想历史）、「补全历史」（邮箱后缀、网址、快捷输入历史）、「打字统计」（本机统计上传、其他设备统计下载）、「方案」、「皮肤」。扩展没有 UI 开关，只在 JSON 里。
  - 「安全」：「重置远端」（副标题「清空远端全部同步数据并生成新的同步密钥，其他设备需要用新密钥重新加入」）。
- 子页（`SyncFlow` 枚举，`SyncModel.kt:1603`）：配置向导、从配置文本导入、导出配置文本、确认本机身份、名称与设备号、修改同步组、同步密钥、重置远端、清除已移除设备的数据、空间占用。
- 向导步骤（`WizStep`，`SyncModel.kt:1023`）：STORAGE → TEST（官方走 LOGIN）→ CONTENT / KEY → IDENTITY → DONE。标题带「n / 5」编号。
- 配置文本格式前缀 `windinput-sync#`，可选口令加密（口令至少 8 位，留空则不加密）。
- 重置远端需要输入确认词「重置远端」。

**官方同步登录与 OAuth**（`LoginBlock`，`SyncSection.kt:703`）：

- 三种方式：`app`（应用内授权）、`browser`、`device`（验证码）。授权页地址取自服务端，只允许 http 或 https。
- 应用内授权用 Custom Tabs，没有支持它的浏览器时退回 `ACTION_VIEW`（`openAuthPage`，`:768`）。
- 回跳地址 `com.windinput.ime:/oauth/callback`（`SyncModel.APP_REDIRECT`，`:339`）。`OAuthCallbackActivity`（`OAuthCallbackActivity.kt:85`，`singleTask`、`noHistory`、`excludeFromRecents`、`Theme.NoDisplay`）只按 scheme 过滤，自己核对 host 为空且 path 为 `/oauth/callback`。
- 回跳经 `OAuthCallbackGate` 门禁（只转交一次、会话仍存活）转 `command("login_callback", {url})`，之后重新拉起 `SettingsActivity`（`CLEAR_TOP | SINGLE_TOP`）。授权码不写日志。
- 验证码方式显示 `user_code`（等宽 26sp，「复制」按钮）和 `verification_uri`（https 才可点击）。失败时给「重试」，登录超时提示「登录已超时，请重试」。
- 同步只认已保存的账号，登录到另一个账号时提示「要换用其他账号，请先在同步页清除同步配置」。

**冲突**：核心处理，K 侧只展示冲突数（`conflicts`）和提示。冲突副本文件名含 `.conflict-`。大批量删除护栏：状态 `halted` 且错误含「为防误删已暂停」时给「确认删除…」，调 `confirm_mass_delete`。设备撞号提示「另一台设备在用本机的设备号」，可「给本机改号」。

### 2.10 更新检查

| 功能 | 行为要点 | 位置 |
|---|---|---|
| 手动检查 | 「关于 → 检查更新」页首行。GET `https://windinput.com/latest-android.json`（超时 8 秒，响应上限 64KB），不带输入内容和设备标识。状态文案：「查询官网上的最新版本」「正在检查…」「已是最新版本（x）」「发现新版本 x（测试版）（N MB），点击下载」「检查失败：{原因}」。发现新版本后点击把 APK 直链（仅 https）交给浏览器，不自己下载安装。失败原因：「网络不可用或被系统限制联网」「没有网络权限」「官网返回的内容无法识别，稍后再试」 | `UpdateSection.kt:29`、`UpdateCheck.kt:22 / :46` |
| JSON 格式 | `{version, apkUrl(https), size, releaseNotesUrl, beta{同结构}}`，顶层为最新正式版 | `UpdateCheck.parse` |
| 版本比较 | 按 semver：主.次.补丁，再比预发布段（数字段小于字母段，字母段字典序），`+构建` 忽略，解析不出来当作不更新 | `UpdateCheck.isNewer` |
| 自动检查 | 开关「自动检查更新」（ⓘ「打开设置页时联网查一次官网，24 小时内最多一次，发现新版本在首页提示。默认关闭；没打开时只有点「检查更新」才联网。」），键 `ui.android.update_auto_check`（默认 false）；上次检查时间 `ui.android.update_last_check`（Unix 秒）。进设置页 `LaunchedEffect` 里调 `UpdateAuto.runIfDue`，24 小时内最多一次，成败都记时间，时钟回拨也放行 | `UpdateAuto.kt:16 / :41`、`SettingsActivity.kt:418` |
| 更新通道 | 下拉「更新通道」：正式版 / 测试版，键 `ui.android.update_channel`（`stable` / `beta`）。没选过时，当前版本名带 `-` 则默认测试版 | `UpdateAuto.channel` |

更新页副标题一律短句，长说明进 ⓘ：「自动检查更新」和「更新通道」的 ⓘ 全文见 `UpdateSection.kt:29` 之后。

### 2.11 诊断与日志

- 入口「关于 → 诊断信息」弹对话框（`DiagnosticsDialog.kt:35`），两项：
  - 「诊断包」（副标题「版本、机型与日志，不含输入内容」，或「正在收集…」）：打成 `WindInput-diagnostics-{版本}-{时间戳}.zip`（`Diagnostics.buildZip`，`:133`），含 `README.txt`、`diagnostics.txt`、`logcat.txt`（INFO 及以上，最多 5000 行，不按 pid 过滤，测试台标签静音）、`logcat-crash.txt`、`crash.txt`。
  - 「完整日志」（副标题「含输入内容，仅发给信任的人」）：`buildFullZip`（`:156`），全级别 30000 行。日志级别不是调试及以上时，先弹确认框「先开启调试日志」（正文「当前日志级别不会记录输入内容。开启后需重启输入法（设置页会随之关闭），复现问题后再来导出。」，按钮「开启并重启」）。点确认后 `configSet("debug.log_level", "debug")` 并 `Process.killProcess`。已是调试级别则弹「导出完整日志」确认框（正文「日志里有你输入的文字，只发给信任的人。导出后建议把日志级别改回「警告」。」，按钮「导出」）。
- 导出的包放在 `cacheDir/diagnostics/`，每次导出先清掉旧包。经 `FileProvider`（authority `${applicationId}.fileprovider`）和 `ACTION_SEND` + `createChooser("导出诊断包")` 分享（`Diagnostics.shareZip`，`:185`）。
- 诊断内容包含：版本、Android 版本和 API、机型、ABI、键盘尺寸相关设置、核心日志级别、崩溃栈（`CrashLog`）、UI 诊断轨迹（`UiTrace`，含窗口和 insets 数值）。
- 其他模块可通过 `Diagnostics.registerExtraSection(title, provider)` 追加段（如触摸丢键统计）。
- 日志来源是 `ProcessBuilder("logcat", …)` 读本应用日志。
- 「反馈问题」用浏览器打开 issues 页，没有应用内日志查看页。
- 「高级 → 输入法服务日志级别」调 `debug.log_level`，重启输入法后生效。

### 2.12 隐私

- 页面 `PrivacySection`（`PrivacySection.kt:76`）的内容是 `PRIVACY_POLICY`（`:26`）列表，按区块标题逐段画成卡：联网、启用时的系统提示、数据只存本地、系统备份、权限用途、日志、删除数据。
- 页底「更多」卡：「官网隐私政策」，副标题为网址 `https://windinput.com/privacy`，用 `ACTION_VIEW` 打开。
- 文案要与代码事实一致，`PrivacyPolicyTest` 核对 AndroidManifest 权限。
- 正文提到的「分享诊断信息」「官网」「导出诊断压缩包」与当前关于页实际入口（「反馈问题」「诊断信息」）略有出入，移植时以实际入口为准（待确认是否要同步改文案）。

### 2.13 重置

见 §1.10。另有方案设置页和各页标题栏「恢复默认」。

### 2.14 许可

- `LicensesSection`（`LicensesSection.kt:63`）在关于页本页内展开（切换行标题为「开源许可 ▾」或「开源许可 ▴」）。
- 数据来自 `assets/licenses/notices.toml`，按 `group` 分卡，每条显示名称、用途、许可证、来源 URL。有全文的许可证（GPL-3.0、LGPL-3.0、Apache-2.0、MIT、MPL-2.0、ISC、Unicode-3.0、CC-BY-SA-4.0、CC-BY-4.0、BSD-3-Clause）点开显示全文，全文文件在 `assets/licenses/<id>.txt`。「公开标准」「未声明」没有全文。
- Rust 依赖清单是 `assets/licenses/rust-crates.txt`，单独一张卡按行列出。

### 2.15 测试打字页

- `TestPadActivity`（`TestPadActivity.kt:73`，exported，标题「试一试」，`windowSoftInputMode=stateVisible|adjustResize`）。
- 聊天界面样式：顶部场景分段，底部输入栏，发送后内容进上方气泡，空状态「在下面试打，点发送就像发一条消息」。
- 只有一个原生 `EditText`（保证自动化确定性）。场景（`scenes`，`:78`）：

| 分段 | 提示 | inputType、imeOptions |
|---|---|---|
| 普通 | 多行文本，回车换行 | `TYPE_CLASS_TEXT or FLAG_MULTI_LINE` |
| 搜索 | 回车键应显示「搜索」 | `TYPE_CLASS_TEXT`、`IME_ACTION_SEARCH` |
| 数字 | 应直接调起九宫格数字键盘 | `TYPE_CLASS_NUMBER` |
| 密码 | 可见密码：应强制英文直输、不学习 | `TYPE_TEXT_VARIATION_VISIBLE_PASSWORD`、`IME_ACTION_DONE` |
| 句子 | 英文句首应自动大写 | `FLAG_CAP_SENTENCES or FLAG_MULTI_LINE` |

- 横屏弹出键盘后可用高度不足 200dp 时，页签和说明自动让位。
- 测试台输入框的内容记进 logcat（标签 `WindTestPad`，供脚本读取），隐私页和诊断包都做了说明或排除。

---

## 3. 皮肤系统

### 3.1 文件与目录

| 内容 | 位置 |
|---|---|
| 内置皮肤 | `assets/data/skins/{graphite,mint,paper,sakura}.toml`，首次启动由 `AssetsInstaller` 拷到 `filesDir/data/skins/<id>.toml`，随 App 升级重放 |
| 用户皮肤 | `<userRoot>/mobile/skins/<id>/skin.toml`，`<id>` 须匹配 `^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$` |
| 选择与几何 | `<userRoot>/mobile/skin_prefs.toml`（`version = 1`、`active = "<id>"`，可选 `[geometry]`） |
| 默认皮肤 | id 固定 `default`，名称「清风·蓝（默认）」，不读文件，永远指向 `SkinRuntime.DEFAULT`，不会被同名用户皮肤覆盖 |

### 3.2 `skin.toml` 格式（`SkinParser.kt:53`）

```toml
version = 1               # 缺省按 1；高于 SUPPORTED_VERSION=1 整份忽略（tooNew），文件不改
[meta]
name = "显示名"            # 设置页列表显示；没写用 id
[colors]
background = { light = "#RRGGBB", dark = "#RRGGBB" }   # 也可单个字符串 "#RRGGBB" / "#RRGGBBAA"
key = "${surface}"        # 引用槽位，按当前深浅色解析
[geometry]
key_height = 51           # dp，下限 40
key_radius = 8            # dp，0 ~ key_height/2
key_gap_h = 5.4           # dp，下限 2；内部存一半
row_gap = 9               # dp，下限 2
edge_pad = 3.4            # dp，下限 0
```

颜色写法（`SkinParser.parseColor`，`:155`）：

- `#RRGGBB`：不透明。
- `#RRGGBBAA`：透明度在末尾，加载时转成 Android 的 ARGB Int。
- `{ light = "…", dark = "…" }`：缺哪边，那边用缺省。
- `${slot}` 引用：按当前深浅色解析；成环、引用不存在的槽位、写法不对，该槽位回退缺省并记警告。
- 未知槽位、未知段、未知几何键一律忽略，不告警。几何越界钳制并告警。
- 解析失败（TOML 语法错）整份回退默认并给原因，从不抛异常。

槽位（共 31 个）：

- 基础 15 个（缺省取内置默认皮肤的值）：`background`（键盘底色，键缝）、`surface`（列表行、面板内容区）、`key`、`keySpecial`、`keyPressed`、`text`、`hint`、`accent`、`onAccent`、`accentSoft`、`accentText`、`preedit`、`separator`、`icon`、`border`。
- 新增 13 个（缺省按回退链取现有槽位，`FALLBACK`，`SkinParser.kt:41`）：

| 槽位 | 缺省 |
|---|---|
| `keyText` | `text` |
| `keySpecialText` | `text` |
| `keyHint` | `hint` |
| `keyAccent` | `accent` |
| `barBackground` | `background` |
| `candidateText` | `text` |
| `candidateSelected` | `accentText` |
| `candidateComment` | `hint` |
| `popupBackground` | `key` |
| `popupBorder` | `border` |
| `popupText` | `text` |
| `popupSelected` | `accentSoft` |
| `panelBackground` | `surface` |

- 无回退、缺省为 0（不画）的 3 个：`keyBorder`（键面描边）、`keyShadow`（键面下沿投影，偏移固定 1dp）、`scrim`（背景图遮罩色）。

### 3.3 运行时应用

1. `SkinStore.activate()`（`SkinStore.kt:78`）按（id、文件修改时间、文件长度）缓存。没变就几乎零开销，变了重新解析并设置 `SkinRuntime.active`。Service 在 `onCreateInputView`（`WindInputImeService.kt:254`）和 `onStartInputView`（`:605`）各调一次，所以设置页换皮肤或手改文件后，下次弹键盘自动重建视图，无需重启。
2. 颜色：视图仍通过 `Palette.current` 取色（`Palette.kt`）。`Palette.resolve(context, mode)` 按设置 `ui.android.theme`（`system/light/dark`）选 `SkinRuntime.active.light` 或 `.dark`。「跟随系统」读系统全局配置 `Resources.getSystem()`，避免新装时 IME 服务拿到旧配置。
3. 几何：`effectiveGeometry() = skinStore.geometryAdjust().applyTo(SkinRuntime.active.geometry)`，注入 `KeyboardDimens.geometry`。键盘、符号页、编辑面板共用同一组参数。
4. 背景：`InputRootView` 只画 `SkinBackground.Solid(Palette.current.background).toDrawable()`（`InputRootView.kt:73`，`SkinBackground.kt:13`）。子视图仍各自刷实色。
5. 对比度：`SkinContrast`（`SkinContrast.kt:39`）只给警告，不阻塞加载、不自动修正。
   - 按 WCAG 相对亮度，半透明前景先合成到背景；阈值 3.0。
   - 检查 5 对：键面文字 `keyText`/`key`、功能键文字 `keySpecialText`/`keySpecial`、强调键文字 `onAccent`/`keyAccent`、候选文字 `candidateText`/`barBackground`、气泡文字 `popupText`/`popupBackground`。浅色、深色各检查一遍。
   - 警告文案格式：`浅色：键面文字 对比度 2.1:1，低于 3.0:1，可能难以辨认`。
6. 载入失败（缺文件、读不出、版本过高）：退回默认外观，`Activation.fellBack=true`。设置页「重新载入」后在列表下显示卡片「所选皮肤没能载入，键盘仍是默认外观。」加各条警告。
7. 背景图、渐变背景、`scope`/`fit`/`focus`/`dim`/`blur`、字体、键盘 `width_scale`/`align`、`.wskin` 包导入导出：设计文档（`docs/mobile-skin-design.md` 阶段 3、4）标为「Not Started」，代码里不存在。`scrim` 槽位只解析，没有使用点。

### 3.4 皮肤旋钮（`skin_prefs.toml [geometry]`）

范围见 §2.6。读写由 `SkinPrefsFile`（`SkinPrefs.kt:69`）负责：读任何问题退回默认不抛；写整份重生成，只含已知字段，选皮肤和调几何互不覆盖。

### 3.5 内置皮肤

| id | 名称 | 说明（浅色底 / 强调色） |
|---|---|---|
| `default` | 清风·蓝（默认） | 底 `#E0E3E9`，强调 `#2F6FEB`（深色底 `#12151C`，强调 `#3A74E2`）。不走文件，写在 `SkinRuntime.DEFAULT`（`SkinRuntime.kt:35`） |
| `graphite` | 石墨 | 中性灰，底 `#E4E4E6`，强调 `#4B5563` |
| `mint` | 薄荷 | 偏绿的冷色，底 `#DDE8E3`，强调 `#0D7F63` |
| `paper` | 纸质 | 暖米色，底 `#E8E1D3`，强调 `#9A5B13` |
| `sakura` | 樱粉 | 淡粉底，底 `#EADFE3`，强调 `#C2185B` |

四个内置皮肤都只写了 15 个基础槽位的浅深色值，没有 `[geometry]`，其余槽位走回退链。

### 3.6 设置页入口（外观页「键盘皮肤」，`SkinSection.kt:30`）

- 区块标题「键盘皮肤」。单选行（右侧打勾），标题为皮肤名，副标题为空（内置）或「自定义 · {id}」（用户皮肤）。
- 末行「重新载入」，副标题「手改过皮肤文件后点这里；也会列出皮肤的问题」。
- 点选皮肤即写 `skin_prefs.toml`，并立刻 `activate(force=true)` 取警告。
- 页内没有导入、删除、预览缩略图。

---

## 4. 对鸿蒙端的依赖标注与替代建议

我对鸿蒙 API 的了解有限，下列名称均需对照 HarmonyOS NEXT / API 12+ 文档核实。

### 4.1 明显依赖安卓或 Google 生态

| 安卓依赖 | 用途 | 可能的鸿蒙对应（待确认） |
|---|---|---|
| `Settings.ACTION_INPUT_METHOD_SETTINGS`、`InputMethodManager.showInputMethodPicker`、`enabledInputMethodList`、`Settings.Secure.DEFAULT_INPUT_METHOD` | 首页「启用 / 切换输入法」及状态判断 | `@ohos.inputMethod`（`getSetting()`、`showOptionalInputMethods`、`getCurrentInputMethod`、`listInputMethod`、`switchInputMethod`），或跳转系统「设置」输入法页的 Want |
| SAF：`ActivityResultContracts.OpenDocument / CreateDocument`、`ContentResolver`、`DocumentsContract.deleteDocument` | 词库导入导出、方案包导入 | `@ohos.file.picker` 的 `DocumentViewPicker`（`select` / `save`），再用 `@ohos.file.fs` 读写 URI |
| 文件关联 intent-filter（`.wpkg` 和 zip）、`ACTION_VIEW` / `ACTION_SEND` | 外部打开和分享来的方案包 | `module.json5` 的 `skills` 配置 uri 与 type，由 UIAbility 的 Want 接收；分享接收可用「分享」相关 Want，需核实 |
| `FileProvider` + `ACTION_SEND` + `createChooser` | 诊断包分享 | 系统分享（Share Kit，`@kit.ShareKit`）或 `systemShare`，待确认 |
| Custom Tabs（`androidx.browser`）与自定义 scheme 回跳 `com.windinput.ime:/oauth/callback`，加 `OAuthCallbackActivity` | 官方同步登录 | 应用内可用 `Web` 组件或系统浏览器 `openLink`；回跳靠自定义 scheme 或 App Linking，在 `module.json5` 声明 `skills.uris`，由接收 Ability 把 URL 转交核心。验证码设备流程（`device`）不依赖回跳，可作为兜底 |
| `HttpURLConnection` + `INTERNET` 权限 | 更新检查 | `@ohos.net.http`，权限 `ohos.permission.INTERNET` |
| `logcat` 子进程读取日志 | 诊断包 | 应用通常读不到 hilog，需要自己维护环形日志文件，再打包（待确认） |
| `Process.killProcess` | 开启调试日志后重启输入法 | `ApplicationContext.killAllProcesses()` 或提示用户手动重启（待确认） |
| `Build.MANUFACTURER / MODEL / VERSION`、`Settings.Global.DEVICE_NAME` | 诊断头、同步设备默认名 | `@ohos.deviceInfo`（`marketName`、`productModel`、`osFullName`） |
| 系统备份：`allowBackup`、`backup_rules.xml`、`data_extraction_rules.xml` | 设置与个人词库随换机迁移 | HarmonyOS 的备份恢复扩展能力（`BackupExtensionAbility`），待确认 |
| `VIBRATE` 权限与 `Vibrator` | 按键振动（该项在设置页，实现在键盘侧） | `@ohos.vibrator`，权限 `ohos.permission.VIBRATE` |
| 预测性返回（`enableOnBackInvokedCallback`、`PredictiveBackHandler`） | 设置页侧滑返回 | `Navigation` 的系统返回手势 |
| Jetpack Compose + miuix 控件 | 全部设置 UI | ArkUI（`List`、`ListItem`、`Toggle`、`Select`、`Slider`、`Navigation`、`TextInput`、`Dialog`），布局和过渡需重写 |
| `ComponentActivity` 路由状态保存（`rememberSaveable`） | 转屏和进程回收后恢复路由 | `Navigation` 的页面栈加 `AppStorage` / `PersistentStorage` |
| 剪贴板复制验证码（`copyLoginCode`） | 同步登录 | `@ohos.pasteboard` |
| `ViewModel`（`SchemeImportController`） | 导入流程跨转屏 | ArkUI `@State` 加 Ability 级状态 |
| `getExternalFilesDir` 作为 `userRoot`（用户能从文件管理器直接改） | 用户层配置与词库位置 | 应用沙箱目录（`context.filesDir`）不对用户开放；要保留「用户可直接编辑」需用户文件管理或公共目录，需另行设计（待确认） |

没有发现 Google Play Services、Firebase、Play 商店更新、WorkManager、通知、前台服务的依赖，也没有 `READ_EXTERNAL_STORAGE` 类权限。Manifest 里只有 `VIBRATE` 和 `INTERNET`。「Google 备份」只在隐私文案里出现。

### 4.2 可原样迁移的部分（与平台无关）

- 设置清单 `settings_manifest.toml` 的数据模型、依赖开关、二选一、hardware 项、`default`/`min`/`max`/`step`。
- 引擎配置读写协议（`configSet` + `ReloadConfig`）和方案表单协议（`schemeForm`、`applySchemeForm`）。
- 同步命令协议和 `SyncModel.kt` 里的纯逻辑（文案、步骤序列、状态机、校验）。
- 皮肤解析器 `SkinParser`、对比度 `SkinContrast`、`SkinPrefsFile`、`GeometryAdjust`，以及版本比较 `UpdateCheck.isNewer`、快捷来源列表逻辑 `QuickSources`、侧栏符号 `NumberSideSymbols`、键位编辑模型 `KeymapEdit`。

### 4.3 需要重新设计或待确认的点

- **语音输入**：「长按空格 → 语音输入」依赖系统里另装的语音输入法，该项在清单里但实现在键盘侧，鸿蒙端有无对应能力待确认。
- **导航条避让**（`ui.android.nav_avoid`）：针对安卓手势条机型差异，鸿蒙端是否需要待确认。
- **数据目录与用户可编辑**：见 4.1 最后一行。
- **字体和键盘窗口定位**：设计文档的阶段 3 内容（背景图等）安卓端未实现，鸿蒙端若要做需自行设计。

### 4.4 其他需要告知的事实

- 引擎项的默认值来自核心（`configDefaults()`），出厂配置见 `assets/data/config.toml`，本清单对引擎项没有逐项列默认值。键盘项（`source = android`）的默认值已逐项给出。
- 清单里 `type = "text"` 的项（共 11 个）在 `SettingsManifest.kt` 的类型注释里没有列出，但 `ItemRow` 和 `TextRow` 都支持。列表型配置在输入框里是空格分隔的一行。
- 设置页本身没有自带「搜索设置」功能。

---

关键文件（均在 `../WindInputAndroid/`）：

- `app/src/main/assets/data/settings_manifest.toml`
- `app/src/main/AndroidManifest.xml`
- `app/src/main/java/com/windinput/ime/settings/SettingsActivity.kt`
- `app/src/main/java/com/windinput/ime/settings/SettingsValues.kt`
- `app/src/main/java/com/windinput/ime/settings/SyncModel.kt`
- `app/src/main/java/com/windinput/ime/settings/SyncSection.kt`
- `app/src/main/java/com/windinput/ime/skin/`
- `app/src/main/java/com/windinput/ime/core/DataDirs.kt`
- `AGENTS.md`
