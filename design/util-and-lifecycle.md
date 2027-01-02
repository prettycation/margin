# util 与生命周期设计

本文档记录 abyss 扩展运行库（`util/`）的生命周期接入方式、版本兼容策略、内部状态文件以及编写约束。

## 脚本入口与版本声明

- `#Requires -Version 5.1` 写在直接执行的入口文件（`util/version/2/load.ps1`、测试运行器 `util/test/run.ps1`）；`util/_.ps1` 及被 dot-source 的 v2 模块不重复声明。v1 历史模块 `util/version/1/core.ps1` 保留原有 `#Requires`，随 v1 实现冻结不调整。
- 被 dot-source 的 util v2 模块（`util/version/2/**/*.ps1`）和被测试运行器加载的 `*.Tests.ps1` 不重复写 `#Requires`；版本约束在入口统一检查，避免重复解析和无意义噪音。

## 定位 Scoop 核心

文档和脚本不记录本机的 Scoop 绝对路径。需要查看或核对 Scoop 核心实现时，通过 `scoop` 命令动态定位：

- `scoop prefix scoop`：直接返回 Scoop 核心当前目录（例如 `<scoop_root>\apps\scoop\current`）
- `scoop config root_path`：返回 Scoop 根目录；核心路径为 `<root>\apps\scoop\current`
- 在清单/脚本运行环境中优先使用 Scoop 提供的变量与函数，不硬编码本机路径

## 变量作用域约定

- 兼容标记：v2 中仅用于兼容旧清单格式或旧数据布局的代码，在分支前统一加 `# [compat]` 注释，写明兼容原因与移除条件（不绑定具体版本号）；每次新增 util 主版本时检索 `[compat]`（如 `rg '\[compat\]' util/version/2`）逐项评估是否仍需要。当前标记位置：旧清单 `argument` 字符串形态（`lifecycle.ps1`）、Scoop 原生 persist 旧数据迁移（`link.ps1` 的 `Restore-AbyssLegacyPersistToLink` 与 `LegacyPersistPath`）
- 所有 abyss 在 hook 作用域中定义的变量统一使用 `__abgox_abyss` 前缀，避免污染外部流程或与用户/清单/Scoop 变量冲突：
  - 运行时上下文：`$__abgox_abyss`（包含 `isAdmin`、`isDevMode`、`statePath`、`knownFolders`、`uninstallActionLevel`）
  - 入口脚本临时变量：`$__abgox_abyss_util_version`、`$__abgox_abyss_util_state_path` 等
- 内部函数中的局部变量保持函数局部作用域，不泄漏到外部。
- Scoop 的每个钩子通过独立 `Invoke-Command` 作用域执行，`pre_uninstall` 与 `post_uninstall` 之间不共享普通变量，且 `$dir` 在 `post_uninstall` 前已被删除；因此卸载阶段需要用进程环境变量 `__abgox_abyss_util_version` 在 `pre_uninstall` → `post_uninstall` 之间传递 util 版本，并在 `post_uninstall` 中移除。

## 官网文档链接与本地化

- util 在自身仓库维护中英文消息，不依赖 `scoop-i18n`：`util/version/2/locale/en-US.json` 与 `util/version/2/locale/zh-CN.json`。
- 默认按 `$PSUICulture` 选择 locale：`zh*` 使用 `zh-CN`，其余使用 `en-US`；文档链接、运行输出、警告和错误消息遵循同一选择规则。
- 运行输出通过 `script:Get-AbyssMessage` 读取消息目录；目录使用语义 key 和命名占位符（如 `{app}`、`{path}`、`{url}`），不使用 `{0}` 顺序占位符。`-DocsPath` 会按同一 locale 追加文档链接行（英文 `Refer to: <url>`，中文 `参考: <url>`）。
- `Get-AbyssDocUrl` 与 `Get-AbyssMessage` 定义在 script 作用域，消息缓存也保存在 script 作用域；hook 作用域结束后才执行的 `show_notes` / `startmenu_shortcut` 仍可调用它们。
- util 所有运行时输出统一使用完整 cmdlet 调用（`Microsoft.PowerShell.Utility\Write-Host` / `Write-Output` / `Write-Warning`），主动绕过 `scoop-i18n` 对 `Write-Host` / `Write-Output` 的 hook，避免已本地化文案被二次匹配。
- 文档 URL 当前采用统一结构：功能文档使用 `https://abyss.abgox.com/docs/features/<name>`，错误提示使用 `https://abyss.abgox.com/docs/tips/<name>`。
- 中文使用根路径 `/docs/...`，其他语言使用语言前缀 `/en/docs/...`；生成时按 `$PSUICulture` 判断：`zh*` 使用中文路径，其他文化使用英文路径，与 `show_notes` 的语言选择规则一致。

