# AkironVim 内置自定义扩展说明

本文档集中维护 AkironVim 在 [`lua/extensions/`](../lua/extensions) 下自研的内置扩展模块。这些模块超出纯配置范围，各自包含独立功能逻辑与内部状态，通过 [`lua/core/`](../lua/core) 或 [`lua/plugins/`](../lua/plugins) 按需加载接线；纯静态配置与第三方插件布局声明则保留在 [`lua/configs/`](../lua/configs)（如格式化器配置 `fmt/`、LSP 清单 `lsp-servers.lua`、DAP 适配器 `adapters/` 与 Heirline 栏位布局 `heirline/`）。

> 环境搭建、Nix/Mason 依赖安装与通用快捷键说明请返回 [README.md](../README.md)。

## 目录总览

| 扩展模块 | 路径 | 接线/入口位置 | 核心功能 |
| --- | --- | --- | --- |
| HTTP 客户端 | [`lua/extensions/http/`](../lua/extensions/http) | [`lua/plugins/tools/http.lua`](../lua/plugins/tools/http.lua)、[`lua/plugins/format/conform.lua`](../lua/plugins/format/conform.lua) | IntelliJ / Kulala 兼容 HTTP/GraphQL/WS/gRPC 客户端、原生 LSP（`http_ls`）与格式化器（`http_fmt`） |
| Java 工作流 | [`lua/extensions/java/`](../lua/extensions/java) | [`after/ftplugin/java.lua`](../after/ftplugin/java.lua) | JDTLS 运行时解析、按需启动准备、`.nvim/java-launch.lua` 配置、多实例运行与日志面板 |
| 多标签浮动终端 | [`lua/extensions/terminal/`](../lua/extensions/terminal) | [`lua/plugins/layout/toggleterm.lua`](../lua/plugins/layout/toggleterm.lua) | 基于 toggleterm 的多标签浮动终端组、`Ctrl-t` 一次性前导键、`<leader>rf` 单文件运行器 |
| AI CLI 侧边栏 | [`lua/extensions/agent_sidebar/`](../lua/extensions/agent_sidebar) | [`lua/plugins/edit/codex.lua`](../lua/plugins/edit/codex.lua)、[`lua/plugins/edit/agy.lua`](../lua/plugins/edit/agy.lua) | 通用终端侧边栏引擎（含 `codex.lua` / `agy.lua` 预设），支持会话恢复与代码选区/文件树引用发送 |
| 文件头自动模板 | [`lua/extensions/header.lua`](../lua/extensions/header.lua) | [`lua/core/autocmds.lua`](../lua/core/autocmds.lua) | 新建文件自动插入 14 种语言文件头、Package 自动推导、`settings.toml` 自定义模板与占位符覆盖 |
| 高亮富文本复制 | [`lua/extensions/hlyank/`](../lua/extensions/hlyank) | [`lua/core/mappings.lua`](../lua/core/mappings.lua)、[`lua/core/commands.lua`](../lua/core/commands.lua) | 基于 Tree-sitter / Vim 语法提取颜色，生成 HTML / RTF 写入系统剪贴板（支持 `wl-copy` 与 WSL `powershell.exe`） |
| Tab 级 Buffer 管理 | [`lua/extensions/tabufs.lua`](../lua/extensions/tabufs.lua) | [`lua/plugins/layout/heirline.lua`](../lua/plugins/layout/heirline.lua)、[`lua/configs/heirline/tabline.lua`](../lua/configs/heirline/tabline.lua) | 按 Tab 页隔离的 Buffer 列表（`vim.t.bufs`）、切换、关闭与空 buffer 清理 |
| Tree-sitter 块注释 | [`lua/extensions/block-comment.lua`](../lua/extensions/block-comment.lua) | [`lua/plugins/edit/comment.lua`](../lua/plugins/edit/comment.lua) | 感知 JSX/TSX/Vue/HTML 子语言的块注释 toggle（`<leader><leader>/`） |
| 窗口缩放子模式 | [`lua/extensions/resize.lua`](../lua/extensions/resize.lua) | [`lua/core/mappings.lua`](../lua/core/mappings.lua) | `<leader>w./,`、`<leader>wj/k` 进入临时窗口缩放模式，500ms 无操作或按非子模式键自动退出 |
| 无 LSP 词高亮回退 | [`lua/extensions/hlword.lua`](../lua/extensions/hlword.lua) | [`lua/plugins/lsp.lua`](../lua/plugins/lsp.lua) | 当附着的 LSP 不支持 `documentHighlight` 时基于 `matchadd` 高亮光标下单词 |

