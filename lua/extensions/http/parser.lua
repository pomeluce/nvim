local spec = require('extensions.http.spec')

---@class HttpParser.Diagnostic
---@field row integer 0-indexed
---@field col integer 0-indexed
---@field end_col? integer 0-indexed
---@field severity 'error'|'warn'|'info'|'hint'
---@field message string
---@field code? string
---@field data? table

---@alias HttpParser.BodyKind 'json'|'xml'|'graphql'|'form'|'multipart'|'file_ref'|'raw'

---@class HttpParser.Directive
---@field row integer 0-indexed
---@field prefix '#'|'//'
---@field name string
---@field arg string
---@field raw string
---@field name_col integer 0-indexed
---@field name_end_col integer 0-indexed

---@class HttpParser.VarDecl
---@field name string
---@field value string
---@field row integer 0-indexed
---@field col integer 0-indexed
---@field name_start_col integer 0-indexed
---@field name_end_col integer 0-indexed
---@field value_col integer 0-indexed
---@field section_index integer
---@field is_file_level boolean

---@class HttpParser.VarRef
---@field row integer 0-indexed
---@field start_col integer 0-indexed start of `{{`
---@field end_col integer 0-indexed exclusive end after `}}`
---@field inner_start_col integer 0-indexed
---@field inner_end_col integer 0-indexed
---@field raw string inner text (untrimmed)
---@field name string trimmed inner text
---@field kind 'dynamic'|'request_ref'|'var'
---@field req_name? string
---@field req_part? string
---@field section_index integer

---@class HttpParser.Header
---@field row integer 0-indexed
---@field name string
---@field value string
---@field raw string
---@field name_col integer 0-indexed
---@field name_end_col integer 0-indexed
---@field colon_col integer 0-indexed
---@field value_col integer 0-indexed

---@class HttpParser.UrlLine
---@field row integer 0-indexed
---@field raw string
---@field text string trimmed text

---@class HttpParser.Body
---@field kind HttpParser.BodyKind
---@field start_row integer 0-indexed
---@field end_row integer 0-indexed
---@field lines string[]
---@field file_path? string
---@field file_start_col? integer 0-indexed
---@field file_end_col? integer 0-indexed
---@field substitute? boolean
---@field variables_start_row? integer 0-indexed (GraphQL JSON variables block)
---@field variables_end_row? integer 0-indexed

---@class HttpParser.Request
---@field row integer 0-indexed
---@field method string uppercase method
---@field raw_method string original token (empty when implicit GET)
---@field implicit_method boolean
---@field url string
---@field http_version? string
---@field url_lines HttpParser.UrlLine[]
---@field headers HttpParser.Header[]
---@field body? HttpParser.Body

---@class HttpParser.Script
---@field kind 'inline'|'file'
---@field phase 'pre'|'post'
---@field start_row integer 0-indexed
---@field end_row integer 0-indexed
---@field lines string[]
---@field unclosed? boolean
---@field file_path? string
---@field file_start_col? integer 0-indexed
---@field file_end_col? integer 0-indexed

---@class HttpParser.Redirect
---@field row integer 0-indexed
---@field op '>'|'>>'|'>>!'
---@field file_path string
---@field file_start_col integer 0-indexed
---@field file_end_col integer 0-indexed

---@class HttpParser.RunStmt
---@field row integer 0-indexed
---@field raw string
---@field file_path? string
---@field file_start_col? integer 0-indexed
---@field file_end_col? integer 0-indexed
---@field req_name? string
---@field req_start_col? integer 0-indexed
---@field req_end_col? integer 0-indexed
---@field params_raw? string

---@class HttpParser.Section
---@field index integer
---@field start_row integer 0-indexed
---@field end_row integer 0-indexed
---@field separator_row? integer 0-indexed
---@field separator_title string
---@field name? string
---@field name_row? integer 0-indexed
---@field name_col? integer 0-indexed
---@field name_end_col? integer 0-indexed
---@field lang_override? string
---@field comments { row: integer, raw: string, in_headers?: boolean }[]
---@field directives HttpParser.Directive[]
---@field vars HttpParser.VarDecl[]
---@field prompt_vars table<string, { row: integer, col: integer, desc: string }>
---@field pre_scripts HttpParser.Script[]
---@field runs HttpParser.RunStmt[]
---@field request? HttpParser.Request
---@field post_scripts HttpParser.Script[]
---@field redirects HttpParser.Redirect[]

---@class HttpParser.Document
---@field lines string[]
---@field sections HttpParser.Section[]
---@field var_refs HttpParser.VarRef[]
---@field vars_by_name table<string, HttpParser.VarDecl[]>
---@field named_requests table<string, HttpParser.Section>
---@field diagnostics HttpParser.Diagnostic[]

local M = {}

---@param line string
---@return boolean
local function is_blank(line) return line:match('^%s*$') ~= nil end

---@param line string
---@return boolean is_sep
---@return string title
local function parse_separator(line)
  local title = line:match('^%s*###(.*)$')
  if not title then return false, '' end
  return true, vim.trim(title)
end

---@param line string
---@return boolean is_comment
---@return '#'|'//'|nil prefix
---@return string? body
local function parse_comment(line)
  local ws, body = line:match('^(%s*)//(.*)$')
  if ws then return true, '//', body end
  ws, body = line:match('^(%s*)#(.*)$')
  if ws then return true, '#', body end
  return false, nil, nil
end

