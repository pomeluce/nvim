---@class HttpEnv.Location
---@field file string
---@field row integer 0-indexed
---@field col integer 0-indexed

---@class HttpEnv.ResolvedVar
---@field name string
---@field raw_value string
---@field value string expanded value
---@field source string human-readable source label
---@field is_private boolean
---@field location? HttpEnv.Location

local M = {}

---@type table<string, string> root_dir -> active IntelliJ env name
local active_env_by_root = {}

---@type table<string, { mtime: number, data: table }>
local json_cache = {}

---@type table<string, { mtime: number, vars: table<string, { value: string, location: HttpEnv.Location }> }>
local dotenv_cache = {}

---@param path string
---@return string[]?
local function read_lines(path)
  if vim.fn.filereadable(path) ~= 1 then return nil end
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or type(lines) ~= 'table' then return nil end
  return lines
end

---@param path string
---@return number
local function get_mtime(path)
  local st = vim.uv.fs_stat(path)
  if not st or not st.mtime then return -1 end
  return (st.mtime.sec or 0) * 1000000000 + (st.mtime.nsec or 0)
end

---Index top-level env sections and their child variable keys with exact 0-indexed positions.
---@param lines string[]
---@param file string
---@return table<string, table<string, HttpEnv.Location>>
local function index_env_json_locations(lines, file)
  local locs = {} ---@type table<string, table<string, HttpEnv.Location>>
  local depth = 0
  local current_env = nil ---@type string?

  for row0 = 0, #lines - 1 do
    local line = lines[row0 + 1] or ''
    local i = 1
    local len = #line

    while i <= len do
      local ch = line:sub(i, i)
      if ch == '"' then
        local start_i = i
        i = i + 1
        while i <= len do
          local sc = line:sub(i, i)
          if sc == '\\' then
            i = i + 2
          elseif sc == '"' then
            i = i + 1
            break
          else
            i = i + 1
          end
        end
        local raw_str = line:sub(start_i + 1, i - 2)
        local after = line:sub(i)
        if after:match('^%s*:') then
          if depth == 1 then
            current_env = raw_str
            locs[current_env] = locs[current_env] or {}
          elseif depth == 2 and current_env then
            locs[current_env][raw_str] = { file = file, row = row0, col = start_i }
          end
        end
      elseif ch == '{' or ch == '[' then
        depth = depth + 1
        i = i + 1
      elseif ch == '}' or ch == ']' then
        depth = math.max(0, depth - 1)
        if depth <= 1 then current_env = nil end
        i = i + 1
      else
        i = i + 1
      end
    end
  end

  return locs
end

---@param path string
---@return { envs: table<string, table<string, any>>, locations: table<string, table<string, HttpEnv.Location>> }?
local function load_env_json(path)
  if vim.fn.filereadable(path) ~= 1 then return nil end
  local mtime = get_mtime(path)
  local cached = json_cache[path]
  if cached and cached.mtime == mtime then return cached.data end

  local lines = read_lines(path)
  if not lines then return nil end

  local ok, decoded = pcall(vim.json.decode, table.concat(lines, '\n'))
  if not ok or type(decoded) ~= 'table' then return nil end

  local data = {
    envs = decoded,
    locations = index_env_json_locations(lines, path),
  }
  json_cache[path] = { mtime = mtime, data = data }
  return data
end

---@param path string
---@return table<string, { value: string, location: HttpEnv.Location }>
local function load_dotenv(path)
  if vim.fn.filereadable(path) ~= 1 then return {} end
  local mtime = get_mtime(path)
  local cached = dotenv_cache[path]
  if cached and cached.mtime == mtime then return cached.vars end

  local lines = read_lines(path)
  if not lines then return {} end

  local vars = {} ---@type table<string, { value: string, location: HttpEnv.Location }>
  for row0 = 0, #lines - 1 do
    local line = lines[row0 + 1] or ''
    if not line:match('^%s*#') and not line:match('^%s*$') then
      local key, raw_val = line:match('^%s*export%s+([%w_%.%-]+)%s*=%s*(.*)$')
      if not key then
        key, raw_val = line:match('^%s*([%w_%.%-]+)%s*=%s*(.*)$')
      end
      if key and raw_val then
        local val = vim.trim(raw_val)
        local q = val:sub(1, 1)
        if (q == '"' or q == "'") and val:sub(-1) == q and #val >= 2 then
          val = val:sub(2, -2)
        else
          -- Strip trailing inline comment for unquoted values
          val = vim.trim((val:gsub('%s+#.*$', '')))
        end
        local ks = line:find(key, 1, true)
        vars[key] = {
          value = val,
          location = { file = path, row = row0, col = ks and (ks - 1) or 0 },
        }
      end
    end
  end

  dotenv_cache[path] = { mtime = mtime, vars = vars }
  return vars
