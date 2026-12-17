local env = require('extensions.http.env')
local formatter = require('extensions.http.formatter')
local json_fmt = require('extensions.http.json_fmt')
local parser = require('extensions.http.parser')
local script_lsp = require('extensions.http.script_lsp')
local spec = require('extensions.http.spec')

local M = {}

-- NOTE: 兼容 Neovim 0.12 (vim.uri_* 在 0.13 弃用, 0.15 移除); 全面升级至 0.13+ 后可直接改用 vim.uri.*
---@diagnostic disable: deprecated
local uri_from_fname = vim.uri and vim.uri.from_fname or vim.uri_from_fname
local uri_to_fname = vim.uri and vim.uri.to_fname or vim.uri_to_fname
local uri_from_buf = vim.uri and vim.uri.from_buf or vim.uri_from_bufnr
local uri_to_buf = vim.uri and vim.uri.to_buf or vim.uri_to_bufnr
---@diagnostic enable: deprecated

local SEVERITY = {
  error = 1,
  warn = 2,
  info = 3,
  hint = 4,
}

---@class HttpLsp.DocState
---@field uri string
---@field bufnr integer
---@field lines string[]
---@field doc HttpParser.Document
---@field dispatchers table
---@field version integer
---@field base_diags table[]
---@field script_syntax_key string
---@field script_syntax_diags table[]
---@field syntax_timer? uv.uv_timer_t
---@field syntax_proc? vim.SystemObj

---@type table<string, HttpLsp.DocState> uri -> doc state
local docs = {}

---@type table<string, any>
local server_opts = {
  mask_private_inlay = true,
  format_xml = true,
  format_graphql = true,
  format_scripts = true,
}

---@param text string
---@return string[]
local function split_lines(text) return vim.split(text, '\n', { plain = true }) end

---@param uri string
---@return integer
local function resolve_bufnr(uri)
  local bufnr = uri_to_buf(uri)
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then return bufnr end
  return 0
end

---@param base_dir string
---@param rel_path string
---@return string
local function resolve_rel_path(base_dir, rel_path)
  if vim.startswith(rel_path, '/') or rel_path:match('^%a:[/\\]') then return rel_path end
  return vim.fs.normalize(base_dir .. '/' .. rel_path)
end

---@param doc HttpParser.Document
---@return table<string, boolean> global_vars
---@return table<integer, table<string, boolean>> section_vars
local function collect_script_defined_vars(doc)
  local global_vars = {} ---@type table<string, boolean>
  local section_vars = {} ---@type table<integer, table<string, boolean>>

  local function scan_code(text, sec_idx)
    for vname in text:gmatch('client%.global%.set%s*%(%s*[\'"]([%w_%.%-]+)[\'"]') do
      global_vars[vname] = true
    end
    for vname in text:gmatch('request%.variables%.set%s*%(%s*[\'"]([%w_%.%-]+)[\'"]') do
      if not section_vars[sec_idx] then section_vars[sec_idx] = {} end
      section_vars[sec_idx][vname] = true
    end
  end

  for _, sec in ipairs(doc.sections) do
    for _, ps in ipairs(sec.pre_scripts) do
      if ps.lines then scan_code(table.concat(ps.lines, '\n'), sec.index) end
    end
    for _, ps in ipairs(sec.post_scripts) do
      if ps.lines then scan_code(table.concat(ps.lines, '\n'), sec.index) end
    end
  end

  return global_vars, section_vars
end

