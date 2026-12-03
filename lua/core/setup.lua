local specs = require('specs')

-- ==============================================================
-- Pack 管理命令
-- ==============================================================

-- 获取所有已安装插件的名称列表(用于 Tab 补全)
local function get_plugin_names(arg_lead)
  local installed = vim.pack.get(nil, { info = false })
  local names = {}
  for _, p in ipairs(installed) do
    local name = p.spec.name
    -- 只添加匹配开头字符串的插件
    if name:lower():find(arg_lead:lower(), 1, true) == 1 then table.insert(names, name) end
  end
  -- 排序让补全列表更整洁
  table.sort(names)
  return names
end

-- :PkUpdate 命令更新插件, 不带参数更新全部, 默认显示审查界面(需按 :w 确认)；可以加 ! 强制直接更新
vim.api.nvim_create_user_command('PkUpdate', function(opts)
  local targets = #opts.fargs > 0 and opts.fargs or nil
  local force = opts.bang -- 如果输入了 PackUpdate! 则 opts.bang 为 true
  if targets then
    vim.notify('Checking updates for: ' .. table.concat(targets, ', '), vim.log.levels.INFO)
  else
    vim.notify('Checking updates for all plugins...', vim.log.levels.INFO)
  end
  vim.pack.update(targets, { force = force })
end, {
  nargs = '*',
  bang = true, -- 声明支持 ! 符号
  complete = get_plugin_names,
  desc = 'Update plugins (use ! to skip confirmation)',
})

-- :PkStatus 命令查看插件当前状态和版本
vim.api.nvim_create_user_command('PkStatus', function(opts)
  local targets = #opts.fargs > 0 and opts.fargs or nil
  vim.pack.update(targets, { offline = true })
end, {
  nargs = '*',
  complete = get_plugin_names,
  desc = 'Check plugin status without downloading',
})

-- :PkSync 命令根据 lock 文件同步插件到锁定版本, 不带参数同步全部, 默认显示审查界面; 可以加 ! 强制直接同步
vim.api.nvim_create_user_command('PkSync', function(opts)
  local targets = #opts.fargs > 0 and opts.fargs or nil
  local force = opts.bang -- PkSync! 直接同步不审查
  if targets then
    vim.notify('Syncing to lockfile: ' .. table.concat(targets, ', '), vim.log.levels.INFO)
  else
    vim.notify('Syncing all plugins to lockfile versions...', vim.log.levels.INFO)
  end
  vim.pack.update(targets, { target = 'lockfile', force = force })
end, {
  nargs = '*',
  bang = true,
  complete = get_plugin_names,
  desc = 'Sync plugins to lockfile versions (use ! to skip confirmation)',
})