end

---@param bufnr? integer
---@return string dir
---@return string root
function M.get_paths(bufnr)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local bufname = vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_get_name(bufnr) or ''
  local dir = (bufname ~= '' and vim.fs.dirname(bufname)) or vim.uv.cwd() or '.'
  local root = vim.fs.root(dir, { 'http-client.env.json', 'http-client.private.env.json', '.git' }) or dir
  return dir, root
end

---@param dir string
---@param root string
---@param filename string
---@return string?
local function find_upward(dir, root, filename)
  local found = vim.fs.find(filename, { path = dir, upward = true, stop = vim.fs.dirname(root), type = 'file' })
  if found and found[1] then return found[1] end
  local direct = root .. '/' .. filename
  if vim.fn.filereadable(direct) == 1 then return direct end
  return nil
end

---@param bufnr? integer
---@return { dir: string, root: string, public_file?: string, private_file?: string, dotenv_file?: string }
function M.discover_files(bufnr)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local dir, root = M.get_paths(bufnr)
  local public_file = find_upward(dir, root, 'http-client.env.json')
  local private_file = find_upward(dir, root, 'http-client.private.env.json')

  local dotenv_file = nil ---@type string?
  if vim.api.nvim_buf_is_valid(bufnr) then
    local b_env = vim.b[bufnr]._rest_nvim_env_file or vim.b[bufnr].rest_env_file
    if type(b_env) == 'string' and b_env ~= '' and vim.fn.filereadable(b_env) == 1 then dotenv_file = b_env end
  end
  if not dotenv_file then dotenv_file = find_upward(dir, root, '.env') end

  return {
    dir = dir,
    root = root,
    public_file = public_file,
    private_file = private_file,
    dotenv_file = dotenv_file,
  }
end

