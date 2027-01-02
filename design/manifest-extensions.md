# `abyss` 扩展字段规范

本文档记录清单中 `abyss` 扩展对象的最终字段设计。标准 Scoop 字段（如 `persist`、`env_set`、`env_add_path`、`depends`、`suggest`、`bin`、`shortcuts`、`notes`、`checkver`、`autoupdate`）仍保持在顶层，不放进 `abyss`。`notes` 通过双语数组语法同时承载中文和英文提示；`command` 等 abyss 自定义字段统一收在 `abyss` 中。

## 通用约定

- 扩展字段统一放在顶层 `abyss` 对象中；对象及其子对象不允许未知字段。
- 字段名使用 snake_case。
- 不使用的字段直接省略，不写 `false`、空字符串或空数组。
- 环境变量统一使用标准大写写法：`$HOME`、`$env:APPDATA`、`$env:LOCALAPPDATA`、`$env:PROGRAMDATA`、`$env:PROGRAMFILES`、`${env:PROGRAMFILES(X86)}`、`$env:TEMP`、`$env:USERPROFILE` 等。
- Scoop/清单变量保持小写：`$dir`、`$persist_dir`、`$scoopdir`、`$app`、`$version`、`$architecture`、`$bucket`、`$global` 等。
- 语义为字符串数组的字段统一允许 `string | string[]`，因为 Scoop JSON 归一化会把单元素数组拍平成字符串。util 内部使用 `@(...)` 归一化。
- Schema 要求单元素使用字符串、多元素使用数组；模板与补全统一按此规则生成，避免同一字段出现两种写法。
- 唯一例外：`abyss.install.argument` / `abyss.uninstall.argument` 不接受字符串形态，数组形态允许 1 项（表示完全自定义参数）；字符串仅用于兼容已安装的旧清单（按旧格式字面单参数处理）。
- 清单不写 schema 版本字段；第一版格式即隐式基线。
- Schema 校验提示统一使用简短中文：占位字段用“请修改…”，缺失/非法/互斥等直接陈述约束，不使用英文整句或模糊指代“它”。
- 安装目录约定：普通应用内容统一位于 `$dir\app`。Schema 要求 `extract_to` 为 `app` 或 `app\...`、`bin` 路径以 `app\` 开头、`shortcuts` 目标以 `app\` 开头、`persist` 源路径以 `app\` 开头；`abyss.location` 表示外部安装路径，`msix` / `font` 不使用该目录布局。
- 字段顺序（由 checkver 写入时的 `ManifestJson` 统一维护，Schema 属性顺序同步）：
  - 顶层：基本信息（`##`、`version`、`description`、`homepage`、`license`、`notes`）→ 依赖与下载（`depends`、`suggest`、`url`、`hash`、`architecture`、`extract_dir`、`extract_to`）→ 标准运行字段（`env_set`、`env_add_path`、`bin`、`shortcuts`、`psmodule`、`persist`）→ `abyss` → 生命周期脚本 → 更新配置（`checkver`、`autoupdate`）
  - `abyss` 内：`command`、`renamed`、`deprecated`、`conflict`、`admin`、`location`、`link`、`service`、`env`、`install`、`uninstall`、`update`
  - 该顺序按“作者声明字段的阅读顺序”排列：先展示信息与清单元数据，再权限/位置/数据/环境，然后是生命周期行为，最后脚本与自动更新配置。
- 由 `ManifestJson` 排序时，固定字段对象按 Schema 属性顺序递归排序；自由键值映射（`env_set`、`suggest`、`checkver.assets` / `checkver.variables` 的键、`abyss.env.shared` 的键、`checkver.source.headers`）保持作者原始键顺序。
- 自由键值映射中的对象值若具有固定字段结构（资产 `{ name, url }`、变量定义、共享变量 `{ value, owner }`、`transforms[]` 项），其字段仍按 Schema 属性顺序排序；数组元素本身保持原顺序。

## `abyss.admin`

```json
"abyss": {
    "admin": true
}
```

- 类型：`boolean`，只允许 `true`；省略表示不需要管理员权限。
- 语义：安装、更新、卸载都需要管理员权限；不区分阶段。
- 纯权限声明：不影响任何安装/卸载参数；参数由 `abyss.install` / `abyss.uninstall` 显式声明。

