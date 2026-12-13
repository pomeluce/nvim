local curl_import = require('extensions.http.curl_import')
local env = require('extensions.http.env')
local history = require('extensions.http.history')
local parser = require('extensions.http.parser')
local runtime = require('extensions.http.runtime')
local scripts_mod = require('extensions.http.scripts')
local ui = require('extensions.http.ui')

local M = {}

---@type { default_timeout: number, default_connect_timeout: number, split: 'horizontal'|'vertical' }
local cfg = {
  default_timeout = 30,
  default_connect_timeout = 10,
  split = 'horizontal',
}

---@type table<string, fun(doc: HttpParser.Document, sec: HttpParser.Section, bufnr: integer, opts: table, done: fun(ok: boolean))>
local protocol_handlers = {}

---@type fun(phase: 'pre'|'post', ctx: table, done: fun(ok: boolean, report?: table))?
local script_runner = nil

---@type fun(doc: HttpParser.Document, sec: HttpParser.Section, bufnr: integer, done: fun(ok: boolean, tokens: table<string, string>, err?: string))?
local auth_resolver = nil

---@type (fun(): boolean)?
local ws_stop_fn = nil

---@type any
local active_proc = nil

local run_seq = 0

---@type { bufnr: integer, section_index: integer, filepath: string, opts: table }?
local last_run = nil

local CURL_ERRORS = {
  [1] = 'Unsupported protocol.',
  [2] = 'Failed to initialize curl.',
  [3] = 'URL malformed. The syntax was not correct.',
  [5] = 'Could not resolve proxy.',
  [6] = 'Could not resolve host.',
  [7] = 'Failed to connect to host (connection refused or unreachable).',
  [18] = 'Partial file. Only a part of the file was transferred.',
  [22] = 'HTTP page not retrieved (HTTP error returned).',
  [23] = 'Write error (failed writing received data to disk).',
  [26] = 'Read error (failed reading local request body file).',
  [27] = 'Out of memory.',
  [28] = 'Operation timed out.',
  [35] = 'SSL/TLS connect error (handshake failed).',
  [47] = 'Too many redirects.',
  [51] = 'Peer certificate or SSH remote key was not OK.',
  [52] = 'Empty reply from server.',
  [55] = 'Failed sending network data.',
  [56] = 'Failure in receiving network data.',
  [60] = 'SSL certificate problem (unable to verify peer certificate).',
}

---@param opts? { default_timeout?: number, default_connect_timeout?: number, split?: 'horizontal'|'vertical' }
function M.configure(opts)
  if not opts then return end
  if opts.default_timeout then cfg.default_timeout = opts.default_timeout end
  if opts.default_connect_timeout then cfg.default_connect_timeout = opts.default_connect_timeout end
  if opts.split then cfg.split = opts.split end
end

---@param method string
---@param handler fun(doc: HttpParser.Document, sec: HttpParser.Section, bufnr: integer, opts: table, done: fun(ok: boolean))
function M.register_protocol(method, handler) protocol_handlers[method:upper()] = handler end

---@param fn fun(phase: 'pre'|'post', ctx: table, done: fun(ok: boolean, report?: table))
function M.set_script_runner(fn) script_runner = fn end

---@param fn fun(doc: HttpParser.Document, sec: HttpParser.Section, bufnr: integer, done: fun(ok: boolean, tokens: table<string, string>, err?: string))
function M.set_auth_resolver(fn) auth_resolver = fn end

---@param fn fun(): boolean
function M.set_ws_stop_fn(fn) ws_stop_fn = fn end

---@param arg string
---@param default_sec number
---@return number
local function parse_duration_sec(arg, default_sec)
  if not arg or arg == '' then return default_sec end
  local num, unit = arg:match('^([%d%.]+)%s*(%a*)$')
  local val = tonumber(num)
  if not val then return default_sec end
  unit = (unit or ''):lower()
  if unit == 'ms' then return math.max(0.001, val / 1000) end
  if unit == 'm' or unit == 'min' then return val * 60 end
  return val
end

