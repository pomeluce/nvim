local history = require('extensions.http.history')
local runtime = require('extensions.http.runtime')
local ui = require('extensions.http.ui')

local M = {}

---@type { grpcurl_bin: string }
local cfg = {
  grpcurl_bin = 'grpcurl',
}

---@param opts? { grpcurl_bin?: string }
function M.configure(opts)
  if opts and opts.grpcurl_bin then cfg.grpcurl_bin = opts.grpcurl_bin end
end

---@param base_dir? string
---@param rel_path string
---@return string
local function resolve_rel_path(base_dir, rel_path)
  if not base_dir or base_dir == '' then return rel_path end
  if vim.startswith(rel_path, '/') or rel_path:match('^%a:[/\\]') then return rel_path end
  return vim.fs.normalize(base_dir .. '/' .. rel_path)
end

---@param raw_url string
---@return string authority
---@return string? symbol
---@return boolean scheme_plaintext
local function parse_grpc_target(raw_url)
  local s = vim.trim(raw_url or '')
  local scheme_plaintext = false
  if vim.startswith(s, 'grpc://') then
    scheme_plaintext = true
    s = s:sub(8)
  elseif vim.startswith(s, 'grpcs://') then
    s = s:sub(9)
  end

  local ws_auth, ws_sym = s:match('^(%S+)%s+(%S+)$')
  if ws_auth and ws_sym then return ws_auth, ws_sym, scheme_plaintext end

  local slash = s:find('/', 1, true)
  if slash then
    local authority = s:sub(1, slash - 1)
    local raw_sym = s:sub(slash + 1)
    local symbol = raw_sym ~= '' and raw_sym or nil
    return authority, symbol, scheme_plaintext
  end

  return s, nil, scheme_plaintext
end

