# abyss 设计文档

本目录记录 abyss 的整体设计、核心特性和关键规范，供维护者、贡献者和 AI 快速了解仓库。正文统一使用中文；字段名、方法名、路径等代码标识保留原始英文写法。

## 仓库定位

abyss 是一个有明确设计主张的 Scoop bucket，在标准 Scoop 清单之上提供了一套扩展字段和运行库：

- 以 `Publisher.PackageIdentifier` 规范清单命名
- 用统一的 Link 机制管理 Windows 标准数据目录中的数据持久化
- 优先使用标准安装程序并允许应用安装到标准路径
- 通过保留的 `version` 特殊值控制清单状态
- 通过 `util/` 提供生命周期扩展、显式参数调用和安装状态管理
- 使用 Schema 约束字段与脚本结构，并通过自动化脚本维护索引

## 目录结构

| 路径 | 作用 |
|---|---|
| `bucket/` | 清单文件，按首字母 / Publisher 分层，文件名为 `Publisher.PackageIdentifier.json` |
| `extra/` | 每个应用对应的额外资源，扁平结构 `extra/<清单名>/` |
| `util/` | PowerShell 扩展运行库，由清单脚本加载 |
| `schema/` | 清单 JSON Schema 源结构、多语言文本与生成后的 Schema 文件 |
| `script/` | 按用途分类的维护脚本（`check/`、`manifest/`、`update/`、`ci/`、`setup/`、`mirror/`、`tools/`） |
| `bin/` | Scoop 官方维护脚本的兼容包装 |
| `design/` | 设计文档与规范（本目录） |
| `.github/` | Issue 模板与 CI 工作流 |

`extra/` 必须位于 `bucket/` 之外：Scoop 会递归扫描 `bucket/` 下的所有 `*.json` 为清单，默认数据中的 JSON 文件不能进入清单扫描范围。

Schema 源结构位于 `schema/src/scoop-manifest.schema.json`，语言文本位于 `schema/locale/<locale>.json`，通过 `schema/build.ps1` 生成 `schema/scoop-manifest.<locale>.schema.json`。当前提供 `zh-CN` 与 `en-US` 两个版本。

## 核心约定速览

