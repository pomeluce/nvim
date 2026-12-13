<div align='center'>

# AkironVim

基于 Neovim 0.12+ 原生 `vim.pack` API 的轻量 Neovim 配置。

</div>

## 环境要求

| 依赖      | 最低版本  | 说明                                                                      |
| --------- | --------- | ------------------------------------------------------------------------- |
| Neovim    | **0.12+** | 依赖 `vim.fs.root()`、`vim.system()`、`vim.pack` 等 0.11/0.12 API         |
| Git       | 2.0+      | 插件克隆                                                                  |
| Nerd Font | —         | 图标显示（推荐 [Maple Mono](https://github.com/subframe7536/Maple-font)） |

## 特性

- **零插件管理器** — 基于 Neovim 内置 `vim.pack` 的 PackUtils，无需 lazy.nvim / packer
- **跨平台** — 同时支持 NixOS（`extraPackages` 注入）和非 NixOS（Mason 自动安装）
- **Java 全栈** — jdtls + DAP + JavaRunner，语法高亮 / 补全 / 跳转 / 运行 / 调试 / 测试
- **LSP** — nvim-lspconfig + blink.cmp，覆盖 15+ 语言
- **DAP** — nvim-dap + nvim-dap-ui，支持 C/C++ / Java / Python / Node.js
- **HTTP 客户端** — 内置 IntelliJ/Kulala 兼容 HTTP/GraphQL/WebSocket/gRPC 客户端、LSP 与格式化器
- **搜索** — Snacks picker（文件 / Grep / 符号 / 诊断 / TODO）
- **编辑增强** — Flash 跳转、nvim-surround 环绕、ts-comments 注释、switch 转换

## 快速开始

```shell
# 备份原有配置
cp -r ~/.config/nvim ~/nvim-bak
rm -rf ~/.local/share/nvim/ ~/.local/state/nvim/

# 克隆配置
cd ~/.config && git clone https://github.com/pomeluce/nvim.git

# 首次启动，等待插件自动安装
nvim
```

首次启动后会自动安装插件并生成 `nvim-pack-lock.json`。插件更新使用 `:PkUpdate`。

## 安装（分平台）

### NixOS / Nix (flake)

推荐方式：在 `flake.nix` 中引入 `homeManagerModules.default`，所有依赖自动注入，settings 通过 Nix options 配置：

```nix
# flake.nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    home-manager.url = "github:nix-community/home-manager";
    akvim.url = "github:pomeluce/nvim";
  };

  outputs = { nixpkgs, home-manager, akvim, ... }: {
    homeConfigurations.user = home-manager.lib.homeManagerConfiguration {
      modules = [
        akvim.homeManagerModules.default
        {
          programs.akvim = {
            enable = true;

            # 依赖档位: "full"（默认，全量开发工具）或 "minimal"（仅基础工具 + C 编译器，适合 VPS）
            profile = "full";

            # 可按需细粒度覆盖（默认均跟随 profile 联动，并自动同步写入 settings.toml [features]）
            # features = {
            #   lsp.enable = false;
            #   dap.enable = false;
            #   formatters.enable = false;
            #   http.enable = false;
            # };

            # 按需追加系统包
            extraPackages = with pkgs; [ lazygit ];

            # settings.toml 配置（均为可选）
            settings = {
              session.projects = [ "~/devspace/code/my-project" ];
              database.query_location = "~/devspace/code/sql/dadbod-queries";
              lsp.jdtls.runtimes = [
                { name = "JavaSE-21"; path = "/usr/lib/jvm/java-21-openjdk"; default = true; }
              ];
              header.tmpl.python = "#!/usr/bin/env python3\n# author: {USER}";
              header.env.USER = "your-name"; # 覆盖 {USER}, 优先于 $USER 环境变量
            };
          };
        }
      ];
    };
  };
}
```

应用后使用 `akvim` 命令启动（等价于 `NVIM_APPNAME=akvim nvim`），配置目录 `~/.config/akvim/`。依赖（`tomlua` Lua 库以及 LSP / DAP / Formatter / HTTP 客户端工具）由 `wrapNeovimUnstable` 自动注入，无需手动安装。

> **开发调试：** 在仓库目录下运行 `nix develop` 进入开发环境，仓库会自动链接到 `~/.config/nvim`，直接用 `nvim` 修改配置、 `:PkUpdate` 更新插件。退出 shell 后链接自动清理。

#### 轻量 / 服务器档位（VPS 示例）

对于低配服务器，可设置 `profile = "minimal"` 并与宿主配置开关联动，仅保留基础编辑工具（含 `wl-clipboard`、`imagemagick`、`translate-shell`）与 C 编译器（`stdenv.cc`，用于按需编译 treesitter parser），断开 LSP/DAP/Formatter 及 `JAVA_LOMBOK`/`VSC_*` 闭包依赖，同时自动将 `[features]` 中的 `lsp` / `dap` / `formatters` 设为 `false`，同步关闭 Neovim 侧对应插件与功能：

```nix
programs.akvim = {
  enable = true;
  profile = if mo.profiles.dev.enable then "full" else "minimal";
};
```

`profile = "minimal"` 会默认生成 `treesitter.ensure_installed = []`，避免首次打开文件时一口气编译 20 个语言 parser，改为按 `FileType` 或 `:TSInstall` 按需编译。

#### 手动管理依赖（不使用 flake）

如果不使用 flake，可在 `configuration.nix` 或 home-manager 中手动声明 `programs.neovim.extraPackages`：

<details>
<summary>展开查看完整包列表</summary>

```nix
{
  programs.neovim = {
    enable = true;
    extraLuaPackages = ps: [ ps.tomlua ];
    extraPackages = with pkgs; [
      # === 基础工具 ===
      bat curl fd fzf ripgrep stdenv.cc tree-sitter unzip wl-clipboard
      luajitPackages.jsregexp

      # === HTTP 客户端 ===
      nodejs               # JS 前/后置脚本执行与 WebSocket RFC 6455 回退
      websocat             # WebSocket 首选 CLI（可选，不装则自动回退 nodejs）
      grpcurl              # gRPC 调用支持（可选）

      # === 插件外部依赖 ===
      translate-shell      # translate.nvim
      imagemagick          # img-clip.nvim

      # === LSP ===
      bash-language-server
      clang-tools             # C/C++
      cmake-language-server
      copilot-language-server
      docker-language-server
      dockerfile-language-server
      emmet-language-server
      jdt-language-server     # Java
      kotlin-language-server
      lemminx                 # XML
      lua-language-server
      marksman                # Markdown
      nixd                    # Nix
      rust-analyzer
      tailwindcss-language-server
      taplo                   # TOML
      ty                      # Python
      typescript-language-server
      vscode-langservers-extracted  # HTML/CSS/JSON
      vue-language-server
      yaml-language-server

      # === DAP ===
      gdb
      vscode-extensions.ms-vscode.cpptools
      vscode-extensions.vadimcn.vscode-lldb.adapter
      vscode-extensions.vscjava.vscode-java-debug
      vscode-extensions.vscjava.vscode-java-test
      vscode-js-debug
      vscode-extensions.firefox-devtools.vscode-firefox-debug

      # === Formatter ===
      beautysh              # shell
      cbfmt                 # Markdown code block
      dockerfmt
      google-java-format    # Java
      libxml2               # XML (xmllint)
      nixfmt
      nufmt                 # Nushell
      prettierd             # JS/TS/HTML/CSS/JSON/YAML
      ruff                  # Python
      rustfmt               # Rust（nightly，来自 Fenix）
      shfmt                 # shell
      sqlfluff              # SQL
      stylua                # Lua

      # === Java ===
      lombok
    ];
  };
}
```

</details>

### 非 NixOS（Linux / macOS / Windows WSL）

启用 Mason 自动安装 LSP/DAP/Formatter。在 `~/.config/nvim/settings.toml` 中：

```toml
[mason]
enable = true
```

首次启动 nvim 后 Mason 会自动安装 `mason-lspconfig.nvim` 和 `mason-nvim-dap.nvim` 中声明的所有服务器。可用 `:Mason` 查看和管理安装状态。

**前置依赖**（需通过系统包管理器手动安装）：

| 工具          | 用途           | Arch                      | Ubuntu/Debian             | macOS (brew)                    |
| ------------- | -------------- | ------------------------- | ------------------------- | ------------------------------- |
| `git`         | 插件克隆       | `git`                     | `git`                     | —                               |
| `fd`          | 文件搜索       | `fd`                      | `fd-find`                 | `fd`                            |
| `fzf`         | 模糊搜索       | `fzf`                     | `fzf`                     | `fzf`                           |
| `ripgrep`     | 文本搜索       | `ripgrep`                 | `ripgrep`                 | `ripgrep`                       |
| `tree-sitter` | 语法解析       | `tree-sitter`             | —                         | `tree-sitter`                   |
| `unzip`       | 解压           | `unzip`                   | `unzip`                   | —                               |
| `tomlua`      | TOML 解析      | `luarocks install tomlua` | `luarocks install tomlua` | `luarocks install tomlua`       |
| `lazygit`     | Git UI（可选） | `lazygit`                 | —                         | `lazygit`                       |
| Nerd Font     | 图标           | `ttf-jetbrains-mono-nerd` | —                         | `font-jetbrains-mono-nerd-font` |

**Python 支持**（可选，用于 pynvim 和 Python LSP）：

```shell
pip install pynvim basedpyright
```

**Lua 库**（`tomlua`，用于 settings.toml 解析）：

```shell
luarocks install tomlua
```

**HTTP 客户端外部依赖**（全纯 Lua 实现，无需 LuaRocks 库）：

| 工具                    | 用途                                                         | 必须               |
| ----------------------- | ------------------------------------------------------------ | ------------------ |
| `curl`                  | HTTP / HTTPS / GraphQL / SSE 请求与 OAuth2 Token 交换        | 必需               |
| `node` / `bun` / `deno` | `< {% %}` / `> {% %}` JS 脚本运行，以及 WebSocket 内置回退   | 可选（推荐 `nodejs`） |
| `websocat`              | WebSocket 首选传输后端（未安装时自动回退到 `node`）          | 可选               |
| `grpcurl`               | `GRPC` 请求执行                                              | 可选               |
| `libxml2` (`xmllint`)   | XML 请求/响应体格式化                                        | 可选               |
| `yq` / `python3`        | 导入 `.yaml`/`.yml` 格式 OpenAPI 规范（`python3` 需 `pyyaml`） | 可选               |

### Mason 自动安装列表

以下 LSP 服务器在 `mason.enable = true` 时自动安装：

```
bashls, clangd, cmake, cssls, docker_language_server, dockerls,
emmet_language_server, html, jsonls, kotlin_language_server, lemminx,
lua_ls, marksman, nixd, rust_analyzer, tailwindcss, taplo, ts_ls, ty,
vue_ls, yamlls
```

DAP 和 Formatter 也通过 Mason 的 `automatic_installation = true` 自动管理。

## 环境变量

以下环境变量被配置引用。**flake 用户**由 `programs.akvim.env` 自动推导（无需手动设置）；**手动安装的 NixOS 用户**在 `home.sessionVariables` 中设置；**非 NixOS 用户**在 shell 配置（`.zshrc` / `.bashrc`）中设置。

| 变量                | 用途                             | 示例值                          | 必须     |
| ------------------- | -------------------------------- | ------------------------------- | -------- |
| `JAVA_LOMBOK`       | Lombok jar 路径（Java 项目需要） | `/usr/share/java/lombok.jar`    | 否       |
| `VSC_JAVA_DEBUG`    | vscode-java-debug 扩展路径       | `/path/to/vscode-java-debug`    | 否\*     |
| `VSC_JAVA_TEST`     | vscode-java-test 扩展路径        | `/path/to/vscode-java-test`     | 否\*     |
| `VSC_FIREFOX_DEBUG` | vscode-firefox-debug 扩展路径    | `/path/to/vscode-firefox-debug` | 否       |
| `PYTHON`            | Python 解释器（pynvim）          | `/usr/bin/python3`              | 否       |
| `USER` / `USERNAME` | 用户名（模板 header）            | —                               | 自动获取 |

> \* Java DAP 调试和测试功能需要这两个变量。未设置时会有一次性警告提示，不影响编译和运行。

### NixOS 设置示例

使用 flake 模块时，环境变量由 `programs.akvim` 自动推导，无需手动设置：

```nix
# 通过 flake 自动注入（默认值）：
# JAVA_LOMBOK     → ${pkgs.lombok}/share/java/lombok.jar
# VSC_JAVA_DEBUG  → vscode-extensions 路径
# VSC_JAVA_TEST   → vscode-extensions 路径
# VSC_FIREFOX_DEBUG → vscode-extensions 路径

# 如需覆盖：
programs.akvim.env.JAVA_LOMBOK = "/custom/path/lombok.jar";
```

不使用 flake 时手动设置：

```nix
home.sessionVariables = {
  JAVA_LOMBOK    = "${pkgs.lombok}/share/java/lombok.jar";
  VSC_JAVA_DEBUG = "${pkgs.vscode-extensions.vscjava.vscode-java-debug}/share/vscode/extensions/vscjava.vscode-java-debug";
  VSC_JAVA_TEST  = "${pkgs.vscode-extensions.vscjava.vscode-java-test}/share/vscode/extensions/vscjava.vscode-java-test";
};
```

### 非 NixOS 设置示例

```shell
# ~/.zshrc 或 ~/.bashrc
export JAVA_LOMBOK="/usr/share/java/lombok.jar"
export VSC_JAVA_DEBUG="$HOME/.local/share/nvim/mason/packages/java-debug-adapter"
export VSC_JAVA_TEST="$HOME/.local/share/nvim/mason/packages/java-test"
export PYTHON="$(which python3)"
```

## 配置 (settings.toml)

在 `~/.config/nvim/settings.toml` 中创建配置文件。所有配置项均为可选。

### 完整示例

```toml
# === Mason 插件管理器 ===
# NixOS: false（通过 extraPackages 注入）
# 非 NixOS: true（自动安装 LSP/DAP/Formatter）
[mason]
enable = false

# === Session 管理 ===
[session]
# neovim-project 的项目路径列表
projects = ["~/devspace/code/project1", "~/devspace/code/project2"]
# 自动保存 session 时忽略的目录
ignore_dir = ["/tmp", "/var"]

# === Database ===
[database]
# DBUI 临时查询 buffer 的持久化目录
query_location = "~/devspace/code/sql/dadbod-queries"

# === Java LSP (jdtls) ===
[lsp.jdtls.maven]
# Maven settings.xml 路径（用于内网仓库认证等）
userSettings = "~/.m2/settings.xml"
globalSettings = "~/.m2/global-settings.xml"

# Java 运行时配置（name 必须是标准 JavaSE 名称）
[[lsp.jdtls.runtimes]]
name = "JavaSE-1.8"
path = "/usr/lib/jvm/java-8-openjdk"

[[lsp.jdtls.runtimes]]
name = "JavaSE-21"
path = "/usr/lib/jvm/java-21-openjdk"
default = true   # 标记为默认运行时

# 命令运行配置（通过 file_key 映射执行命令）
[file.run_cmd]
"python" = "python3 {file}"
"lua"    = "lua {file}"
```

使用 `nvim +CALLDB`（也支持 `nvim -c CALLDB`）进入数据库工具启动模式。该模式不会自动发现当前项目或恢复项目 session，但仍保留手动加载项目 session 的命令。

### 配置项参考

| 配置项                           | 类型       | 默认值                                | 说明                                                        |
| -------------------------------- | ---------- | ------------------------------------- | ----------------------------------------------------------- |
| `mason.enable`                   | `boolean`  | `false`                               | 启用 Mason 自动管理 LSP/DAP/Formatter                       |
| `session.projects`               | `string[]` | `[]`                                  | neovim-project 项目列表                                     |
| `session.ignore_dir`             | `string[]` | `[]`                                  | session 自动保存时忽略的目录                                |
| `database.query_location`        | `string`   | `stdpath('data') .. '/db_ui/queries'` | DBUI 临时查询 buffer 的持久化目录                           |
| `lsp.jdtls.runtimes[].name`      | `string`   | —                                     | JavaSE 运行时名称（如 `JavaSE-1.8`、`JavaSE-21`）           |
| `lsp.jdtls.runtimes[].path`      | `string`   | —                                     | JDK 安装路径                                                |
| `lsp.jdtls.runtimes[].default`   | `boolean`  | `false`                               | 是否为默认运行时                                            |
| `lsp.jdtls.maven.userSettings`   | `string`   | —                                     | Maven user settings.xml 路径                                |
| `lsp.jdtls.maven.globalSettings` | `string`   | —                                     | Maven global settings.xml 路径                              |
| `file.run_cmd`                   | `table`    | `{}`                                  | 按文件类型映射的运行命令(`{file}` 为路径占位符, 省略则追加) |
| `treesitter.ensure_installed`    | `string[]` | 内置 20 种常用语言                    | 启动时预装的 Treesitter parser 列表（设 `[]` 则按需编译）   |
| `features.lsp`                   | `boolean`  | `true`                                | 是否启用 LSP 插件与服务器配置（Nix module 会自动同步）      |
| `features.dap`                   | `boolean`  | `true`                                | 是否启用 DAP 调试插件与适配器（Nix module 会自动同步）      |
| `features.formatters`            | `boolean`  | `true`                                | 是否启用 conform.nvim 格式化器与保存自动缩进回退            |

### Header 文件头模板

文件头模板由 `lua/configs/header.lua` 自动管理，新文件创建时自动插入。

**内置模板（14 种语言）：**

| 文件类型     | 模板语言                                    |
| ------------ | ------------------------------------------- |
| `python`     | Python docstring                            |
| `lua`        | `--` 行注释                                 |
| `javascript` | `/** */` 块注释 (JSX/TSX 也适用)            |
| `java`       | Javadoc 风格，含 `package` / `public class` |
| `kotlin`     | Javadoc 风格，含 `package` / `class`        |
| `scala`      | Javadoc 风格，含 `package` / `class`        |
| `go`         | `//` 行注释，含 `package`                   |
| `csharp`     | `///` XML 注释，含 `namespace` / `class`    |
| `c`          | `/* */` 块注释 (C++ 也适用)                 |
| `rust`       | 版权行 + `//!` 模块摘要 (clap 风格)         |
| `ruby`       | `#` 行注释                                  |
| `bash`       | `#` 行注释 (sh/zsh 也适用)                  |
| `swift`      | `//` 行注释                                 |
| `zig`        | `//` 行注释                                 |

**ft_map 别名：** 以下文件类型自动映射到同名模板，无需单独配置：

| 原始文件类型      | 映射到       |
| ----------------- | ------------ |
| `typescript`      | `javascript` |
| `javascriptreact` | `javascript` |
| `typescriptreact` | `javascript` |
| `cpp`             | `c`          |
| `sh`              | `bash`       |
| `zsh`             | `bash`       |

**支持的占位符：**

| 占位符        | 说明                                                      |
| ------------- | --------------------------------------------------------- |
| `{USER}`      | 作者名, 优先级: `header.env.USER` > `$USER` / `$USERNAME` |
| `{DATE}`      | 文件创建日期，默认格式 `%Y-%m-%d`                         |
| `{TIME}`      | 文件创建时间，默认格式 `%H:%M:%S`                         |
| `{DATE:fmt}`  | 自定义日期格式，如 `{DATE:%Y/%m/%d}`                      |
| `{TIME:fmt}`  | 自定义时间格式，如 `{TIME:%H:%M}`                         |
| `{FILE_NAME}` | 文件名（不含扩展名）                                      |
| `{CLASS}`     | 类名（默认同文件名，Java/Kotlin/Scala/C# 模板使用）       |
| `{PACKAGE}`   | 根据文件路径自动推导的包名/命名空间（为空时整行删除）     |

**Package 自动推导：** Java/Kotlin/Scala/Go/C# 文件根据文件路径自动推导 `package` / `namespace`：

| 语言   | 项目标记文件                           | 源码目录          |
| ------ | -------------------------------------- | ----------------- |
| Java   | `pom.xml`, `build.gradle`              | `src/main/java`   |
| Kotlin | `pom.xml`, `build.gradle(.kts)`        | `src/main/kotlin` |
| Scala  | `pom.xml`, `build.gradle`, `build.sbt` | `src/main/scala`  |
| Go     | `go.mod`                               | `.`               |
| C#     | `*.csproj`, `*.sln`                    | `.`               |

**自定义模板：** 在 `settings.toml` 中添加 `[header.tmpl]` 节覆盖任意语言模板：

```toml
[header.tmpl]
python = '''\
# custom header
# author: {USER}
# description: (TODO)
'''
javascript = '''\
/**
 * custom header
 * @author {USER}
 */
'''
```

不存在的语言会自动忽略。只覆盖需要修改的模板即可，其余继续使用内置默认值。

**占位符变量覆盖 (`header.env`)：** 模板里的 `{USER}` 默认读取系统用户名。若需指定固定作者名（而非当前系统用户），在 `[header.env]` 中覆盖即可，模板照常使用 `{USER}` 占位符，无需逐个硬编码：

```toml
[header.env]
USER = "tom"
```

`header.env` 是通用的占位符变量表，优先级高于内置来源（环境变量等）。除覆盖 `{USER}` 等内置占位符外，也可扩展自定义占位符 —— 在模板里写 `{COMPANY}`，再在 `[header.env]` 中定义 `COMPANY = "..."` 即可自动替换。

**不再需要手写 tmpl 文件。** 旧版 `tmpls/` 目录可清理。

## SQL 格式化

SQL 文件统一由 SQLFluff 格式化。方言按以下顺序解析：

1. 当前 buffer 的 `vim.b.sql_dialect`
2. 文件前五行中的 `-- dialect: postgres` 或 `-- sql-dialect: postgres`
3. 向上查找到的 `.sqlfluff` / `sqlfluff.cfg`
4. PostgreSQL、MySQL、SQLite、T-SQL、Oracle、BigQuery 或 Snowflake 的高置信度语法特征
5. ANSI fallback

使用 `:SqlDialect` 管理当前 SQL buffer 的临时方言覆盖：

```vim
:SqlDialect postgres
:SqlDialect
:SqlDialect!
```

三种调用分别用于设置方言、查看当前方言及来源、清除覆盖并恢复自动解析。命令支持 SQLFluff 4.3.0 的全部方言并提供大小写不敏感的前缀补全，同时兼容 `postgresql`、`mssql` 和 `sqlserver` 输入别名。设置只在当前 buffer 存续期间有效，不会修改文件；下一次执行 `:Format` 或保存时生效。

项目 SQLFluff 配置存在时，其 templater 和格式规则会完整保留；buffer 或文件头声明只覆盖 dialect。不受 SQLFluff 支持的显式值会被忽略并继续后续解析；若不同方言的特征同时出现，配置会回退 ANSI，避免静默选择错误的方言。

个人 fallback 配置会在每个 `CREATE TABLE` 内分别对齐数据类型和约束槽位。约束按其在列定义中的出现顺序对齐，例如第一项约束互相对齐，而不是把所有 `NOT NULL` 强制放到同一列。

个人 fallback 还使用 compact clause layout：`COMMENT ON` 保持单行，`FROM` 与首个表表达式保持同行；CTE、子查询、JOIN 等嵌套结构仍按 clause 分行。该规则不会自动把简单查询压成 `select * from table`。

SQLFluff 可以用 PostgreSQL dialect 解析 `DO $$ ... $$`，但会把 dollar-quoted body 视为字面量，因此只格式化外围 SQL，不格式化其中的 PL/pgSQL。

## 配置热重载

修改 `settings.toml` 后执行 `<leader>U` 重新加载配置，或 `<leader>ju` 仅刷新 jdtls 项目配置。

## 目录结构

```
~/.config/nvim/
├── after/
│   ├── ftplugin/java.lua   # Java 文件类型插件
│   ├── lsp/jdtls.lua       # jdtls LSP 配置
│   └── plugin/lsp.lua      # LSP 服务器启用
├── lua/
│   ├── configs/
│   │   ├── adapters/       # DAP 调试适配器（cpp, node）
│   │   ├── http/           # 内置 HTTP/WS/gRPC 客户端、LSP 与格式化器
│   │   └── java.lua        # Java LSP + Runner 核心模块
│   ├── core/               # 核心配置（options, mappings, autocmds）
│   ├── plugins/            # 插件配置
│   │   ├── edit/           # 编辑增强
│   │   ├── layout/         # 布局/UI
│   │   ├── docs/           # 文档
│   │   ├── tools/          # 工具集成
│   │   ├── ui/             # 界面美化
│   │   ├── navigation/     # 导航
│   │   └── workspace/      # 工作区
│   ├── settings.lua        # settings.toml 解析器
│   ├── specs.lua           # 插件清单（仓库、版本、启用条件）
│   └── utils.lua           # 工具函数
├── snippets/               # 代码片段
├── types/                  # 项目配置可复用的 LuaLS 类型声明
├── init.lua                # 入口
└── settings.toml           # 用户配置
```

## PackUtils 插件管理

基于 Neovim 0.12 原生 `vim.pack` API。`lua/specs.lua` 维护插件清单，`lua/core/setup.lua` 加载清单并负责包管理和启动编排；`lua/plugins/` 维护插件依赖、构建、加载时机和配置。

### Spec 声明

在 `lua/specs.lua` 返回插件清单：

```lua
return {
  { src = 'https://github.com/nvim-lua/plenary.nvim' },
  { src = 'https://github.com/saghen/blink.cmp', version = vim.version.range('v1.*') },
  { src = 'https://github.com/neovim/nvim-lspconfig', eager = true },
  { src = 'https://github.com/mason-org/mason.nvim', enabled = require('settings').mason.enable },
  { src = 'https://github.com/...', build = 'make', enabled = function() return vim.fn.executable('git') == 1 end },
}
```

`version` 支持 semver range（`v1.*`）或 git 分支名（`main`）。`enabled` 支持 `boolean` 或 `function → boolean`。`eager = true` 表示启动时立即加入 `runtimepath`，其余插件默认按需懒加载。`build` 指定安装/更新后通过 `PackChanged` 自动执行的构建命令。

`setup.lua` 通过 `require('specs')` 在启动时读取清单；清单加载失败会直接报错。新增需要配置的插件时，同时在 `lua/plugins/` 添加加载与配置。

### 加载和配置

```lua
PackUtils.load({
  name = 'blink.cmp',          -- 必填
  deps = { 'LuaSnip' },        -- 依赖（先于主插件挂载）
  build_cmd = ':TSUpdate',     -- 构建命令
}, function()
  require('blink.cmp').setup({ ... })
end)
```

### 构建系统

`build_cmd` 支持两种形式：

- `:vim-cmd` — 以 `:` 开头，在 Neovim 主线程执行（如 `:TSUpdate`）
- shell 命令 — 异步后台执行（如 `make`, `npm install`）

通过 `.build_done` stamp 文件防止重复构建。`PackChanged` autocmd 在插件更新后自动重新构建。

### 命令

| 命令                    | 说明                                       |
| ----------------------- | ------------------------------------------ |
| `:PkUpdate [plugin...]` | 更新插件，`!` 跳过确认                     |
| `:PkStatus [plugin...]` | 查看版本状态（离线）                       |
| `:PkSync [plugin...]`   | 同步插件到 `nvim-pack-lock.json` 锁定版本  |

### 控制层级

| 参数              | false 时效果                         |
| ----------------- | ------------------------------------ |
| `enabled` (specs) | 不下载、不 `packadd`、不 `config_fn` |
| `enabled` (load)  | 不 `packadd`、不 `config_fn`         |
| `loaded`          | 仅 `packadd`，不执行 `config_fn`     |

## 快捷键

### 通用

| 快捷键      | 功能           |
| ----------- | -------------- |
| `<leader>U` | 重新加载配置   |
| `<leader>R` | 重启 Neovim    |
| `Q`         | 强制退出       |
| `<esc>`     | 清除搜索高亮   |
| `s`         | Flash 代码跳转 |
| `y`         | 高亮复制区域   |

### 窗口管理

| 快捷键         | 功能                |
| -------------- | ------------------- |
| `<leader>wv`   | 垂直分屏            |
| `<leader>wp`   | 水平分屏            |
| `<leader>wc`   | 关闭当前窗口        |
| `<leader>wo`   | 关闭其他窗口        |
| `<leader>w=`   | 窗口等宽            |
| `<leader>w./,` | 调整窗口宽度子模式  |
| `<leader>wj/k` | 调整窗口高度子模式  |
| `<c-h/j/k/l>`  | 窗口跳转            |
| `<c-m-j/k>`    | 当前行上/下移动     |
| `<m-h/j/k/l>`  | Insert 模式光标移动 |

### Buffer

| 快捷键       | 功能            |
| ------------ | --------------- |
| `<tab>`      | 下一个 buffer   |
| `<s-tab>`    | 上一个 buffer   |
| `<leader>bc` | 关闭当前 buffer |
| `<leader>bC` | 关闭其他 buffer |

### 文件搜索

| 快捷键       | 功能               |
| ------------ | ------------------ |
| `<leader>ff` | 智能文件选择       |
| `<leader>fb` | 查找 buffer        |
| `<leader>fo` | 最近文件           |
| `<leader>fw` | 文件内搜索         |
| `<leader>fW` | 当前 buffer 内搜索 |
| `<leader>fh` | 帮助文档搜索       |
| `<leader>fk` | 快捷键搜索         |
| `<leader>fi` | 图标搜索           |
| `<leader>ft` | TODO 注释搜索      |
| `<leader>fd` | 当前 buffer 诊断   |
| `<leader>fs` | 当前文件符号       |
| `<leader>fS` | 工作区符号         |

### 终端

| 快捷键       | 功能                              |
| ------------ | --------------------------------- |
| `<c-t>`      | 打开、聚焦终端或等待一次 tab 操作 |
| `<leader>rf` | 运行当前文件                      |

浮动终端支持多 tab，并使用类似 tmux 的一次性前导键，避免占用 shell 和终端模拟器常用的 `Alt` 组合键：终端隐藏时按 `<C-t>` 直接打开；终端可见但未聚焦时按 `<C-t>` 会先聚焦；已聚焦时按 `<C-t>` 后再输入一个操作键。操作执行后立即结束，不需要额外按 `<Esc>` 退出，也不会安装临时的全局单键映射。

`<leader>rf` 对 Java 仅支持无 `package` 的单文件。带 `package` 的项目请使用 `<leader>jr` (`:JavaRunMain`),或通过 `file.run_cmd.java` 配置自定义运行命令。

| `<C-t>` 后按键 | 功能                |
| -------------- | ------------------- |
| `n`            | 新建 tab            |
| `w` / `x`      | 关闭当前 tab        |
| `l` / `h`      | 下一个 / 上一个 tab |
| `r`            | 重命名当前 tab      |
| `s`            | 从列表选择 tab      |
| `1-9`          | 跳转到第 N 个 tab   |
| `q` / `<C-t>`  | 隐藏整个浮动终端组  |
| `<Esc>`        | 取消本次操作        |

> Codex 与 Antigravity 侧栏的独立快捷键及使用说明请见下方 **Codex & Antigravity 侧栏** 章节；在 Agent 侧栏窗口内按下 `<C-t>` 会直接转发给对应 CLI，不会触发普通浮动终端。

### Git

| 快捷键 | 功能            |
| ------ | --------------- |
| `\g`   | 切换 blame 显示 |
| `C`    | 当前行 blame    |

### 编辑

| 快捷键              | 功能         |
| ------------------- | ------------ |
| `<leader>/`         | 行注释       |
| `<leader><leader>/` | 块注释       |
| `<leader>cc`        | 命名风格转换 |
| `<m-a>`             | 全选         |
| `<m-s>`             | 选中括号内容 |
| `<c-s>`             | 替换光标词   |

### LSP

| 快捷键       | 功能               |
| ------------ | ------------------ |
| `gd`         | 跳转到定义         |
| `gD`         | 跳转到定义（分屏） |
| `gi`         | 跳转到实现         |
| `ge`         | 跳转到下一个诊断   |
| `grr`        | 查找引用           |
| `K`          | 悬浮文档           |
| `<a-cr>`     | 代码操作           |
| `<leader>rn` | 重命名符号         |
| `<leader>th` | 切换内联提示       |

### DAP 调试

| 快捷键                | 功能          |
| --------------------- | ------------- |
| `<leader>du` / `<F1>` | 切换 DAP UI   |
| `<leader>ds` / `<F2>` | 启动/继续     |
| `<leader>di` / `<F3>` | 步入          |
| `<leader>do` / `<F4>` | 步过          |
| `<leader>dO` / `<F5>` | 步出          |
| `<leader>dr` / `<F6>` | 重新开始      |
| `<leader>dQ` / `<F7>` | 终止          |
| `<leader>db`          | 断点          |
| `<leader>dB`          | 条件断点      |
| `<leader>dD`          | 清除所有断点  |
| `<leader>dc`          | 运行到光标    |
| `<leader>dh`          | 悬浮调试信息  |
| `<leader>dq`          | 关闭 DAP 会话 |
| `<leader>dR`          | 切换 REPL     |

### Java

| 快捷键                           | 命令                              | 功能                         |
| -------------------------------- | --------------------------------- | ---------------------------- |
| `<leader>jc`                     | `JavaCompile`                     | jdtls 编译工作区             |
| `<leader>ju`                     | `JavaUpdateConfig`                | 刷新项目配置                 |
| `<leader>jo`                     | `JavaOrganizeImports`             | 整理 imports                 |
| `<leader>jr`                     | `JavaRunMain`                     | 单选或多选运行 Main          |
| —                               | `JavaRunMainArgs`                 | 输入本次参数后运行 Main      |
| `<leader>jd`                     | `JavaDebugMain`                   | DAP 调试 main class          |
| —                               | `JavaDebugMainArgs`               | 输入本次参数后调试 Main      |
| `<leader>js`                     | `JavaStopMain`                    | 多选停止运行中或待启动的服务 |
| —                               | `JavaStopAll`                     | 停止当前项目全部 Run 服务    |
| `<leader>jl`                     | `JavaToggleLogs`                  | 切换运行日志                 |
| —                               | `JavaOpenLog`                     | 选择并恢复日志标签           |
| —                               | `JavaCloseLog`                    | 关闭当前日志标签             |
| `gt` / `gT`、`Tab` / `Shift-Tab` | `JavaNextLog` / `JavaPreviousLog` | 在运行日志面板切换 Main 标签 |
| `<leader>jtc`                    | `JavaTestClass`                   | 运行测试类                   |
| `<leader>jtm`                    | `JavaTestMethod`                  | 运行测试方法                 |
| `<leader>jv`                     | —                                 | 提取变量                     |
| `<leader>jm`                     | —                                 | 提取选区为方法               |

`JavaRunMain` 使用 Snacks 选择器：搜索 Main，`Tab` 勾选，`Ctrl-A` 全选或取消全选，`Enter` 启动选中项；没有勾选时只启动光标所在项。选择列表采用圆角浮窗，按 `Main 名称: 包名` 展示，突出 Main 名称、弱化包名，常显多选标记。服务状态使用不同颜色，参数作为次要信息帮助区分实例；单选调试和日志恢复使用相同样式。各 Main 依次完成启动准备，启动后同时运行；不会等待服务业务就绪或推断依赖顺序。单项失败继续处理其他服务，结束后汇总启动、跳过、失败与取消数量。`JavaDebugMain` 仍然单选，不提供批量调试。

Main 名称列按列表中最长名称对齐，最多占 32 个显示列；过长名称以 `...` 结尾，中文按实际显示宽度计算，窄窗口下名称列会进一步收缩。截断仅影响显示，完整名称仍可搜索，启动目标保持完整。选择器根据格式化后最长条目的显示宽度自动调整，同时为标题、多选标记和左右内边距预留空间；内容宽度默认最多 120 列，并随编辑器缩放受可用宽度约束。

运行实例由模块、完整 Main 类名和实际程序参数列表区分。同一个 Main 带 `start`、`stop` 等不同参数可以分别运行，程序自己解释参数含义；执行 `stop` 参数不会先强制结束另一个实例。完全相同的实例仍在运行时跳过，需要先停止才能重启。日志标签和 buffer 显示名只显示 Main 名称，参数仍保留在服务选择列表中用于区分实例。

运行日志标签栏会随当前 Main 和窗口宽度调整可见范围，用 `‹ / ›` 提示两侧隐藏的标签；过长名称会以省略号缩短。极窄窗口优先显示当前标签。点击标签切换日志，点击各标签的 `` 或执行 `JavaCloseLog` 关闭该标签：服务运行中只隐藏日志并继续记录输出；服务已退出则释放日志 buffer。隐藏的服务退出后仍保留日志，可通过 `JavaOpenLog` 恢复查看，再关闭释放。关闭当前标签会切到相邻标签，最后一个标签关闭后收起面板；`q` 仍然只收起整个面板。`JavaToggleLogs` 没有可见标签时会打开日志选择列表。

`JavaStopMain` 在当前项目的运行中与待启动实例中多选停止，支持与启动列表相同的选择按键。选中项的启动任务会取消，其他任务继续；列表打开期间已完成启动的选中项也会被停止。`JavaStopAll` 一次停止当前项目全部 Run 服务，包含日志被隐藏的服务，并取消 Run 启动任务；其他项目及 DAP 调试任务、会话不受影响。

项目可以通过独立的 `.nvim/java-launch.lua` 为 `JavaRunMain` 和 `JavaDebugMain` 配置类似 IDEA 的 VM Options 与环境变量。`vmOptions`、`envFile` 和 `env` 对所有 Main 生效，`mainClass` 可以按完整类名追加或覆盖配置：

```lua
---@type JavaLaunchConfig
return {
  vmOptions = { '-Xms512m', '-Xmx2g', '-Dspring.profiles.active=dev' },
  envFile = '.env.local',
  env = { LOG_LEVEL = 'debug' },
  mainClass = {
    ['com.example.Application'] = {
      vmOptions = { '-Dserver.port=8081', '-Dfile.encoding=UTF-8' },
      args = { 'start', '--name', 'demo service' },
      env = { FEATURE_FLAG = 'true' },
    },
  },
}
```

VM Options 可以使用字符串或字符串数组；`envFile` 支持项目相对路径或路径数组，并通过 shell 的 `set -a; source ...; set +a` 语义加载。直接配置的 `env` 优先于 `envFile`，Main 专属配置优先于公共配置。该文件不会参与 jdtls LSP 配置合并，也不会在项目加载或 Main 扫描时读取；每次 Run 或 Debug 真正启动前都会重新加载配置及 `envFile`，修改后重新启动 Main 即可生效，无需重启 Neovim，已运行的进程不受影响。

Main 的 `args` 配置程序参数，Run 与 Debug 共用，推荐使用字符串数组保留空参数及参数内的空格；也支持 `args = 'start --name "demo service"'`。参数直接传给 Java，不执行 shell 展开或命令替换；字符串中的引号或转义未完成时会报错并取消该项启动。`JavaRunMainArgs` / `JavaDebugMainArgs` 单选 Main 后以默认参数预填输入框，本次输入覆盖全部程序参数；清空表示不传参数，取消则不构建、不启动。临时输入不会写入配置或跨 Neovim 保存。程序参数在确认启动时固定，排队期间修改配置不会改变待启动实例；VM Options 和环境变量仍在实际启动时加载。

每次执行 `JavaRunMain` 或 `JavaDebugMain` 都会检查项目内已保存的 POM 内容和 Java 源文件列表。新增、删除模块或源文件以及修改依赖配置后，会自动重启当前项目的 JDTLS，等待项目重新导入，再获取 Main 列表；Neovim 和已运行的普通 Java 进程保持打开。普通源码内容编辑不会触发重启，`target` 下的生成文件不参与结构检测。重启期间 Java 补全、诊断会暂时不可用；导入失败或超时会停止本次启动。

选中 Main 后依次完成增量构建、classpath 和运行时解析，复用已有编译输出；检测到 Maven 模块的 `target/classes` 缺失时改用完整构建，以补齐外部 `mvn clean` 删除的输出。构建有错误时停止该项启动，请先修正诊断。运行时优先使用所选 Main 编译输出所属模块 POM 声明的版本及其已配置 JDK，无法定位模块时使用当前 Java buffer 的 POM，无法匹配时再交由 JDTLS 和默认 runtime 回退。同一项目的启动准备会串行执行，以避免多个 Main 并发初始化 Eclipse classpath provider；已经启动的 Main 仍可同时运行。取消启动时，已经开始的 JDTLS 重启会继续完成，以恢复编辑功能。

Java 配置的开发验证命令：`nvim --headless -u NONE -l tests/run_java.lua`。测试会优先加载当前仓库代码，其中真实进程测试需要 `java` 和 `javac`。

### Claude Code

| 快捷键       | 功能            |
| ------------ | --------------- |
| `<leader>ac` | 打开 Claude     |
| `<leader>af` | 聚焦 Claude     |
| `<leader>ar` | 恢复对话        |
| `<leader>aC` | 继续对话        |
| `<leader>am` | 选择模型        |
| `<leader>aq` | 关闭 Claude     |
| `<leader>ab` | 添加当前 buffer |
| `<leader>as` | 发送到 Claude   |
| `<leader>aa` | 接受 diff       |
| `<leader>ad` | 拒绝 diff       |

### Codex & Antigravity 侧栏

| 快捷键（Codex / Agy）       | 功能                    |
| --------------------------- | ----------------------- |
| `<leader>xc` / `<leader>gc` | 打开/隐藏侧栏           |
| `<leader>xf` / `<leader>gf` | 聚焦侧栏                |
| `<leader>xr` / `<leader>gr` | 恢复会话                |
| `<leader>xC` / `<leader>gC` | 继续最近会话            |
| `<leader>xq` / `<leader>gq` | 关闭侧栏                |
| `<leader>xb` / `<leader>gb` | 发送当前文件引用        |
| `<leader>xs` / `<leader>gs` | 发送选区 / 文件树条目   |
| `<leader>xi` / `<leader>gi` | 中断当前轮次            |
| `<leader>xd` / `<leader>gd` | 打开 diff               |
| — / `<leader>gm`            | 选择 Antigravity 模型   |
| — / `<leader>gk`            | Fork Antigravity 会话   |

### HTTP 客户端（内置 IntelliJ / Kulala 兼容）

内置纯 Lua HTTP/HTTPS/GraphQL/SSE/WebSocket/gRPC 客户端、原生 LSP（`http_ls`）与格式化器（`http_fmt`），无需 `rest.nvim` 或外部 HTTP CLI；以下快捷键在 `.http` / `.rest` buffer 中生效，响应默认不抢光标（可用 `<leader>Ro` 聚焦或 `<leader>Rt` 切换）：

#### 1. 快捷键与命令

| 快捷键       | 命令            | 功能                                              |
| ------------ | --------------- | ------------------------------------------------- |
| `<c-cr>`     | `:HttpRun`      | 发送光标所在请求（HTTP / GraphQL / WS / gRPC）    |
| `<leader>Rs` | `:HttpRun`      | 发送光标所在请求（可传 `vertical` / `horizontal`） |
| `<leader>Ra` | `:HttpRunAll`   | 顺序执行当前文件全部请求并汇总测试结果            |
| `<leader>Rl` | `:HttpRunLast`  | 重放上一次请求                                    |
| `<leader>Rx` | `:HttpStop`     | 取消当前请求 / 关闭活跃 WebSocket                 |
| `<leader>Ro` | `:HttpOpen`     | 打开并聚焦响应窗口                                |
| `<leader>Rt` | `:HttpToggle`   | 显示/隐藏响应窗口                                 |
| `<leader>Re` | `:HttpEnv`      | 选择 `http-client.env.json` 环境或 `.env` 文件    |
| `<leader>Ri` | `:HttpEnvInfo`  | 查看当前激活环境及已解析变量                      |
| `<leader>Rh` | `:HttpHistory`  | 浏览请求历史记录（Snacks picker 预览，保留 100 条） |
| `<leader>Rc` | `:HttpCopyCurl` | 将当前请求复制为 cURL 命令                        |
| `<leader>Rp` | `:HttpFromCurl` | 从剪贴板 cURL 导入并格式化为 `.http`              |
| `<leader>Rq` | `:HttpSearch`   | 搜索并跳转到当前文件中的请求                      |
| `]r` / `[r`  | —               | 跳转到下一个 / 上一个请求                         |

- **响应窗口按键**：`<Tab>` / `<S-Tab>` 或 `1`–`6` 切换面板（`1 Body` / `2 Headers`（含重定向链与请求明细）/ `3 Stats`（耗时瀑布图）/ `4 Verbose` / `5 Scripts`（测试断言与日志）/ `6 Raw`）、`y` 复制响应体、`s` 保存响应体、`r` 重放、`q` 关闭。
- **WebSocket 控制台按键**：`i` / `m` / `<CR>` 发送消息、`p` 发送 Ping、`x` 断开连接、`c` 清屏、`y` 复制记录、`q` 关闭并断开。
- **扩展命令**：`:HttpScratch`（全局草稿本）、`:HttpFormat`、`:HttpSaveResponse [path]`、`:HttpClearCookies`、`:HttpGlobalVars`、`:HttpAuthClear`、`:HttpWsSend [msg]`、`:HttpWsClose`、`:HttpImportPostman [path]`、`:HttpImportOpenApi [path]`。

#### 2. LSP 与格式化（`http_ls` / `http_fmt`）

- **诊断**：语法校验、未定义变量、未知动态变量、未设置 OS/dotenv 变量、缺失引用文件/脚本、重复 Header、严格 JSON 与含非引号模板（`{{id}}` / `{{$randomInt}}`）的 JSON 体及 GraphQL 变量块校验。
- **补全与导航**：HTTP 方法、Header 名称与常见值、`# @` 指令、`@var`、环境变量、动态 `$` 变量、`$auth.token(...)` ID 与命名请求引用补全；支持 `K` 悬停文档、`gd` 精确跳转环境 JSON 行、`gO` 文档大纲、Code Action 一键定义缺失变量、以及内联提示自动遮罩私有变量（`••••••`）。
- **格式化**：`conform.nvim` 对 `http` 自动挂载 `http_fmt`（也可用 `:HttpFormat`），保护脚本块与 `{{...}}` 占位符，智能对齐 URL 续行（`?`/`&`）、格式化 JSON（`json_fmt`）及可选 `xmllint` XML 请求体。

#### 3. 环境文件与变量解析

变量解析优先级由高到低为：**请求级局部 `@var` > `run (...) (@k=v)` 覆盖 > `# @prompt` 交互输入 > 会话全局（`client.global`） > 文件顶层 `@var` > `http-client.private.env.json[env]` > `http-client.env.json[env]` > `$shared` 私有/公有 > `.env` 文件**。

- **内置动态变量**：`{{$uuid}}`、`{{$random.uuid}}`、`{{$timestamp}}`、`{{$isoTimestamp}}`、`{{$randomInt}}`、`{{$random.integer(a,b)}}`、`{{$random.float(a,b)}}`、`{{$random.alphabetic(n)}}`、`{{$random.alphanumeric(n)}}`、`{{$random.hexadecimal(n)}}`、`{{$random.email}}`、`{{$random.ipv4}}`、`{{$random.ipv6}}`、`{{$env.VAR}}` / `{{$processEnv.VAR}}`、`{{$dotenv.VAR}}`、`{{$projectRoot}}`、`{{$historyFolder}}`。
- **请求链与响应引用**：通过 `# @name reqId` 命名请求后，可用 `run #reqId` 或 `run ./other.http (#reqId) (@tag=val)` 依赖串联（支持循环依赖检测），并使用 `{{reqId.response.body.$.data.token}}`（JSONPath）或 `{{reqId.response.headers.Content-Type}}` 提取上游响应。

#### 4. 指令与传输特性

| 指令                          | 说明                                                                   |
| ----------------------------- | ---------------------------------------------------------------------- |
| `# @name id`                  | 命名请求以便 `run #id` 或响应引用                                      |
| `# @timeout N [ms\|s\|m]`     | 设置请求总超时时间（例如 `1 s`、`500 ms`）                             |
| `# @connection-timeout N [s]` | 设置 TCP 连接超时时间                                                  |
| `# @no-redirect`              | 禁止自动跟随 HTTP 3xx 重定向                                           |
| `# @no-cookie-jar`            | 本次请求不读取也不写入 Cookie Jar（持久化按项目隔离）                  |
| `# @no-log`                   | 不将本次请求/响应写入历史记录                                          |
| `# @no-auto-encoding`         | 禁用 URL 自动百分号编码（默认会自动转义路径/查询中的中文与空格避免 400） |
| `# @insecure`                 | 跳过 TLS/SSL 证书校验（等价 `curl -k` / `websocat -k` / `grpcurl -insecure`） |
| `# @prompt var 提示语`        | 发送前弹窗交互输入变量值                                               |
| `# @lang=json\|xml\|graphql`  | 覆盖请求体语言解析类型                                                 |
| `# @grpc-plaintext`           | gRPC 使用非 TLS 明文传输                                               |
| `# @grpc-import-path ./proto` | 为 gRPC 添加 `.proto` 搜索目录                                        |

还支持省略 `GET` 的隐式请求、缩进 `?`/`&` 多行 URL、`< ./file` 原样文件体、`<@ ./tpl.json` 模板文件体、`multipart/form-data` 文件分片、`GRAPHQL` 自动打包、SSE 流式渲染（`Accept: text/event-stream`，随时 `<leader>Rx` 中断），以及 `> file` / `>>!` 覆盖落盘与 `>>` 自动递增编号落盘。

#### 5. JS 前/后置脚本（Phase 2）

支持内联 `< {% ... %}` / `> {% ... %}` 与外部脚本 `< ./pre.js` / `> ./post.js`（由 `node` / `bun` / `deno` 异步执行），提供 IntelliJ 兼容 API：

```http
< {%
  const sig = crypto.hmac.sha256().withTextSecret("k").updateWithText("msg").digest().toHex();
  request.variables.set("sig", sig);
  client.global.set("traceTag", "v1");
%}
POST https://httpbin.org/post?sig={{sig}} HTTP/1.1
Content-Type: application/json

{"tag": "{{traceTag}}"}

> {%
  client.log("status=" + response.status);
  client.test("Status is 200", function() {
    client.assert(response.status === 200, "Expected 200");
    client.assert(Boolean(response.body.json.tag));
  });
%}
```

前置脚本支持 `client.exit()` 直接中止当前请求；`crypto` 支持 `sha1`/`sha256`/`sha512`/`md5` 与对应 `crypto.hmac.*`。

#### 6. WebSocket、gRPC、OAuth 2.0 与导入（Phase 3）

- **WebSocket**：支持 `===` 多帧与 `=== wait-for-server` 等待服务端回包再发送下一帧，优先调用 `websocat`，未安装时自动回退内置纯 Node RFC 6455 客户端：
  ```http
  WEBSOCKET wss://echo.websocket.org
  Authorization: Bearer {{token}}

  {"step": 1}
  === wait-for-server
  {"step": 2}
  ```
- **gRPC**：通过 `grpcurl` 执行 `GRPC grpc://...` 或 `GRPC grpcs://...`（支持服务器反射与 `# @grpc-import-path`、Metadata 请求头与后置 JS 断言）：
  ```http
  GRPC grpcs://grpcb.in:443/hello.HelloService/SayHello

  {"greeting": "Neovim"}
  ```
- **OAuth 2.0**：在 `http-client.env.json` / `http-client.private.env.json` 的 `Security.Auth.<id>` 中配置后（支持 `Client Credentials`、`Password`、`Refresh Token` 与 `Authorization Code` + `PKCE S256` 本地回调，自动缓存并支持刷新），请求中直接引用 `Authorization: Bearer {{$auth.token("id")}}` 或 `{{$auth.idToken("id")}}`。
- **导入导出**：`<leader>Rc` / `:HttpCopyCurl` 复制为 cURL；`<leader>Rp` / `:HttpFromCurl` 从剪贴板 cURL 导入；`:HttpImportPostman` 支持 Postman Collection v2.x 与环境转换；`:HttpImportOpenApi` 支持 OpenAPI 3.x / Swagger 2.0（JSON/YAML）自动解析 `$ref` 生成 `.http`。

### 翻译

| 快捷键       | 模式 | 功能       |
| ------------ | ---- | ---------- |
| `<leader>ts` | N/V  | 浮动翻译   |
| `<leader>tr` | N/V  | 翻译并替换 |

### 其他工具

| 快捷键       | 功能                          |
| ------------ | ----------------------------- |
| `<leader>P`  | 图片粘贴（剪贴板 → Markdown） |
| `<leader>fv` | Python venv 选择              |
| `<leader>sl` | 加载最近项目 session          |
| `<leader>sp` | 项目搜索                      |
| `<leader>sh` | 项目历史                      |
| `T`          | 切换 NvimTree 文件树          |
| `<BS>`       | 打开 mini.files               |
| `gx`         | Markdown URL 打开             |