---@param line string
---@param row0 integer
---@param prefix '#'|'//'
---@return HttpParser.Directive?
local function parse_directive(line, row0, prefix)
  local pat = prefix == '//' and '^%s*//%s*@([%w_%-]+)(.*)$' or '^%s*#%s*@([%w_%-]+)(.*)$'
  local name, rest = line:match(pat)
  if not name then return nil end

  local at_pos = line:find('@' .. name, 1, true)
  local name_col = at_pos and (at_pos - 1) or 0
  local name_end_col = name_col + 1 + #name

  local arg = rest or ''
  if arg:sub(1, 1) == '=' then
    arg = vim.trim(arg:sub(2))
  else
    arg = vim.trim(arg)
  end

  return {
    row = row0,
    prefix = prefix,
    name = name,
    arg = arg,
    raw = line,
    name_col = name_col,
    name_end_col = name_end_col,
  }
end

---@param line string
---@param row0 integer
---@param section_index integer
---@return HttpParser.VarDecl?
local function parse_var_decl(line, row0, section_index)
  local leading, name, eq_part, val = line:match('^(%s*)@([%w_%.%-]+)(%s*=%s*)(.*)$')
  if not leading or not name or not eq_part or not val then return nil end
  local col = #leading
  local name_start_col = col + 1
  local name_end_col = name_start_col + #name
  local value_col = col + 1 + #name + #eq_part
  return {
    name = name,
    value = vim.trim(val),
    row = row0,
    col = col,
    name_start_col = name_start_col,
    name_end_col = name_end_col,
    value_col = value_col,
    section_index = section_index,
    is_file_level = false,
  }
end