## `abyss.location`

```json
"abyss": {
    "location": "$env:PROGRAMFILES\\Git"
}
```

- 类型：`string`。
- 应用的外部安装位置；用于安装到标准目录、安装器无法指定目录、或 `virtual` 清单的假定安装位置。
- 允许的标准根目录：`$env:PROGRAMFILES`、`${env:PROGRAMFILES(X86)}`、`$env:PROGRAMDATA`、`$env:APPDATA`、`$env:LOCALAPPDATA`。
- 不允许 `$HOME`、`$dir`、`$scoopdir`、绝对盘符路径；禁止尾部反斜杠、`..`、空路径段；变量展开后必须是绝对路径。
- 派生语义：
  - 安装后校验解析后的目录存在，记录安装位置并输出提示
  - 相对路径形式的卸载器按 `location` 解析
  - `uninstall.stop_process` 自动将 `location` 纳入进程扫描
  - `uninstall.manual` 自动检查 `location`
  - `virtual` 清单使用它作为假定路径
- 参数与清理边界：
  - 不影响安装/卸载参数
  - 卸载时不自动删除 `location` 目录；需要清理时显式使用 `uninstall.cleanup`
- 与 `admin` 独立，不自动推导。

## `abyss.link`

```json
"abyss": {
    "link": [
        "$env:APPDATA\\Code",
        "$HOME\\.vscode"
    ]
}
```