## 代码组织

- `util/version/1/`：冻结的 v1 兼容实现，保持扁平结构，只用于旧安装应用的卸载/更新兼容。
- `util/version/2/internal/`：内部实现模块，不允许定义 `A-*` 公开函数。
- `util/version/2/locale/`：中英文消息目录，文件名为 locale 标识（`en-US.json`、`zh-CN.json`）。
- `util/version/2/api/`：公开 `A-*` API 包装，按领域拆分：
  - `lifecycle.ps1`：生命周期入口
  - `install.ps1`：安装方法
  - `uninstall.ps1`：卸载方法
  - `link.ps1`：Link 方法
  - `utility.ps1`：通用辅助方法
- `util/version/N/load.ps1` 加载同目录下的实现：`1/load.ps1` 加载 `util/version/1/*.ps1`；`2/load.ps1` 先加载 `internal` 模块，再加载 `api` 包装。
- 契约测试检查：`api/` 中只能定义文档列出的 `A-*` 函数；`internal/` 中不能定义 `A-*` 函数。

### util v2 执行模型

- 入口：`util/_.ps1` 根据安装状态文件选择 `util/version/N/load.ps1`；`pre_uninstall` / `post_uninstall` 通过进程环境变量传递版本，跨 hook 作用域保持同一 util 版本。
- 初始化：`version/2/load.ps1` 先加载 internal 模块（包括 `i18n.ps1`），再加载 api 包装；`var.ps1` 构建 `$__abgox_abyss` 运行时上下文。
- 生命周期：`version/2/api/lifecycle.ps1` 只做参数整理、错误输出和失败回滚；实际编排在 `version/2/internal/lifecycle.ps1`。
- 核心与文件系统：`version/2/internal/core.ps1` 负责字段读取、重命名链解析、路径/参数展开和文档链接；`version/2/internal/i18n.ps1` 负责 locale 选择、消息目录读取和命名占位符格式化；`version/2/internal/fs.ps1` 负责文件系统与链接原语。`version/2/internal/system.ps1` 与 `var.ps1` 负责管理员/开发者模式、卸载行为级别、搜索根和 `$__abgox_abyss` 运行时上下文。
- 状态：`version/2/internal/state.ps1` 负责递归 hashtable 转换、JSON 读写、重试和原子替换；所有模块通过 `Update-AbyssState` 合并写入。
- Link：`version/2/internal/link.ps1` 负责路径解析、共享持久化根、状态快照、metadata、引用计数、`--purge` 和卸载器重建路径清理。
- 安装/卸载：`version/2/internal/installer.ps1` 统一管理系统安装器、MSI/MSIX/字体和进程调用；`version/2/internal/process.ps1` 负责进程停止；`version/2/internal/env.ps1` 负责共享环境和 PATH 所有权。
- 更新：`version/2/internal/update.ps1` 负责 `update.hold` 的后台写入与等待。
- Scoop 覆盖：`version/2/internal/scoop.ps1` 提供 `startmenu_shortcut` / `show_notes` 的覆盖实现；它们只依赖 script 作用域持久存在的 util 辅助函数和 Scoop 调用环境。

## 函数命名约定

- **`A-` 前缀 = 清单公开 API**：只有以 `A-` 开头的函数允许在清单脚本中直接调用，属于稳定、面向清单作者的接口，并在 Schema/文档中作为可调用方法提供。
- **内部函数不加 `A-` 前缀**：使用 PowerShell 标准动词与 `Abyss` 名词前缀，例如：
  - `Read-AbyssState` / `Update-AbyssState`
  - `Resolve-AbyssRenamedTarget`
  - `Expand-AbyssSpecialPath`
  - `ConvertTo-AbyssRelativePath`