---@param line string
---@param row0 integer
---@return HttpParser.RunStmt?
local function parse_run_stmt(line, row0)
  local rest = line:match('^%s*run%s+(.+)$')
  if not rest then return nil end
  local trimmed = vim.trim(rest)

  ---@type HttpParser.RunStmt
  local stmt = {
    row = row0,
    raw = line,
  }

  -- Optional trailing (@k=v, ...)
  local before_params, params_raw = trimmed:match('^(.-)%s+(%(@.+%))$')
  if before_params and params_raw then
    trimmed = vim.trim(before_params)
    stmt.params_raw = params_raw
  end

  -- Case 1: run ./file.http (#reqName)
  local file_part, req_part = trimmed:match('^(%S+)%s+%((#[^%)]+)%)$')
  if file_part and req_part then
    local req_name = vim.trim(req_part:sub(2))
    stmt.file_path = file_part
    stmt.req_name = req_name
    local fs = line:find(file_part, 1, true)
    if fs then
      stmt.file_start_col = fs - 1
      stmt.file_end_col = fs - 1 + #file_part
    end
    local rs = line:find('#' .. req_name, 1, true)
    if rs then
      stmt.req_start_col = rs - 1
      stmt.req_end_col = rs - 1 + 1 + #req_name
    end
    return stmt
  end

  -- Case 2: run #reqName
  if trimmed:sub(1, 1) == '#' then
    local req_name = vim.trim(trimmed:sub(2))
    stmt.req_name = req_name
    local rs = line:find('#' .. req_name, 1, true)
    if rs then
      stmt.req_start_col = rs - 1
      stmt.req_end_col = rs - 1 + 1 + #req_name
    end
    return stmt
  end

  -- Case 3: run ./file.http
  local file_only = trimmed:match('^(%S+)$') or trimmed
  stmt.file_path = file_only
  local fs = line:find(file_only, 1, true)
  if fs then
    stmt.file_start_col = fs - 1
    stmt.file_end_col = fs - 1 + #file_only
  end
  return stmt
end

---@param line string
---@return boolean
local function is_implicit_request_start(line)
  local trimmed = vim.trim(line)
  if trimmed == '' then return false end
  if trimmed:match('^https?://') or trimmed:match('^wss?://') or trimmed:match('^grpcs?://') then return true end
  if trimmed:sub(1, 1) == '/' and trimmed:sub(1, 2) ~= '//' then return true end
  if trimmed:sub(1, 2) == '{{' and not trimmed:match('^%{%{.-%}%}:%s') then return true end
  return false
end

---@param line string
---@return string? method
---@return string? raw_method
---@return boolean implicit
---@return string url
---@return string? http_version
local function parse_request_line(line)
  local trimmed = vim.trim(line)
  if trimmed == '' then return nil, nil, false, '', nil end

  local first, rest = trimmed:match('^(%S+)%s+(.+)$')
  if first and rest and spec.METHODS_BY_UPPER[first:upper()] then
    local url = vim.trim(rest)
    local url_main, ver = url:match('^(.-)%s+(HTTP/%d[%d%.]*)$')
    if not url_main then
      local u2, v2 = url:match('^(.-)%s+(http/%d[%d%.]*)$')
      if u2 and v2 then
        url_main, ver = u2, v2:upper()
      end
    end
    if url_main and ver then return first:upper(), first, false, vim.trim(url_main), ver end
    return first:upper(), first, false, url, nil
  end

  -- Method alone on line while typing (e.g. "GET")
  if spec.METHODS_BY_UPPER[trimmed:upper()] and not trimmed:find(':', 1, true) then return trimmed:upper(), trimmed, false, '', nil end

  if is_implicit_request_start(trimmed) then
    local url_main, ver = trimmed:match('^(.-)%s+(HTTP/%d[%d%.]*)$')
    if not url_main then
      local u2, v2 = trimmed:match('^(.-)%s+(http/%d[%d%.]*)$')
      if u2 and v2 then
        url_main, ver = u2, v2:upper()
      end
    end
    if url_main and ver then return 'GET', '', true, vim.trim(url_main), ver end
    return 'GET', '', true, trimmed, nil
  end

  return nil, nil, false, '', nil
end

---@param lines string[]
---@param start_idx integer 1-indexed line where `{%%` starts
---@param prefix '<'|'>'
---@param phase 'pre'|'post'
---@return HttpParser.Script script
---@return integer next_idx
---@return HttpParser.Diagnostic? err
local function consume_inline_script(lines, start_idx, prefix, phase)
  local first_line = lines[start_idx]
  local open_pos = first_line:find(prefix .. '%s*{%%')
  local script_lines = { first_line }
  local close_pos = first_line:find('%}', (open_pos or 1) + 2, true) or first_line:find('%>', (open_pos or 1) + 2, true)
  if close_pos then
    return {
      kind = 'inline',
      phase = phase,
      start_row = start_idx - 1,
      end_row = start_idx - 1,
      lines = script_lines,
    }, start_idx + 1, nil
  end

  local idx = start_idx + 1
  local total = #lines
  while idx <= total do
    local l = lines[idx]
    if parse_separator(l) then break end
    script_lines[#script_lines + 1] = l
    if l:find('%}', 1, true) or l:find('%>', 1, true) then
      return {
        kind = 'inline',
        phase = phase,
        start_row = start_idx - 1,
        end_row = idx - 1,
        lines = script_lines,
      }, idx + 1, nil
    end
    idx = idx + 1
  end

  local col0 = (first_line:find('{%', 1, true) or 1) - 1
  return {
    kind = 'inline',
    phase = phase,
    start_row = start_idx - 1,
    end_row = start_idx + #script_lines - 2,
    lines = script_lines,
    unclosed = true,
  },
    idx,
    {
      row = start_idx - 1,
      col = col0,
      end_col = #first_line,
      severity = 'error',
      message = string.format('Unclosed %s-request script block `{%%`', phase),
      code = 'unclosed_script',
    }
end

---@param line string
---@return '>'|'>>'|'>>!'|nil op
---@return string? file_path
---@return integer? start_col
---@return integer? end_col
local function parse_redirect_or_post_file(line)
  local op, path = line:match('^%s*(>>!)%s*(.+)$')
  if not op then
    op, path = line:match('^%s*(>>)%s*(.+)$')
  end
  if not op then
    op, path = line:match('^%s*(>)%s*(.+)$')
  end
  if not op or not path then return nil, nil, nil, nil end
  local trimmed_path = vim.trim(path)
  if trimmed_path == '' or trimmed_path:sub(1, 2) == '{%' then return nil, nil, nil, nil end
  local ps = line:find(trimmed_path, (line:find(op, 1, true) or 1) + #op, true)
  local start_col = ps and (ps - 1) or 0
  local end_col = start_col + #trimmed_path
  return op, trimmed_path, start_col, end_col
end

---@param line string
---@return boolean is_file_ref
---@return boolean substitute
---@return string? file_path
---@return integer? start_col
---@return integer? end_col
local function parse_input_file_ref(line)
  local sub, path = line:match('^%s*(<@)%s*(.+)$')
  if sub and path then
    local trimmed = vim.trim(path)
    if trimmed ~= '' then
      local ps = line:find(trimmed, (line:find('<@', 1, true) or 1) + 2, true)
      local start_col = ps and (ps - 1) or 0
      return true, true, trimmed, start_col, start_col + #trimmed
    end
  end

  local prefix, fpath = line:match('^%s*(<)%s*(.+)$')
  if prefix and fpath then
    local trimmed = vim.trim(fpath)
    if trimmed ~= '' and trimmed:sub(1, 2) ~= '{%' then
      local ps = line:find(trimmed, (line:find('<', 1, true) or 1) + 1, true)
      local start_col = ps and (ps - 1) or 0
      return true, false, trimmed, start_col, start_col + #trimmed
    end
  end
  return false, false, nil, nil, nil
end

---@param request HttpParser.Request
---@param lang_override? string
---@param body_lines string[]
---@param body_start_row integer
---@return HttpParser.BodyKind kind
---@return integer? vars_start_row
---@return integer? vars_end_row
local function detect_body_kind(request, lang_override, body_lines, body_start_row)
  if #body_lines == 1 then
    local is_ref = parse_input_file_ref(body_lines[1])
    if is_ref then return 'file_ref', nil, nil end
  end

  if lang_override then
    local l = lang_override:lower()
    if l == 'json' or l == 'jsonc' then return 'json', nil, nil end
    if l == 'xml' or l == 'html' then return 'xml', nil, nil end
    if l == 'graphql' then return 'graphql', nil, nil end
  end

  local content_type = nil ---@type string?
  for _, h in ipairs(request.headers) do
    if h.name:lower() == 'content-type' then
      content_type = h.value:lower()
      break
    end
  end

  if request.method == 'WEBSOCKET' or request.method == 'GRPC' then
    for _, line in ipairs(body_lines) do
      if line:match('^===') then return 'raw', nil, nil end
    end
  end

  if request.method == 'GRAPHQL' or (content_type and content_type:find('graphql', 1, true)) then
    -- Detect optional trailing JSON variables block after a blank line
    local blank_idx = nil
    for i, line in ipairs(body_lines) do
      if is_blank(line) then
        blank_idx = i
      elseif blank_idx and vim.trim(line):sub(1, 1) == '{' then
        return 'graphql', body_start_row + i - 1, body_start_row + #body_lines - 1
      elseif blank_idx then
        blank_idx = nil
      end
    end
    return 'graphql', nil, nil
  end

  if content_type then
    if content_type:find('multipart/', 1, true) then return 'multipart', nil, nil end
    if content_type:find('json', 1, true) then return 'json', nil, nil end
    if content_type:find('xml', 1, true) or content_type:find('html', 1, true) then return 'xml', nil, nil end
    if content_type:find('x-www-form-urlencoded', 1, true) then return 'form', nil, nil end
  end

  for _, line in ipairs(body_lines) do
    local t = vim.trim(line)
    if t ~= '' then
      local first = t:sub(1, 1)
      if first == '{' or first == '[' then return 'json', nil, nil end
      if first == '<' then return 'xml', nil, nil end
      if t:sub(1, 2) == '--' and #t > 2 then return 'multipart', nil, nil end
      break
    end
  end

  return 'raw', nil, nil
end

---@param raw_inner string
---@return 'dynamic'|'request_ref'|'var' kind
---@return string name
---@return string? req_name
---@return string? req_part
local function classify_var_ref(raw_inner)
  local trimmed = vim.trim(raw_inner)
  if trimmed:sub(1, 1) == '$' then return 'dynamic', trimmed, nil, nil end

  local req_name, part = trimmed:match('^([%w_%.%-]+)%.response%.(.+)$')
  if req_name and part then return 'request_ref', trimmed, req_name, 'response.' .. part end

  req_name, part = trimmed:match('^([%w_%.%-]+)%.request%.(.+)$')
  if req_name and part then return 'request_ref', trimmed, req_name, 'request.' .. part end

  req_name = trimmed:match('^([%w_%.%-]+)%.response$')
  if req_name then return 'request_ref', trimmed, req_name, 'response' end

  req_name = trimmed:match('^([%w_%.%-]+)%.request$')
  if req_name then return 'request_ref', trimmed, req_name, 'request' end

  return 'var', trimmed, nil, nil
end

---@param line string
---@param row0 integer
---@param section_index integer
---@param var_refs HttpParser.VarRef[]
---@param diagnostics HttpParser.Diagnostic[]
local function scan_line_var_refs(line, row0, section_index, var_refs, diagnostics)
  local i = 1
  local len = #line
  while i <= len do
    local open_pos = line:find('{{', i, true)
    if not open_pos then break end
    local close_start, close_end = line:find('}}', open_pos + 2, true)
    if not close_start or not close_end then
      diagnostics[#diagnostics + 1] = {
        row = row0,
        col = open_pos - 1,
        end_col = len,
        severity = 'error',
        message = 'Unclosed variable interpolation `{{`',
        code = 'unclosed_var',
      }
      break
    end
    local raw_inner = line:sub(open_pos + 2, close_start - 1)
    local kind, name, req_name, req_part = classify_var_ref(raw_inner)
    if name == '' then
      diagnostics[#diagnostics + 1] = {
        row = row0,
        col = open_pos - 1,
        end_col = close_end,
        severity = 'warn',
        message = 'Empty variable interpolation `{{}}`',
        code = 'empty_var',
      }
    else
      var_refs[#var_refs + 1] = {
        row = row0,
        start_col = open_pos - 1,
        end_col = close_end,
        inner_start_col = open_pos + 1,
        inner_end_col = close_start - 1,
        raw = raw_inner,
        name = name,
        kind = kind,
        req_name = req_name,
        req_part = req_part,
        section_index = section_index,
      }
    end
    i = close_end + 1
  end
end

---@param lines string[]
---@return HttpParser.Document
function M.parse(lines)
  local total = #lines
  local sections = {} ---@type HttpParser.Section[]
  local var_refs = {} ---@type HttpParser.VarRef[]
  local vars_by_name = {} ---@type table<string, HttpParser.VarDecl[]>
  local named_requests = {} ---@type table<string, HttpParser.Section>
  local diagnostics = {} ---@type HttpParser.Diagnostic[]
  local skip_var_scan_rows = {} ---@type table<integer, boolean>

  -- 1. Split lines into raw sections by `###`
  local raw_sections = {} ---@type { index: integer, start_row: integer, end_row: integer, separator_row?: integer, separator_title: string }[]
  ---@type { index: integer, start_row: integer, end_row: integer, separator_row?: integer, separator_title: string }
  local cur = { index = 1, start_row = 0, end_row = math.max(0, total - 1), separator_row = nil, separator_title = '' }

  for i = 1, total do
    local is_sep, title = parse_separator(lines[i])
    if is_sep then
      local row0 = i - 1
      if i == 1 then
        cur.separator_row = row0
        cur.separator_title = title
      else
        cur.end_row = row0 - 1
        raw_sections[#raw_sections + 1] = cur
        cur = {
          index = #raw_sections + 1,
          start_row = row0,
          end_row = total - 1,
          separator_row = row0,
          separator_title = title,
        }
      end
      skip_var_scan_rows[row0] = true
    end
  end
  raw_sections[#raw_sections + 1] = cur

  -- 2. Parse each section
  local seen_first_request = false

  for _, rsec in ipairs(raw_sections) do
    ---@type HttpParser.Section
    local sec = {
      index = rsec.index,
      start_row = rsec.start_row,
      end_row = rsec.end_row,
      separator_row = rsec.separator_row,
      separator_title = rsec.separator_title,
      comments = {},
      directives = {},
      vars = {},
      prompt_vars = {},
      pre_scripts = {},
      runs = {},
      request = nil,
      post_scripts = {},
      redirects = {},
    }

    local idx = rsec.start_row + 1
    if rsec.separator_row and rsec.separator_row == rsec.start_row then idx = idx + 1 end
    local end_idx = rsec.end_row + 1

    -- Phase A: pre-request metadata (comments, directives, @vars, pre-scripts, run)
    while idx <= end_idx do
      local line = lines[idx]
      local row0 = idx - 1

      if is_blank(line) then
        idx = idx + 1
      else
        local is_cmt, cmt_prefix = parse_comment(line)
        if is_cmt and cmt_prefix then
          skip_var_scan_rows[row0] = true
          sec.comments[#sec.comments + 1] = { row = row0, raw = line }
          local dir = parse_directive(line, row0, cmt_prefix)
          if dir then
            sec.directives[#sec.directives + 1] = dir
            if dir.name == 'name' and dir.arg ~= '' then
              local req_id = dir.arg:match('^(%S+)')
              if req_id then
                sec.name = req_id
                sec.name_row = row0
                local arg_start = line:find(req_id, dir.name_end_col + 1, true)
                local name_col = arg_start and (arg_start - 1) or dir.name_end_col
                sec.name_col = name_col
                sec.name_end_col = name_col + #req_id
              end
            elseif dir.name == 'prompt' and dir.arg ~= '' then
              local pvar, pdesc = dir.arg:match('^(%S+)%s*(.*)$')
              if pvar then
                local pcol = line:find(pvar, dir.name_end_col + 1, true)
                sec.prompt_vars[pvar] = { row = row0, col = pcol and (pcol - 1) or dir.name_end_col, desc = vim.trim(pdesc or '') }
              end
            elseif dir.name == 'lang' and dir.arg ~= '' then
              sec.lang_override = dir.arg:match('^(%S+)')
            end
          end
          idx = idx + 1
        elseif line:match('^%s*<%s*{%%') then
          local script, next_idx, script_err = consume_inline_script(lines, idx, '<', 'pre')
          sec.pre_scripts[#sec.pre_scripts + 1] = script
          for sr = script.start_row, script.end_row do
            skip_var_scan_rows[sr] = true
          end
          if script_err then diagnostics[#diagnostics + 1] = script_err end
          idx = next_idx
        else
          local is_in_file, _, fpath, fs_col, fe_col = parse_input_file_ref(line)
          if is_in_file and fpath then
            sec.pre_scripts[#sec.pre_scripts + 1] = {
              kind = 'file',
              phase = 'pre',
              start_row = row0,
              end_row = row0,
              lines = { line },
              file_path = fpath,
              file_start_col = fs_col,
              file_end_col = fe_col,
            }
            idx = idx + 1
          else
            local var_decl = parse_var_decl(line, row0, sec.index)
            if var_decl then
              var_decl.is_file_level = not seen_first_request
              sec.vars[#sec.vars + 1] = var_decl
              vars_by_name[var_decl.name] = vars_by_name[var_decl.name] or {}
              table.insert(vars_by_name[var_decl.name], var_decl)
              idx = idx + 1
            else
              local run_stmt = parse_run_stmt(line, row0)
              if run_stmt then
                sec.runs[#sec.runs + 1] = run_stmt
                idx = idx + 1
              else
                local method, raw_method, implicit, url, http_ver = parse_request_line(line)
                if method then
                  seen_first_request = true
                  sec.request = {
                    row = row0,
                    method = method,
                    raw_method = raw_method or '',
                    implicit_method = implicit,
                    url = url,
                    http_version = http_ver,
                    url_lines = {},
                    headers = {},
                    body = nil,
                  }
                  idx = idx + 1
                  break
                else
                  -- Unrecognized line before request: warn and continue
                  diagnostics[#diagnostics + 1] = {
                    row = row0,
                    col = 0,
                    end_col = #line,
                    severity = 'warn',
                    message = 'Unrecognized statement before HTTP request line',
                    code = 'unknown_statement',
                  }
                  idx = idx + 1
                end
              end
            end
          end
        end
      end
    end

    -- Phase B: Request URL continuations, headers, body, post-scripts, redirects
    local req = sec.request
    if req then
      -- B1: Multi-line URL query continuations (`?` or `&`)
      while idx <= end_idx do
        local line = lines[idx]
        if line:match('^%s*[?&]') then
          req.url_lines[#req.url_lines + 1] = { row = idx - 1, raw = line, text = vim.trim(line) }
          idx = idx + 1
        else
          break
        end
      end

      -- B2: Headers until blank line or post-script / redirect
      while idx <= end_idx do
        local line = lines[idx]
        local row0 = idx - 1
        if is_blank(line) then
          idx = idx + 1
          break
        elseif line:match('^%s*>%s*{%%') or parse_redirect_or_post_file(line) then
          break
        else
          local is_cmt = parse_comment(line)
          if is_cmt then
            skip_var_scan_rows[row0] = true
            sec.comments[#sec.comments + 1] = { row = row0, raw = line, in_headers = true }
            idx = idx + 1
          else
            local colon = line:find(':', 1, true)
            if colon then
              local raw_name = line:sub(1, colon - 1)
              local name = vim.trim(raw_name)
              local raw_val = line:sub(colon + 1)
              local val = vim.trim(raw_val)
              local lead_ws = #(raw_name:match('^(%s*)') or '')
              local val_ws = #(raw_val:match('^(%s*)') or '')
              req.headers[#req.headers + 1] = {
                row = row0,
                name = name,
                value = val,
                raw = line,
                name_col = lead_ws,
                name_end_col = lead_ws + #name,
                colon_col = colon - 1,
                value_col = colon + val_ws,
              }
            else
              diagnostics[#diagnostics + 1] = {
                row = row0,
                col = 0,
                end_col = #line,
                severity = 'error',
                message = 'Malformed header line (expected `Header-Name: Value` or a blank line before request body)',
                code = 'malformed_header',
              }
            end
            idx = idx + 1
          end
        end
      end

      -- B3: Body + Post-scripts + Redirects
      local body_raw_lines = {} ---@type { row: integer, text: string }[]
      while idx <= end_idx do
        local line = lines[idx]
        local row0 = idx - 1

        if line:match('^%s*>%s*{%%') then
          local script, next_idx, script_err = consume_inline_script(lines, idx, '>', 'post')
          sec.post_scripts[#sec.post_scripts + 1] = script
          for sr = script.start_row, script.end_row do
            skip_var_scan_rows[sr] = true
          end
          if script_err then diagnostics[#diagnostics + 1] = script_err end
          idx = next_idx
        else
          local op, fpath, fs_col, fe_col = parse_redirect_or_post_file(line)
          if op and fpath then
            if op == '>' and (fpath:lower():match('%.js$') or fpath:lower():match('%.ts$')) then
              sec.post_scripts[#sec.post_scripts + 1] = {
                kind = 'file',
                phase = 'post',
                start_row = row0,
                end_row = row0,
                lines = { line },
                file_path = fpath,
                file_start_col = fs_col,
                file_end_col = fe_col,
              }
            else
              sec.redirects[#sec.redirects + 1] = {
                row = row0,
                op = op,
                file_path = fpath,
                file_start_col = fs_col or 0,
                file_end_col = fe_col or #line,
              }
            end
            idx = idx + 1
          else
            body_raw_lines[#body_raw_lines + 1] = { row = row0, text = line }
            idx = idx + 1
          end
        end
      end

      -- Trim leading & trailing blank lines of body
      local first_nb, last_nb = nil, nil
      for bi, entry in ipairs(body_raw_lines) do
        if not is_blank(entry.text) then
          if not first_nb then first_nb = bi end
          last_nb = bi
        end
      end
      if first_nb and last_nb then
        local body_lines = {} ---@type string[]
        for bi = first_nb, last_nb do
          body_lines[#body_lines + 1] = body_raw_lines[bi].text
        end
        local b_start_row = body_raw_lines[first_nb].row
        local b_end_row = body_raw_lines[last_nb].row
        local kind, vstart, vend = detect_body_kind(req, sec.lang_override, body_lines, b_start_row)
        ---@type HttpParser.Body
        local body = {
          kind = kind,
          start_row = b_start_row,
          end_row = b_end_row,
          lines = body_lines,
          variables_start_row = vstart,
          variables_end_row = vend,
        }

        if kind == 'file_ref' then
          local _, sub, fpath, fs_col, fe_col = parse_input_file_ref(body_lines[1])
          body.substitute = sub
          body.file_path = fpath
          body.file_start_col = fs_col
          body.file_end_col = fe_col
        end

        req.body = body
      end
    else
      -- Vars-only section: mark its vars as file-level so other sections see them
      for _, v in ipairs(sec.vars) do
        v.is_file_level = true
      end
    end

    if not sec.name and sec.separator_title ~= '' then
      sec.name = sec.separator_title
      local sep_row = sec.separator_row
      if sep_row then
        sec.name_row = sep_row
        local sep_line = lines[sep_row + 1] or ''
        local ts = sep_line:find(sec.separator_title, 1, true)
        local name_col = ts and (ts - 1) or 0
        sec.name_col = name_col
        sec.name_end_col = name_col + #sec.separator_title
      end
    end

    if sec.name and sec.request then named_requests[sec.name] = sec end

    sections[#sections + 1] = sec
  end

  -- 3. Scan variable interpolations `{{...}}` across all non-comment/non-script lines
  local sec_idx = 1
  local num_secs = #sections
  for row0 = 0, total - 1 do
    while sec_idx < num_secs and row0 > sections[sec_idx].end_row do
      sec_idx = sec_idx + 1
    end
    if not skip_var_scan_rows[row0] then scan_line_var_refs(lines[row0 + 1] or '', row0, sec_idx, var_refs, diagnostics) end
  end

  return {
    lines = lines,
    sections = sections,
    var_refs = var_refs,
    vars_by_name = vars_by_name,
    named_requests = named_requests,
    diagnostics = diagnostics,
  }
end

---@param doc HttpParser.Document
---@param row integer 0-indexed
---@return HttpParser.Section?
function M.section_at(doc, row)
  for _, sec in ipairs(doc.sections) do
    if row >= sec.start_row and row <= sec.end_row then return sec end
  end
  return doc.sections[1]
end

---@param doc HttpParser.Document
---@param row integer 0-indexed
---@param col integer 0-indexed byte offset
---@return table context
function M.context_at(doc, row, col)
  local line = doc.lines[row + 1] or ''
  local sec = M.section_at(doc, row)

  -- 1. Check if cursor is inside a `{{...}}` var_ref
  for _, ref in ipairs(doc.var_refs) do
    if ref.row == row and col >= ref.start_col and col <= ref.end_col then
      local before = line:sub(ref.inner_start_col + 1, col)
      return {
        kind = 'variable',
        ref = ref,
        section = sec,
        start_col = ref.inner_start_col,
        end_col = ref.inner_end_col,
        prefix = vim.trim(before),
        has_closing_braces = true,
      }
    end
  end

  -- 1b. Inside inline script block (`< {% ... %}` / `> {% ... %}`): check before `{{` scan
  -- so JS object literals containing `{{` are never misclassified as HTTP variables
  if sec then
    for _, s in ipairs(sec.pre_scripts) do
      if s.kind == 'inline' and row >= s.start_row and row <= s.end_row then return { kind = 'script', section = sec, script = s, start_col = col, end_col = col, prefix = '' } end
    end
    for _, s in ipairs(sec.post_scripts) do
      if s.kind == 'inline' and row >= s.start_row and row <= s.end_row then return { kind = 'script', section = sec, script = s, start_col = col, end_col = col, prefix = '' } end
    end
  end

  -- 2. Check if cursor is inside an unclosed `{{...` being typed right now
  local before_cursor = line:sub(1, col)
  local open_pos = before_cursor:match('.*(){{')
  ---@cast open_pos integer?
  if open_pos then
    local between = before_cursor:sub(open_pos + 2)
    if not between:find('}}', 1, true) then
      local after_cursor = line:sub(col + 1)
      local has_closing = after_cursor:sub(1, 2) == '}}'
      local ws_len = #(between:match('^(%s*)') or '')
      return {
        kind = 'variable',
        section = sec,
        start_col = open_pos + 1 + ws_len,
        end_col = col,
        prefix = vim.trim(between),
        has_closing_braces = has_closing,
      }
    end
  end

  -- 3. Directive line: hover anywhere on directive name, or typing `# @...` / `// @...`
  if sec then
    for _, d in ipairs(sec.directives) do
      if d.row == row and col >= d.name_col and col <= d.name_end_col then
        return {
          kind = 'directive',
          directive = d,
          section = sec,
          start_col = d.name_col + 1,
          end_col = d.name_end_col,
          prefix = d.name,
        }
      end
    end
  end

  local cmt_prefix_match = before_cursor:match('^%s*#%s*@([%w_%-]*)$') or before_cursor:match('^%s*//%s*@([%w_%-]*)$')
  if cmt_prefix_match then
    local at_pos = before_cursor:match('.*()@')
    ---@cast at_pos integer?
    if at_pos then
      return {
        kind = 'directive',
        section = sec,
        start_col = at_pos, -- after `@`
        end_col = col,
        prefix = cmt_prefix_match,
      }
    end
  end

  -- 4. Comment line
  if sec then
    for _, cmt in ipairs(sec.comments) do
      if cmt.row == row then return { kind = 'comment', section = sec, start_col = col, end_col = col, prefix = '' } end
    end
    for _, s in ipairs(sec.pre_scripts) do
      if s.kind == 'inline' and row >= s.start_row and row <= s.end_row then return { kind = 'script', section = sec, script = s, start_col = col, end_col = col, prefix = '' } end
      local fs_col = s.file_start_col
      if s.kind == 'file' and s.start_row == row and fs_col and col >= fs_col and col <= (s.file_end_col or #line) then
        return { kind = 'file_path', section = sec, file_path = s.file_path, start_col = fs_col, end_col = s.file_end_col, prefix = '' }
      end
    end
    for _, s in ipairs(sec.post_scripts) do
      if s.kind == 'inline' and row >= s.start_row and row <= s.end_row then return { kind = 'script', section = sec, script = s, start_col = col, end_col = col, prefix = '' } end
      local fs_col = s.file_start_col
      if s.kind == 'file' and s.start_row == row and fs_col and col >= fs_col and col <= (s.file_end_col or #line) then
        return { kind = 'file_path', section = sec, file_path = s.file_path, start_col = fs_col, end_col = s.file_end_col, prefix = '' }
      end
    end
    for _, rd in ipairs(sec.redirects) do
      if rd.row == row and col >= rd.file_start_col and col <= rd.file_end_col then
        return { kind = 'file_path', section = sec, file_path = rd.file_path, start_col = rd.file_start_col, end_col = rd.file_end_col, prefix = '' }
      end
    end
    for _, rs in ipairs(sec.runs) do
      if rs.row == row then
        local rs_col = rs.req_start_col
        if rs.req_name and rs_col and col >= rs_col and col <= (rs.req_end_col or #line) then
          return {
            kind = 'run_target',
            section = sec,
            run_stmt = rs,
            req_name = rs.req_name,
            start_col = rs_col + 1,
            end_col = rs.req_end_col,
            prefix = rs.req_name,
          }
        end
        local fs_col = rs.file_start_col
        if rs.file_path and fs_col and col >= fs_col and col <= (rs.file_end_col or #line) then
          return { kind = 'file_path', section = sec, file_path = rs.file_path, start_col = fs_col, end_col = rs.file_end_col, prefix = '' }
        end
      end
    end
    for _, v in ipairs(sec.vars) do
      if v.row == row then return { kind = 'var_decl', section = sec, var_decl = v, start_col = col, end_col = col, prefix = '' } end
    end
  end

  -- 5. `run #...` typing completion and file path typing completion
  local run_hash = before_cursor:match('^%s*run%s+#([%w_%.%-]*)$') or before_cursor:match('^%s*run%s+%S+%s+%((#[%w_%.%-]*)$')
  if run_hash then
    local hash_pos = before_cursor:match('.*()#')
    ---@cast hash_pos integer?
    if hash_pos then
      local pfx = run_hash:sub(1, 1) == '#' and run_hash:sub(2) or run_hash
      return {
        kind = 'run_target',
        section = sec,
        start_col = hash_pos, -- after `#`
        end_col = col,
        prefix = pfx,
      }
    end
  end

  local typing_file_pfx = before_cursor:match('^%s*<@?%s+([^%{%s]*)$')
    or before_cursor:match('^%s*>>?!?%s+([^%{%s]*)$')
    or before_cursor:match('^%s*run%s+([^#%s]%S*)$')
    or (before_cursor:match('^%s*run%s+$') and '' or nil)
  if typing_file_pfx ~= nil then
    return {
      kind = 'file_path',
      section = sec,
      start_col = col - #typing_file_pfx,
      end_col = col,
      prefix = typing_file_pfx,
    }
  end

  -- 6. Request line & Headers
  local req = sec and sec.request or nil
  if req then
    if req.row == row then
      -- Typing method at start of request line
      local ws, word = before_cursor:match('^(%s*)([%a]*)$')
      if ws and word and not req.implicit_method then
        return {
          kind = 'method',
          section = sec,
          request = req,
          start_col = #ws,
          end_col = col,
          prefix = word,
        }
      end

      -- Typing HTTP version at end of request line
      local ver_prefix = before_cursor:match('%s+(H[Tt][Tt][Pp]/[%d%.]*)$') or before_cursor:match('%s+(H[Tt]*[Pp]?)$')
      if ver_prefix then
        return {
          kind = 'http_version',
          section = sec,
          request = req,
          start_col = col - #ver_prefix,
          end_col = col,
          prefix = ver_prefix,
        }
      end

      -- Hovering method token
      if not req.implicit_method and req.raw_method ~= '' then
        local ms = line:find(req.raw_method, 1, true)
        if ms and col >= (ms - 1) and col <= (ms - 1 + #req.raw_method) then
          return {
            kind = 'method',
            section = sec,
            request = req,
            start_col = ms - 1,
            end_col = ms - 1 + #req.raw_method,
            prefix = req.raw_method,
          }
        end
      end

      return { kind = 'request_url', section = sec, request = req, start_col = col, end_col = col, prefix = '' }
    end

    for _, h in ipairs(req.headers) do
      if h.row == row then
        if col <= h.colon_col then
          local lead_ws = #(line:match('^(%s*)') or '')
          return {
            kind = 'header_name',
            section = sec,
            request = req,
            header = h,
            start_col = lead_ws,
            end_col = h.name_end_col,
            prefix = vim.trim(before_cursor),
          }
        else
          local raw_after_colon = line:sub(h.colon_col + 2, col)
          local ws_after_colon = #(line:sub(h.colon_col + 2):match('^(%s*)') or '')
          local val_start = h.colon_col + 1 + ws_after_colon
          return {
            kind = 'header_value',
            section = sec,
            request = req,
            header = h,
            header_name = h.name,
            start_col = math.min(val_start, col),
            end_col = col,
            prefix = vim.trim(raw_after_colon),
          }
        end
      end
    end

    local body = req.body
    if body and body.kind == 'file_ref' and row == body.start_row then
      local fs_col = body.file_start_col
      if fs_col and col >= fs_col and col <= (body.file_end_col or #line) then
        return {
          kind = 'file_path',
          section = sec,
          request = req,
          file_path = body.file_path,
          start_col = fs_col,
          end_col = body.file_end_col,
          prefix = '',
        }
      end
    end

    -- Typing a new header line immediately after request line or existing headers (no blank line yet)
    if row > req.row then
      local after_last_header = (#req.headers > 0) and req.headers[#req.headers].row or (#req.url_lines > 0 and req.url_lines[#req.url_lines].row or req.row)
      if row == after_last_header + 1 and (not body or row < body.start_row) then
        local colon_in_before = before_cursor:find(':', 1, true)
        if colon_in_before then
          local header_name = vim.trim(before_cursor:sub(1, colon_in_before - 1))
          local after_colon = before_cursor:sub(colon_in_before + 1)
          local ws_after = #(after_colon:match('^(%s*)') or '')
          return {
            kind = 'header_value',
            section = sec,
            request = req,
            header_name = header_name,
            start_col = colon_in_before + ws_after,
            end_col = col,
            prefix = vim.trim(after_colon),
          }
        else
          local ws, word = before_cursor:match('^(%s*)([%w%-_]*)$')
          if ws and word and word ~= '' then
            return {
              kind = 'header_name',
              section = sec,
              request = req,
              start_col = #ws,
              end_col = col,
              prefix = word,
            }
          end
        end
      end
    end
  else
    -- No request in this section yet: typing method word at start of blank line
    local ws, word = before_cursor:match('^(%s*)([%a]+)$')
    if ws and word then return {
      kind = 'method',
      section = sec,
      start_col = #ws,
      end_col = col,
      prefix = word,
    } end
  end

  return { kind = 'body', section = sec, start_col = col, end_col = col, prefix = '' }
end

return M