- 类型：`string | string[]`。
- 用于持久化标准数据目录中的数据；目标路径统一映射到 `$scoopdir\persist\@abgox.abyss`，不允许自定义目标。
- 允许的标准根目录：`$HOME`、`$env:APPDATA`、`$env:LOCALAPPDATA`、`$env:PROGRAMDATA`。
- 已知文件夹（Documents/Desktop/Pictures/Music/Videos）按 Known Folder 归一化；`$HOME` 去前缀，非 `$HOME` 路径去盘符。
- 文件/目录类型自动推断：目录使用 Junction，文件使用 SymbolicLink（需要管理员权限或开发者模式）。文件种子类型由源路径实际情况或 `extra` 中的默认数据决定。
- `abyss.link` 声明后由生命周期自动建链、安装器执行后修复链接、卸载时断链；默认保留持久化数据，`--purge` 才删除；共享路径有引用计数。
- 卸载器执行完成后，如果已被收回的 Link 路径又被卸载器重建为普通文件或目录，且对应 `persist` 目标仍有非空数据（说明数据已正常收回），或执行了 `--purge`，util 会自动清理该位置，避免残留路径误导用户；`persist` 中的数据保持不变。
- 应用使用过的共享 Link 目标会记录在 `$scoopdir\persist\@abgox.abyss.targets\<应用名>.json`；历史目标不自动删除，由 `scoop uninstall --purge` 显式清理，详见 [`link-data-management.md`](./link-data-management.md)。
- 私有 Link 例外：位于 `$dir` 内的路径（如 `$dir\app\config.ini`）映射到该应用自己的 `$persist_dir`（去掉 `$dir\app\` 或 `$dir\` 前缀），不进入共享持久化根，也不写入共享目标记录；用于应用会覆盖安装目录内配置文件、无法使用 Scoop `persist` 的场景。
- 特殊路径例外（`$env:PROGRAMFILES`、`$dir`、绝对盘符路径）不在字段中支持，通过脚本显式调用 `A-New-LinkFile` / `A-New-LinkDirectory` 兜底；这两个公开 API 只接受 `-LinkPaths`，不接受自定义目标，目标按统一 Link 规则计算（`$dir` 映射到应用私有 `$persist_dir`，其他路径映射到共享持久化根），并同样支持 `extra` 默认种子。
- 需要自定义顺序的清单不使用 `abyss.link`，而在脚本中显式调用 `A-New-LinkFile` / `A-New-LinkDirectory` / `A-Remove-Link`。
- 声明 `abyss.link` 后 Schema 禁止在脚本中显式调用 `A-New-Link` / `A-Repair-Link` / `A-Remove-Link`；特殊路径仍可通过 `A-New-LinkFile` / `A-New-LinkDirectory` 兜底。

### 私有 Link 与 Scoop `persist` 的关系

Scoop 原生 `persist` 的语义和字段本身是合适的，安装目录内数据通常应优先使用它。但部分清单的应用对安装目录内配置文件的处理方式可能导致硬链接存在兼容性问题（例如 `liule.Snipaste` 的 `$dir\app\config.ini`，具体原因取决于应用行为）。

私有 Link 借鉴了 Scoop `persist` 的数据位置（应用自己的 `$persist_dir`）和生命周期语义，但由 abyss 的状态快照管理链接：文件使用 SymbolicLink，目录使用 Junction。这样清单有了明确选择：

1. 能使用 Scoop `persist` 时优先使用官方字段
2. 官方 `persist` 不适用，且路径不符合 `abyss.link` 规则（例如位于 `$dir` 内）时，通过 `A-New-LinkFile` / `A-New-LinkDirectory` 使用私有 Link，灵活地为文件使用符号链接

## `abyss.service`

```json
"abyss": {
    "service": "Everything"
}
```

- 类型：`string | string[]`。
- 声明与应用关联的 Windows 服务名；abyss 只负责停止和移除，不负责创建或启动服务。
- `scoop update` 时停止服务并保留注册；`scoop uninstall` 时在卸载器前停止服务，卸载器后移除注册。
- 服务不存在时忽略；停止或移除失败时抛出异常。
- 受 `abgox-abyss-app-uninstall-action` 中的 `1` 位控制；需要管理员权限时配合 `abyss.admin` 声明。

## `abyss.install`

```json
"abyss": {
    "install": {
        "method": "app",
        "installer": "",
        "argument": {
            "scope": "machine"
        },
        "timeout": 600
    }
}
```

- `install` 省略 = 普通解压，不执行安装器；不提供显式 `extract` 方法。
- `method` 枚举：`app` / `inno` / `burn` / `msi` / `msix` / `font`。
- `installer`：`string`，可选；下载的安装包/安装器路径覆盖，默认使用下载的第一个文件；相对路径按 `$dir` 解析；支持变量展开（如 `$dir`、`$env:*`、`$app`、`$version`）。支持 PowerShell 通配符（`*`、`?`）：未命中精确路径时在 `$dir` 下递归匹配，多匹配时优先最新文件，并以完整路径作为确定性排序依据。`msi` 表示 MSI 文件路径覆盖。
- `argument`：`object | string[]`，可选；不接受字符串。
  - **省略** = 使用该 `method` 的默认静默参数（`app` / `inno` 默认用户作用域，包含 `/CurrentUser`）：
    - `app`：`/S /CurrentUser`；无 `abyss.location` 时追加 `/D=$dir\app`
    - `inno`：`/SP- /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CurrentUser`；无 `abyss.location` 时追加 `/Dir="$dir\app"`，有 `location` 时追加 `/Dir="$location"`
    - `msi` / `burn`：`/quiet /norestart`
  - **对象** = 在默认参数之上声明修饰符（至少一个键）：
    - `scope`：仅 `machine`（不追加 `/CurrentUser`，使用安装器默认作用域，适用于需要管理员/全机器安装的清单）；省略 = 用户作用域；`msi` / `burn` 不支持
    - `append`：`string | string[]`，追加额外参数
  - **数组** = 完全自定义参数（替换默认参数），每个元素是一段原始命令行片段，空格和引号由作者负责；数组允许只有 1 项
  - 参数顺序由 util 固定：静默参数 → `scope`（`machine` 时移除 `/CurrentUser`）→ 日志参数 → `append` → 目录参数（最后）
  - 支持变量展开（`$dir`、`$HOME`、`$env:*`、`$app`、`$version`、`$location`、`$persist_dir`、`$installer` 等）
  - 旧清单中的字符串按旧格式字面单参数处理（仅兼容已安装清单，新 Schema 不允许）
- 标准日志：`inno` / `msi` / `burn` 自动追加对应日志参数，写入 `$env:TEMP\Scoop_${app}@${version}_install.log`（`inno` 使用 `/Log="..."`，`msi` 使用 `/lvx* "..."`，`burn` 使用 `/log "..."`），日志参数位于静默/`scope` 参数之后、`append` 和目录参数之前；`app` 不自动追加日志。若最终参数已包含该方法的日志参数，则不再自动追加，允许作者显式覆盖日志路径或行为。
- `timeout`：`integer`，可选，单位为秒，默认 600；通常不需要设置，仅在安装器可能超时（如包很大或需要交互）时调整。
- `package_family_name`：`string`，仅 `msix` 必填，值为 PackageFamilyName（格式：`<PackageName>_<13 位发布者 ID>`）。
- `font_type`：`"ttf" | "otf" | "ttc"`，仅 `font` 可选；省略时自动从字体文件识别。
- 方法行为：
  - `app`：调用 `A-Install-App`；卸载器/参数在 `abyss.uninstall`
  - `inno`：调用 `A-Install-Inno`
  - `burn`：调用 `A-Install-Burn`；卸载时固定调用 `/uninstall`
  - `msi`：util 固定执行 `msiexec /i "$installer"`，`argument` 只写额外参数（省略时默认 `/quiet /norestart`，数组替换的也是这部分额外参数）；直接下载 `.msi` 时，清单实际 `url` 必须以 `#/dl.msi_` 结尾（例如 `https://xxx.msi#/dl.msi_`），避免 Scoop 将 MSI 当作压缩包解压；`autoupdate` 模板中可省略该后缀，引擎会在 `method: msi` 且 URL 为 `.msi` 或无可识别扩展名时自动补全，显式 `#/...` 写法优先；通过压缩包携带 MSI 并声明 `extract_to` 时不要求该后缀；如果只是把 MSI 当压缩包提取内容，不自动加后缀
  - `msix`：按 `package_family_name` 安装包
  - `font`：在 `post_install` 阶段注册字体；其余安装动作在 `pre_install` 阶段