- 内部函数不属于清单兼容契约，可以在 util 版本内部调整实现。
- 需要覆盖 Scoop 核心同名函数时（如 `startmenu_shortcut` / `show_notes`）保留原函数名以完成覆盖，但这类函数不属于清单公开 API。
- `show_notes` 解析顶层标准 `notes` 中的 `<!-- abyss:zh -->` / `<!-- abyss:en -->` 双语段（中文在前），并根据系统 UI 文化选择语言；`abyss.command` 提供额外展示命令。
- Scoop 在 hook 作用域结束后才调用 `show_notes`，因此覆盖的 `script:show_notes` 只能依赖 script 作用域持久存在的 util 辅助函数（如 `script:Get-AbyssMessage`）以及 Scoop 调用环境提供的变量和函数，不能依赖 hook 局部作用域；`script:startmenu_shortcut` 同理。

## 四段固定生命周期脚本

所有清单保留四段固定脚本作为 Scoop 钩子入口；固定骨架由 Schema 锁定，复杂清单可在其中保留额外原始 PowerShell 行。默认顺序以 `A-Start-Install` / `A-Start-Uninstall` 开头；如清单需要前置守卫（例如禁止在应用自身内安装或卸载），允许把守卫行放在前两行引导之后、`A-Start-*` 之前。

```json
"pre_install": [
    "if (!$bucket) { $bucket = 'abyss' }",
    ". $bucketsdir\\$bucket\\util\\_.ps1",
    "A-Start-Install"
],
"post_install": [
    "if (!$bucket) { $bucket = 'abyss' }",
    ". $bucketsdir\\$bucket\\util\\_.ps1",
    "A-Complete-Install"
],
"pre_uninstall": [
    "if (!$bucket) { $bucket = 'abyss' }",
    ". $bucketsdir\\$bucket\\util\\_.ps1",
    "A-Start-Uninstall"
],
"post_uninstall": [
    "if (!$bucket) { $bucket = 'abyss' }",
    ". $bucketsdir\\$bucket\\util\\_.ps1",
    "A-Complete-Uninstall"
]
```

- 声明式字段的动作由这四个入口按统一顺序调度。
- 复杂清单可以直接在脚本中调用 `A-*` 方法，但必须显式传全部参数。
- PowerShell 命令和函数名大小写不敏感；Schema 检测 `A-*` 调用时使用大小写不敏感匹配（`(?i:...)`），避免小写调用绕过声明式冲突或位置校验。
- 生命周期数组元素是任意 PowerShell 行，允许出现重复的 `}`、空行等，因此不使用整数组 `uniqueItems`；固定入口语义上应各自只出现一次并位于约定位置，但 Draft-07 无法在任意长度数组上表达“恰好一次”或“最后一项”约束，当前由 Schema 检查存在性/已有固定位置规则，并由清单编写约定与检查脚本补充。
- 声明式字段与同一动作的手动调用互斥，Schema 禁止重复：`abyss.install` 与 `A-Install-*` / `A-Uninstall-*`，`abyss.uninstall.manual` 与 `A-Uninstall-*`，`abyss.uninstall.stop_process` 与卸载脚本中的 `A-Stop-Process`，`abyss.link` 与 `A-New-Link` / `A-Repair-Link` / `A-Remove-Link`（仍允许 `A-New-LinkFile` / `A-New-LinkDirectory` 处理特殊路径），`abyss.update.deny` 与 `A-Deny-Update`，`abyss.update.hold` 与 `A-Hold-App`。

## Scoop 核心生命周期顺序

根据 Scoop 核心 `lib/install.ps1`：

- 准备阶段：`prepare_app` 下载并解压到版本目录
- 安装阶段：
  1. `pre_install`
  2. Scoop 自身 `Invoke-Installer`（abyss 清单禁用标准 `installer` 字段）
  3. `link_current` / `link_app`（处理标准 `env_set`、`env_add_path`、shim、shortcuts、psmodule、`persist`）
  4. `post_install`
  5. `save_installed_manifest` / `save_install_info`（写入 `scoop-install.json`）
  6. `show_notes`
- 卸载阶段：
  1. `pre_uninstall`
  2. `block_running_app`
  3. Scoop 卸载器调用
  4. `unlink_app`
  5. 删除应用目录
  6. `post_uninstall`
- 更新阶段：先执行旧版本 `pre_uninstall` / `post_uninstall`，再执行新版本安装流程
- 更新时旧清单的 `pre_uninstall` 会提前读取 bucket 中的新清单，若新清单为 `pending` / `deprecated` / `renamed` / 架构 pending / `update.deny` 则直接拒绝，避免旧卸载器已经执行后才在新 `pre_install` 失败