---@param bufnr? integer
---@return string[]
function M.list_envs(bufnr)
  local files = M.discover_files(bufnr)
  local seen = {} ---@type table<string, boolean>
  local names = {} ---@type string[]

  local paths = {} ---@type string[]
  if files.public_file then paths[#paths + 1] = files.public_file end
  if files.private_file then paths[#paths + 1] = files.private_file end

  for _, path in ipairs(paths) do
    local parsed = load_env_json(path)
    if parsed then
      for env_name, tbl in pairs(parsed.envs) do
        if type(tbl) == 'table' and env_name ~= '$shared' and not seen[env_name] then
          seen[env_name] = true
          names[#names + 1] = env_name
        end
      end
    end
  end

  table.sort(names)
  return names
end

---@param bufnr? integer
---@return string?
function M.get_active_env(bufnr)
  local _, root = M.get_paths(bufnr)
  if active_env_by_root[root] then return active_env_by_root[root] end

  local envs = M.list_envs(bufnr)
  if #envs == 0 then return nil end

  local preferred = { 'dev', 'development', 'local', 'test', 'staging' }
  local set = {} ---@type table<string, boolean>
  for _, e in ipairs(envs) do
    set[e] = true
  end
  for _, p in ipairs(preferred) do
    if set[p] then
      active_env_by_root[root] = p
      return p
    end
  end

  active_env_by_root[root] = envs[1]
  return envs[1]
end

---@param bufnr integer?
---@param env_name string
function M.set_active_env(bufnr, env_name)
  local _, root = M.get_paths(bufnr)
  active_env_by_root[root] = env_name
end

---@param v any
---@return string
local function stringify_val(v)
  if type(v) == 'string' then return v end
  if type(v) == 'number' or type(v) == 'boolean' then return tostring(v) end
  if type(v) == 'table' then
    local ok, encoded = pcall(vim.json.encode, v)
    if ok then return encoded end
  end
  return tostring(v)
end

---@param doc? HttpParser.Document
---@param bufnr? integer
---@param section_row? integer 0-indexed
---@return table<string, HttpEnv.ResolvedVar>
local function collect_raw_vars(doc, bufnr, section_row)
  local vars = {} ---@type table<string, HttpEnv.ResolvedVar>
  local files = M.discover_files(bufnr)
  local active_env = M.get_active_env(bufnr)
  local buf_path = (bufnr and bufnr ~= 0 and vim.api.nvim_buf_is_valid(bufnr)) and vim.api.nvim_buf_get_name(bufnr) or ''

  local function put(name, val, source, is_private, location)
    if vars[name] then return end
    local str = stringify_val(val)
    vars[name] = {
      name = name,
      raw_value = str,
      value = str,
      source = source,
      is_private = is_private,
      location = location,
    }
  end

  -- 1. In-file @var declarations (latest declaration at or before section_row, or file-level)
  if doc then
    local best_by_name = {} ---@type table<string, HttpParser.VarDecl>
    local cur_sec = section_row and require('extensions.http.parser').section_at(doc, section_row) or nil
    for _, sec in ipairs(doc.sections) do
      for _, decl in ipairs(sec.vars) do
        local visible = decl.is_file_level or not cur_sec or (sec.index == cur_sec.index and (not section_row or decl.row <= section_row))
        if visible then
          local prev = best_by_name[decl.name]
          if not prev or decl.row >= prev.row then best_by_name[decl.name] = decl end
        end
      end
    end
    for name, decl in pairs(best_by_name) do
      put(name, decl.value, 'file @var', false, buf_path ~= '' and { file = buf_path, row = decl.row, col = decl.name_start_col } or nil)
    end
  end

  -- 1b. Session global variables (from client.global / runtime)
  local rt = package.loaded['extensions.http.runtime']
  if rt and rt.all_globals then
    for k, v in pairs(rt.all_globals()) do
      put(k, v, 'session global', false, nil)
    end
  end

  -- 2. http-client.private.env.json [active_env]
  local private_data = files.private_file and load_env_json(files.private_file) or nil
  local public_data = files.public_file and load_env_json(files.public_file) or nil

  if private_data and active_env and type(private_data.envs[active_env]) == 'table' then
    local loc_map = private_data.locations[active_env] or {}
    for k, v in pairs(private_data.envs[active_env]) do
      if k ~= 'Security' then put(k, v, 'private.env [' .. active_env .. ']', true, loc_map[k]) end
    end
  end

  -- 3. http-client.env.json [active_env]
  if public_data and active_env and type(public_data.envs[active_env]) == 'table' then
    local loc_map = public_data.locations[active_env] or {}
    for k, v in pairs(public_data.envs[active_env]) do
      if k ~= 'Security' then put(k, v, 'env [' .. active_env .. ']', false, loc_map[k]) end
    end
  end

  -- 4. http-client.private.env.json [$shared]
  if private_data and type(private_data.envs['$shared']) == 'table' then
    local loc_map = private_data.locations['$shared'] or {}
    for k, v in pairs(private_data.envs['$shared']) do
      if k ~= 'Security' then put(k, v, 'private.env [$shared]', true, loc_map[k]) end
    end
  end

  -- 5. http-client.env.json [$shared]
  if public_data and type(public_data.envs['$shared']) == 'table' then
    local loc_map = public_data.locations['$shared'] or {}
    for k, v in pairs(public_data.envs['$shared']) do
      if k ~= 'Security' then put(k, v, 'env [$shared]', false, loc_map[k]) end
    end
  end

  -- 6. Active .env file (rest.nvim / project fallback)
  if files.dotenv_file then
    local dotenv_vars = load_dotenv(files.dotenv_file)
    local short_name = vim.fs.basename(files.dotenv_file)
    for k, entry in pairs(dotenv_vars) do
      put(k, entry.value, short_name, false, entry.location)
    end
  end

  return vars
end

---@param value string
---@param raw_vars table<string, HttpEnv.ResolvedVar>
---@param bufnr? integer
---@param visited table<string, boolean>
---@param depth integer
---@return string
local function expand_value(value, raw_vars, bufnr, visited, depth)
  if depth > 8 or not value:find('{{', 1, true) then return value end
  return (
    value:gsub('{{(.-)}}', function(inner)
      local name = vim.trim(inner)
      if visited[name] then return '{{' .. name .. '}}' end

      -- Support $env.VAR and $dotenv.VAR inside values
      local env_key = name:match('^%$env%.([%w_%.%-]+)$') or name:match('^%$processEnv%.([%w_%.%-]+)$')
      if env_key then return vim.env[env_key] or ('{{' .. name .. '}}') end

      local dotenv_key = name:match('^%$dotenv%.([%w_%.%-]+)$')
      if dotenv_key then
        local files = M.discover_files(bufnr)
        if files.dotenv_file then
          local dv = load_dotenv(files.dotenv_file)
          if dv[dotenv_key] then return dv[dotenv_key].value end
        end
        return '{{' .. name .. '}}'
      end

      local entry = raw_vars[name]
      if not entry then return '{{' .. name .. '}}' end

      visited[name] = true
      local expanded = expand_value(entry.raw_value, raw_vars, bufnr, visited, depth + 1)
      visited[name] = nil
      return expanded
    end)
  )
end

---@param bufnr? integer
---@return table<string, { value: string, location: HttpEnv.Location }>
function M.dotenv_vars(bufnr)
  local files = M.discover_files(bufnr)
  if not files.dotenv_file then return {} end
  return load_dotenv(files.dotenv_file)
end

---@param doc? HttpParser.Document
---@param bufnr? integer
---@param section_row? integer 0-indexed
---@return table<string, HttpEnv.ResolvedVar>
function M.all_vars(doc, bufnr, section_row)
  local raw_vars = collect_raw_vars(doc, bufnr, section_row)
  for name, entry in pairs(raw_vars) do
    local visited = { [name] = true }
    entry.value = expand_value(entry.raw_value, raw_vars, bufnr, visited, 1)
  end
  return raw_vars
end

---@param doc? HttpParser.Document
---@param bufnr? integer
---@param var_name string
---@param section_row? integer 0-indexed
---@return HttpEnv.ResolvedVar?
function M.resolve(doc, bufnr, var_name, section_row)
  -- Check $env.VAR / $processEnv.VAR
  local os_key = var_name:match('^%$env%.([%w_%.%-]+)$') or var_name:match('^%$processEnv%.([%w_%.%-]+)$')
  if os_key then
    local val = vim.env[os_key]
    if not val then return nil end
    return {
      name = var_name,
      raw_value = val,
      value = val,
      source = 'OS environment',
      is_private = true,
    }
  end

  -- Check $dotenv.VAR
  local dotenv_key = var_name:match('^%$dotenv%.([%w_%.%-]+)$')
  if dotenv_key then
    local files = M.discover_files(bufnr)
    if files.dotenv_file then
      local dv = load_dotenv(files.dotenv_file)
      local entry = dv[dotenv_key]
      if entry then
        return {
          name = var_name,
          raw_value = entry.value,
          value = entry.value,
          source = vim.fs.basename(files.dotenv_file),
          is_private = false,
          location = entry.location,
        }
      end
    end
    return nil
  end

  local raw_vars = collect_raw_vars(doc, bufnr, section_row)
  local entry = raw_vars[var_name]
  if not entry then return nil end
  entry.value = expand_value(entry.raw_value, raw_vars, bufnr, { [var_name] = true }, 1)
  return entry
end

---Collect Security.Auth config IDs from http-client.env.json / private.env.json for completion.
---@param bufnr? integer
---@return string[]
function M.auth_ids(bufnr)
  local files = M.discover_files(bufnr)
  local active_env = M.get_active_env(bufnr)
  local seen = {} ---@type table<string, boolean>
  local ids = {} ---@type string[]

  local paths = {} ---@type string[]
  if files.private_file then paths[#paths + 1] = files.private_file end
  if files.public_file then paths[#paths + 1] = files.public_file end

  local env_keys = {} ---@type string[]
  if active_env then env_keys[#env_keys + 1] = active_env end
  env_keys[#env_keys + 1] = '$shared'

  for _, path in ipairs(paths) do
    local data = load_env_json(path)
    if data then
      for _, env_key in ipairs(env_keys) do
        local env_tbl = data.envs[env_key]
        if type(env_tbl) == 'table' and type(env_tbl.Security) == 'table' and type(env_tbl.Security.Auth) == 'table' then
          for auth_id in pairs(env_tbl.Security.Auth) do
            if not seen[auth_id] then
              seen[auth_id] = true
              ids[#ids + 1] = auth_id
            end
          end
        end
      end
    end
  end

  table.sort(ids)
  return ids
end

---@param val any
---@param bufnr? integer
---@return any
local function expand_auth_val(val, bufnr)
  if type(val) == 'string' then
    if not val:find('{{', 1, true) then return val end
    local raw_vars = collect_raw_vars(nil, bufnr)
    return expand_value(val, raw_vars, bufnr, {}, 1)
  elseif type(val) == 'table' then
    local copy = {} ---@type table<any, any>
    for k, v in pairs(val) do
      copy[k] = expand_auth_val(v, bufnr)
    end
    return copy
  end
  return val
end

---Retrieve and merge an IntelliJ `Security.Auth.<id>` configuration across public/private env files.
---@param bufnr? integer
---@param auth_id string
---@return table? config
function M.get_auth_config(bufnr, auth_id)
  local files = M.discover_files(bufnr)
  local active_env = M.get_active_env(bufnr)
  local merged = nil ---@type table?

  -- Order from lowest to highest precedence: public[$shared] -> private[$shared] -> public[active] -> private[active]
  local layers = {} ---@type { data?: table, key?: string }[]
  local public_data = files.public_file and load_env_json(files.public_file) or nil
  local private_data = files.private_file and load_env_json(files.private_file) or nil
  if public_data then layers[#layers + 1] = { data = public_data, key = '$shared' } end
  if private_data then layers[#layers + 1] = { data = private_data, key = '$shared' } end
  if active_env and public_data then layers[#layers + 1] = { data = public_data, key = active_env } end
  if active_env and private_data then layers[#layers + 1] = { data = private_data, key = active_env } end

  for _, layer in ipairs(layers) do
    local env_tbl = layer.data and layer.key and layer.data.envs[layer.key] or nil
    if type(env_tbl) == 'table' and type(env_tbl.Security) == 'table' and type(env_tbl.Security.Auth) == 'table' then
      local cfg = env_tbl.Security.Auth[auth_id]
      if type(cfg) == 'table' then merged = vim.tbl_deep_extend('force', merged or {}, cfg) end
    end
  end

  if not merged then return nil end
  return expand_auth_val(merged, bufnr)
end

---@param bufnr integer?
---@param on_change? fun(bufnr: integer)
function M.select(bufnr, on_change)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local files = M.discover_files(bufnr)
  local active_env = M.get_active_env(bufnr)
  local items = {} ---@type { kind: 'intellij'|'dotenv', name: string, path?: string, label: string }[]

  for _, env_name in ipairs(M.list_envs(bufnr)) do
    local marker = (env_name == active_env) and '* ' or '  '
    items[#items + 1] = {
      kind = 'intellij',
      name = env_name,
      label = string.format('%s[IntelliJ] %s', marker, env_name),
    }
  end

  -- Also discover .env* files in file dir & root
  local seen_dotenv = {} ---@type table<string, boolean>
  for _, search_dir in ipairs({ files.dir, files.root }) do
    if vim.fn.isdirectory(search_dir) == 1 then
      for entry_name, entry_type in vim.fs.dir(search_dir) do
        if entry_type == 'file' and (entry_name == '.env' or entry_name:match('^%.env%.')) then
          local full = search_dir .. '/' .. entry_name
          if not seen_dotenv[full] then
            seen_dotenv[full] = true
            local marker = (files.dotenv_file == full) and '* ' or '  '
            items[#items + 1] = {
              kind = 'dotenv',
              name = entry_name,
              path = full,
              label = string.format('%s[dotenv]   %s', marker, vim.fn.fnamemodify(full, ':~:.')),
            }
          end
        end
      end
    end
  end

  if #items == 0 then
    vim.notify('No http-client.env.json or .env files found in project', vim.log.levels.INFO)
    return
  end

  local function apply_choice(choice)
    if not choice then return end
    if choice.kind == 'intellij' then
      M.set_active_env(bufnr, choice.name)
      vim.notify('HTTP environment set to: ' .. choice.name, vim.log.levels.INFO)
    elseif choice.kind == 'dotenv' and choice.path then
      if vim.api.nvim_buf_is_valid(bufnr) then vim.b[bufnr]._rest_nvim_env_file = choice.path end
      vim.notify('HTTP .env file set to: ' .. vim.fn.fnamemodify(choice.path, ':~:.'), vim.log.levels.INFO)
    end
    if on_change then on_change(bufnr) end
  end

  local snacks = rawget(_G, 'Snacks')
  if snacks and snacks.picker and snacks.picker.pick then
    local picker_items = {}
    for idx, item in ipairs(items) do
      picker_items[#picker_items + 1] = {
        idx = idx,
        text = item.label,
        choice = item,
      }
    end
    snacks.picker.pick({
      title = 'Select HTTP Environment',
      items = picker_items,
      format = 'text',
      layout = { preset = 'select' },
      confirm = function(picker, picked)
        picker:close()
        if picked and picked.choice then apply_choice(picked.choice) end
      end,
    })
  else
    vim.ui.select(items, {
      prompt = 'Select HTTP Environment:',
      format_item = function(item) return item.label end,
    }, apply_choice)
  end
end

---@param bufnr? integer
---@param doc? HttpParser.Document
function M.show_info(bufnr, doc)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local files = M.discover_files(bufnr)
  local active_env = M.get_active_env(bufnr)
  local vars = M.all_vars(doc, bufnr)

  local out = {
    '# HTTP Environment Info',
    '',
    '- **Active IntelliJ Env**: `' .. (active_env or 'none') .. '`',
    '- **Public Env File**: `' .. (files.public_file and vim.fn.fnamemodify(files.public_file, ':~:.') or 'none') .. '`',
    '- **Private Env File**: `' .. (files.private_file and vim.fn.fnamemodify(files.private_file, ':~:.') or 'none') .. '`',
    '- **Active .env File**: `' .. (files.dotenv_file and vim.fn.fnamemodify(files.dotenv_file, ':~:.') or 'none') .. '`',
    '',
    '## Resolved Variables',
  }

  local keys = vim.tbl_keys(vars)
  table.sort(keys)
  if #keys == 0 then
    out[#out + 1] = '_No variables defined._'
  else
    for _, k in ipairs(keys) do
      local entry = vars[k]
      local shown = entry.is_private and '•••••• (private)' or ('`' .. entry.value .. '`')
      out[#out + 1] = string.format('- **%s**: %s _(%s)_', k, shown, entry.source)
    end
  end

  local info_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(info_buf, 0, -1, false, out)
  vim.bo[info_buf].filetype = 'markdown'
  vim.bo[info_buf].bufhidden = 'wipe'
  vim.bo[info_buf].modifiable = false

  local width = math.min(80, math.max(50, vim.o.columns - 10))
  local height = math.min(#out + 2, math.max(10, vim.o.lines - 8))
  local win = vim.api.nvim_open_win(info_buf, true, {
    relative = 'editor',
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    style = 'minimal',
    border = 'rounded',
    title = ' HTTP Environment ',
    title_pos = 'center',
  })
  vim.wo[win].wrap = true
  vim.keymap.set('n', 'q', '<Cmd>close<CR>', { buffer = info_buf, silent = true })
  vim.keymap.set('n', '<Esc>', '<Cmd>close<CR>', { buffer = info_buf, silent = true })
end

return M
