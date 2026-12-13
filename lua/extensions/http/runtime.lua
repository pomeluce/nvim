local env = require('extensions.http.env')

---@class HttpRuntime.ResultMessage
---@field status? integer
---@field status_text? string
---@field http_version? string
---@field method? string
---@field url? string
---@field headers table<string, string>
---@field body string
---@field json? any

---@class HttpRuntime.ResultRecord
---@field request HttpRuntime.ResultMessage
---@field response HttpRuntime.ResultMessage

local M = {}

---@type table<string, string>
local globals = {}

---@type table<string, HttpRuntime.ResultRecord>
local results = {}

local prng_seeded = false
local prng_counter = 0

local function ensure_seeded()
  prng_counter = prng_counter + 1
  if not prng_seeded then
    prng_seeded = true
    local hr = vim.uv and vim.uv.hrtime and vim.uv.hrtime() or os.time()
    math.randomseed(os.time() + math.floor(hr % 1000000) + prng_counter)
  end
end

---@param key string
---@param value any
function M.set_global(key, value)
  if value == nil then
    globals[key] = nil
  elseif type(value) == 'table' then
    local ok, encoded = pcall(vim.json.encode, value)
    globals[key] = ok and encoded or tostring(value)
  else
    globals[key] = tostring(value)
  end
end

---@param key string
---@return string?
function M.get_global(key) return globals[key] end

---@param key string
function M.clear_global(key) globals[key] = nil end

function M.clear_all_globals() globals = {} end

---@return table<string, string>
function M.all_globals() return vim.deepcopy(globals) end

---@param name string
---@param record HttpRuntime.ResultRecord
function M.store_result(name, record)
  if name and name ~= '' then results[name] = record end
end

---@param name string
---@return HttpRuntime.ResultRecord?
function M.get_result(name) return results[name] end

---@return { name: string, status?: integer, method?: string, url?: string }[]
function M.list_results()
  local out = {} ---@type { name: string, status?: integer, method?: string, url?: string }[]
  for name, rec in pairs(results) do
    out[#out + 1] = {
      name = name,
      status = rec.response and rec.response.status or nil,
      method = rec.request and rec.request.method or nil,
      url = rec.request and rec.request.url or nil,
    }
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

function M.clear_results() results = {} end

---@return string
local function gen_uuid()
  ensure_seeded()
  local template = 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'
  return (template:gsub('[xy]', function(c)
    local v = (c == 'x') and math.random(0, 15) or math.random(8, 11)
    return string.format('%x', v)
  end))
end

---@param n integer
---@param alphabet string
---@return string
local function random_chars(n, alphabet)
  ensure_seeded()
  local len = #alphabet
  local count = math.max(0, math.min(n, 4096))
  local out = {} ---@type string[]
  for i = 1, count do
    local idx = math.random(1, len)
    out[i] = alphabet:sub(idx, idx)
  end
  return table.concat(out)
end