- 复杂清单可以直接在脚本中调用 `A-Install-*` / `A-Uninstall-*`；公开 API 的可选参数可按文档省略并使用默认行为，但能由字段表达的场景优先使用字段声明。
- 声明 `abyss.install` 后 Schema 禁止在脚本中显式调用 `A-Install-*` / `A-Uninstall-*`；需要完全手写安装/卸载流程时省略 `abyss.install`。
- 顶层标准 `installer` / `uninstaller` 字段在 abyss Schema 中禁止出现。

## `abyss.uninstall`

```json
"abyss": {
    "uninstall": {
        "uninstaller": "app\\uninstall.exe",
        "argument": {
            "append": "-removeonly"
        },
        "timeout": 600,
        "stop_process": true,
        "cleanup": "$env:LOCALAPPDATA\\xxx"
    }
}
```

- `uninstaller`：`string`，可选；卸载器路径；相对路径优先按 `location` 解析，否则按 `$dir` 解析；支持变量展开（如 `$dir`、`$env:*`、`$app`、`$version`）；适用于 `app` / `inno`。支持 PowerShell 通配符（`*`、`?`）：未命中精确路径时在 `location` 或 `$dir` 下递归匹配，多匹配时优先最新文件，并以完整路径作为确定性排序依据；无通配符但精确路径不存在时，也会在 `$dir` 和 `location` 下按文件名递归查找。解析后的绝对路径记录在安装状态中，卸载时优先使用该记录，即使之后 `abyss.location` 发生变化。
- 安装器同时是卸载器时，直接在 `uninstall.uninstaller` 写同一路径（可使用 `$dir`，如 `"$dir\\PawnIO_setup.exe"`）；util 解析到相同路径时保留安装文件。
- `argument`：`object | string[]`，可选；不接受字符串。
  - **省略** = 使用该 `method` 的默认静默卸载参数：`app` → `/S`；`inno` → `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART`；`msi` / `burn` → `/quiet /norestart`
  - **对象** = `{ "append": ... }`，在默认参数之上追加额外参数（`string | string[]`）
  - **数组** = 完全自定义参数（替换默认参数），每个元素是一段原始命令行片段，空格和引号由作者负责；数组允许只有 1 项
  - 参数顺序由 util 固定：静默参数 → 日志参数 → `append`
  - 支持变量展开；旧清单中的字符串按旧格式字面单参数处理（仅兼容已安装清单）
