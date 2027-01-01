# checkver / autoupdate 自动化

本文档记录 abyss 当前自动更新与服务器维护流程的设计和实现边界。

## 入口与核心实现

- 入口：`script/checkver.ps1`（PowerShell 7.7+）
- 运行时加载：`script/update/load.ps1` 在进程内编译 `script/update/src/**/*.cs`
- 核心分层：
  - `Sources/`：Git（GitHub / GitLab / Gitee / AtomGit / Codeberg）、HTTP、WinGet、PowerShell Gallery、Installer、Script 来源
  - `Extract/`：JSONPath、XPath、正则提取与选择器、变量解析
  - `Update/`：manifest 写回、模板渲染、hash 解析、架构 pending 占位处理
  - `Core/`：JSON 模型与格式化、模板引擎、版本比较、诊断异常
  - `Net/`：HTTP 请求、限流处理和 token 读取
- 清单写入统一由 `script/update/src/Core/Json/ManifestJson.cs` 按固定字段顺序排序，并使用 2 空格、UTF-8 无 BOM 输出；`PrettyJsonWriter.cs` 提供基础 JSON 格式化。

## checkver / autoupdate 声明

- `checkver` 使用 `source`、`extract`、`select`、`assets`、`variables` 等字段，不再使用旧版扁平字段。
- `autoupdate` 使用 `{{ variable }}` 模板语法；不维护 legacy 兼容层。
- `extract` 可省略：Git Release / Tag、WinGet、PowerShell Gallery、Installer 等直接版本来源会直接使用来源版本或 tag 并做版本规范化（去首尾空白，去除紧跟数字和点的 `v` / `V` 前缀）；HTTP / Script 文档文本来源默认使用 `(?:[vV]\.?)?([\w.+\-]+\d[\w.+\-]*)` 扫描候选版本。tag 带其他前后缀时仍需显式配置 `extract`。默认提取还要求结果只包含版本号允许字符（字母、数字、`_`、`.`、`+`、`-`）且是可解析的数字版本；所有提取结果都会校验版本号字符限制，与 Scoop 的版本字符约束一致。文档来源显式声明的 `extract.regex` 与默认文档正则完全相同时，Schema 会通过 `deprecationMessage` 给出警告，提示可以省略。
- `autoupdate` 渲染出的 `url` 会按清单的 `abyss.install.method` 自动补全下载文件名后缀：`msi` 直接安装补 `#/dl.msi_`，`app` / `inno` / `burn` 缺 `.exe` 时补 `#/dl.exe`；从压缩包或 MSI 提取内容时不自动补后缀。URL 已包含显式 `#/...` 文件名片段时保持作者写法不变。
- `autoupdate` 的 `url` 模板中 `{{ version }}` 前可以写、也可以省略 `v`，之后可以写、也可以省略 `.0`；已知实际 URL 的写法时建议显式保留以直接命中。解析 URL 时先请求渲染结果；仅在返回 `404` / `410` 时，才会围绕模板中的 `{{ version }}` 占位符依次尝试 `v` / `.0` 单一切换及两者组合（最多 4 个候选，只有最后命中时才下载文件计算 hash）；只对占位符紧邻的 `v` / `.0` 生效，不修改 `git.releaseBase` 等其他路径段；成功后使用实际命中的 URL 作为清单 `url` 并基于它计算 hash。URL 数组会按项独立回退。
- `autoupdate` 不允许再写 `hash` 字段，hash 由下载器或来源数据自动计算/读取。
- 自动计算 hash 前会校验下载内容：空文件、HTML 错误页以及扩展名对应的归档文件头不匹配时直接失败，不会把错误页面当成文件哈希写入清单。
- HTTP 错误信息不包含 HTML 错误页正文；所有架构都不可用时，错误按失败原因汇总架构名、资源 URL 与状态码，相同失败原因不会重复输出。
- 常见模板变量包括：
  - 版本变量：`version`、`version.major`、`version.minor` 等
  - Git：`git.releaseBase`、`git.tag`、`git.sha`、`git.shortSha`
  - WinGet：`winget.url`（按当前清单架构自动选择：`64bit` → `x64` / `x86` / `neutral`，`arm64` → `arm64` / `neutral`）；WinGet 来源通过 `source.scope` 选择 `machine` 或 `user`，省略时默认 `machine`
  - 资产选择：`assets.<id>.url/name/hash`
  - PowerShell Gallery：`psgallery.name/version/url`
- `git.releaseBase` 不带尾部斜杠，模板中写成 `{{ git.releaseBase }}/filename`。
- `psgallery.url` 由 `psmodule.name` 与版本集中计算。