---@param sec HttpParser.Section
---@return { timeout: number, connect_timeout: number, no_redirect: boolean, no_cookie_jar: boolean, no_log: boolean, no_auto_encoding: boolean, insecure: boolean, grpc_plaintext: boolean, grpc_import_paths: string[], prompts: { name: string, desc: string }[] }
local function parse_directives(sec)
  local res = {
    timeout = cfg.default_timeout,
    connect_timeout = cfg.default_connect_timeout,
    no_redirect = false,
    no_cookie_jar = false,
    no_log = false,
    no_auto_encoding = false,
    insecure = false,
    grpc_plaintext = false,
    grpc_import_paths = {},
    prompts = {},
  }
  for _, d in ipairs(sec.directives) do
    if d.name == 'timeout' then
      res.timeout = parse_duration_sec(d.arg, res.timeout)
    elseif d.name == 'connection-timeout' then
      res.connect_timeout = parse_duration_sec(d.arg, res.connect_timeout)
    elseif d.name == 'no-redirect' then
      res.no_redirect = true
    elseif d.name == 'no-cookie-jar' then
      res.no_cookie_jar = true
    elseif d.name == 'no-log' then
      res.no_log = true
    elseif d.name == 'no-auto-encoding' then
      res.no_auto_encoding = true
    elseif d.name == 'insecure' then
      res.insecure = true
    elseif d.name == 'grpc-plaintext' then
      res.grpc_plaintext = true
    elseif d.name == 'grpc-import-path' and d.arg ~= '' then
      res.grpc_import_paths[#res.grpc_import_paths + 1] = vim.trim(d.arg)
    elseif d.name == 'prompt' and d.arg ~= '' then
      local pvar, pdesc = d.arg:match('^(%S+)%s*(.*)$')
      if pvar then res.prompts[#res.prompts + 1] = { name = pvar, desc = vim.trim(pdesc or '') } end
    end
  end
  return res
end

---@param base_dir string
---@param rel_path string
---@return string
local function resolve_rel_path(base_dir, rel_path)
  if vim.startswith(rel_path, '/') or rel_path:match('^%a:[/\\]') then return rel_path end
  return vim.fs.normalize(base_dir .. '/' .. rel_path)
end

---@param path string
---@return string?
local function read_file_bytes(path)
  local f = io.open(path, 'rb')
  if not f then return nil end
  local data = f:read('*a')
  f:close()
  return data
end

---@param path string
---@param data string
---@return boolean
local function write_file_bytes(path, data)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  local f = io.open(path, 'wb')
  if not f then return false end
  f:write(data)
  f:close()
  return true
end

---@param path string
---@return string
local function next_available_path(path)
  if vim.fn.filereadable(path) ~= 1 then return path end
  local dir = vim.fs.dirname(path)
  local base = vim.fs.basename(path)
  local stem, ext = base:match('^(.*)(%.[^%.]+)$')
  if not stem then
    stem = base
    ext = ''
  end
  local idx = 1
  while true do
    local cand = string.format('%s/%s.%d%s', dir, stem, idx, ext)
    if vim.fn.filereadable(cand) ~= 1 then return cand end
    idx = idx + 1
  end
end

---@param raw_params? string
---@return table<string, string>
local function parse_run_overrides(raw_params)
  local overrides = {} ---@type table<string, string>
  if not raw_params or raw_params == '' then return overrides end
  local inner = raw_params:match('^%((.*)%)$')
  if not inner then return overrides end
  for part in inner:gmatch('[^,]+') do
    local k, v = part:match('^%s*@([%w_%.%-]+)%s*=%s*(.-)%s*$')
    if k and v then
      local q = v:sub(1, 1)
      if (q == '"' or q == "'") and v:sub(-1) == q and #v >= 2 then v = v:sub(2, -2) end
      overrides[k] = v
    end
  end
  return overrides
end

local SAFE_URL_CHARS = {} ---@type table<integer, boolean>
do
  local safe = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#@!$&'()*+,;="
  for i = 1, #safe do
    SAFE_URL_CHARS[safe:byte(i)] = true
  end
end

---Percent-encode non-ASCII bytes, spaces, and RFC 3986 unsafe characters in URL path/query/fragment.
---Preserves scheme/authority (including IPv6 brackets) and existing `%XX` escape sequences.
---@param url string
---@return string
function M.encode_url(url)
  if not url or url == '' then return url end
  local prefix, rest = url:match('^([%a][%w%+%-%.]*://[^/?#]*)(.*)$')
  if not prefix then
    prefix = ''
    rest = url
  end

  local out = { prefix } ---@type string[]
  local i = 1
  local len = #rest
  while i <= len do
    local b = rest:byte(i)
    if b == 37 and i + 2 <= len and rest:sub(i + 1, i + 2):match('^%x%x$') then
      out[#out + 1] = rest:sub(i, i + 2)
      i = i + 3
    elseif SAFE_URL_CHARS[b] then
      out[#out + 1] = rest:sub(i, i)
      i = i + 1
    else
      out[#out + 1] = string.format('%%%02X', b)
      i = i + 1
    end
  end
  return table.concat(out)
end

---@param doc HttpParser.Document
---@param sec HttpParser.Section
---@param bufnr integer
---@param ctx_opts? { overrides?: table<string, string>, prompt_values?: table<string, string>, request_vars?: table<string, any>, auth_tokens?: table<string, string> }
---@return table? built
---@return string? err
function M.build_request(doc, sec, bufnr, ctx_opts)
  local req = sec.request
  if not req then return nil, 'No HTTP request in section' end

  local dirs = parse_directives(sec)
  local dir, root = env.get_paths(bufnr)
  local cleanup_files = {} ---@type string[]

  local interp_ctx = {
    doc = doc,
    bufnr = bufnr,
    section_row = req.row,
    overrides = ctx_opts and ctx_opts.overrides or nil,
    prompt_values = ctx_opts and ctx_opts.prompt_values or nil,
    auth_tokens = ctx_opts and ctx_opts.auth_tokens or nil,
    request_vars = {},
  }

  for _, v in ipairs(sec.vars) do
    if not v.is_file_level then interp_ctx.request_vars[v.name] = runtime.interpolate(v.value, interp_ctx) end
  end
  if ctx_opts and ctx_opts.request_vars then
    for k, v in pairs(ctx_opts.request_vars) do
      interp_ctx.request_vars[k] = tostring(v)
    end
  end

  -- Build full URL (joining multi-line query parts)
  local url_parts = { runtime.interpolate(req.url, interp_ctx) }
  for _, ul in ipairs(req.url_lines) do
    url_parts[#url_parts + 1] = runtime.interpolate(ul.text, interp_ctx)
  end
  local url = table.concat(url_parts, '')
  if url == '' then return nil, 'Request URL is empty' end
  if not dirs.no_auto_encoding then url = M.encode_url(url) end

  -- Build headers
  local headers = {} ---@type { name: string, value: string }[]
  local headers_map = {} ---@type table<string, string>
  local content_type = nil ---@type string?
  local is_sse = false

  for _, h in ipairs(req.headers) do
    local hval = runtime.interpolate(h.value, interp_ctx)
    headers[#headers + 1] = { name = h.name, value = hval }
    headers_map[h.name] = hval
    local lower = h.name:lower()
    if lower == 'content-type' then content_type = hval end
    if lower == 'accept' and hval:lower():find('text/event%-stream') then is_sse = true end
  end

  -- Build body
  local method = req.method
  local body_text = nil ---@type string?
  local body_file = nil ---@type string?
  local body = req.body

  if body then
    if body.kind == 'file_ref' and body.file_path then
      local fpath = resolve_rel_path(dir, runtime.interpolate(body.file_path, interp_ctx))
      local raw_bytes = read_file_bytes(fpath)
      if not raw_bytes then return nil, 'Body file not found: ' .. fpath end
      if body.substitute then
        body_text = runtime.interpolate(raw_bytes, interp_ctx)
        local tmp = vim.fn.tempname()
        write_file_bytes(tmp, body_text)
        body_file = tmp
        cleanup_files[#cleanup_files + 1] = tmp
      else
        body_file = fpath
      end
    elseif body.kind == 'graphql' then
      method = 'POST'
      local query_lines = {} ---@type string[]
      local var_lines = {} ---@type string[]
      local vstart, vend = body.variables_start_row, body.variables_end_row
      if vstart and vend then
        local rel_start = vstart - body.start_row + 1
        local rel_end = vend - body.start_row + 1
        for i = 1, rel_start - 1 do
          query_lines[#query_lines + 1] = body.lines[i]
        end
        for i = rel_start, rel_end do
          var_lines[#var_lines + 1] = body.lines[i]
        end
      else
        query_lines = body.lines
      end

      local query_str = vim.trim(runtime.interpolate(table.concat(query_lines, '\n'), interp_ctx))
      local payload = { query = query_str }
      if #var_lines > 0 then
        local vars_raw = runtime.interpolate(table.concat(var_lines, '\n'), interp_ctx)
        local ok_v, decoded_v = pcall(vim.json.decode, vars_raw)
        if ok_v then
          payload.variables = decoded_v
        else
          return nil, 'Invalid GraphQL variables JSON'
        end
      end
      body_text = vim.json.encode(payload)
      local tmp = vim.fn.tempname()
      write_file_bytes(tmp, body_text)
      body_file = tmp
      cleanup_files[#cleanup_files + 1] = tmp

      if not content_type or not content_type:lower():find('json', 1, true) then
        local replaced = false
        for _, h in ipairs(headers) do
          if h.name:lower() == 'content-type' then
            h.value = 'application/json'
            replaced = true
          end
        end
        if not replaced then headers[#headers + 1] = { name = 'Content-Type', value = 'application/json' } end
        headers_map['Content-Type'] = 'application/json'
      end
    elseif body.kind == 'multipart' then
      local out_chunks = {} ---@type string[]
      for idx, line in ipairs(body.lines) do
        local sub_path = line:match('^%s*<@%s*(.+)$')
        local raw_path = not sub_path and line:match('^%s*<%s*([^%{].*)$') or nil
        if sub_path then
          local fpath = resolve_rel_path(dir, runtime.interpolate(vim.trim(sub_path), interp_ctx))
          local bytes = read_file_bytes(fpath)
          if not bytes then return nil, 'Multipart file not found: ' .. fpath end
          out_chunks[#out_chunks + 1] = runtime.interpolate(bytes, interp_ctx)
        elseif raw_path then
          local fpath = resolve_rel_path(dir, runtime.interpolate(vim.trim(raw_path), interp_ctx))
          local bytes = read_file_bytes(fpath)
          if not bytes then return nil, 'Multipart file not found: ' .. fpath end
          out_chunks[#out_chunks + 1] = bytes
        else
          out_chunks[#out_chunks + 1] = runtime.interpolate(line, interp_ctx)
        end
        if idx < #body.lines then out_chunks[#out_chunks + 1] = '\r\n' end
      end
      body_text = table.concat(out_chunks)
      local tmp = vim.fn.tempname()
      write_file_bytes(tmp, body_text)
      body_file = tmp
      cleanup_files[#cleanup_files + 1] = tmp
    else
      body_text = runtime.interpolate(table.concat(body.lines, '\n'), interp_ctx)
      local tmp = vim.fn.tempname()
      write_file_bytes(tmp, body_text)
      body_file = tmp
      cleanup_files[#cleanup_files + 1] = tmp
    end
  end

  return {
    name = sec.name,
    method = method,
    url = url,
    http_version = req.http_version,
    headers = headers,
    headers_map = headers_map,
    body_text = body_text,
    body_file = body_file,
    cleanup_files = cleanup_files,
    follow_redirects = not dirs.no_redirect,
    cookie_jar = (not dirs.no_cookie_jar) and runtime.cookie_jar_path(root) or nil,
    no_log = dirs.no_log,
    insecure = dirs.insecure,
    timeout = dirs.timeout,
    connect_timeout = dirs.connect_timeout,
    is_sse = is_sse,
    prompts = dirs.prompts,
    redirects = sec.redirects,
    dir = dir,
    root = root,
  },
    nil
end

---@param raw_dump string
---@return { http_version: string, status: integer, status_text: string, headers: table<string, string> }
local function parse_headers_dump(raw_dump)
  local normalized = raw_dump:gsub('\r\n', '\n')
  local blocks = {} ---@type string[]
  local cur = {} ---@type string[]
  for _, line in ipairs(vim.split(normalized, '\n', { plain = true })) do
    if line == '' then
      if #cur > 0 then
        blocks[#blocks + 1] = table.concat(cur, '\n')
        cur = {}
      end
    else
      cur[#cur + 1] = line
    end
  end
  if #cur > 0 then blocks[#blocks + 1] = table.concat(cur, '\n') end

  local final_block = blocks[#blocks] or ''
  local lines = vim.split(final_block, '\n', { plain = true })
  local status_line = lines[1] or ''
  local ver, code_str, stext = status_line:match('^(HTTP/%S+)%s+(%d+)%s*(.*)$')
  local headers = {} ---@type table<string, string>
  for i = 2, #lines do
    local k, v = lines[i]:match('^([^:]+):%s*(.*)$')
    if k then
      if headers[k] then
        headers[k] = headers[k] .. ', ' .. vim.trim(v)
      else
        headers[k] = vim.trim(v)
      end
    end
  end

  return {
    http_version = ver or 'HTTP/1.1',
    status = tonumber(code_str) or 0,
    status_text = vim.trim(stext or ''),
    headers = headers,
  }
end

---@param sec HttpParser.Section
---@param bufnr integer
---@param done fun(prompt_values: table<string, string>)
local function collect_prompts(sec, bufnr, done)
  local dirs = parse_directives(sec)
  local prompt_values = {} ---@type table<string, string>
  if #dirs.prompts == 0 then
    done(prompt_values)
    return
  end

  local idx = 1
  local function step()
    if idx > #dirs.prompts then
      done(prompt_values)
      return
    end
    local p = dirs.prompts[idx]
    idx = idx + 1
    local existing = env.resolve(nil, bufnr, p.name, sec.start_row)
    local label = p.desc ~= '' and (p.desc .. ' (' .. p.name .. '): ') or ('Enter value for ' .. p.name .. ': ')
    vim.ui.input({ prompt = label, default = existing and existing.value or '' }, function(input)
      if input ~= nil then prompt_values[p.name] = input end
      step()
    end)
  end
  step()
end

---@param built table
---@param headers_tmp string
---@param body_tmp string
---@return string[]
local function build_curl_argv(built, headers_tmp, body_tmp)
  local argv = { 'curl', '-sS', '-v', '-g', '-D', headers_tmp }

  if built.is_sse then
    argv[#argv + 1] = '-N'
  else
    argv[#argv + 1] = '-o'
    argv[#argv + 1] = body_tmp
    argv[#argv + 1] = '-w'
    argv[#argv + 1] = '%{json}'
  end

  if built.method == 'HEAD' then
    argv[#argv + 1] = '--head'
  else
    argv[#argv + 1] = '-X'
    argv[#argv + 1] = built.method
  end

  if built.http_version == 'HTTP/1.0' then
    argv[#argv + 1] = '--http1.0'
  elseif built.http_version == 'HTTP/1.1' then
    argv[#argv + 1] = '--http1.1'
  elseif built.http_version == 'HTTP/2' or built.http_version == 'HTTP/2.0' then
    argv[#argv + 1] = '--http2'
  elseif built.http_version == 'HTTP/3' then
    argv[#argv + 1] = '--http3'
  end

  if built.follow_redirects then argv[#argv + 1] = '-L' end
  if built.insecure then argv[#argv + 1] = '-k' end
  if built.cookie_jar then
    argv[#argv + 1] = '-b'
    argv[#argv + 1] = built.cookie_jar
    argv[#argv + 1] = '-c'
    argv[#argv + 1] = built.cookie_jar
  end

  argv[#argv + 1] = '--max-time'
  argv[#argv + 1] = tostring(built.timeout)
  argv[#argv + 1] = '--connect-timeout'
  argv[#argv + 1] = tostring(built.connect_timeout)

  for _, h in ipairs(built.headers) do
    argv[#argv + 1] = '-H'
    argv[#argv + 1] = h.name .. ': ' .. h.value
  end

  if built.body_file then
    argv[#argv + 1] = '--data-binary'
    argv[#argv + 1] = '@' .. built.body_file
  end

  argv[#argv + 1] = built.url
  return argv
end

---@param built table
---@param body_str string
local function write_redirects(built, body_str)
  for _, rd in ipairs(built.redirects or {}) do
    local target = resolve_rel_path(built.dir, rd.file_path)
    if rd.op == '>>' then target = next_available_path(target) end
    write_file_bytes(target, body_str)
  end
end

---@param doc HttpParser.Document
---@param sec HttpParser.Section
---@param bufnr integer
---@param opts? { overrides?: table<string, string>, split?: 'horizontal'|'vertical', show_ui?: boolean, visited?: table<string, boolean> }
---@param done? fun(ok: boolean, result?: table)
local function execute_section(doc, sec, bufnr, opts, done)
  opts = opts or {}
  local show_ui = opts.show_ui ~= false
  local req = sec.request
  if not req then
    if done then done(true) end
    return
  end

  local function run_self()
    collect_prompts(sec, bufnr, function(prompt_values)
      local pre_report = nil ---@type HttpScripts.Report?
      local pre_req_vars = nil ---@type table<string, any>?

      local function run_post(built, result, finish_cb)
        if script_runner and #sec.post_scripts > 0 then
          script_runner('post', {
            doc = doc,
            sec = sec,
            bufnr = bufnr,
            built = built,
            result = result,
            request_vars = pre_req_vars,
          }, function(_, post_rep) finish_cb(scripts_mod.merge_reports(pre_report, post_rep, #sec.pre_scripts, #sec.post_scripts)) end)
        else
          local merged = pre_report and scripts_mod.merge_reports(pre_report, nil, #sec.pre_scripts, 0) or nil
          finish_cb(merged)
        end
      end

      local function invoke_curl(built)
        local headers_tmp = vim.fn.tempname()
        local body_tmp = vim.fn.tempname()
        built.cleanup_files[#built.cleanup_files + 1] = headers_tmp
        built.cleanup_files[#built.cleanup_files + 1] = body_tmp

        if show_ui then ui.show_loading({ method = built.method, url = built.url }, { split = opts.split or cfg.split }) end

        local start_hr = vim.uv.hrtime()
        local argv = build_curl_argv(built, headers_tmp, body_tmp)
        local sse_chunks = {} ---@type string[]

        run_seq = run_seq + 1
        local my_seq = run_seq
        if active_proc then
          local prev = active_proc
          active_proc = nil
          pcall(function() prev:kill(15) end)
        end

        local sys_opts = { text = false }
        if built.is_sse then
          sys_opts.stdout = function(err, data)
            if not err and data and my_seq == run_seq then
              sse_chunks[#sse_chunks + 1] = data
              if show_ui then vim.schedule(function() ui.append_stream(data) end) end
            end
          end
        end

        local proc = nil
        proc = vim.system(argv, sys_opts, function(out)
          vim.schedule(function()
            if active_proc == proc then active_proc = nil end
            if my_seq ~= run_seq then
              for _, f in ipairs(built.cleanup_files) do
                pcall(os.remove, f)
              end
              return
            end
            local duration_ms = math.floor((vim.uv.hrtime() - start_hr) / 1e6)
            local raw_headers = read_file_bytes(headers_tmp) or ''
            local body_str = built.is_sse and table.concat(sse_chunks) or (read_file_bytes(body_tmp) or '')

            for _, f in ipairs(built.cleanup_files) do
              pcall(os.remove, f)
            end

            if out.code ~= 0 then
              local reason = CURL_ERRORS[out.code] or ('cURL failed with exit code ' .. tostring(out.code))
              if show_ui then
                ui.show_error({
                  method = built.method,
                  url = built.url,
                  curl_code = out.code,
                  message = reason,
                  stderr = out.stderr or '',
                  duration_ms = duration_ms,
                })
              end
              if not built.no_log then
                history.add({
                  id = tostring(os.time()) .. '-' .. tostring(duration_ms),
                  timestamp = tostring(os.date('%Y-%m-%d %H:%M:%S')),
                  name = built.name,
                  method = built.method,
                  url = built.url,
                  duration_ms = duration_ms,
                  size_bytes = 0,
                  ok = false,
                  curl_code = out.code,
                  error_msg = reason,
                  request = { method = built.method, url = built.url, headers = built.headers_map, body = built.body_text },
                })
              end
              if done then done(false) end
              return
            end

            local parsed_hdrs = parse_headers_dump(raw_headers)
            local stats = nil ---@type table?
            if not built.is_sse and out.stdout and out.stdout ~= '' then
              local ok_s, dec_s = pcall(vim.json.decode, out.stdout)
              if ok_s and type(dec_s) == 'table' then stats = dec_s end
            end

            write_redirects(built, body_str)

            if built.name then
              runtime.store_result(built.name, {
                request = {
                  method = built.method,
                  url = built.url,
                  headers = built.headers_map,
                  body = built.body_text or '',
                },
                response = {
                  http_version = parsed_hdrs.http_version,
                  status = parsed_hdrs.status,
                  status_text = parsed_hdrs.status_text,
                  headers = parsed_hdrs.headers,
                  body = body_str,
                },
              })
            end

            local result = {
              name = built.name,
              timestamp = tostring(os.date('%Y-%m-%d %H:%M:%S')),
              method = built.method,
              url = built.url,
              request_headers = built.headers,
              http_version = parsed_hdrs.http_version,
              status = parsed_hdrs.status,
              status_text = parsed_hdrs.status_text,
              headers = parsed_hdrs.headers,
              raw_headers = raw_headers,
              body = body_str,
              verbose = out.stderr or '',
              stats = stats,
              duration_ms = duration_ms,
              size_bytes = #body_str,
              pre_script_count = #sec.pre_scripts,
              post_script_count = #sec.post_scripts,
            }

            if not built.no_log then
              history.add({
                id = tostring(os.time()) .. '-' .. tostring(duration_ms),
                timestamp = tostring(os.date('%Y-%m-%d %H:%M:%S')),
                name = built.name,
                method = built.method,
                url = built.url,
                status = result.status,
                status_text = result.status_text,
                duration_ms = duration_ms,
                size_bytes = #body_str,
                ok = true,
                request = { method = built.method, url = built.url, headers = built.headers_map, body = built.body_text },
                response = {
                  http_version = result.http_version,
                  status = result.status,
                  status_text = result.status_text,
                  headers = result.headers,
                  body = result.body,
                  raw_headers = result.raw_headers,
                  verbose = result.verbose,
                  stats = result.stats,
                },
              })
            end

            local function finish_ui(script_result)
              if script_result then result.script_result = script_result end
              if show_ui then ui.show_response(result) end
              if done then done(true, result) end
            end

            run_post(built, result, finish_ui)
          end)
        end)
      end

      local function after_auth(auth_tokens)
        local built, build_err = M.build_request(doc, sec, bufnr, {
          overrides = opts.overrides,
          prompt_values = prompt_values,
          request_vars = pre_req_vars,
          auth_tokens = auth_tokens,
        })
        if not built then
          if show_ui then ui.show_error({ method = req.method, url = req.url, message = build_err, duration_ms = 0 }) end
          if done then done(false) end
          return
        end

        local proto = protocol_handlers[req.method]
        if proto then
          local proto_opts = vim.tbl_extend('force', opts, {
            built = built,
            dirs = parse_directives(sec),
            split = opts.split or cfg.split,
            run_post_scripts = run_post,
          })
          proto(doc, sec, bufnr, proto_opts, done or function() end)
          return
        end

        invoke_curl(built)
      end

      local function after_pre()
        if auth_resolver then
          auth_resolver(doc, sec, bufnr, function(ok_auth, auth_tokens, auth_err)
            if not ok_auth then
              if show_ui then ui.show_error({ method = req.method, url = req.url, message = auth_err or 'OAuth2 token acquisition failed', duration_ms = 0 }) end
              if done then done(false) end
              return
            end
            after_auth(auth_tokens)
          end)
        else
          after_auth(nil)
        end
      end

      if script_runner and #sec.pre_scripts > 0 then
        script_runner('pre', {
          doc = doc,
          sec = sec,
          bufnr = bufnr,
          request_vars = prompt_values,
        }, function(ok_pre, rep)
          pre_report = rep
          if rep and rep.request_vars then pre_req_vars = rep.request_vars end
          if not ok_pre then
            if rep and rep.exited then
              vim.notify('HTTP request cancelled by pre-request script (`client.exit()`)', vim.log.levels.INFO)
            elseif show_ui then
              ui.show_error({
                method = req.method,
                url = req.url,
                message = 'Pre-request script failed',
                stderr = rep and table.concat(rep.errors or {}, '\n') or '',
                duration_ms = 0,
              })
            end
            if done then done(false) end
            return
          end
          after_pre()
        end)
      else
        after_pre()
      end
    end)
  end

  -- Execute `run` dependencies sequentially first
  if #sec.runs > 0 then
    local visited = opts.visited or {}
    local bufname = vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_get_name(bufnr) or ''
    local self_key = bufname .. '#' .. tostring(sec.index)
    if visited[self_key] then
      vim.notify('Circular `run` dependency detected at section #' .. tostring(sec.index), vim.log.levels.ERROR)
      if done then done(false) end
      return
    end
    visited[self_key] = true

    local r_idx = 1
    local function next_run()
      if r_idx > #sec.runs then
        run_self()
        return
      end
      local rs = sec.runs[r_idx]
      r_idx = r_idx + 1
      local target_doc = doc
      local target_buf = bufnr
      if rs.file_path then
        local dir = env.get_paths(bufnr)
        local abs = resolve_rel_path(dir, rs.file_path)
        local ok_f, flines = pcall(vim.fn.readfile, abs)
        if not ok_f or type(flines) ~= 'table' then
          vim.notify('Referenced HTTP file not found: ' .. rs.file_path, vim.log.levels.ERROR)
          if done then done(false) end
          return
        end
        target_doc = parser.parse(flines)
        target_buf = vim.fn.bufadd(abs)
      end

      local overrides = parse_run_overrides(rs.params_raw)
      if rs.req_name then
        local target_sec = target_doc.named_requests[rs.req_name]
        if not target_sec then
          vim.notify('Request `#' .. rs.req_name .. '` not found', vim.log.levels.ERROR)
          if done then done(false) end
          return
        end
        execute_section(target_doc, target_sec, target_buf, { overrides = overrides, show_ui = false, visited = visited }, function(ok)
          if not ok then
            if done then done(false) end
            return
          end
          next_run()
        end)
      else
        -- Run all request sections in target file
        local req_secs = {} ---@type HttpParser.Section[]
        for _, s in ipairs(target_doc.sections) do
          if s.request then req_secs[#req_secs + 1] = s end
        end
        local si = 1
        local function next_sec()
          if si > #req_secs then
            next_run()
            return
          end
          local s = req_secs[si]
          si = si + 1
          execute_section(target_doc, s, target_buf, { overrides = overrides, show_ui = false, visited = visited }, function(ok)
            if not ok then
              if done then done(false) end
              return
            end
            next_sec()
          end)
        end
        next_sec()
      end
    end
    next_run()
  else
    run_self()
  end
end

---@param bufnr? integer
---@param opts? { split?: 'horizontal'|'vertical' }
---@param done? fun(ok: boolean, result?: table)
function M.run_current(bufnr, opts, done)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local doc = parser.parse(lines)
  local row0 = vim.api.nvim_win_get_cursor(0)[1] - 1
  local sec = parser.section_at(doc, row0)

  if not sec or not sec.request then
    for _, s in ipairs(doc.sections) do
      if s.request then
        sec = s
        break
      end
    end
  end
  if not sec or not sec.request then
    vim.notify('No HTTP request found under cursor', vim.log.levels.WARN)
    if done then done(false) end
    return
  end

  last_run = {
    bufnr = bufnr,
    section_index = sec.index,
    filepath = vim.api.nvim_buf_get_name(bufnr),
    opts = opts or {},
  }
  execute_section(doc, sec, bufnr, opts, done)
end

---@param bufnr? integer
---@param opts? { split?: 'horizontal'|'vertical' }
---@param done? fun(ok: boolean)
function M.run_all(bufnr, opts, done)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local doc = parser.parse(lines)
  local req_secs = {} ---@type HttpParser.Section[]
  for _, s in ipairs(doc.sections) do
    if s.request then req_secs[#req_secs + 1] = s end
  end
  if #req_secs == 0 then
    vim.notify('No HTTP requests found in buffer', vim.log.levels.WARN)
    if done then done(false) end
    return
  end

  local idx = 1
  local ok_reqs = 0
  local total_tests = 0
  local passed_tests = 0
  local function step()
    if idx > #req_secs then
      if total_tests > 0 then
        local lvl = (passed_tests == total_tests) and vim.log.levels.INFO or vim.log.levels.WARN
        vim.notify(string.format('Ran %d/%d HTTP requests · Tests: %d/%d passed', ok_reqs, #req_secs, passed_tests, total_tests), lvl)
      elseif #req_secs > 1 then
        vim.notify(string.format('Ran %d/%d HTTP requests', ok_reqs, #req_secs), vim.log.levels.INFO)
      end
      if done then done(true) end
      return
    end
    local sec = req_secs[idx]
    idx = idx + 1
    local is_last = idx > #req_secs
    local run_opts = vim.tbl_extend('force', opts or {}, { show_ui = is_last })
    execute_section(doc, sec, bufnr, run_opts, function(ok, res)
      if not ok then
        if done then done(false) end
        return
      end
      ok_reqs = ok_reqs + 1
      local tests = type(res) == 'table' and res.script_result and res.script_result.tests or nil
      if type(tests) == 'table' then
        for _, t in ipairs(tests) do
          total_tests = total_tests + 1
          if t.passed then passed_tests = passed_tests + 1 end
        end
      end
      step()
    end)
  end
  step()
end

function M.run_last()
  if not last_run then
    vim.notify('No previous HTTP request to replay', vim.log.levels.INFO)
    return
  end
  local bufnr = last_run.bufnr
  if not vim.api.nvim_buf_is_valid(bufnr) and last_run.filepath ~= '' then
    bufnr = vim.fn.bufadd(last_run.filepath)
    vim.fn.bufload(bufnr)
  end
  if not vim.api.nvim_buf_is_valid(bufnr) then
    vim.notify('Previous HTTP buffer is no longer valid', vim.log.levels.WARN)
    return
  end
  local doc = parser.parse(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
  local sec = doc.sections[last_run.section_index]
  if not sec or not sec.request then
    vim.notify('Previous HTTP section no longer exists', vim.log.levels.WARN)
    return
  end
  execute_section(doc, sec, bufnr, last_run.opts)
end

function M.stop()
  if active_proc then
    local p = active_proc
    active_proc = nil
    pcall(function() p:kill(15) end)
    ui.show_error({ message = 'Request cancelled by user.', duration_ms = 0 })
  elseif ws_stop_fn and ws_stop_fn() then
    return
  else
    vim.notify('No active HTTP request running', vim.log.levels.INFO)
  end
end

---@param bufnr? integer
---@return string?
function M.copy_curl(bufnr)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local doc = parser.parse(lines)
  local row0 = vim.api.nvim_win_get_cursor(0)[1] - 1
  local sec = parser.section_at(doc, row0)
  if not sec or not sec.request then
    vim.notify('No HTTP request under cursor', vim.log.levels.WARN)
    return nil
  end
  local built, err = M.build_request(doc, sec, bufnr)
  if not built then
    vim.notify('Cannot build cURL: ' .. tostring(err), vim.log.levels.ERROR)
    return nil
  end
  for _, f in ipairs(built.cleanup_files) do
    pcall(os.remove, f)
  end
  local cmd = curl_import.to_curl(built)
  vim.fn.setreg('"', cmd)
  pcall(vim.fn.setreg, '+', cmd)
  vim.notify('Copied cURL command to clipboard', vim.log.levels.INFO)
  return cmd
end

---@param bufnr? integer
---@param delta integer 1 for next, -1 for prev
function M.jump_request(bufnr, delta)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local doc = parser.parse(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
  local req_rows = {} ---@type integer[]
  for _, s in ipairs(doc.sections) do
    if s.request then req_rows[#req_rows + 1] = s.request.row + 1 end
  end
  if #req_rows == 0 then return end

  local cur_line = vim.api.nvim_win_get_cursor(0)[1]
  if delta > 0 then
    for _, r in ipairs(req_rows) do
      if r > cur_line then
        vim.api.nvim_win_set_cursor(0, { r, 0 })
        return
      end
    end
    vim.api.nvim_win_set_cursor(0, { req_rows[1], 0 })
  else
    for i = #req_rows, 1, -1 do
      if req_rows[i] < cur_line then
        vim.api.nvim_win_set_cursor(0, { req_rows[i], 0 })
        return
      end
    end
    vim.api.nvim_win_set_cursor(0, { req_rows[#req_rows], 0 })
  end
end

---@param bufnr? integer
function M.search_requests(bufnr)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local doc = parser.parse(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
  local items = {} ---@type { row: integer, label: string }[]
  for _, s in ipairs(doc.sections) do
    local req = s.request
    if req then
      local title = s.name and ('[' .. s.name .. '] ') or ''
      items[#items + 1] = {
        row = req.row + 1,
        label = string.format('%s%s %s (L%d)', title, req.method, req.url, req.row + 1),
      }
    end
  end
  if #items == 0 then
    vim.notify('No HTTP requests in current buffer', vim.log.levels.INFO)
    return
  end

  local snacks = rawget(_G, 'Snacks')
  if snacks and snacks.picker and snacks.picker.pick then
    local pitems = {} ---@type table[]
    for idx, item in ipairs(items) do
      pitems[#pitems + 1] = { idx = idx, text = item.label, row = item.row }
    end
    snacks.picker.pick({
      title = 'HTTP Requests',
      items = pitems,
      format = 'text',
      layout = { preset = 'select' },
      confirm = function(picker, picked)
        picker:close()
        if picked and picked.row then vim.api.nvim_win_set_cursor(0, { picked.row, 0 }) end
      end,
    })
  else
    vim.ui.select(items, {
      prompt = 'Jump to HTTP request:',
      format_item = function(item) return item.label end,
    }, function(choice)
      if choice then vim.api.nvim_win_set_cursor(0, { choice.row, 0 }) end
    end)
  end
end

ui.set_replay_fn(M.run_last)

return M