---

## 1. HTTP 客户端（内置 IntelliJ / Kulala 兼容）

由 [`lua/extensions/http/`](../lua/extensions/http) 提供，为纯 Lua HTTP/HTTPS/GraphQL/SSE/WebSocket/gRPC 客户端、原生 LSP（`http_ls`）与格式化器（`http_fmt`），无需 `rest.nvim` 或外部 HTTP CLI；以下快捷键在 `.http` / `.rest` buffer 中生效，响应默认不抢光标（可用 `<leader>Ro` 聚焦或 `<leader>Rt` 切换）。

外部工具依赖（`curl`、`node`/`bun`/`deno`、`websocat`、`grpcurl`、`xmllint` 等）见 [README.md 安装说明](../README.md#非-nixoslinux--macos--windows-wsl)。

### 1.1 快捷键与命令

| 快捷键 | 命令 | 功能 |
| --- | --- | --- |
| `<c-cr>` | `:HttpRun` | 发送光标所在请求（HTTP / GraphQL / WS / gRPC） |
| `<leader>Rs` | `:HttpRun` | 发送光标所在请求（可传 `vertical` / `horizontal`） |
| `<leader>Ra` | `:HttpRunAll` | 顺序执行当前文件全部请求并汇总测试结果 |
| `<leader>Rl` | `:HttpRunLast` | 重放上一次请求 |
| `<leader>Rx` | `:HttpStop` | 取消当前请求 / 关闭活跃 WebSocket |
| `<leader>Ro` | `:HttpOpen` | 打开并聚焦响应窗口 |
| `<leader>Rt` | `:HttpToggle` | 显示/隐藏响应窗口 |
| `<leader>Re` | `:HttpEnv` | 选择 `http-client.env.json` 环境或 `.env` 文件 |
| `<leader>Ri` | `:HttpEnvInfo` | 查看当前激活环境及已解析变量 |
| `<leader>Rh` | `:HttpHistory` | 浏览请求历史记录（Snacks picker 预览，保留 100 条） |
| `<leader>Rc` | `:HttpCopyCurl` | 将当前请求复制为 cURL 命令 |
| `<leader>Rp` | `:HttpFromCurl` | 从剪贴板 cURL 导入并格式化为 `.http` |
| `<leader>Rq` | `:HttpSearch` | 搜索并跳转到当前文件中的请求 |
| `]r` / `[r` | — | 跳转到下一个 / 上一个请求 |

- **响应窗口按键**：`<Tab>` / `<S-Tab>` 或 `1`–`6` 切换面板（`1 Body` / `2 Headers`（含重定向链与请求明细）/ `3 Stats`（耗时瀑布图）/ `4 Verbose` / `5 Scripts`（测试断言与日志）/ `6 Raw`）、`y` 复制响应体、`s` 保存响应体、`r` 重放、`q` 关闭。
- **WebSocket 控制台按键**：`i` / `m` / `<CR>` 发送消息、`p` 发送 Ping、`x` 断开连接、`c` 清屏、`y` 复制记录、`q` 关闭并断开。
- **扩展命令**：`:HttpScratch`（全局草稿本）、`:HttpFormat`、`:HttpSaveResponse [path]`、`:HttpClearCookies`、`:HttpGlobalVars`、`:HttpAuthClear`、`:HttpWsSend [msg]`、`:HttpWsClose`、`:HttpImportPostman [path]`、`:HttpImportOpenApi [path]`。

### 1.2 LSP 与格式化（`http_ls` / `http_fmt`）

- **诊断**：语法校验、未定义变量、未知动态变量、未设置 OS/dotenv 变量、缺失引用文件/脚本、重复 Header、严格 JSON 与含非引号模板（`{{id}}` / `{{$randomInt}}`）的 JSON 体及 GraphQL 变量块校验。
- **补全与导航**：HTTP 方法、Header 名称与常见值、`# @` 指令、`@var`、环境变量、动态 `$` 变量、`$auth.token(...)` ID 与命名请求引用补全；支持 `K` 悬停文档、`gd` 精确跳转环境 JSON 行、`gO` 文档大纲、Code Action 一键定义缺失变量、以及内联提示自动遮罩私有变量（`••••••`）。
- **格式化**：`conform.nvim` 对 `http` 自动挂载 `http_fmt`（也可用 `:HttpFormat`），保护脚本块与 `{{...}}` 占位符，智能对齐 URL 续行（`?`/`&`）、格式化 JSON（`json_fmt`）及可选 `xmllint` XML 请求体。

### 1.3 环境文件与变量解析

变量解析优先级由高到低为：**请求级局部 `@var` > `run (...) (@k=v)` 覆盖 > `# @prompt` 交互输入 > 会话全局（`client.global`） > 文件顶层 `@var` > `http-client.private.env.json[env]` > `http-client.env.json[env]` > `$shared` 私有/公有 > `.env` 文件**。

- **内置动态变量**：`{{$uuid}}`、`{{$random.uuid}}`、`{{$timestamp}}`、`{{$isoTimestamp}}`、`{{$randomInt}}`、`{{$random.integer(a,b)}}`、`{{$random.float(a,b)}}`、`{{$random.alphabetic(n)}}`、`{{$random.alphanumeric(n)}}`、`{{$random.hexadecimal(n)}}`、`{{$random.email}}`、`{{$random.ipv4}}`、`{{$random.ipv6}}`、`{{$env.VAR}}` / `{{$processEnv.VAR}}`、`{{$dotenv.VAR}}`、`{{$projectRoot}}`、`{{$historyFolder}}`。
- **请求链与响应引用**：通过 `# @name reqId` 命名请求后，可用 `run #reqId` 或 `run ./other.http (#reqId) (@tag=val)` 依赖串联（支持循环依赖检测），并使用 `{{reqId.response.body.$.data.token}}`（JSONPath）或 `{{reqId.response.headers.Content-Type}}` 提取上游响应。

### 1.4 指令与传输特性

| 指令 | 说明 |
| --- | --- |
| `# @name id` | 命名请求以便 `run #id` 或响应引用 |
| `# @timeout N [ms\|s\|m]` | 设置请求总超时时间（例如 `1 s`、`500 ms`） |
| `# @connection-timeout N [s]` | 设置 TCP 连接超时时间 |
| `# @no-redirect` | 禁止自动跟随 HTTP 3xx 重定向 |
| `# @no-cookie-jar` | 本次请求不读取也不写入 Cookie Jar（持久化按项目隔离） |
| `# @no-log` | 不将本次请求/响应写入历史记录 |
| `# @no-auto-encoding` | 禁用 URL 自动百分号编码（默认会自动转义路径/查询中的中文与空格避免 400） |
| `# @insecure` | 跳过 TLS/SSL 证书校验（等价 `curl -k` / `websocat -k` / `grpcurl -insecure`） |
| `# @prompt var 提示语` | 发送前弹窗交互输入变量值 |
| `# @lang=json\|xml\|graphql` | 覆盖请求体语言解析类型 |
| `# @grpc-plaintext` | gRPC 使用非 TLS 明文传输 |
| `# @grpc-import-path ./proto` | 为 gRPC 添加 `.proto` 搜索目录 |

还支持省略 `GET` 的隐式请求、缩进 `?`/`&` 多行 URL、`< ./file` 原样文件体、`<@ ./tpl.json` 模板文件体、`multipart/form-data` 文件分片、`GRAPHQL` 自动打包、SSE 流式渲染（`Accept: text/event-stream`，随时 `<leader>Rx` 中断），以及 `> file` / `>>!` 覆盖落盘与 `>>` 自动递增编号落盘。

### 1.5 JS 前/后置脚本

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

### 1.6 WebSocket、gRPC、OAuth 2.0 与导入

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

---

## 2. Java 运行与调试工作流

由 [`lua/extensions/java/`](../lua/extensions/java)（入口 [`after/ftplugin/java.lua`](../after/ftplugin/java.lua)）与 `nvim-jdtls` / `nvim-dap` 协同提供。

| 快捷键 | 命令 | 功能 |
| --- | --- | --- |
| `<leader>jc` | `JavaCompile` | jdtls 编译工作区 |
| `<leader>ju` | `JavaUpdateConfig` | 刷新项目配置 |
| `<leader>jo` | `JavaOrganizeImports` | 整理 imports |
| `<leader>jr` | `JavaRunMain` | 单选或多选运行 Main |
| — | `JavaRunMainArgs` | 输入本次参数后运行 Main |
| `<leader>jd` | `JavaDebugMain` | DAP 调试 main class |
| — | `JavaDebugMainArgs` | 输入本次参数后调试 Main |
| `<leader>js` | `JavaStopMain` | 多选停止运行中或待启动的服务 |
| — | `JavaStopAll` | 停止当前项目全部 Run 服务 |
| `<leader>jl` | `JavaToggleLogs` | 切换运行日志 |
| — | `JavaOpenLog` | 选择并恢复日志标签 |
| — | `JavaCloseLog` | 关闭当前日志标签 |
| `gt` / `gT`、`Tab` / `Shift-Tab` | `JavaNextLog` / `JavaPreviousLog` | 在运行日志面板切换 Main 标签 |
| `<leader>jtc` | `JavaTestClass` | 运行测试类 |
| `<leader>jtm` | `JavaTestMethod` | 运行测试方法 |
| `<leader>jv` | — | 提取变量 |
| `<leader>jm` | — | 提取选区为方法 |

### 运行与启动机制说明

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

---

## 3. 多标签浮动终端与文件运行器

由 [`lua/extensions/terminal/`](../lua/extensions/terminal) 与 [`lua/plugins/layout/toggleterm.lua`](../lua/plugins/layout/toggleterm.lua) 提供（另覆盖 `:TermNew`、`:TermRename`、`:TermSelect` 命令以接入 tab 状态管理）。

| 快捷键 | 功能 |
| --- | --- |
| `<c-t>` | 打开、聚焦终端或等待一次 tab 操作 |
| `<leader>rf` | 运行当前文件 |

浮动终端支持多 tab，并使用类似 tmux 的一次性前导键，避免占用 shell 和终端模拟器常用的 `Alt` 组合键：终端隐藏时按 `<C-t>` 直接打开；终端可见但未聚焦时按 `<C-t>` 会先聚焦；已聚焦时按 `<C-t>` 后再输入一个操作键。操作执行后立即结束，不需要额外按 `<Esc>` 退出，也不会安装临时的全局单键映射。

`<leader>rf` 对 Java 仅支持无 `package` 的单文件。带 `package` 的项目请使用 `<leader>jr` (`:JavaRunMain`)，或通过 `file.run_cmd.java` 配置自定义运行命令；对于 `markdown` 则启动 `:LivePreview start`。

| `<C-t>` 后按键 | 功能 |
| --- | --- |
| `n` | 新建 tab |
| `w` / `x` | 关闭当前 tab |
| `l` / `h` | 下一个 / 上一个 tab |
| `r` | 重命名当前 tab |
| `s` | 从列表选择 tab |
| `1-9` | 跳转到第 N 个 tab |
| `q` / `<C-t>` | 隐藏整个浮动终端组 |
| `<Esc>` | 取消本次操作 |

> 在 Agent 侧栏窗口（`claudecode` / `codex-terminal` / `agy-terminal`）内按下 `<C-t>` 会直接转发给对应 CLI，不会触发普通浮动终端。

---

## 4. AI CLI 侧边栏（Codex & Antigravity）

通用侧边栏引擎位于 [`lua/extensions/agent_sidebar/`](../lua/extensions/agent_sidebar)，其中 `codex.lua` 与 `agy.lua` 为两个内置 CLI 预设，分别由 [`lua/plugins/edit/codex.lua`](../lua/plugins/edit/codex.lua) 与 [`lua/plugins/edit/agy.lua`](../lua/plugins/edit/agy.lua) 懒加载并注册 `:Codex*` / `:Agy*` 用户命令。

| 快捷键（Codex / Agy） | 功能 | 命令（Codex / Agy） |
| --- | --- | --- |
| `<leader>xc` / `<leader>gc` | 打开/隐藏侧栏 | `:Codex` / `:Agy` |
| `<leader>xf` / `<leader>gf` | 聚焦侧栏 | `:CodexFocus` / `:AgyFocus` |
| — / `<leader>gn` | 新建会话 | `:CodexNew` / `:AgyNew` |
| `<leader>xr` / `<leader>gr` | 恢复会话 | `:CodexResume` / `:AgyResume` |
| `<leader>xC` / `<leader>gC` | 继续最近会话 | `:CodexContinue` / `:AgyContinue` |
| `<leader>xq` / `<leader>gq` | 关闭侧栏 | `:CodexClose` / `:AgyClose` |
| `<leader>xb` / `<leader>gb` | 发送当前文件引用 | `:CodexAdd %` / `:AgyAdd %` |
| `<leader>xs` / `<leader>gs` | 发送选区（Visual）/ 文件树条目（NvimTree 等） | `:CodexSend` / `:AgySend`（树中调用 `CodexTreeAdd` / `AgyTreeAdd`） |
| `<leader>xi` / `<leader>gi` | 中断当前轮次 | `:CodexInterrupt` / `:AgyInterrupt` |
| `<leader>xd` / `<leader>gd` | 打开 diff | `:CodexDiff` / `:AgyDiff` |
| — / `<leader>gm` | 选择 Antigravity 模型 | `:AgyModel` |
| — / `<leader>gk` | Fork Antigravity 会话 | `:AgyFork` |

---

## 5. 文件头自动模板

文件头模板由 [`lua/extensions/header.lua`](../lua/extensions/header.lua) 自动管理，并在 [`lua/core/autocmds.lua`](../lua/core/autocmds.lua) 中通过 `AutoFileHeader` autocmd 延迟触发：新建空文件打开时自动插入对应语言文件头。

**内置模板（14 种语言）：**

| 文件类型 | 模板语言 |
| --- | --- |
| `python` | Python docstring |
| `lua` | `--` 行注释 |
| `javascript` | `/** */` 块注释 (JSX/TSX 也适用) |
| `java` | Javadoc 风格，含 `package` / `public class` |
| `kotlin` | Javadoc 风格，含 `package` / `class` |
| `scala` | Javadoc 风格，含 `package` / `class` |
| `go` | `//` 行注释，含 `package` |
| `csharp` | `///` XML 注释，含 `namespace` / `class` |
| `c` | `/* */` 块注释 (C++ 也适用) |
| `rust` | 版权行 + `//!` 模块摘要 (clap 风格) |
| `ruby` | `#` 行注释 |
| `bash` | `#` 行注释 (sh/zsh 也适用) |
| `swift` | `//` 行注释 |
| `zig` | `//` 行注释 |

**`ft_map` 别名：** 以下文件类型自动映射到同名模板，无需单独配置：

| 原始文件类型 | 映射到 |
| --- | --- |
| `typescript` | `javascript` |
| `javascriptreact` | `javascript` |
| `typescriptreact` | `javascript` |
| `cpp` | `c` |
| `sh` | `bash` |
| `zsh` | `bash` |

**支持的占位符：**

| 占位符 | 说明 |
| --- | --- |
| `{USER}` | 作者名，优先级: `header.env.USER` > `$USER` / `$USERNAME` |
| `{DATE}` | 文件创建日期，默认格式 `%Y-%m-%d` |
| `{TIME}` | 文件创建时间，默认格式 `%H:%M:%S` |
| `{DATE:fmt}` | 自定义日期格式，如 `{DATE:%Y/%m/%d}` |
| `{TIME:fmt}` | 自定义时间格式，如 `{TIME:%H:%M}` |
| `{FILE_NAME}` | 文件名（不含扩展名） |
| `{CLASS}` | 类名（默认同文件名，Java/Kotlin/Scala/C# 模板使用） |
| `{PACKAGE}` | 根据文件路径自动推导的包名/命名空间（为空时整行删除） |

**Package 自动推导：** Java/Kotlin/Scala/Go/C# 文件根据文件路径自动推导 `package` / `namespace`：

| 语言 | 项目标记文件 | 源码目录 |
| --- | --- | --- |
| Java | `pom.xml`, `build.gradle` | `src/main/java` |
| Kotlin | `pom.xml`, `build.gradle(.kts)` | `src/main/kotlin` |
| Scala | `pom.xml`, `build.gradle`, `build.sbt` | `src/main/scala` |
| Go | `go.mod` | `.` |
| C# | `*.csproj`, `*.sln` | `.` |

**自定义模板与变量覆盖（`settings.toml`）：**

在 `settings.toml` 中添加 `[header.tmpl]` 节覆盖任意语言模板（只覆盖需要修改的语言即可，其余继续使用内置默认值）：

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

在 `[header.env]` 中可覆盖 `{USER}` 等内置占位符或自定义任意新占位符（例如定义 `COMPANY = "..."` 后即可在模板中使用 `{COMPANY}`）：

```toml
[header.env]
USER = "tom"
```

---

## 6. 高亮富文本复制（`hlyank`）

由 [`lua/extensions/hlyank/`](../lua/extensions/hlyank)（含 `init.lua`、`colors.lua`、`render.lua`）提供：提取目标行范围内的 Tree-sitter 捕获组或 Vim 语法高亮颜色，分别渲染为富文本 HTML 与 RTF，并按运行环境写入系统剪贴板（Wayland 下通过 `wl-copy --type text/html`，WSL 下通过 `powershell.exe` 写入 `CF_RTF` + `CF_UNICODETEXT` 以便直接粘贴进 Word/Office 等富文本编辑器并保留语法着色）。

- **Visual 快捷键**：`<leader>y`（复制当前选区高亮代码到剪贴板）。
- **命令**：`:[range]CopyHighlighted`（传入行范围时复制选区，不传范围时复制整个当前 buffer）。

---

## 7. Tab 级 Buffer 管理（`tabufs`）

由 [`lua/extensions/tabufs.lua`](../lua/extensions/tabufs.lua) 提供，与 [`lua/configs/heirline/tabline.lua`](../lua/configs/heirline/tabline.lua) 及 [`lua/plugins/layout/heirline.lua`](../lua/plugins/layout/heirline.lua) 配合工作：

- 按 Tab 页隔离维护各自可见的 buffer 列表（`vim.t.bufs`），过滤终端、浮窗和工具侧边栏等特殊 buffer。
- 处理切换、安全关闭、多 Tab 页切换（使用 Tab 句柄避免序号漂移）及关闭最后一个有效 buffer 后遗留空白 `[No Name]` buffer 的清理。
- **默认映射**：`<tab>` 下一个 buffer、`<s-tab>` 上一个 buffer、`<leader>bc` 关闭当前 buffer、`<leader>bC` 关闭当前 Tab 的其他 buffer。

---

## 8. Tree-sitter 块注释（`block-comment`）

由 [`lua/extensions/block-comment.lua`](../lua/extensions/block-comment.lua) 提供，配合 [`lua/plugins/edit/comment.lua`](../lua/plugins/edit/comment.lua) 注册映射：

- `<leader><leader>/`（Normal 模式支持 `[count]`，Visual 模式自动取选区首尾行）切换块注释。
- 支持基于 Tree-sitter 子语言的语言判定（例如在 JSX/TSX 表达式或 Vue/HTML 嵌入脚本中自动使用所在子语言的块注释定界符，并在 HTML `<!-- ... -->` 内部安全转义嵌套标记）。

---

## 9. 窗口缩放子模式（`resize`）

由 [`lua/extensions/resize.lua`](../lua/extensions/resize.lua) 提供，在 [`lua/core/mappings.lua`](../lua/core/mappings.lua) 初始化：

- 按 `<leader>w.` / `<leader>w,`（宽度）或 `<leader>wj` / `<leader>wk`（高度）执行首次步长缩放（默认步长 `10`），并进入临时缩放子模式。
- 在子模式激活期间，直接连按同一对缩放键（`.` / `,` 或 `j` / `k`）即可连续调整，无需重复前缀。
- 闲置 `500ms` 无操作或按下任何非子模式键时自动清理临时映射并退出。

---

## 10. 无 LSP 词高亮回退（`hlword`）

由 [`lua/extensions/hlword.lua`](../lua/extensions/hlword.lua) 提供，接入 [`lua/plugins/lsp.lua`](../lua/plugins/lsp.lua) 的 `CursorHold` / `CursorMoved` / `LspDetach` 事件：当当前 buffer 附着的 LSP 客户端不支持 `textDocument/documentHighlight` 时，自动使用 `vim.fn.matchadd('LspReferenceText', ...)` 基于精准词边界高亮光标下单词。