## 架构 pending 与占位状态

- 新架构 URL/hash 如果仍是 RFC 2606 占位符，表示该架构在本次更新中暂不可用。
- `AutoUpdateEngine.ApplyArchitectureAsync` 会保留仍不可用的架构并标记 warning；当至少有一个 active 架构时，全占位架构才按 pending 语义处理。
- 所有架构都不可用时，本次更新报错，不写入新版本。
- 只有当前清单不是全占位模板时，才把占位架构视为 pending；新 `0.0.0` 清单首次更新不会产生 `restored` 警告。
- 安装/更新时如果当前架构为 pending，由 util 给出提示并尝试从 Git 历史查找最后支持该架构的版本（依赖 `scoop config use_git_history true`）。

## 运行与提交

常用命令：

```powershell
.\script\checkver.ps1 -Update -Commit
.\script\checkver.ps1 -App abgox.PSCompletions -Update -Commit
.\script\checkver.ps1 -App abgox.PSCompletions -Commit
```

- `-Update` 写回有更新的清单；`-ForceUpdate` 强制重新写回。
- `-SkipUpdated` 跳过已是最新版本的输出。
- `-Commit` 仅在清单有实际改动时提交：
  - 文件历史上从未存在过：`<App>: Add version <version>`
  - 文件历史上已存在：`<App>: Update to version <version>`
  - 提交只包含对应清单路径，不把其他工作区改动带入
  - 支持 git 和 jj；在 jj colocated 仓库优先使用 jj
- 即使版本相同，只要当前文件有未提交改动，`-Commit` 也会尝试提交，而不是只看版本号是否变化。

## 运行报告与日志

- `-LogDir <dir>` 启用 Markdown 运行报告；`-LogRetentionHours` 默认 `24`。
- 每次运行生成：
  - `checkver-YYYY-MM-DD_HH-mm-ss.md`：完整报告
  - `latest.md`：最近一次报告
  - `index.md`：追加式运行索引
- 报告包含：
  - 运行信息、耗时、Git 起点/终点
  - 统计：扫描、检查、更新、新增、仅提交、pending 恢复、可用更新未应用、保持最新、跳过、警告、错误
  - 错误分级：
    - `P1` 立即修复：清单配置、版本提取或更新资源明确失败
    - `P2` 先确认上游：上游来源不存在或下载内容异常，先确认迁移/废弃再处理
    - `P3` 暂不修复：网络、超时、限流或上游临时限制，等待后续重试
    - `P4` 待复现：旧日志信息不足或未知错误
  - 错误清单表：应用、阶段（`manifest` / `checkver` / `update` / `commit`）、当前版本、问题类型、清洗后的关键信息
  - 变更表：应用、动作、旧/新版本、备注
  - 警告表：应用、阶段、警告
  - 完整错误信息折叠在报告末尾，保留原始错误内容以便排查
  - 错误摘要会清理 PowerShell `GetResult` 调用包装和 HTML 响应正文，避免报告被大段页面内容撑开
- 过期报告按 UTC 修改时间清理，并同步移除 `index.md` 中对应行；`latest.md` 和当前报告保留。
- 报告不写入仓库，不改变现有 manifest 提交流程。

## Linux 服务器自动更新

- 入口：`script/setup/checkver-linux.ps1`
- 默认目录结构：
  - `<repo>-env/tmp`
  - `<repo>-env/logs`
  - `<repo>-env/index`
- 默认写入 `/etc/scoop-abyss.env`（权限 600）与 `/usr/local/bin/abyss-checkver.sh`
- 支持平台 token：`GITHUB_TOKEN`、`GITLAB_TOKEN`、`GITEE_TOKEN`、`ATOMGIT_TOKEN`、`CODEBERG_TOKEN`
- `-InstallTimer` 安装 `abyss-checkver.timer`，默认每 2 小时运行一次
- runner 每次执行：
  - 拉取并重置 `main`
  - 运行 `script/checkver.ps1 -Update -SkipUpdated -Commit -LogDir <logs>`
  - 推送 checkver 生成的逐清单提交
  - 更新 `index` 分支
- `-Test` 只做 smoke test（`abgox.PSCompletions -SkipUpdated`），不写正式运行日志。
- 报告位置：`<EnvRoot>/logs/latest.md`、`index.md` 以及当天 24 小时内的历史报告。

## 验证入口

- 核心单测：`script/update/tests/run-tests.ps1`
- 清单 Schema 校验：`script/check/check-schema.ps1 -All`
- Linux setup 的 runner 生成后可使用 `bash -n` 做 shell 语法检查
