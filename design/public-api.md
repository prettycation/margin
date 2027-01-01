# abyss 清单公开 API

本文件定义面向清单脚本的稳定公开 API。公开 API 一旦发布，在同一 util 主版本内不得随意修改名称、参数名、参数顺序、默认值、行为或错误语义；破坏性变更必须通过新的 util 版本承载。

## 约定

- 只有以 `A-` 开头的函数属于公开 API，允许在清单脚本中直接调用。
- 内部实现函数不带 `A-` 前缀（使用 `Verb-Abyss*` 命名），不属于清单兼容契约。
- 公开 API 参数使用 PascalCase；命名风格统一如下：
  - 参数数组：`-ArgumentList`
  - 超时时间（秒）：`-TimeoutSec`
  - 路径集合：`-Paths` / `-LinkPaths`
  - 路径：`-Path`
  - 单个资源名使用语义明确的名称（如 `-PackageFamilyName` / `-ProductCode`）
- 需要参数时显式传递，不依赖隐式默认参数数组。
- 查询类 API 使用 `Get` 命名，只读、无副作用；未命中返回 `$null`。
- 操作类 API 对不存在或空的输入安全返回；真正执行失败时抛出包含资源信息的异常。
- 公开 API 源码位于 `util/version/2/api/`；内部实现位于 `util/version/2/internal/`。`util/version/2/api/` 中只能定义本文档列出的公开函数。
- 公开 API 的参数名、默认值和行为由 `util/test/publicApi.Tests.ps1` 做契约保护，同时检查 api/internal 目录边界。

## 生命周期入口

无参数：

- `A-Start-Install`
- `A-Complete-Install`
- `A-Start-Uninstall`
- `A-Complete-Uninstall`

## 安装方法

- `A-Install-App`
  - `-Installer` `string`
  - `-Uninstaller` `string`
  - `-ArgumentList` `string[]`
  - `-TimeoutSec` `int`，默认 `600`
- `A-Install-Inno`
  - `-Installer` `string`
  - `-Uninstaller` `string`
  - `-ArgumentList` `string[]`
  - `-TimeoutSec` `int`，默认 `600`
- `A-Install-Burn`
  - `-Installer` `string`
  - `-ArgumentList` `string[]`
  - `-TimeoutSec` `int`，默认 `600`
- `A-Install-Msi`
  - `-Installer` `string`
  - `-ArgumentList` `string[]`
  - `-TimeoutSec` `int`，默认 `600`
- `A-Install-MsixPackage`
  - `-PackageFamilyName` `string`
  - `-Installer` `string`
- `A-Install-Font`
  - `-FontType` `string`（`ttf` / `otf` / `ttc`）

## 卸载方法

- `A-Uninstall-App`
  - `-Uninstaller` `string`
  - `-ArgumentList` `string[]`
  - `-TimeoutSec` `int`，默认 `600`
- `A-Uninstall-Inno`
  - `-Uninstaller` `string`
  - `-ArgumentList` `string[]`
  - `-TimeoutSec` `int`，默认 `600`
- `A-Uninstall-Burn`
  - `-Uninstaller` `string`
  - `-ArgumentList` `string[]`
  - `-TimeoutSec` `int`，默认 `600`
- `A-Uninstall-Msi`
  - `-ProductCode` `string`
  - `-ArgumentList` `string[]`
  - `-TimeoutSec` `int`，默认 `600`
- `A-Uninstall-MsixPackage`
  - `-PackageFamilyName` `string`
- `A-Uninstall-Font`（无参数）
- `A-Uninstall-Manually`
  - `-Paths` `string[]`

## Link 方法

- `A-New-Link`（无参数，读取 `abyss.link`）
- `A-Repair-Link`（无参数）
- `A-Remove-Link`（无参数）
- `A-New-LinkFile`
  - `-LinkPaths` `string[]`
- `A-New-LinkDirectory`
  - `-LinkPaths` `string[]`
- `A-New-LinkFile` / `A-New-LinkDirectory` 的目标自动计算：`$dir` 内路径映射到应用私有 `$persist_dir`，其余路径按共享持久化根映射；不接受自定义目标，并同样支持 `extra/<app>/` 默认种子。其中 `$dir` 路径是私有 Link 例外：借鉴 Scoop `persist` 的数据位置和生命周期语义，但由 abyss 管理链接（文件 SymbolicLink、目录 Junction），用于官方 `persist` 存在兼容性问题且不符合 `abyss.link` 规则的场景。

## 辅助方法

- `A-Ensure-Directory`
  - `-Path` `string`，默认 `$persist_dir`
- `A-New-File`
  - `-Path` `string`
  - `-Content` `array`
  - `-Encoding` `string`，默认 `utf8`
- `A-Stop-Process`
  - `-Extra` `string[]`
  - `-TimeoutSec` `int`，默认 `5`
- `A-Get-UninstallEntry`
  - `-DisplayNamePattern` `string`，必填，大小写不敏感的显示名正则
  - `-RequiredProperties` `string[]`，可选；仅返回这些属性均非空的首个卸载项
  - 只读查询；依次搜索 HKLM 32-bit、HKLM 64-bit、HKCU 卸载项，未命中返回 `$null`
- `A-Hold-App`（无参数）
- `A-Deny-Update`（无参数）

## 内部函数示例

禁止在清单脚本中调用：

- `Exit-Abyss`
- `Read-AbyssState` / `Write-AbyssState` / `Update-AbyssState`
- `Resolve-AbyssRenamedTarget`
- `Set-AbyssSharedEnv` / `Add-AbyssPath` / `Stop-AbyssProcess` / `Stop-AbyssService` / `Remove-AbyssService`
- 其他非 `A-` 前缀函数

## 变更规则

- 新增公开 API：需同步更新本文件、Schema 片段和契约测试。
- 修改公开 API 名称/参数/默认值/行为：仅允许在新 util 主版本中进行。
- 旧 util 版本文件保持不删除，确保旧安装应用的卸载行为稳定。