- 标准日志：`inno` / `msi` / `burn` 卸载时自动追加对应日志参数，写入 `$env:TEMP\Scoop_${app}@${version}_uninstall.log`；`app` 不自动追加。若最终参数已包含该方法的日志参数，则不再自动追加，允许作者显式覆盖。
- `timeout`：`integer`，可选，单位为秒，默认 600；通常不需要设置，仅在卸载器可能超时（如包很大或需要交互）时调整。
- 方法对应关系：
  - `app`：使用 `uninstaller`；没有则通过 `manual` 或脚本兜底
  - `inno`：未指定 `uninstaller` 时自动查找 `unins*.exe`
  - `burn`：util 固定 `/uninstall`，`argument` 写额外参数（默认 `/quiet /norestart`）
  - `msi`：util 固定 `msiexec /x "$ProductCode"`，`argument` 写额外参数（默认 `/quiet /norestart`）
  - `msix` / `font`：自动卸载，不需要 `uninstaller` / `argument` / `timeout`
  - 无 `install`：默认直接删除目录，除非 `manual`
- `stop_process`：`false | true | string | string[]`
  - 省略：默认自动停止进程（可执行文件位于安装目录、`location`、已记录的环境变量 PATH 路径下）；先尝试优雅关闭（`CloseMainWindow()`，最多等待约 2 秒），再强制结束剩余进程
  - `false`：显式关闭
  - `true`：与省略等价（显式写法）
  - 字符串/数组：在自动检测之上追加进程名或绝对路径；绝对路径可指向目录或可执行文件（支持 `$env:*` 等变量展开）；进程名按全系统匹配，优先写路径
  - 受 `abgox-abyss-app-uninstall-action` 配置位 `1` 控制；`font` 自动跳过；`msix` 没有额外参数时自动跳过
  - 与 `manual` 互斥；声明 `manual` 时 `scoop uninstall` 跳过自动停止进程，`scoop update` 仍自动停止
  - 声明后不能在卸载脚本中显式调用 `A-Stop-Process`
- `manual`：`true | string | string[]`
  - `true`：默认检查 `location`（有）否则 `$dir\\app`
  - 字符串/数组：相对 `$dir` 的检查路径
  - 设置后覆盖安装方式的自动卸载器（例如 `msi + manual`）
  - 只在 `scoop uninstall` 生效，不在 `update` 生效
  - 与 `uninstaller` / `argument` / `timeout` / `stop_process` 互斥
  - 声明后不能在脚本中显式调用 `A-Uninstall-*`
- `cleanup`：`string | string[]`
  - 卸载时清理的临时数据路径；更新时忽略
  - 受 `abgox-abyss-app-uninstall-action` 中的 `3` 与 `--purge` 控制
  - 允许的根目录：`$HOME`、`$location`、`$env:APPDATA`、`$env:LOCALAPPDATA`、`$env:PROGRAMDATA`、`$env:PROGRAMFILES`、`${env:PROGRAMFILES(X86)}`；其他自定义根目录走脚本兜底
  - 删除前检查其他已安装应用仍使用的 Link 路径、Link 目标和 `cleanup` 声明；命中引用时跳过该路径并输出警告，`--purge` 不绕过该保护
  - `location` 目录不自动清理；需要清理外部安装目录时可在 `cleanup` 中使用 `$location` 显式声明

## `abyss.update`

```json
"abyss": {
    "update": {
        "deny": true,
        "hold": true
    }
}
```

- `deny`：`boolean`，只允许 `true`；省略即 false；更新时在 `pre_uninstall` 阶段拒绝并给出提示；声明后不能在脚本中显式调用 `A-Deny-Update`。更新时旧清单的 `pre_uninstall` 会提前读取 bucket 中的新清单，若新清单声明 `deny`（或为 `pending` / `deprecated` / `renamed` / 架构 pending）会直接拒绝，避免旧卸载器已经执行。
- `hold`：`boolean`，只允许 `true`；省略即 false；安装后在安装记录中写入 `hold: true`。
  - Scoop 在 `post_install` 之后才写入安装记录，因此等待记录文件生成后直接合并写入 `hold: true`（`scoop-install.json`），保留原文件 `LastWriteTimeUtc`。
  - 直接操作安装记录，不调用 `scoop hold` 子命令；`$dir` 指向当前安装目录，global 安装同样适用。