---@param bufnr integer
---@param doc HttpParser.Document
---@return table[] diagnostics
local function compute_diagnostics(bufnr, doc)
  local diags = {} ---@type table[]
  local dir = env.get_paths(bufnr)
  local script_globals, script_req_vars = collect_script_defined_vars(doc)

  local function push(row, col, end_col, severity, message, code, data)
    local line_len = #(doc.lines[row + 1] or '')
    diags[#diags + 1] = {
      range = {
        start = { line = row, character = math.max(0, col) },
        ['end'] = { line = row, character = math.max(0, end_col or line_len) },
      },
      severity = severity,
      source = 'http_ls',
      message = message,
      code = code,
      data = data,
    }
  end

  -- 1. Parser-level diagnostics
  for _, d in ipairs(doc.diagnostics) do
    push(d.row, d.col, d.end_col, SEVERITY[d.severity] or SEVERITY.warn, d.message, d.code, d.data)
  end

  -- 2. Section-level checks (JSON validation, duplicate headers, missing files, run targets)
  for _, sec in ipairs(doc.sections) do
    for _, rs in ipairs(sec.runs) do
      if rs.file_path and not rs.file_path:find('{{', 1, true) then
        local abs = resolve_rel_path(dir, rs.file_path)
        if vim.fn.filereadable(abs) ~= 1 then
          push(rs.row, rs.file_start_col or 0, rs.file_end_col, SEVERITY.warn, 'Referenced HTTP file not found: ' .. rs.file_path, 'missing_file')
        end
      elseif rs.req_name and not rs.file_path and not doc.named_requests[rs.req_name] then
        push(rs.row, rs.req_start_col or 0, rs.req_end_col, SEVERITY.warn, 'Undefined request name `#' .. rs.req_name .. '`', 'undefined_request')
      end
    end

    for _, ps in ipairs(sec.pre_scripts) do
      if ps.kind == 'file' and ps.file_path and not ps.file_path:find('{{', 1, true) then
        local abs = resolve_rel_path(dir, ps.file_path)
        if vim.fn.filereadable(abs) ~= 1 then
          push(ps.start_row, ps.file_start_col or 0, ps.file_end_col, SEVERITY.warn, 'Pre-request script file not found: ' .. ps.file_path, 'missing_file')
        end
      end
    end

    for _, ps in ipairs(sec.post_scripts) do
      if ps.kind == 'file' and ps.file_path and not ps.file_path:find('{{', 1, true) then
        local abs = resolve_rel_path(dir, ps.file_path)
        if vim.fn.filereadable(abs) ~= 1 then
          push(ps.start_row, ps.file_start_col or 0, ps.file_end_col, SEVERITY.warn, 'Post-request script file not found: ' .. ps.file_path, 'missing_file')
        end
      end
    end

    local req = sec.request
    if req then
      local seen_headers = {} ---@type table<string, boolean>
      for _, h in ipairs(req.headers) do
        local lower = h.name:lower()
        if seen_headers[lower] and not spec.MULTI_VALUE_HEADERS[lower] then
          push(h.row, h.name_col, h.name_end_col, SEVERITY.warn, string.format('Duplicate header `%s`', h.name), 'duplicate_header')
        end
        seen_headers[lower] = true
      end

      local body = req.body
      if body then
        if body.kind == 'file_ref' and body.file_path and not body.file_path:find('{{', 1, true) then
          local abs = resolve_rel_path(dir, body.file_path)
          if vim.fn.filereadable(abs) ~= 1 then
            push(body.start_row, body.file_start_col or 0, body.file_end_col, SEVERITY.warn, 'Request body file not found: ' .. body.file_path, 'missing_file')
          end
        elseif body.kind == 'json' then
          local ok, jerr = json_fmt.validate(body.lines)
          if not ok and jerr then
            local err = jerr --[[@as HttpJsonFmt.Error]]
            local err_row = body.start_row + err.row
            local err_line_len = #(doc.lines[err_row + 1] or '')
            push(err_row, err.col, math.min(err_line_len, err.col + 1), SEVERITY.error, 'JSON: ' .. err.message, 'invalid_json')
          end
        else
          local vstart, vend = body.variables_start_row, body.variables_end_row
          if body.kind == 'graphql' and vstart and vend then
            local var_lines = {}
            local rel_start = vstart - body.start_row + 1
            local rel_end = vend - body.start_row + 1
            for i = rel_start, rel_end do
              var_lines[#var_lines + 1] = body.lines[i]
            end
            local ok, jerr = json_fmt.validate(var_lines)
            if not ok and jerr then
              local err = jerr --[[@as HttpJsonFmt.Error]]
              local err_row = vstart + err.row
              local err_line_len = #(doc.lines[err_row + 1] or '')
              push(err_row, err.col, math.min(err_line_len, err.col + 1), SEVERITY.error, 'GraphQL variables JSON: ' .. err.message, 'invalid_json')
            end
          end
        end
      end
    end
  end

  -- 3. Variable interpolation checks
  for _, ref in ipairs(doc.var_refs) do
    local sec = doc.sections[ref.section_index]
    if ref.kind == 'dynamic' then
      local info, base_name, arg = spec.match_dynamic_var(ref.name)
      if not info then
        push(ref.row, ref.inner_start_col, ref.inner_end_col, SEVERITY.warn, string.format('Unknown dynamic variable `%s`', ref.name), 'unknown_dynamic_var')
      elseif (base_name == '$env' or base_name == '$processEnv') and arg and not vim.env[arg] then
        push(ref.row, ref.inner_start_col, ref.inner_end_col, SEVERITY.warn, string.format('OS environment variable `%s` is not set', arg), 'unset_os_env')
      elseif base_name == '$dotenv' and arg and not env.resolve(doc, bufnr, ref.name, ref.row) then
        push(ref.row, ref.inner_start_col, ref.inner_end_col, SEVERITY.warn, string.format('Variable `%s` not found in .env file', arg), 'unset_dotenv')
      end
    elseif ref.kind == 'request_ref' then
      if ref.req_name and not doc.named_requests[ref.req_name] then
        push(ref.row, ref.inner_start_col, ref.inner_end_col, SEVERITY.warn, string.format('Unknown request name `%s` in response reference', ref.req_name), 'undefined_request')
      end
    else
      local is_prompt = sec and sec.prompt_vars and sec.prompt_vars[ref.name] ~= nil
      local is_script_var = script_globals[ref.name] == true or (script_req_vars[ref.section_index] and script_req_vars[ref.section_index][ref.name] == true)
      if not is_prompt and not is_script_var then
        local resolved = env.resolve(doc, bufnr, ref.name, ref.row)
        if not resolved then
          push(
            ref.row,
            ref.inner_start_col,
            ref.inner_end_col,
            SEVERITY.warn,
            string.format('Undefined variable `%s`', ref.name),
            'undefined_var',
            { kind = 'undefined_var', name = ref.name }
          )
        end
      end
    end
  end

  -- 4. Inline script semantic diagnostics
  vim.list_extend(diags, script_lsp.semantic_diagnostics(bufnr, doc))

  return diags
end

---@param state HttpLsp.DocState
local function cleanup_syntax_jobs(state)
  if state.syntax_timer then
    pcall(function()
      state.syntax_timer:stop()
      state.syntax_timer:close()
    end)
    state.syntax_timer = nil
  end
  if state.syntax_proc then
    pcall(function() state.syntax_proc:kill(15) end)
    state.syntax_proc = nil
  end
end

---@param uri string
---@param dispatchers table
---@param list table[]
local function send_diagnostics(uri, dispatchers, list)
  if not dispatchers or not dispatchers.notification then return end
  vim.schedule(function()
    if not docs[uri] then return end
    dispatchers.notification('textDocument/publishDiagnostics', {
      uri = uri,
      diagnostics = list,
    })
  end)
end

---@param state HttpLsp.DocState
---@param debounce_ms? integer
local function publish_diagnostics(state, debounce_ms)
  if not state.dispatchers or not state.dispatchers.notification then return end
  local base_diags = compute_diagnostics(state.bufnr, state.doc)
  state.base_diags = base_diags

  local key = script_lsp.script_syntax_key(state.doc)
  local uri = state.uri
  local dispatchers = state.dispatchers

  if key == '' then
    cleanup_syntax_jobs(state)
    state.script_syntax_key = ''
    state.script_syntax_diags = {}
    send_diagnostics(uri, dispatchers, base_diags)
    return
  end

  if key == state.script_syntax_key then
    cleanup_syntax_jobs(state)
    local combined = vim.list_extend(vim.list_slice(base_diags), state.script_syntax_diags)
    send_diagnostics(uri, dispatchers, combined)
    return
  end

  -- Publish immediate base diagnostics while async V8 syntax check runs
  send_diagnostics(uri, dispatchers, base_diags)
  cleanup_syntax_jobs(state)

  local expected_version = state.version
  local expected_key = key

  local function run_syntax_check()
    if docs[uri] ~= state or state.version ~= expected_version then return end
    state.syntax_proc = script_lsp.check_syntax_async(state.doc, function(syntax_diags)
      state.syntax_proc = nil
      if docs[uri] ~= state or state.version ~= expected_version then return end
      state.script_syntax_key = expected_key
      state.script_syntax_diags = syntax_diags
      local combined = vim.list_extend(vim.list_slice(state.base_diags), syntax_diags)
      send_diagnostics(uri, dispatchers, combined)
    end)
  end

  local delay = debounce_ms or 0
  if delay <= 0 then
    run_syntax_check()
  else
    local timer = vim.uv.new_timer()
    if timer then
      state.syntax_timer = timer
      timer:start(delay, 0, function()
        pcall(function()
          timer:stop()
          timer:close()
        end)
        if state.syntax_timer == timer then state.syntax_timer = nil end
        vim.schedule(run_syntax_check)
      end)
    else
      run_syntax_check()
    end
  end
end

---@param state HttpLsp.DocState
---@param row integer
---@param col integer
---@return table[] items
local function complete(state, row, col)
  local ctx = parser.context_at(state.doc, row, col)
  local items = {} ---@type table[]
  local range = {
    start = { line = row, character = ctx.start_col },
    ['end'] = { line = row, character = ctx.end_col },
  }

  local function add_item(label, kind, insert_text, is_snippet, detail, doc_text, sort_text)
    items[#items + 1] = {
      label = label,
      kind = kind,
      detail = detail,
      documentation = doc_text and { kind = 'markdown', value = doc_text } or nil,
      insertTextFormat = is_snippet and 2 or 1,
      sortText = sort_text,
      textEdit = {
        range = range,
        newText = insert_text or label,
      },
    }
  end

  if ctx.kind == 'script' and ctx.script then return script_lsp.complete(state.doc, state.bufnr, row, col, ctx.section, ctx.script) end

  if ctx.kind == 'variable' then
    local suffix = ctx.has_closing_braces and '' or '}}'
    local pfx = ctx.prefix or ''

    -- $auth.token("...") configId completion
    local auth_fn = pfx:match('^($auth%.%a+)%("?([^"%)]*)$')
    if auth_fn then
      for _, auth_id in ipairs(env.auth_ids(state.bufnr)) do
        local insert = string.format('%s("%s")%s', auth_fn, auth_id, suffix)
        add_item(auth_id, 6, insert, false, 'Security.Auth ID', 'OAuth2 / OIDC configuration from `http-client.env.json`.')
      end
      return items
    end

    -- $env. / $processEnv. completion
    local os_pfx = pfx:match('^($%a+)%.(.*)$')
    if os_pfx == '$env' or os_pfx == '$processEnv' then
      local keys = vim.tbl_keys(vim.env)
      table.sort(keys)
      local count = 0
      for _, k in ipairs(keys) do
        add_item(os_pfx .. '.' .. k, 6, os_pfx .. '.' .. k .. suffix, false, 'OS env')
        count = count + 1
        if count >= 80 then break end
      end
      return items
    end

    -- $dotenv. completion
    if os_pfx == '$dotenv' then
      local files = env.discover_files(state.bufnr)
      local source_name = files.dotenv_file and vim.fs.basename(files.dotenv_file) or '.env'
      local dv_vars = env.dotenv_vars(state.bufnr)
      local dkeys = vim.tbl_keys(dv_vars)
      table.sort(dkeys)
      for _, name in ipairs(dkeys) do
        local entry = dv_vars[name]
        add_item('$dotenv.' .. name, 6, '$dotenv.' .. name .. suffix, false, entry.value, 'From `' .. source_name .. '`')
      end
      return items
    end

    -- Request response reference completion: reqName.
    local req_pfx = pfx:match('^([%w_%.%-]+)%.')
    if req_pfx and state.doc.named_requests[req_pfx] then
      local templates = {
        {
          label = req_pfx .. '.response.body.$.',
          snippet = req_pfx .. '.response.body.$.${1:field}' .. suffix,
          is_snip = true,
          doc = 'JSONPath / XPath extraction from response body.',
        },
        { label = req_pfx .. '.response.body.*', snippet = req_pfx .. '.response.body.*' .. suffix, is_snip = false, doc = 'Full raw response body.' },
        { label = req_pfx .. '.response.headers.', snippet = req_pfx .. '.response.headers.${1:Header-Name}' .. suffix, is_snip = true, doc = 'Response header value.' },
        { label = req_pfx .. '.request.body.$.', snippet = req_pfx .. '.request.body.$.${1:field}' .. suffix, is_snip = true, doc = 'JSONPath extraction from sent request body.' },
        { label = req_pfx .. '.request.headers.', snippet = req_pfx .. '.request.headers.${1:Header-Name}' .. suffix, is_snip = true, doc = 'Sent request header value.' },
      }
      for _, tpl in ipairs(templates) do
        add_item(tpl.label, 5, tpl.snippet, tpl.is_snip, 'Request reference', tpl.doc)
      end
      return items
    end

    -- Resolved variables (file @var + env + $shared + .env)
    local all_vars = env.all_vars(state.doc, state.bufnr, row)
    local vkeys = vim.tbl_keys(all_vars)
    table.sort(vkeys)
    for _, name in ipairs(vkeys) do
      local entry = all_vars[name]
      local preview = entry.is_private and '•••••• (private)' or entry.value
      local doc_md = string.format('**Source**: `%s`\n\n**Value**: `%s`', entry.source, preview)
      add_item(name, 6, name .. suffix, false, preview, doc_md, '1_' .. name)
    end

    -- Prompt variables in current section
    if ctx.section and ctx.section.prompt_vars then
      for pvar, pinfo in pairs(ctx.section.prompt_vars) do
        if not all_vars[pvar] then
          add_item(pvar, 6, pvar .. suffix, false, 'prompt variable', pinfo.desc ~= '' and pinfo.desc or 'Prompted before request execution.', '1_' .. pvar)
        end
      end
    end

    -- Named requests
    for req_name, sec in pairs(state.doc.named_requests) do
      local sec_req = sec.request
      local summary = sec_req and (sec_req.method .. ' ' .. sec_req.url) or req_name
      add_item(
        req_name .. '.response.body.$.',
        12,
        req_name .. '.response.body.$.${1:field}' .. suffix,
        true,
        summary,
        'Extract value from `' .. req_name .. '` response.',
        '2_' .. req_name
      )
    end

    -- Dynamic variables
    for _, dvar in ipairs(spec.DYNAMIC_VARS) do
      local text = dvar.insert_text .. suffix
      add_item(dvar.name, 14, text, dvar.is_snippet, 'dynamic variable', dvar.doc, '3_' .. dvar.name)
    end
  elseif ctx.kind == 'directive' then
    for _, dir in ipairs(spec.DIRECTIVES) do
      add_item('@' .. dir.name, 14, dir.snippet or dir.name, dir.snippet ~= nil, 'IntelliJ directive', dir.doc)
    end
  elseif ctx.kind == 'method' then
    for _, m in ipairs(spec.METHODS) do
      add_item(m.name, 14, m.name .. ' ', false, 'HTTP method', m.doc)
    end
  elseif ctx.kind == 'http_version' then
    for _, ver in ipairs(spec.HTTP_VERSIONS) do
      add_item(ver, 14, ver, false, 'HTTP protocol version')
    end
  elseif ctx.kind == 'header_name' then
    local suffix = ctx.header and '' or ': '
    for _, h in ipairs(spec.HEADERS) do
      add_item(h.name, 5, h.name .. suffix, false, 'HTTP header', h.doc)
    end
  elseif ctx.kind == 'header_value' and ctx.header_name then
    local info = spec.HEADERS_BY_LOWER[ctx.header_name:lower()]
    if info and info.values then
      for _, val in ipairs(info.values) do
        add_item(val, 12, val, false, info.name .. ' value')
      end
    end
  elseif ctx.kind == 'run_target' then
    for req_name, sec in pairs(state.doc.named_requests) do
      local sec_req = sec.request
      local summary = sec_req and (sec_req.method .. ' ' .. sec_req.url) or req_name
      add_item(req_name, 12, req_name, false, summary)
    end
  elseif ctx.kind == 'file_path' then
    local buf_dir = env.get_paths(state.bufnr)
    if vim.fn.isdirectory(buf_dir) == 1 then
      for name, ftype in vim.fs.dir(buf_dir) do
        local display = ftype == 'directory' and (name .. '/') or name
        add_item('./' .. display, ftype == 'directory' and 19 or 17, './' .. display, false, ftype)
      end
    end
  end

  return items
end

---@param state HttpLsp.DocState
---@param row integer
---@param col integer
---@return table?
local function hover(state, row, col)
  local ctx = parser.context_at(state.doc, row, col)

  if ctx.kind == 'script' and ctx.script then return script_lsp.hover(state.doc, state.bufnr, row, col, ctx.section, ctx.script) end

  if ctx.kind == 'variable' and ctx.ref then
    local ref = ctx.ref
    if ref.kind == 'dynamic' then
      local info, base_name, arg = spec.match_dynamic_var(ref.name)
      if not info then return nil end
      local lines = { string.format('### `%s`', info.name), '', info.doc }
      if (base_name == '$env' or base_name == '$processEnv') and arg then
        lines[#lines + 1] = ''
        lines[#lines + 1] = string.format('**Current Value**: `%s`', vim.env[arg] or '<unset>')
      elseif base_name == '$dotenv' and arg then
        local resolved = env.resolve(state.doc, state.bufnr, ref.name, row)
        lines[#lines + 1] = ''
        lines[#lines + 1] = string.format('**Current Value**: `%s`', resolved and resolved.value or '<unset>')
      elseif info.sample then
        lines[#lines + 1] = ''
        lines[#lines + 1] = string.format('**Sample**: `%s`', info.sample())
      end
      return { contents = { kind = 'markdown', value = table.concat(lines, '\n') } }
    elseif ref.kind == 'request_ref' then
      local target = ref.req_name and state.doc.named_requests[ref.req_name]
      local target_req = target and target.request or nil
      local summary = target_req and (target_req.method .. ' ' .. target_req.url) or 'Unknown request'
      return {
        contents = {
          kind = 'markdown',
          value = string.format('### Request Reference `%s`\n\n**Target**: `%s` (`%s`)', ref.name, ref.req_name or '', summary),
        },
      }
    else
      local sec = ctx.section
      if sec and sec.prompt_vars[ref.name] then
        local pinfo = sec.prompt_vars[ref.name]
        return {
          contents = {
            kind = 'markdown',
            value = string.format('### `@prompt %s`\n\nInteractive prompt variable.\n\n%s', ref.name, pinfo.desc),
          },
        }
      end
      local resolved = env.resolve(state.doc, state.bufnr, ref.name, row)
      if not resolved then
        return {
          contents = {
            kind = 'markdown',
            value = string.format('### `{{%s}}`\n\n_Undefined variable in current environment._', ref.name),
          },
        }
      end
      local tag = resolved.is_private and ' `[private]`' or ''
      local lines = {
        string.format('### `{{%s}}`%s', ref.name, tag),
        '',
        string.format('- **Value**: `%s`', resolved.value),
        string.format('- **Source**: `%s`', resolved.source),
      }
      if resolved.raw_value ~= resolved.value then lines[#lines + 1] = string.format('- **Raw**: `%s`', resolved.raw_value) end
      return { contents = { kind = 'markdown', value = table.concat(lines, '\n') } }
    end
  elseif ctx.kind == 'header_name' and ctx.header then
    local info = spec.HEADERS_BY_LOWER[ctx.header.name:lower()]
    if not info then return nil end
    local lines = { string.format('### Header `%s`', info.name), '', info.doc }
    if info.values and #info.values > 0 then
      lines[#lines + 1] = ''
      lines[#lines + 1] = '**Common values**: `' .. table.concat(info.values, '`, `') .. '`'
    end
    return { contents = { kind = 'markdown', value = table.concat(lines, '\n') } }
  elseif ctx.kind == 'directive' then
    local dir = spec.DIRECTIVES_BY_NAME[ctx.prefix]
    if not dir then return nil end
    return {
      contents = {
        kind = 'markdown',
        value = string.format('### Directive `@%s`\n\n%s', dir.name, dir.doc),
      },
    }
  elseif ctx.kind == 'method' then
    local m = spec.METHODS_BY_UPPER[(ctx.prefix or ''):upper()]
    if not m then return nil end
    return {
      contents = {
        kind = 'markdown',
        value = string.format('### Method `%s`\n\n%s', m.name, m.doc),
      },
    }
  elseif ctx.kind == 'run_target' and ctx.req_name then
    local target = state.doc.named_requests[ctx.req_name]
    if not target then return nil end
    local target_req = target.request
    local summary = target_req and (target_req.method .. ' ' .. target_req.url) or ctx.req_name
    return {
      contents = {
        kind = 'markdown',
        value = string.format('### Request `#%s`\n\n`%s`', ctx.req_name, summary),
      },
    }
  end

  return nil
end

---@param state HttpLsp.DocState
---@param row integer
---@param col integer
---@return table?
local function definition(state, row, col)
  local ctx = parser.context_at(state.doc, row, col)

  local function make_loc(file, target_row, target_col, end_col)
    return {
      uri = uri_from_fname(file),
      range = {
        start = { line = target_row, character = target_col },
        ['end'] = { line = target_row, character = end_col or target_col },
      },
    }
  end

  if ctx.kind == 'script' and ctx.script then return script_lsp.definition(state.doc, state.bufnr, state.uri, row, col, ctx.section, ctx.script) end

  if ctx.kind == 'variable' and ctx.ref then
    local ref = ctx.ref
    if ref.kind == 'request_ref' and ref.req_name then
      local target = state.doc.named_requests[ref.req_name]
      if target then
        local target_req = target.request
        local trow = target.name_row or (target_req and target_req.row) or target.start_row
        local tcol = target.name_col or 0
        return make_loc(uri_to_fname(state.uri), trow, tcol, target.name_end_col or tcol)
      end
      return nil
    end

    if ref.kind == 'var' then
      local sec = ctx.section
      if sec and sec.prompt_vars[ref.name] then
        local p = sec.prompt_vars[ref.name]
        return make_loc(uri_to_fname(state.uri), p.row, p.col)
      end
      local resolved = env.resolve(state.doc, state.bufnr, ref.name, row)
      if resolved and resolved.location then return make_loc(resolved.location.file, resolved.location.row, resolved.location.col) end
      local script_loc = script_lsp.find_script_var_def(state.doc, ref.name, sec and sec.index or nil)
      if script_loc then return make_loc(uri_to_fname(state.uri), script_loc.row, script_loc.col, script_loc.end_col) end
    elseif ref.kind == 'dynamic' and ref.name:match('^%$dotenv%.') then
      local resolved = env.resolve(state.doc, state.bufnr, ref.name, row)
      if resolved and resolved.location then return make_loc(resolved.location.file, resolved.location.row, resolved.location.col) end
    end
  elseif ctx.kind == 'run_target' and ctx.req_name then
    local target = state.doc.named_requests[ctx.req_name]
    if target then
      local target_req = target.request
      local trow = target.name_row or (target_req and target_req.row) or target.start_row
      local tcol = target.name_col or 0
      return make_loc(uri_to_fname(state.uri), trow, tcol, target.name_end_col or tcol)
    end
  elseif ctx.kind == 'file_path' and ctx.file_path and not ctx.file_path:find('{{', 1, true) then
    local buf_dir = env.get_paths(state.bufnr)
    local abs = resolve_rel_path(buf_dir, ctx.file_path)
    if vim.fn.filereadable(abs) == 1 then return make_loc(abs, 0, 0, 0) end
  end

  return nil
end

---@param state HttpLsp.DocState
---@param row integer
---@param col integer
---@return table?
local function signature_help(state, row, col)
  local ctx = parser.context_at(state.doc, row, col)
  if ctx.kind == 'script' and ctx.script then return script_lsp.signature_help(state.doc, row, col, ctx.script) end
  return nil
end

---@param state HttpLsp.DocState
---@return table[]
local function document_symbols(state)
  local symbols = {} ---@type table[]
  local lines = state.doc.lines

  for _, sec in ipairs(state.doc.sections) do
    local children = {} ---@type table[]
    for _, v in ipairs(sec.vars) do
      children[#children + 1] = {
        name = '@' .. v.name,
        detail = v.value,
        kind = 13, -- Variable
        range = {
          start = { line = v.row, character = 0 },
          ['end'] = { line = v.row, character = #(lines[v.row + 1] or '') },
        },
        selectionRange = {
          start = { line = v.row, character = v.name_start_col },
          ['end'] = { line = v.row, character = v.name_end_col },
        },
      }
    end
    for _, ps in ipairs(sec.pre_scripts) do
      vim.list_extend(children, script_lsp.extract_test_symbols(ps, lines))
    end
    for _, ps in ipairs(sec.post_scripts) do
      vim.list_extend(children, script_lsp.extract_test_symbols(ps, lines))
    end

    local sec_req = sec.request
    if sec_req or sec.name or sec.separator_title ~= '' then
      local req_label = sec_req and (sec_req.method .. ' ' .. (sec_req.url ~= '' and sec_req.url or '<url>')) or 'Variables'
      local sym_name = sec.name or (sec.separator_title ~= '' and sec.separator_title) or req_label
      local sel_row = sec.name_row or (sec_req and sec_req.row) or sec.start_row
      local sel_line_len = #(lines[sel_row + 1] or '')
      local end_len = #(lines[sec.end_row + 1] or '')

      symbols[#symbols + 1] = {
        name = sym_name,
        detail = req_label,
        kind = sec_req and 12 or 2, -- Function or Namespace
        range = {
          start = { line = sec.start_row, character = 0 },
          ['end'] = { line = sec.end_row, character = end_len },
        },
        selectionRange = {
          start = { line = sel_row, character = 0 },
          ['end'] = { line = sel_row, character = sel_line_len },
        },
        children = children,
      }
    else
      for _, vc in ipairs(children) do
        symbols[#symbols + 1] = vc
      end
    end
  end

  return symbols
end

---@param state HttpLsp.DocState
---@param range table
---@return table[]
local function inlay_hints(state, range)
  local hints = {} ---@type table[]
  local start_line = range and range.start and range.start.line or 0
  local end_line = range and range['end'] and range['end'].line or (#state.doc.lines - 1)

  for _, ref in ipairs(state.doc.var_refs) do
    if ref.row >= start_line and ref.row <= end_line then
      local label = nil ---@type string?
      if ref.kind == 'var' then
        local resolved = env.resolve(state.doc, state.bufnr, ref.name, ref.row)
        if resolved then
          if resolved.is_private and server_opts.mask_private_inlay then
            label = ' = ••••••'
          else
            local val = resolved.value:gsub('[\r\n]+', ' ')
            if #val > 32 then val = val:sub(1, 29) .. '...' end
            label = ' = ' .. val
          end
        end
      elseif ref.kind == 'dynamic' and (ref.name:match('^%$env%.') or ref.name:match('^%$processEnv%.') or ref.name:match('^%$dotenv%.')) then
        local resolved = env.resolve(state.doc, state.bufnr, ref.name, ref.row)
        if resolved then
          local val = (resolved.is_private and server_opts.mask_private_inlay) and '••••••' or resolved.value:gsub('[\r\n]+', ' ')
          if #val > 32 then val = val:sub(1, 29) .. '...' end
          label = ' = ' .. val
        end
      end

      if label then
        hints[#hints + 1] = {
          position = { line = ref.row, character = ref.end_col },
          label = label,
          kind = 2, -- Parameter
          paddingLeft = false,
          paddingRight = false,
        }
      end
    end
  end

  return hints
end

---@param state HttpLsp.DocState
---@param params table
---@return table[]
local function code_actions(state, params)
  local actions = {} ---@type table[]
  local ctx = params.context or {}
  local added_vars = {} ---@type table<string, boolean>

  for _, diag in ipairs(ctx.diagnostics or {}) do
    local var_name = (diag.data and diag.data.kind == 'undefined_var' and diag.data.name) or diag.message:match('^Undefined variable `([^`]+)`$')
    if var_name and not added_vars[var_name] then
      added_vars[var_name] = true
      actions[#actions + 1] = {
        title = string.format("Declare '@%s' at top of file", var_name),
        kind = 'quickfix',
        diagnostics = { diag },
        edit = {
          changes = {
            [state.uri] = {
              {
                range = { start = { line = 0, character = 0 }, ['end'] = { line = 0, character = 0 } },
                newText = string.format('@%s = \n', var_name),
              },
            },
          },
        },
      }
    end
  end

  -- Offer Content-Type: application/json when cursor is in a section with JSON-like body lacking Content-Type
  local cursor_row = params.range and params.range.start and params.range.start.line or 0
  local sec = parser.section_at(state.doc, cursor_row)
  local req = sec and sec.request or nil
  local body = req and req.body or nil
  if req and body and body.kind == 'json' then
    local has_ct = false
    for _, h in ipairs(req.headers) do
      if h.name:lower() == 'content-type' then
        has_ct = true
        break
      end
    end
    if not has_ct then
      local insert_row = (#req.headers > 0) and (req.headers[#req.headers].row + 1) or (#req.url_lines > 0 and (req.url_lines[#req.url_lines].row + 1) or (req.row + 1))
      actions[#actions + 1] = {
        title = "Add 'Content-Type: application/json' header",
        kind = 'quickfix',
        edit = {
          changes = {
            [state.uri] = {
              {
                range = { start = { line = insert_row, character = 0 }, ['end'] = { line = insert_row, character = 0 } },
                newText = 'Content-Type: application/json\n',
              },
            },
          },
        },
      }
    end
  end

  return actions
end

---@param state HttpLsp.DocState
---@param params table
---@return table[]
local function format_document(state, params)
  local tab_size = (params.options and params.options.tabSize and params.options.tabSize > 0) and params.options.tabSize or 2
  local buf_dir = env.get_paths(state.bufnr)
  local formatted = formatter.format(state.lines, {
    indent_width = tab_size,
    format_xml = server_opts.format_xml,
    format_graphql = server_opts.format_graphql,
    format_scripts = server_opts.format_scripts,
    buf_dir = buf_dir,
  })

  if vim.deep_equal(formatted, state.lines) then return {} end

  local last_row = math.max(0, #state.lines - 1)
  local last_col = #(state.lines[last_row + 1] or '')
  return {
    {
      range = {
        start = { line = 0, character = 0 },
        ['end'] = { line = last_row, character = last_col },
      },
      newText = table.concat(formatted, '\n'),
    },
  }
end

---@param dispatchers table
---@return table client_rpc
local function create_server(dispatchers)
  local closing = false
  local req_id = 0

  local function update_doc(uri, lines, debounce_ms)
    local bufnr = resolve_bufnr(uri)
    local prev = docs[uri]
    local state = {
      uri = uri,
      bufnr = bufnr,
      lines = lines,
      doc = parser.parse(lines),
      dispatchers = dispatchers,
      version = (prev and prev.version or 0) + 1,
      base_diags = {},
      script_syntax_key = prev and prev.script_syntax_key or '',
      script_syntax_diags = prev and prev.script_syntax_diags or {},
      syntax_timer = prev and prev.syntax_timer or nil,
      syntax_proc = prev and prev.syntax_proc or nil,
    }
    docs[uri] = state
    publish_diagnostics(state, debounce_ms)
  end

  return {
    request = function(method, params, callback)
      if closing then return false end
      req_id = req_id + 1
      local resp_err, resp_res = nil, nil

      if method == 'initialize' then
        resp_res = {
          capabilities = {
            positionEncoding = 'utf-8',
            textDocumentSync = 1, -- Full sync
            completionProvider = {
              resolveProvider = false,
              triggerCharacters = { '{', '$', '@', ':', ' ', '.', '#', '<', '>', "'", '"' },
            },
            signatureHelpProvider = {
              triggerCharacters = { '(', ',' },
            },
            hoverProvider = true,
            definitionProvider = true,
            documentSymbolProvider = true,
            inlayHintProvider = true,
            documentFormattingProvider = true,
            codeActionProvider = true,
          },
          serverInfo = { name = 'http_ls', version = '1.0.0' },
        }
      elseif method == 'shutdown' then
        resp_res = nil
      elseif method == 'textDocument/completion' then
        local state = params.textDocument and docs[params.textDocument.uri]
        if not state then
          resp_res = { isIncomplete = false, items = {} }
        else
          local pos = params.position
          resp_res = { isIncomplete = false, items = complete(state, pos.line, pos.character) }
        end
      elseif method == 'textDocument/signatureHelp' then
        local state = params.textDocument and docs[params.textDocument.uri]
        if state then
          local pos = params.position
          resp_res = signature_help(state, pos.line, pos.character)
        end
      elseif method == 'textDocument/hover' then
        local state = params.textDocument and docs[params.textDocument.uri]
        if state then
          local pos = params.position
          resp_res = hover(state, pos.line, pos.character)
        end
      elseif method == 'textDocument/definition' then
        local state = params.textDocument and docs[params.textDocument.uri]
        if state then
          local pos = params.position
          resp_res = definition(state, pos.line, pos.character)
        end
      elseif method == 'textDocument/documentSymbol' then
        local state = params.textDocument and docs[params.textDocument.uri]
        resp_res = state and document_symbols(state) or {}
      elseif method == 'textDocument/inlayHint' then
        local state = params.textDocument and docs[params.textDocument.uri]
        resp_res = state and inlay_hints(state, params.range) or {}
      elseif method == 'textDocument/formatting' then
        local state = params.textDocument and docs[params.textDocument.uri]
        resp_res = state and format_document(state, params) or {}
      elseif method == 'textDocument/codeAction' then
        local state = params.textDocument and docs[params.textDocument.uri]
        resp_res = state and code_actions(state, params) or {}
      else
        resp_err = { code = -32601, message = 'Method not found: ' .. tostring(method) }
      end

      vim.schedule(function()
        if not closing then callback(resp_err, resp_res) end
      end)
      return true, req_id
    end,

    notify = function(method, params)
      if method == 'textDocument/didOpen' and params.textDocument then
        update_doc(params.textDocument.uri, split_lines(params.textDocument.text or ''), 0)
      elseif method == 'textDocument/didChange' and params.textDocument and params.contentChanges and params.contentChanges[1] then
        update_doc(params.textDocument.uri, split_lines(params.contentChanges[1].text or ''), 200)
      elseif method == 'textDocument/didSave' and params.textDocument then
        local state = docs[params.textDocument.uri]
        if state and vim.api.nvim_buf_is_valid(state.bufnr) then
          local lines = vim.api.nvim_buf_get_lines(state.bufnr, 0, -1, false)
          update_doc(params.textDocument.uri, lines, 0)
        end
      elseif method == 'textDocument/didClose' and params.textDocument then
        local closed = docs[params.textDocument.uri]
        if closed then cleanup_syntax_jobs(closed) end
        docs[params.textDocument.uri] = nil
      elseif method == 'exit' then
        closing = true
        for _, st in pairs(docs) do
          cleanup_syntax_jobs(st)
        end
        if dispatchers.on_exit then dispatchers.on_exit(0, 0) end
      end
      return true
    end,

    is_closing = function() return closing end,

    terminate = function()
      closing = true
      for _, st in pairs(docs) do
        cleanup_syntax_jobs(st)
      end
      if dispatchers.on_exit then dispatchers.on_exit(0, 0) end
    end,
  }
end

---@param bufnr? integer
---@param opts? table
---@return integer? client_id
function M.attach(bufnr, opts)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return nil end

  if opts then server_opts = vim.tbl_deep_extend('force', server_opts, opts) end

  for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr, name = 'http_ls' })) do
    return client.id
  end

  local _, root = env.get_paths(bufnr)
  return vim.lsp.start({
    name = 'http_ls',
    cmd = create_server --[[@as any]],
    root_dir = root,
  }, { bufnr = bufnr })
end

---@param target_buf integer
---@param state? HttpLsp.DocState
local function refresh_buf(target_buf, state)
  if not vim.api.nvim_buf_is_valid(target_buf) then return end
  if state then
    state.version = state.version + 1
    state.lines = vim.api.nvim_buf_get_lines(target_buf, 0, -1, false)
    state.doc = parser.parse(state.lines)
    publish_diagnostics(state, 0)
  end
  if vim.lsp.inlay_hint and vim.lsp.inlay_hint.is_enabled({ bufnr = target_buf }) then
    vim.lsp.inlay_hint.enable(false, { bufnr = target_buf })
    vim.lsp.inlay_hint.enable(true, { bufnr = target_buf })
  end
end

---@param bufnr? integer
function M.refresh(bufnr)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  local _, target_root = env.get_paths(bufnr)
  local refreshed_target = false

  for uri, state in pairs(docs) do
    local s_buf = state.bufnr
    if not vim.api.nvim_buf_is_valid(s_buf) then
      docs[uri] = nil
    else
      local _, s_root = env.get_paths(s_buf)
      if s_root == target_root or s_buf == bufnr then
        refresh_buf(s_buf, state)
        if s_buf == bufnr then refreshed_target = true end
      end
    end
  end

  if not refreshed_target then refresh_buf(bufnr, nil) end
end

---@param bufnr? integer
---@return HttpParser.Document?
function M.get_doc(bufnr)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local uri = uri_from_buf(bufnr)
  if docs[uri] then return docs[uri].doc end
  return parser.parse(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
end

return M