- **应用内容目录**：普通应用内容统一位于 `$dir\app`。Schema 要求 `extract_to` 为 `app` 或 `app\...`、`bin` 路径以 `app\` 开头、`shortcuts` 目标以 `app\` 开头、`persist` 源路径以 `app\` 开头；util 的私有 Link、`manual: true` 检查和 Inno 卸载器查找等也按 `$dir\app` 处理。`abyss.location` 表示外部安装路径；`msix` / `font` 不使用该目录布局。
- **`extra/` 镜像的是持久化目标**：`persist` 镜像二元组第二项 target；`link` 镜像 Link 规则归一化后的相对路径。`$dir\app\...` 是应用源路径，不是 `extra/` 目录结构。
- **固定生命周期入口**：每个清单保留 `pre_install` / `post_install` / `pre_uninstall` / `post_uninstall` 四段固定骨架，入口加载 `util/_.ps1`；复杂清单在骨架内显式调用 `A-*` 公开 API。
- **声明优先与显式参数**：常用行为通过 `abyss` 字段和标准 Scoop 字段声明；安装/卸载参数不依赖隐式默认值；顶层禁止出现标准 `installer` / `uninstaller` 字段。
- **数据与状态分层**：`abyss.link` 共享数据位于 `$scoopdir\persist\@abgox.abyss`，目标记录位于 `@abgox.abyss.targets`；util 通过版本目录兼容旧安装，应用状态文件为 `$dir\@abgox.abyss.json`。
- **清单状态与格式**：`version` 保留值表达 `pending` / `deprecated` / `renamed` / `virtual`；架构不可用时通过 `architecture.<arch>` 的占位 URL/hash 表示 pending；标准 Scoop 字段在顶层，`abyss` 扩展统一收在 `abyss` 对象；`notes` 使用双语标记。

## 核心特性概览

1. **数据持久化**
   - `abyss.link`：管理 `$HOME`、`$env:APPDATA`、`$env:LOCALAPPDATA`、`$env:PROGRAMDATA` 等标准数据目录，统一映射到 `$scoopdir\persist\@abgox.abyss`；`$dir` 内路径作为私有 Link 例外映射到应用自己的 `persist`
   - Scoop 原生 `persist`：用于安装目录内数据；处理配置文件时硬链接可能有兼容性问题，可通过私有 Link 例外（同样的 `$persist_dir`，文件使用符号链接）让 abyss 管理
   - `extra/<app>/`：持久化默认数据种子及脚本自定义资源；`persist` 镜像第二项 target，`link` 镜像归一化后的相对路径
   - Link 目标历史记录与显式清理：`scoop uninstall --purge`

2. **应用安装方案**
   - `abyss.install`：声明安装方式（`app` / `inno` / `burn` / `msi` / `msix` / `font`）
   - 安装参数省略时使用该 `method` 的默认静默参数（`app` / `inno` 默认用户作用域，含 `/CurrentUser`）；对象（`scope: "machine"` / `append`）在默认参数之上修饰，数组完全自定义（替换默认参数）
   - 支持外部安装位置 `abyss.location` 和管理员权限声明 `abyss.admin`

3. **卸载与更新控制**
   - `abyss.uninstall`：卸载器、参数、进程终止、手动卸载、临时数据清理
   - `abyss.service`：声明关联的 Windows 服务；更新时停止，卸载时停止并移除
   - `abyss.update`：`deny` 拒绝 Scoop 更新，`hold` 安装后标记 hold

4. **清单状态控制**
   - 使用 `version` 保留值表达 `pending` / `deprecated` / `renamed` / `virtual` 状态
   - `nightly` 由 Scoop 核心处理
   - `scoop install` 输出中可直接看到清单状态

5. **环境变量与冲突关系**
   - `abyss.env.shared` / `abyss.env.path`
   - `abyss.conflict`：互斥清单列表，包含自身，便于同族复制
   - `abyss.renamed`：重命名提示、持久化迁移与重命名链

6. **展示信息**
   - 顶层 `notes`：使用 `<!-- abyss:zh -->` / `<!-- abyss:en -->` 分隔中文与英文双语提示，中文在前
   - `abyss.command`：安装完成后额外展示的命令列表

7. **自动更新与维护**
   - `script/checkver.ps1` 基于 `checkver` / `autoupdate` 检查并写回清单，使用 `{{ variable }}` 模板语法
   - 支持按架构占位 URL/hash 的 pending 状态、`-Commit` 自动按新增/更新提交
   - Linux 服务器可通过 `script/setup/checkver-linux.ps1` 配置定时任务，并生成 Markdown 运行报告

8. **清单编写约束**
   - 普通应用内容统一位于 `$dir\app`，Schema 对 `extract_to`、`bin`、`shortcuts`、`persist` 源路径强制 `app` 父目录
   - 标准 Scoop 字段保持在顶层；abyss 扩展统一放在 `abyss` 对象
   - 四段固定生命周期脚本保留；复杂清单可在脚本中显式调用 `A-*` 方法兜底
   - 字段通过 Schema 提供补全和校验
   - 环境变量使用标准大写写法（`$HOME`、`$env:APPDATA` 等）

## 文档索引

- [`manifest-extensions.md`](./manifest-extensions.md)：`abyss` 扩展字段、`notes` 双语语法与字段语义
- [`util-and-lifecycle.md`](./util-and-lifecycle.md)：生命周期脚本、util 版本兼容、内部状态文件、显式参数原则、JSON 数组拍平规则
- [`public-api.md`](./public-api.md)：面向清单脚本的公开 `A-*` API 契约与变更规则
- [`link-data-management.md`](./link-data-management.md)：Link 目标历史记录与 `--purge` 清理行为
- [`checkver-automation.md`](./checkver-automation.md)：checkver / autoupdate 自动化、Linux 定时任务与 Markdown 运行日志

## 设计原则摘要

- **标准优先**：Scoop 标准字段保持原位，abyss 扩展收拢到 `abyss` 对象。
- **声明式优先，脚本兜底**：常见动作声明化；无法声明化的应用特有逻辑保留在脚本中，显式调用 `A-*` 方法。
- **显式优先**：安装器路径、清理路径等在清单中显式声明；`argument` 省略即使用该方法默认静默参数（文档写明，`app` / `inno` 默认用户作用域），对象/数组显式覆盖，不依赖未文档化的默认行为。
- **单一事实来源**：状态由 `version` 保留值表达；清单不写 schema 版本字段。
- **util 版本兼容**：安装时记录 util 版本，卸载/更新时按记录加载对应 `util/version/N/load.ps1`；切换最新 util 版本前全量迁移清单。
- **稳定 JSON 格式**：清单统一使用 2 空格缩进、UTF-8 无 BOM，保留数组原样；`string | string[]` 仅用于字段本身允许单值简写的场景。
- **Schema 说明格式**：`markdownDescription` 使用标准 Markdown，示例统一使用 `### 示例` 与 2 空格 JSON 代码块，参考链接使用 `### 参考`；示例必须完整自洽，涉及安装/卸载时体现省略默认参数、对象修饰或数组自定义的实际写法，不暗示未文档化的默认行为。枚举字段提供 `markdownEnumDescriptions`，逐值解释差异。`defaultSnippets` 只保留有代表性的基础模板；只差一两个简单值的变体不重复堆叠，由用户修改模板中的字段值完成。`defaultSnippets` 的 `bodyText` 同样保持 2 空格缩进。