- 两者独立，可同时使用。
- `hold` 声明后不能在脚本中显式调用 `A-Hold-App`。

## `abyss.env`

```json
"abyss": {
    "env": {
        "shared": {
            "REASONIX_HOME": {
                "value": "$scoopdir\\persist\\@abgox.abyss\\AppData\\Roaming\\reasonix",
                "owner": ["ESEngine.ReasonixCLI", "ESEngine.ReasonixDesktop"]
            }
        },
        "path": "$env:PROGRAMFILES\\Git\\bin"
    }
}
```

### `abyss.env.shared`

- 类型：`Record<string, { value: string; owner: string[] }>`。
- `owner` 显式列出所有持有者，包含当前清单自身；`minItems: 2`、去重、元素为清单名。
  - 包含自身可降低卸载逻辑复杂度，兼容单元素数组拍平，便于同族清单复制。
  - `script/check/check-bucket.ps1` 校验 owner 对称：A 的 owner 列了 B 时，B 必须声明同名共享变量且 owner 包含 A。
- `value` 支持变量展开（含 `$location`），也可为纯值（如 `"1"`）；非空字符串。
- 变量名非空，不含空白或 `=`。
- 安装时设置环境变量（user/global 按 `-g`）和当前进程变量；卸载时若仍有其他 owner 安装则保留，否则移除。

### `abyss.env.path`

- 类型：`string | string[]`。
- 支持变量展开（`$HOME`、`$env:*`、`$dir`、`$persist_dir`、`$scoopdir`、`$location`、`$app`、`$version` 等）；不强制必须包含变量；展开后必须是绝对路径。
- 禁止尾部反斜杠、`..`、空路径段；去重、非空。
- 所有权语义：安装时仅记录原本不在 PATH 中、由本次安装新增的路径；卸载时只移除自己新增的路径。
- 通用默认路径不随卸载移除：`$HOME\\.local\\bin`、`$env:APPDATA\\local\\bin`、`$env:LOCALAPPDATA\\bin`、`$env:LOCALAPPDATA\\Microsoft\\WindowsApps`。
- 标准 `env_set` / `env_add_path` 保持顶层，不合并；`env_add_path` 为 Scoop 原生相对 `$dir` 路径。

## `abyss.conflict`

```json
"abyss": {
    "conflict": [
        "Publisher.PackageIdentifier",
        "Publisher.PackageIdentifier-LTS"
    ]
}
```

- 类型：`string[]`。
- 必须包含自身；`minItems: 2`、`uniqueItems: true`、元素非空无空白。
- 清单名始终至少 2 项，不会被 Scoop 拍平，保持数组类型。
- 运行时检查 user/global 两个作用域中是否已安装其他冲突应用（忽略自身）；若已安装则拒绝并提示，不自动卸载。
- 校验：冲突对象存在于 bucket；要求双向对称；对非 active 清单豁免对称要求。
- 使用显式列表，不提供 `conflict_group` / `family` 分组字段。

## `abyss.renamed`

```json
"abyss": {
    "renamed": {
        "new": "Hmbown.CodeWhale",
        "old": "Hmbown.DeepSeek-TUI"
    }
}
```

- 类型：`{ new: string; old: string | string[] }`，两者必填。
- 键名保持 `new` / `old`；`old` 兼容单值/数组（Scoop 拍平）。
- `new` / `old` 非空、为合法清单名；`old` 去重；`new` 不能等于任意 `old`。
- 旧清单（`version: "renamed"`）：
  - `old` 包含自身清单名；`new` 指向直接或最终目标
  - 安装/更新时拒绝并提示最终目标名；卸载仍允许
- 新 active 清单：
  - `new` 必须等于自身清单名
  - `old` 列出所有历史旧名称；用于检查旧应用是否仍安装、迁移 `persist` 目录