对应设计影响：

- `install` 相关动作在 `pre_install` 阶段执行；`font` 在 `post_install` 阶段处理
- 卸载器执行时等待主进程及其派生的整个进程树结束，超时会终止整个进程树；后续断链和清理动作只在进程树全部退出后执行；安装器只等待安装器主进程，避免把安装器启动的常驻应用进程（如 WeaselServer）误判为安装未完成
- `link` 在 `pre_install` 自动建链、安装器执行后修复、`pre_uninstall` 断链
- `inno` / `app` 在调用卸载器前先断链，避免卸载器递归删除数据目录时跟随链接删除持久化数据；`msi` / `burn` / `msix` 先卸载再断链；`manual` 在断链前检查卸载结果
- 卸载器执行完成后，只有对应持久化目标仍存在且非空，或执行了 `--purge` 时，util 才会清理被卸载器重新创建为普通文件或目录的旧 Link 路径；不触碰持久化数据
- `stop_process`、`manual`、`deny` 位于 `pre_uninstall`，在 Scoop 检查进程占用之前执行
- `service` 在 `pre_uninstall` 阶段停止声明服务；实际卸载在卸载器执行后移除服务注册，更新时只停止并保留注册
- `cleanup` 只在实际卸载执行，更新时忽略；删除前检查其他已安装应用的 Link 路径/目标与 `cleanup` 声明，命中引用时跳过并警告，`--purge` 不绕过引用保护
- `update.hold` 不能同步写入安装记录（会被后续 `save_install_info` 覆盖），必须等待安装记录生成后合并写入

## util 版本兼容策略

- 已安装应用的安装目录中记录安装当时的 util 版本。
- 卸载/更新应用时，按记录版本加载 `util/version/N/load.ps1`。
- util 版本号按兼容性递增（`1`、`2`、`3`…），不按功能或发布号拆分为 `2.1`、`2.2`；没有破坏性变更时直接迭代当前版本的 `util/version/N/` 实现，只有出现破坏性变更时才新增版本。
- 发布新的 util 主版本前，将 bucket 中全部清单迁移到新格式；新安装始终加载最新 util 版本。
- 旧版本 `util/version/N/` 持续保留，用于已安装应用的卸载/更新。
- V1 卸载/更新生命周期负责旧数据与状态向 V2 对齐，并拆成两个阶段：`pre_uninstall` 阶段全局对齐状态标记，为已安装 V1 应用写入 V2 可读的 `@abgox.abyss.json`（`version: 1`），但不移动任何持久化目录或旧共享根，避免影响其他运行中的应用；当前应用自己的持久化数据迁移、旧共享目标迁移、旧快照/状态/元数据更新和旧共享根清理延迟到 `post_uninstall`（`A-Complete-Uninstall`），此时当前应用的进程检查已经完成，且旧链接已按卸载流程处理；数据迁移采用先复制到新共享根、再尝试删除旧路径的方式，旧路径删除失败（例如仍被占用）只输出警告并保留旧数据。V2 安装/卸载不包含旧格式兼容分支。
- 新版本 util 直接面向当前的声明式格式和显式参数规则。
- 新 util 只面向当前 Scoop 核心，不兼容旧 Scoop 的安装记录文件名或旧结构；旧安装的卸载由安装时记录的旧 util 版本处理。
- 安装失败（尚未生成 `scoop-install.json`）时，Scoop 的 `scoop uninstall` 只会清理版本目录，不会执行正常的 `pre_uninstall` / `post_uninstall` 与 `unlink_app` 阶段；失败回滚不能依赖正常卸载钩子，需要由 abyss 自身执行显式回滚（Link、共享环境变量、PATH、字体等副作用），并注意仅在当前失败尝试中撤销。

## 显式参数原则

- 新 util 非必要不提供隐式默认命令行参数，不根据字段自动增删参数。
- `install.argument` / `uninstall.argument` 省略即使用该 `method` 的默认静默参数；对象（`scope` / `append`）在默认参数之上修饰，数组完全替换默认参数；其他底层方法（`A-Install-*` / `A-Uninstall-*`）仍必须显式传全部参数。
- 直接调用 `A-Install-*` / `A-Uninstall-*` 等底层方法时，也必须显式传全部参数。
- Schema 补全、文档示例、代码片段承担编写便利性，而不是依赖隐式默认值。

