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

> 内置自研扩展插件（HTTP 客户端、Java 运行器、多标签浮动终端、Codex/Antigravity 侧边栏、自动文件头、富文本复制、Tab 级 Buffer 管理、TS 块注释、窗口缩放子模式等）的详细说明与全部快捷键见 [docs/extensions.md](./docs/extensions.md)。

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

对于低配服务器，可设置 `profile = "minimal"` 并与宿主配置开关联动，仅保留基础编辑工具（含 `curl`、`wl-clipboard`、`imagemagick`、`translate-shell`）与 C 编译器（`stdenv.cc`，用于按需编译 treesitter parser），断开 LSP/DAP/Formatter、可选开发运行时工具（`nodejs` / `websocat` / `grpcurl`）及 `JAVA_LOMBOK`/`VSC_*` 闭包依赖，同时自动将 `[features]` 中的 `lsp` / `dap` / `formatters` 设为 `false`，同步关闭 Neovim 侧对应插件与功能：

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

新建空文件时由 [`lua/extensions/header.lua`](./lua/extensions/header.lua) 自动插入对应语言的文件头（支持 14 种内置模板、`{PACKAGE}` 自动推导、以及 `settings.toml` 的 `[header.tmpl]` 与 `[header.env]` 覆盖）。

详细模板清单、占位符与配置示例见 [docs/extensions.md — 文件头自动模板](./docs/extensions.md#5-文件头自动模板)。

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
│   ├── ftplugin/           # 按文件类型加载（java, markdown, rest_nvim_result）
│   ├── lsp/                # 原生 vim.lsp.config 服务器配置
│   └── plugin/lsp.lua      # LSP 服务器启用
├── docs/
│   ├── adr/                # 架构决策记录
│   └── extensions.md       # 自研内置扩展功能说明
├── lua/
│   ├── configs/            # 纯静态配置与第三方插件声明配置
│   │   ├── adapters/       # DAP 调试适配器（cpp, node）
│   │   ├── fmt/            # 外部格式化工具配置文件
│   │   ├── heirline/       # 状态栏与标签栏组件配置（statusline, tabline）
│   │   └── lsp-servers.lua # LSP 服务器清单
│   ├── extensions/         # 自研内置扩展模块（详细说明见 docs/extensions.md）
│   │   ├── agent_sidebar/  # 通用 AI CLI 侧边栏（含 codex, agy 预设）
│   │   ├── block-comment.lua # Tree-sitter 块注释切换
│   │   ├── header.lua      # 自动文件头模板
│   │   ├── hlword.lua      # 无 LSP 词高亮回退
│   │   ├── hlyank/         # 高亮富文本复制（HTML / RTF）
│   │   ├── http/           # 内置 HTTP/WS/gRPC 客户端、LSP 与格式化器
│   │   ├── java/           # Java 运行时解析、启动准备与多实例运行器
│   │   ├── resize.lua      # 窗口缩放子模式
│   │   ├── tabufs.lua      # Tab 级 Buffer 列表与生命周期管理
│   │   └── terminal/       # 多标签浮动终端与文件运行器
│   ├── core/               # 核心配置（options, mappings, autocmds, PackUtils）
│   ├── plugins/            # 插件装配层（第三方加载与自研扩展接线）
│   │   ├── docs/           # 文档工具
│   │   ├── edit/           # 编辑增强与 AI 侧栏接线
│   │   ├── format/         # 格式化器配置（conform, spotless, sql）
│   │   ├── layout/         # 布局/UI
│   │   ├── navigation/     # 导航
│   │   ├── tools/          # 工具集成
│   │   ├── ui/             # 界面美化
│   │   └── workspace/      # 工作区
│   ├── theme/              # 内置 Monokai Pro 配色方案
│   ├── settings.lua        # settings.toml 解析器
│   ├── specs.lua           # 插件清单（仓库、版本、启用条件）
│   └── utils.lua           # 工具函数
├── snippets/               # 代码片段
├── tests/                  # 独立 headless 回归测试套件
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

多标签浮动终端操作键位与单文件运行器详情见 [docs/extensions.md — 多标签浮动终端与文件运行器](./docs/extensions.md#3-多标签浮动终端与文件运行器)。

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

由 JDTLS 与自研 [`lua/extensions/java/`](./lua/extensions/java) 协同提供编译、批量运行/调试 Main、日志标签面板与 `.nvim/java-launch.lua` 配置支持。常用快捷键：`<leader>jr` 运行 Main、`<leader>jd` 调试 Main、`<leader>js` 停止服务、`<leader>jl` 切换运行日志、`<leader>jc` 编译工作区、`<leader>ju` 刷新项目配置、`<leader>jo` 整理 imports。

完整命令、运行机制与测试说明见 [docs/extensions.md — Java 运行与调试工作流](./docs/extensions.md#2-java-运行与调试工作流)。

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

内置通用 AI CLI 侧边栏（[`lua/extensions/agent_sidebar/`](./lua/extensions/agent_sidebar)），常用入口：`<leader>xc` / `<leader>gc` 打开隐藏侧栏、`<leader>xf` / `<leader>gf` 聚焦、`<leader>xb` / `<leader>gb` 发送文件引用、`<leader>xs` / `<leader>gs` 发送选区或文件树条目。

完整快捷键与 `:Codex*` / `:Agy*` 命令见 [docs/extensions.md — AI CLI 侧边栏](./docs/extensions.md#4-ai-cli-侧边栏codex--antigravity)。

### HTTP 客户端

内置纯 Lua HTTP/HTTPS/GraphQL/SSE/WebSocket/gRPC 客户端、原生 LSP（`http_ls`）与格式化器（`http_fmt`），位于 [`lua/extensions/http/`](./lua/extensions/http)。常用快捷键：`<c-cr>` / `<leader>Rs` 发送请求、`<leader>Re` 切换环境、`<leader>Rt` 切换响应窗口、`<leader>Rh` 浏览历史。

完整快捷键、环境解析、指令、JS 前后置脚本、WS/gRPC 与 OAuth 2.0 说明见 [docs/extensions.md — HTTP 客户端](./docs/extensions.md#1-http-客户端内置-intellij--kulala-兼容)。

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