- 链解析：沿 `renamed.new` 逐跳解析到最终 active 清单，做循环/缺失检测。
- 最终清单 `old` 包含链上所有历史名称。
- 报错提示最终目标名，可展示链路径。
- Link 数据在共享根按路径映射，不依赖应用名，不迁移。
- `persist` 迁移规则：旧目录非空且新目录为空（或仅存在空目录）时重命名迁移；新目录非空则跳过。
- 仅用于同一产品的改名/延续；旧产品废弃并由新一代产品替代时使用 `abyss.deprecated.new`。

## `abyss.deprecated`

```json
"version": "deprecated",
"abyss": {
    "deprecated": {
        "new": "Publisher.NewProduct"
    }
}
```

- 类型：`{ new: string }`，`new` 必填。
- 仅用于 `version: "deprecated"` 的清单；不能与 `abyss.renamed` 同时声明。
- `new` 是替代该废弃产品的下一代产品（active 清单）名称；必须存在，且不能等于当前清单自身。
- 语义：旧产品已废弃，后继产品是独立的新产品；只用于向用户提示后继产品。
- 安装/更新旧清单会被拒绝并提示 `new`；卸载已安装旧应用仍允许。
- 不迁移 `persist`、不合并 Link 元数据、不做新旧应用冲突处理；两者可以共存，旧数据继续保留在旧应用名下。
- 不带 `abyss.deprecated` 的 `deprecated` 清单仍保持兼容，可继续使用 `notes` 说明原因。

## 顶层 `notes` 的双语语法

标准顶层 `notes` 通过数组行和语言标记同时保存中文与英文提示，遵循“中文在前、英文在后”的阅读顺序：

```json
"notes": [
    "<!-- abyss:zh -->",
    "运行 'myapp' 启动应用。",
    "<!-- abyss:en -->",
    "Run 'myapp' to start."
]
```

- 类型：`string[]`；`notes` 存在时必须同时包含 `<!-- abyss:zh -->` 与 `<!-- abyss:en -->` 两个标记行，Schema 用 `minItems: 4` 与两个 `contains` 约束。
- 标记行必须单独占一项，分别开始简体中文段和英文段；中文段在前，英文段在后。
- 两个语言段都至少需要一行；每项对应显示时的一行。
- `show_notes` 根据 `$PSUICulture` 匹配 `notes` 标记段：优先精确匹配，其次匹配主语言；没有对应标记段时回退到默认段或英文段。
- 标记行不会显示；显示时执行变量替换：`$app`、`$version`、`$architecture`、`$cmd`、`$dir`、`$original_dir`、`$persist_dir`、`$scoopdir`、`$bucket`、`$env:PROGRAMFILES`、`${env:PROGRAMFILES(X86)}`、`$env:PROGRAMDATA`、`$env:APPDATA`、`$env:LOCALAPPDATA`。
- 当 `version` 为 `pending` / `deprecated` / `renamed` 时，由 `A-Start-Install` / `A-Start-Uninstall` 在生命周期入口校验并给出对应状态提示，不在 `notes` 中自动拼接；这些状态清单仍需要固定占位 URL/hash 让 Scoop 的下载流程走到 `pre_install`。
- 没有提示需求时直接省略 `notes`，不要写空数组。
- Schema 为每个字符串项提供 examples，编写数组项时可以直接补全 `<!-- abyss:zh -->` 和 `<!-- abyss:en -->`。
- Schema 还提供 `defaultSnippets` 模板：通用双语 `notes` 模板和 Scoop 命名限制说明模板；在 VS Code 中输入 `notes` 时可直接选择补全，再修改占位标识。

## `abyss.command`

```json
"abyss": {
    "command": ["my-tool", "my-helper"]
}
```

- 类型：`string | string[]`。
- 安装完成后在 `Commands` 区域额外展示的命令名，用于 `bin` 无法准确推导命令的场景（如 MSIX、外部安装器、`env_add_path` 提供的命令等）。
- 只负责展示；命令本身仍需通过顶层 `bin`、`env_add_path`、`abyss.env.path` 或脚本加入 PATH。
- 展示时自动去重，并与从 `bin` / `psmodule` 推导出的命令合并。
- 放在 `abyss` 的第一个字段，保持与顶层 `bin` 较近。