---@param arg? string
---@return number[]
local function parse_num_args(arg)
  local nums = {} ---@type number[]
  if not arg or arg == '' then return nums end
  for tok in arg:gmatch('[^,%s]+') do
    local n = tonumber(tok)
    if n then nums[#nums + 1] = n end
  end
  return nums
end

---Evaluate an IntelliJ dynamic variable (e.g. `$uuid`, `$random.integer(1, 10)`, `$env.HOME`).
---@param raw string
---@param bufnr? integer
---@return string?
function M.eval_dynamic(raw, bufnr)
  local trimmed = vim.trim(raw)
  if trimmed:sub(1, 1) ~= '$' then return nil end

  if trimmed == '$uuid' or trimmed == '$random.uuid' then return gen_uuid() end
  if trimmed == '$timestamp' then return tostring(os.time()) end
  if trimmed == '$isoTimestamp' then return tostring(os.date('!%Y-%m-%dT%H:%M:%SZ')) end
  if trimmed == '$randomInt' then
    ensure_seeded()
    return tostring(math.random(0, 1000))
  end
  if trimmed == '$random.email' then
    local user = random_chars(8, 'abcdefghijklmnopqrstuvwxyz0123456789')
    return user .. '@example.com'
  end
  if trimmed == '$random.ipv4' then
    ensure_seeded()
    return string.format('%d.%d.%d.%d', math.random(1, 254), math.random(0, 255), math.random(0, 255), math.random(1, 254))
  end
  if trimmed == '$random.ipv6' then
    local groups = {} ---@type string[]
    for i = 1, 8 do
      groups[i] = random_chars(4, '0123456789abcdef')
    end
    return table.concat(groups, ':')
  end
  if trimmed == '$projectRoot' then
    local _, root = env.get_paths(bufnr)
    return root
  end
  if trimmed == '$historyFolder' then
    local _, root = env.get_paths(bufnr)
    return root .. '/.idea/httpRequests'
  end

  local fn_name, fn_arg = trimmed:match('^($[%w%.]+)%s*%((.*)%)%s*$')
  if fn_name then
    local nums = parse_num_args(fn_arg)
    if fn_name == '$random.integer' then
      ensure_seeded()
      local lo = math.floor(nums[1] or 0)
      local hi = math.floor(nums[2] or 1000)
      if hi > lo then hi = hi - 1 end
      return tostring(math.random(lo, hi))
    elseif fn_name == '$random.float' then
      ensure_seeded()
      local lo = nums[1] or 0.0
      local hi = nums[2] or 1.0
      return string.format('%.4f', lo + math.random() * (hi - lo))
    elseif fn_name == '$random.alphabetic' then
      return random_chars(math.floor(nums[1] or 10), 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz')
    elseif fn_name == '$random.alphanumeric' then
      return random_chars(math.floor(nums[1] or 10), 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_')
    elseif fn_name == '$random.hexadecimal' then
      return random_chars(math.floor(nums[1] or 16), '0123456789abcdef')
    end
  end

  local prefix, key = trimmed:match('^($%a+)%.([%w_%.%-]+)$')
  if prefix == '$env' or prefix == '$processEnv' then
    return vim.env[key]
  elseif prefix == '$dotenv' then
    local dv = env.dotenv_vars(bufnr)
    return dv[key] and dv[key].value or nil
  end

  return nil
end

---@param expr string
---@return table[]? tokens
local function parse_jsonpath(expr)
  local s = vim.trim(expr)
  if s == '$' then return {} end
  if s:sub(1, 1) ~= '$' then return nil end

  local tokens = {} ---@type table[]
  local i = 2
  local len = #s

  while i <= len do
    local ch = s:sub(i, i)
    if ch == '.' then
      i = i + 1
      local key = s:sub(i):match('^([%w_%-]+)')
      if not key then return nil end
      tokens[#tokens + 1] = { kind = 'key', value = key }
      i = i + #key
    elseif ch == '[' then
      local close = s:find(']', i + 1, true)
      if not close then return nil end
      local inner = vim.trim(s:sub(i + 1, close - 1))
      if inner == '*' then
        tokens[#tokens + 1] = { kind = 'wildcard' }
      elseif inner:match('^%-?%d+$') then
        tokens[#tokens + 1] = { kind = 'index', value = tonumber(inner) }
      else
        local q = inner:sub(1, 1)
        if (q == "'" or q == '"') and inner:sub(-1) == q and #inner >= 2 then
          tokens[#tokens + 1] = { kind = 'key', value = inner:sub(2, -2) }
        else
          tokens[#tokens + 1] = { kind = 'key', value = inner }
        end
      end
      i = close + 1
    else
      return nil
    end
  end

  return tokens
end

---@param node any
---@param tokens table[]
---@param idx integer
---@return any
local function eval_jsonpath_tokens(node, tokens, idx)
  if idx > #tokens then return node end
  if type(node) ~= 'table' then return nil end

  local tok = tokens[idx]
  if tok.kind == 'key' then
    return eval_jsonpath_tokens(node[tok.value], tokens, idx + 1)
  elseif tok.kind == 'index' then
    local n = #node
    local pos = tok.value >= 0 and (tok.value + 1) or (n + tok.value + 1)
    if pos < 1 or pos > n then return nil end
    return eval_jsonpath_tokens(node[pos], tokens, idx + 1)
  elseif tok.kind == 'wildcard' then
    local out = {} ---@type any[]
    for _, item in ipairs(node) do
      local sub = eval_jsonpath_tokens(item, tokens, idx + 1)
      if sub ~= nil then out[#out + 1] = sub end
    end
    return out
  end
  return nil
end

---Extract a value from decoded JSON data using a simplified JSONPath expression.
---@param data any
---@param expr string
---@return string?
function M.jsonpath(data, expr)
  local tokens = parse_jsonpath(expr)
  if not tokens then return nil end
  local val = eval_jsonpath_tokens(data, tokens, 1)
  if val == nil then return nil end
  if type(val) == 'table' then
    local ok, encoded = pcall(vim.json.encode, val)
    return ok and encoded or nil
  end
  return tostring(val)
end

---@param msg HttpRuntime.ResultMessage
---@return any
local function ensure_json(msg)
  if msg.json ~= nil then return msg.json end
  if msg.body and msg.body ~= '' then
    local ok, decoded = pcall(vim.json.decode, msg.body)
    if ok then
      msg.json = decoded
      return decoded
    end
  end
  return nil
end

---@param headers table<string, string>
---@param key string
---@return string?
local function lookup_header(headers, key)
  local lower = key:lower()
  for k, v in pairs(headers) do
    if k:lower() == lower then return v end
  end
  return nil
end

---Resolve `reqName.response.body.$.path`, `reqName.response.headers.Name`, etc.
---@param expr string
---@return string?
function M.resolve_request_ref(expr)
  local trimmed = vim.trim(expr)
  local req_name, side, rest = trimmed:match('^([%w_%.%-]+)%.(response)%.(.+)$')
  if not req_name then
    req_name, side, rest = trimmed:match('^([%w_%.%-]+)%.(request)%.(.+)$')
  end
  if not req_name or not side or not rest then return nil end

  local rec = results[req_name]
  if not rec then return nil end
  local msg = rec[side]
  if not msg then return nil end

  if rest == 'body.*' or rest == 'body' then return msg.body end
  if rest:sub(1, 6) == 'body.$' then
    local jpath = rest:sub(6)
    local data = ensure_json(msg)
    if data == nil then return nil end
    return M.jsonpath(data, jpath)
  end

  local header_name = rest:match('^headers%.(.+)$')
  if header_name then return lookup_header(msg.headers, header_name) end

  return nil
end

---@class HttpRuntime.InterpolateCtx
---@field doc? HttpParser.Document
---@field bufnr? integer
---@field section_row? integer
---@field overrides? table<string, string>
---@field prompt_values? table<string, string>
---@field request_vars? table<string, string>
---@field auth_tokens? table<string, string>

---@param name string
---@param ctx HttpRuntime.InterpolateCtx
---@return string?
local function lookup_single_var(name, ctx)
  if ctx.request_vars and ctx.request_vars[name] ~= nil then return tostring(ctx.request_vars[name]) end
  if ctx.overrides and ctx.overrides[name] ~= nil then return tostring(ctx.overrides[name]) end
  if ctx.prompt_values and ctx.prompt_values[name] ~= nil then return tostring(ctx.prompt_values[name]) end
  if globals[name] ~= nil then return globals[name] end

  local resolved = env.resolve(ctx.doc, ctx.bufnr, name, ctx.section_row)
  if resolved then return resolved.value end

  if ctx.auth_tokens and ctx.auth_tokens[name] ~= nil then return tostring(ctx.auth_tokens[name]) end

  if name:sub(1, 1) == '$' then return M.eval_dynamic(name, ctx.bufnr) end

  local ref_val = M.resolve_request_ref(name)
  if ref_val ~= nil then return ref_val end

  return nil
end

---@param text string
---@param ctx HttpRuntime.InterpolateCtx
---@param visited? table<string, boolean>
---@param depth? integer
---@return string
function M.interpolate(text, ctx, visited, depth)
  depth = depth or 0
  visited = visited or {}
  if depth > 8 or not text:find('{{', 1, true) then return text end

  return (
    text:gsub('{{(.-)}}', function(raw_inner)
      local name = vim.trim(raw_inner)
      if name == '' or visited[name] then return '{{' .. raw_inner .. '}}' end

      local val = lookup_single_var(name, ctx)
      if val == nil then return '{{' .. raw_inner .. '}}' end

      visited[name] = true
      local expanded = M.interpolate(val, ctx, visited, depth + 1)
      visited[name] = nil
      return expanded
    end)
  )
end

---@param root string
---@return string
function M.cookie_jar_path(root)
  local dir = vim.fn.stdpath('state') .. '/http_client/cookies'
  if vim.fn.isdirectory(dir) ~= 1 then vim.fn.mkdir(dir, 'p') end
  local hash = vim.fn.sha256(root or 'default'):sub(1, 16)
  return dir .. '/' .. hash .. '.txt'
end

---@param root string
---@return boolean removed
function M.clear_cookies(root)
  local path = M.cookie_jar_path(root)
  if vim.fn.filereadable(path) == 1 then
    os.remove(path)
    return true
  end
  return false
end

return M