---@param built table
---@param dirs? table
---@return string[] argv
function M.build_argv(built, dirs)
  dirs = dirs or {}
  local authority, symbol, scheme_plaintext = parse_grpc_target(built.url or '')
  local argv = { cfg.grpcurl_bin }

  if dirs.grpc_plaintext or scheme_plaintext then argv[#argv + 1] = '-plaintext' end
  if dirs.insecure or built.insecure then argv[#argv + 1] = '-insecure' end

  for _, ipath in ipairs(dirs.grpc_import_paths or {}) do
    argv[#argv + 1] = '-import-path'
    argv[#argv + 1] = resolve_rel_path(built.dir, ipath)
  end

  local timeout = dirs.timeout or built.timeout
  if timeout then
    argv[#argv + 1] = '-max-time'
    argv[#argv + 1] = tostring(timeout)
  end

  local connect_timeout = dirs.connect_timeout or built.connect_timeout
  if connect_timeout then
    argv[#argv + 1] = '-connect-timeout'
    argv[#argv + 1] = tostring(connect_timeout)
  end

  for _, h in ipairs(built.headers or {}) do
    argv[#argv + 1] = '-H'
    argv[#argv + 1] = h.name .. ': ' .. h.value
  end

  argv[#argv + 1] = '-v'
  if built.body_text and vim.trim(built.body_text) ~= '' then
    argv[#argv + 1] = '-d'
    argv[#argv + 1] = '@'
  end

  argv[#argv + 1] = authority
  if symbol then argv[#argv + 1] = symbol end
  return argv
end

---@param stdout string
---@return string body
---@return table<string, string> headers
---@return string raw_headers
local function parse_grpcurl_output(stdout)
  local text = stdout or ''
  local trimmed = vim.trim(text)
  -- If stdout is already clean JSON (e.g. from simplified runner or mocked grpcurl), keep as-is
  if trimmed:sub(1, 1) == '{' or trimmed:sub(1, 1) == '[' then return text, { ['Content-Type'] = 'application/grpc+json' }, '' end

  local headers = {} ---@type table<string, string>
  local has_ct = false
  local hdr_lines = {} ---@type string[]
  local contents_lines = {} ---@type string[]
  local section = 'none'

  for _, line in ipairs(vim.split(text:gsub('\r\n', '\n'), '\n', { plain = true })) do
    if line:match('^Response headers received:') then
      section = 'headers'
    elseif line:match('^Response contents:') then
      section = 'contents'
    elseif line:match('^Response trailers received:') then
      section = 'trailers'
    elseif line:match('^Request metadata to send:') or line:match('^Resolved method descriptor:') then
      section = 'other'
    else
      if section == 'headers' or section == 'trailers' then
        local k, v = line:match('^%s*([^:]+):%s*(.*)$')
        if k then
          local trimmed_v = vim.trim(v)
          headers[k] = trimmed_v
          if k:lower() == 'content-type' then has_ct = true end
          hdr_lines[#hdr_lines + 1] = k .. ': ' .. trimmed_v
        end
      elseif section == 'contents' then
        contents_lines[#contents_lines + 1] = line
      end
    end
  end

  if not has_ct then headers['Content-Type'] = 'application/grpc+json' end

  local body = #contents_lines > 0 and table.concat(contents_lines, '\n') or text
  local raw_hdrs = #hdr_lines > 0 and ('gRPC 200 OK\n' .. table.concat(hdr_lines, '\n')) or ''
  return body, headers, raw_hdrs
end

---@param doc HttpParser.Document
---@param sec HttpParser.Section
---@param bufnr integer
---@param opts? table
---@param done? fun(ok: boolean)
function M.run(doc, sec, bufnr, opts, done)
  opts = opts or {}
  local show_ui = opts.show_ui ~= false

  if vim.fn.executable(cfg.grpcurl_bin) ~= 1 then
    if show_ui then
      ui.show_error({
        method = 'GRPC',
        url = sec.request and sec.request.url or '',
        message = string.format('`%s` executable not found in PATH. Install `grpcurl` (e.g. nix/brew/go install) to run GRPC requests.', cfg.grpcurl_bin),
        duration_ms = 0,
      })
    end
    if done then done(false) end
    return
  end

  local built = opts.built
  if not built then
    local build_err
    built, build_err = require('extensions.http.runner').build_request(doc, sec, bufnr, opts)
    if not built then
      if show_ui then ui.show_error({ method = 'GRPC', url = sec.request and sec.request.url or '', message = build_err, duration_ms = 0 }) end
      if done then done(false) end
      return
    end
  end

  for _, f in ipairs(built.cleanup_files or {}) do
    pcall(os.remove, f)
  end

  if show_ui then ui.show_loading({ method = 'GRPC', url = built.url }, { split = opts.split }) end

  local argv = M.build_argv(built, opts.dirs)
  local start_hr = vim.uv.hrtime()
  local stdin_data = (built.body_text and vim.trim(built.body_text) ~= '') and built.body_text or nil

  vim.system(argv, { stdin = stdin_data, text = true }, function(out)
    vim.schedule(function()
      local duration_ms = math.floor((vim.uv.hrtime() - start_hr) / 1e6)
      if out.code ~= 0 then
        local msg = (out.stderr and vim.trim(out.stderr) ~= '') and vim.trim(out.stderr) or ('grpcurl exited with code ' .. tostring(out.code))
        if show_ui then
          ui.show_error({
            method = 'GRPC',
            url = built.url,
            curl_code = out.code,
            message = msg,
            stderr = out.stderr or '',
            duration_ms = duration_ms,
          })
        end
        if done then done(false) end
        return
      end

      local body_str, res_headers, raw_hdrs = parse_grpcurl_output(out.stdout or '')
      if built.name then
        runtime.store_result(built.name, {
          request = {
            method = 'GRPC',
            url = built.url,
            headers = built.headers_map,
            body = built.body_text or '',
          },
          response = {
            http_version = 'gRPC',
            status = 200,
            status_text = 'OK',
            headers = res_headers,
            body = body_str,
          },
        })
      end

      local verbose_txt = ((out.stderr and out.stderr ~= '') and (out.stderr .. '\n') or '') .. (raw_hdrs == '' and (out.stdout or '') or '')
      local result = {
        name = built.name,
        timestamp = tostring(os.date('%Y-%m-%d %H:%M:%S')),
        method = 'GRPC',
        url = built.url,
        request_headers = built.headers,
        http_version = 'gRPC',
        status = 200,
        status_text = 'OK',
        headers = res_headers,
        raw_headers = raw_hdrs,
        body = body_str,
        verbose = verbose_txt,
        duration_ms = duration_ms,
        size_bytes = #body_str,
        pre_script_count = #sec.pre_scripts,
        post_script_count = #sec.post_scripts,
      }

      if not built.no_log then
        history.add({
          id = tostring(os.time()) .. '-' .. tostring(duration_ms),
          timestamp = result.timestamp,
          name = built.name,
          method = 'GRPC',
          url = built.url,
          status = 200,
          status_text = 'OK',
          duration_ms = duration_ms,
          size_bytes = #body_str,
          ok = true,
          request = { method = 'GRPC', url = built.url, headers = built.headers_map, body = built.body_text },
          response = {
            http_version = 'gRPC',
            status = 200,
            status_text = 'OK',
            headers = res_headers,
            body = body_str,
            raw_headers = raw_hdrs,
            verbose = result.verbose,
          },
        })
      end

      local function finish_ui(script_result)
        if script_result then result.script_result = script_result end
        if show_ui then ui.show_response(result) end
        if done then done(true) end
      end

      if opts.run_post_scripts then
        opts.run_post_scripts(built, result, finish_ui)
      else
        finish_ui(nil)
      end
    end)
  end)
end

return M