## 状态与 `version` 特殊值

清单状态由 `version` 保留值表达：

| 值 | 语义 |
|---|---|
| `pending` | 暂不可安装；已安装暂不可通过 Scoop 更新；允许卸载 |
| `deprecated` | 已弃用；不可安装；已安装不可通过 Scoop 更新；允许卸载；可用 `abyss.deprecated.new` 指向后继产品 |
| `renamed` | 已重命名；不可安装/更新，报错给出新名；允许卸载 |
| `virtual` | 虚拟/仅持久化清单；不实际安装应用，仅通过 Persist/Link 持久化与 location 关联 |
| `nightly` | Scoop 核心特殊版本值，不是 abyss 生命周期状态 |

- `scoop install` 输出直接显示版本号，用户可以看到 `deprecated` 等状态。
- 状态清单（`pending` / `renamed` / `deprecated` / `virtual`）以及 `nightly` 忽略校验时使用固定占位值（Schema 定义 `empty_url_hash` / `empty_hash`）：
  - 占位 URL：`https://www.rfc-editor.org/rfc/rfc2606.txt`
  - 占位 SHA256：`b6869c8984701701bc2e6973b6ffc750d497f845cc1a65a106e9301590a13ab0`
  - 仅用于让 Scoop 快速通过下载、校验和解压流程并进入 `pre_install`，不代表实际安装内容
  - Schema 会在 `version`、`url`、`hash` 的提示和校验错误中说明占位用途
- 正常版本清单如果仍保留占位 URL/hash，Schema 会像未修改的 `description` / `license` 一样给出“请修改下载地址 / 请修改哈希值”提示；`nightly` 的占位 URL 同样提示修改，占位 hash 保持合法。
- 占位判断同时覆盖顶层 `url` / `hash` 和 `architecture` 内各架构的 `url` / `hash`，数组形式也会逐项检查。
- 模板中的 `homepage` 使用 `https://www.rfc-editor.org` 作为占位域名，保留该值会提示“请修改主页”；`autoupdate` 的占位 URL 与下载占位链接一致，保留该值会提示“请修改自动更新地址”，检查范围覆盖 `autoupdate.url` 与 `autoupdate.architecture.*.url`。
- 状态判定在 `A-Start-Install` / `A-Start-Uninstall` 中检查 `version`；更新时旧清单的 `pre_uninstall` 会提前读取 bucket 中的新清单并执行同样的检查，若新清单不可更新则直接拒绝，避免旧卸载器执行后才在新 `pre_install` 失败。
- 旧 `pending` → 新数字版本：Scoop 不判定为 outdated，需要 `scoop update -f`；`virtual` 转为正式版本同理。

## `extra/` 约定

- 目录结构为 `extra/<清单名>/`，保持扁平，不镜像 `bucket/` 层级。
- 两种用途共用同一目录：
  1. 持久化默认数据种子：
     - `persist`：镜像二元组第二项的 target 路径；不包含 `$dir\app\` 源前缀（例如 `["app\\config.yml", "config.yml"]` 的种子应位于 `extra/<清单名>/config.yml`）
     - `link`：镜像 Link 规则归一化后的相对路径
  2. 脚本自定义资源：由清单脚本显式引用
- `extra/` 必须位于 `bucket/` 之外，避免被 Scoop 当作清单扫描。
- 0 字节文件规范：表示空默认文件，并作为文件链接类型标记。
- 只在目标不存在时复制默认种子，不覆盖已有用户数据。
- `persist` 的 target 以 `AppData\Roaming\`、`AppData\Local\` 或 `AppData\LocalLow\` 开头时，如果 `$persist_dir` 目标尚不存在，会优先把 `$HOME\AppData\Roaming|Local|LocalLow\...` 中已有的用户数据复制为目标；然后再尝试 `$dir` 内的源文件或 `extra` 种子。
- 需要校验 `extra/<app>` 对应清单存在、检测孤儿条目，并对既不对应持久化目标又未被脚本引用的条目给出提示。