## 内部状态文件

util 在应用版本目录 `$dir` 下使用单个结构化状态文件：

```text
$dir\@abgox.abyss.json
```

- 文件名使用 `@abgox.abyss` 命名风格，`.json` 表明格式。
- 根节点保留 `version` 字段（整数），用于 `util/_.ps1` 选择 util 版本。
- 状态分段：
  - `install`：安装器记录，包括 `method`、`installer`、`uninstaller`、`args`，以及 MSI 的 `product_code` / `product_name` / `product_version` / `manufacturer`。
  - `location`：解析后的外部安装目录绝对路径。
  - `links`：`files` / `directories` 中记录的 Link 路径与共享目标快照。
  - `env`：`paths` 中由 abyss 新增的 PATH 条目。
  - `font`：字体类型与注册字体名称（`type`、`names`）。
- 状态中的路径类数据（如 `links` 的源路径/目标路径、`env` 的 PATH 条目、`location` 解析结果）记录**安装时实际展开后的绝对路径**，用于精确执行卸载、修复和引用计数；未展开的原始声明保留在清单和历史 metadata 中。
- `util/_.ps1` 读取 `@abgox.abyss.json` 的 `version`，加载对应 `util/version/N/load.ps1`。
- 状态写入统一通过辅助函数：
  - 读-合并-写：只合并本次修改的分段，保留 `version`、其他分段及未知字段，禁止局部对象整体盲写覆盖
  - 同目录临时文件 + 原子替换，UTF-8 无 BOM，失败重试
  - 所有 `A-*` 函数禁止直接 `Set-Content` 状态文件
  - 当前生命周期内写入均在同一个 Scoop 安装进程中串行执行；`update.hold` 后台任务只写 Scoop 的安装记录，不写 abyss 状态文件；状态写入与读取带重试机制并使用同目录临时文件原子替换
- 状态文件随版本目录一起被 Scoop 清理，不需要额外卸载清理逻辑。

## 清单 JSON 格式

检查更新与清单维护工具已经自研并移除 Scoop `normalize_values` 依赖：

- 统一使用 PowerShell 标准 2 空格缩进、UTF-8 无 BOM
- 保留字段顺序与数组原样，不再拍平单元素数组、不再自动拆分多行字符串
- 清单写入统一使用 2 空格 formatter；checkver 写回时由 `ManifestJson` 按固定字段顺序排序，数组保持原样
- 字段本身允许单值简写时仍显式声明为 `string | string[]`；这由字段语义决定，而不是由全局拍平规则决定
- util v2 仍使用 `@(...)` 兼容单值；清单在 Scoop 运行时按标准 JSON 读取

## Scoop `NO_JUNCTION` 支持

Scoop 可在配置中关闭 `current` 目录（`NO_JUNCTION`）。设计上不得假设 `current` 一定存在：

- 应用状态文件位于每个版本目录的 `@abgox.abyss.json` 中；检查已安装应用状态时：
  - 未关闭 `current` 且 `current\@abgox.abyss.json` 存在时直接使用
  - 关闭 `current` 或 `current` 不存在时，回退到版本目录中最新安装记录对应的状态文件（按 Scoop 的 `scoop-install.json` 写入时间判断，避免误用旧版本目录）
- Link 共享引用检测、卸载清理等按应用扫描状态的操作必须使用上述统一逻辑。
- 生命周期钩子中的 `$dir` 可能是版本目录也可能是 `current`，两者物理指向同一版本目录；状态写入按 `$dir` 进行，不要求 `current` 存在。
- `update.hold` 在 `post_install` 后等待 `$dir\scoop-install.json` 出现，两种情况均适用。
- 单元测试需覆盖“存在 current”和“无 current、多版本目录”两种布局。

## 实现约定

- `update.hold`：等待 `$dir\scoop-install.json` 出现后合并写入 `hold: true`，保留原文件 `LastWriteTimeUtc`。
- `uninstall.manual`：只在 `scoop uninstall` 生效；`update` 时由 `update.deny` / `update.hold` 决定行为。
- `link` / `uninstall.cleanup` 路径校验后必须为绝对路径；`location` 目录不自动清理。
- `extra` 位于根目录，优先级和用途见 [`manifest-extensions.md`](./manifest-extensions.md#extra-约定)。