-- ==============================================================
-- 插件管理引擎(PackUtils)(暴露给全局, 供 plugins/*.lua 调用)
-- ==============================================================
_G.PackUtils = {
  _in_init = true, -- init.lua 执行期使用 packadd! 避免重复 source plugin/
  is_building = {}, -- 记录各插件的构建状态, 防止重复构建
  is_initialized = {}, -- 记录具体的配置代码块是否已执行
  plugin_loaded = {}, -- 记录插件是否已挂载(避免重复 packadd)
}

local build_cmds = {}
local eager_specs = {}
local cmd_stubs = {}

local function clear_cmd_stubs(name)
  local cmds = cmd_stubs[name]
  if not cmds then return end
  cmd_stubs[name] = nil
  for _, cmd_name in ipairs(cmds) do
    pcall(vim.api.nvim_del_user_command, cmd_name)
  end
end

local function packadd(name)
  if PackUtils._in_init then
    vim.cmd.packadd({ name, bang = true })
  else
    vim.cmd.packadd(name)
  end
end

-- [解析插件名]
function PackUtils.get_name(spec)
  local url = type(spec) == 'table' and spec.src or spec
  return type(spec) == 'table' and spec.name or url:match('([^/]+)$'):gsub('%.git$', '')
end

-- [同步清理] 自动删除孤儿插件(不在 specs 中的已安装插件)
function PackUtils.sync(active_specs)
  local protected_names = {}

  -- 将 specs 中所有插件(含 enabled = false)加入受保护名单
  for _, spec in ipairs(active_specs) do
    protected_names[PackUtils.get_name(spec)] = true
  end

  -- 用 API 获取已安装列表(比文件系统扫描更快更准)
  local installed = vim.pack.get(nil, { info = false })
  local to_delete = {}
  for _, p in ipairs(installed) do
    if not protected_names[p.spec.name] then table.insert(to_delete, p.spec.name) end
  end

  if #to_delete > 0 then
    vim.schedule(function()
      vim.notify('🧹 Clean Up Orphaned Plugins: ' .. table.concat(to_delete, ', '), vim.log.levels.INFO)
      vim.pack.del(to_delete)
    end)
  end
end

-- [动态路径] 获取插件根目录
function PackUtils.get_root(name)
  name = PackUtils.get_name(name)
  local ok, info = pcall(vim.pack.get, { name }, { info = false })
  if ok and info and info[1] and info[1].path and vim.fn.isdirectory(info[1].path) == 1 then return info[1].path end
  local paths = vim.api.nvim_get_runtime_file('pack/*/*/' .. name, true)
  if #paths > 0 then return paths[1] end
  local glob = vim.fn.globpath(vim.o.packpath, 'pack/*/*/' .. name, false, true)
  return glob[1] or nil
end

-- [构建执行] 执行编译任务
function PackUtils.run_build(name, build_cmd)
  name = PackUtils.get_name(name)
  if not build_cmd or PackUtils.is_building[name] then return end
  local path = PackUtils.get_root(name)
  if not path then return end
  local stamp = path .. '/.build_done'
  PackUtils.is_building[name] = true

  if type(build_cmd) == 'function' then
    vim.schedule(function()
      pcall(packadd, name)
      local ok, res, err = pcall(build_cmd, name, path)
      PackUtils.is_building[name] = false
      if not ok then
        vim.notify('❌ ' .. name .. ' setup failed: ' .. tostring(res), vim.log.levels.ERROR)
      elseif res == false then
        if err then vim.notify_once(tostring(err), vim.log.levels.WARN) end
      else
        local f = io.open(stamp, 'w')
        if f then f:close() end
      end
    end)
    return
  end

  -- 判断是否为 Neovim 内部命令 (以 : 开头)
  local is_vim_cmd = false
  local vim_cmd_str = ''

  if type(build_cmd) == 'string' and build_cmd:sub(1, 1) == ':' then
    is_vim_cmd = true
    vim_cmd_str = build_cmd:sub(2)
  elseif type(build_cmd) == 'table' and type(build_cmd[1]) == 'string' and build_cmd[1]:sub(1, 1) == ':' then
    is_vim_cmd = true
    vim_cmd_str = table.concat(build_cmd, ' '):sub(2)
  end

  if is_vim_cmd then
    -- 在当前实例的空闲时执行 vim.cmd
    vim.schedule(function()
      vim.notify('⚙️ Running ' .. name .. ' setup command...', vim.log.levels.INFO)
      -- 确保插件在当前实例已经被加载
      pcall(packadd, name)
      -- 保护执行, 防止命令错误导致编辑器崩溃
      local ok, err = pcall(function() vim.cmd(vim_cmd_str) end)
      PackUtils.is_building[name] = false
      if ok then
        local f = io.open(stamp, 'w')
        if f then f:close() end
        vim.notify('✅ ' .. name .. ' setup success.', vim.log.levels.INFO)
      else
        vim.notify('❌ ' .. name .. ' setup failed: ' .. tostring(err), vim.log.levels.ERROR)
      end
    end)
  else
    local final_cmd = {}
    if type(build_cmd) == 'string' then
      for word in build_cmd:gmatch('%S+') do
        table.insert(final_cmd, word)
      end
    else
      final_cmd = build_cmd
    end
    vim.schedule(function() vim.notify('⚙️ Building ' .. name .. ' (Background)...', vim.log.levels.INFO) end)
    vim.system(final_cmd, { cwd = path }, function(out)
      PackUtils.is_building[name] = false
      if out.code == 0 then
        local f = io.open(stamp, 'w')
        if f then f:close() end
        vim.schedule(function() vim.notify('✅ ' .. name .. ' build success.', vim.log.levels.INFO) end)
      else
        vim.schedule(function() vim.notify('❌ ' .. name .. ' build failed: ' .. (out.stderr or 'Unknown Error'), vim.log.levels.ERROR) end)
      end
    end)
  end
end

-- [健康检查] 如果没标记且有构建命令, 则触发构建
function PackUtils.check_health(name, build_cmd)
  name = PackUtils.get_name(name)
  if not build_cmd then return end
  local path = PackUtils.get_root(name)
  if path then
    local stamp = path .. '/.build_done'
    if vim.fn.filereadable(stamp) == 0 then PackUtils.run_build(name, build_cmd) end
  end
end

-- [辅助] 解析 boolean | function → boolean 参数
local function resolve_flag(val)
  if val == nil then return true end
  if type(val) == 'function' then
    local ok, result = pcall(val)
    return ok and result
  end
  return val
end

-- 全方位防崩加载引擎
---@class PackUtils.PluginSpec
---@field id? string 可选唯一标识
---@field name string 插件名或 src URL
---@field enabled? boolean|fun():boolean 是否启用 (默认 true)
---@field loaded? boolean|fun():boolean 是否执行 config_fn (默认 true)
---@field deps? string[] 依赖插件名列表
---@field build_cmd? string|string[]|fun(name: string, path: string): boolean|nil, string|nil 构建命令
---@param P PackUtils.PluginSpec
---@param config_fn? function 可选配置函数
---@return boolean loaded 插件是否已经完成本次加载配置
function PackUtils.load(P, config_fn)
  P.name = PackUtils.get_name(P.name)
  P.build_cmd = P.build_cmd or build_cmds[P.name]

  -- 生成唯一 call_id, 包含插件名避免包装函数内多插件共用同一行号碰撞
  local info = debug.getinfo(2, 'Sl')
  local call_id = P.id or (P.name .. '@' .. (info.source or 'unknown') .. ':' .. (info.currentline or 0))

  -- 精准拦截: 如果该插件在这处调用已经执行过, 直接跳过
  if PackUtils.is_initialized[call_id] then return true end

  -- specs 中 enabled = false 的插件, 完全跳过
  if PackUtils.disabled_specs and PackUtils.disabled_specs[P.name] then
    PackUtils.is_initialized[call_id] = true
    return true
  end

  -- enabled: boolean | function → boolean, false 时完全跳过(不 packadd、不 config)
  if not resolve_flag(P.enabled) then
    PackUtils.is_initialized[call_id] = true
    return true
  end

  -- deps 规范化
  if P.deps then
    for i, dep in ipairs(P.deps) do
      P.deps[i] = PackUtils.get_name(dep)
    end
  end

  -- 磁盘中找不到, 说明它正在异步克隆下载, 直接静默退出
  if not PackUtils.get_root(P.name) then
    vim.notify('Plugin not found on disk: ' .. P.name, vim.log.levels.DEBUG)
    return false
  end

  -- 插件级操作: 整个生命周期只需做一次的动作 (检查编译和挂载)
  if not PackUtils.plugin_loaded[P.name] then
    clear_cmd_stubs(P.name)
    PackUtils.check_health(P.name, P.build_cmd)

    if P.deps then
      for _, dep in ipairs(P.deps) do
        local dep_ok = pcall(packadd, dep)
        if not dep_ok then vim.notify('Warning: ' .. P.name .. ' dependency [' .. dep .. '] missing', vim.log.levels.WARN) end
      end
    end
    local plugin_ok, plugin_err = pcall(packadd, P.name)
    if not plugin_ok then
      vim.notify('Plugin load failed: ' .. P.name .. '\n' .. tostring(plugin_err), vim.log.levels.ERROR)
      return false
    end
    -- 标记该仓库已挂载
    PackUtils.plugin_loaded[P.name] = true
  end

  -- loaded: boolean | function → boolean, false 时只 packadd 但不执行 config_fn
  if not resolve_flag(P.loaded) then
    PackUtils.is_initialized[call_id] = true
    return true
  end

  -- 保护 Setup 执行: 自由地 require, 如有拼写错误, 这里的 pcall 会完美捕获并报错
  if config_fn then
    local setup_ok, err = pcall(config_fn)
    if not setup_ok then
      vim.notify('Error: ' .. P.name .. ' setup failed:\n' .. tostring(err), vim.log.levels.ERROR)
      return false
    end
  end
  PackUtils.is_initialized[call_id] = true
  return true
end

-- [按命令懒加载] 注册占位命令, 首次执行时加载插件并重放命令
---@param cmds string|string[]
---@param spec PackUtils.PluginSpec
---@param config_fn? function
function PackUtils.on_cmd(cmds, spec, config_fn)
  ---@type string[]
  local cmd_list = type(cmds) == 'table' and cmds or { cmds }
  local plugin_name = PackUtils.get_name(spec.name)
  if PackUtils.disabled_specs and PackUtils.disabled_specs[plugin_name] then return end
  local existing = cmd_stubs[plugin_name]
  if existing then
    vim.list_extend(existing, cmd_list)
  else
    cmd_stubs[plugin_name] = vim.deepcopy(cmd_list)
  end

  local function dispatch(cmd_name, opts)
    clear_cmd_stubs(plugin_name)
    if not PackUtils.load(spec, config_fn) then return end
    if vim.fn.exists(':' .. cmd_name) == 0 then return end
    local prefix = opts.range == 2 and (opts.line1 .. ',' .. opts.line2) or (opts.range == 1 and tostring(opts.line1) or '')
    local bang = opts.bang and '!' or ''
    local args = opts.args ~= '' and (' ' .. opts.args) or ''
    vim.cmd(prefix .. cmd_name .. bang .. args)
  end

  for _, name in ipairs(cmd_list) do
    vim.api.nvim_create_user_command(name, function(opts) dispatch(name, opts) end, {
      nargs = '*',
      range = true,
      bang = true,
    })
  end
end

-- [按 FileType 懒加载] 首次进入对应 FileType 时加载插件
---@param filetypes string|string[]
---@param spec PackUtils.PluginSpec
---@param config_fn? function
function PackUtils.on_ft(filetypes, spec, config_fn)
  vim.api.nvim_create_autocmd('FileType', {
    pattern = filetypes,
    once = true,
    callback = function() PackUtils.load(spec, config_fn) end,
  })
end

-- ==============================================================
-- 执行启动流程
-- ==============================================================

-- 过滤出启用的插件(enabled 支持 boolean | function → boolean)
local active_specs = {}
local pack_specs = {}
PackUtils.disabled_specs = {}
for _, spec in ipairs(specs) do
  local name = PackUtils.get_name(spec)
  if resolve_flag(spec.enabled) then
    table.insert(active_specs, spec)
    table.insert(pack_specs, { src = spec.src, name = spec.name, version = spec.version })
    if spec.build then build_cmds[name] = spec.build end
    if spec.eager then eager_specs[name] = true end
  else
    PackUtils.disabled_specs[name] = true
  end
end

-- 同步清理孤儿插件(仅保护 enabled 的插件)
PackUtils.sync(active_specs)

-- 注册统一构建监听(必须在 vim.pack.add 之前)
vim.api.nvim_create_autocmd('PackChanged', {
  group = vim.api.nvim_create_augroup('PackUtilsBuild', { clear = true }),
  callback = function(ev)
    local name = ev.data and ev.data.spec and ev.data.spec.name
    local kind = ev.data and ev.data.kind
    local cmd = name and build_cmds[name]
    if cmd and (kind == 'install' or kind == 'update') then
      os.remove(ev.data.path .. '/.build_done')
      PackUtils.run_build(name, cmd)
    end
  end,
})

-- 正式下载/注册插件(仅启用的; 非 eager 插件延后按需 packadd)
-- add 对新插件已优先用 lock 文件 rev; 若 lock 无记录才回退到 version spec 匹配最新 tag
vim.pack.add(pack_specs, {
  confirm = false,
  load = function(plug)
    if eager_specs[plug.spec.name] then
      vim.cmd.packadd({ plug.spec.name, bang = true })
      PackUtils.plugin_loaded[plug.spec.name] = true
    end
  end,
})

-- 递归加载 plugins/ 下所有 Lua 文件(含子目录 init.lua)
local function load_plugin_dir(dir, prefix)
  local entries = {}
  for name, type in vim.fs.dir(dir) do
    entries[#entries + 1] = { name = name, type = type }
  end
  table.sort(entries, function(a, b) return a.name < b.name end)

  for _, entry in ipairs(entries) do
    local name, type = entry.name, entry.type
    if type == 'directory' then
      -- 子目录加载 init.lua(如 plugins/tools/ → require('plugins.tools'))
      if vim.fn.filereadable(dir .. '/' .. name .. '/init.lua') == 1 then
        local ok, err = pcall(require, prefix .. '.' .. name)
        if not ok then vim.notify('Failed to load ' .. prefix .. '.' .. name .. ': ' .. tostring(err), vim.log.levels.ERROR) end
      end
    elseif type == 'file' and name:match('%.lua$') and name ~= 'init.lua' then
      local mod = prefix .. '.' .. name:gsub('%.lua$', '')
      local ok, err = pcall(require, mod)
      if not ok then vim.notify('Failed to load ' .. mod .. ': ' .. tostring(err), vim.log.levels.ERROR) end
    end
  end
end

local config_path = vim.fn.stdpath('config') .. '/lua/plugins'
if vim.fn.isdirectory(config_path) == 1 then load_plugin_dir(config_path, 'plugins') end
require('core.startup').resolve()
PackUtils._in_init = false
