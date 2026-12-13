local json_fmt = require('extensions.http.json_fmt')
local parser = require('extensions.http.parser')
local spec = require('extensions.http.spec')

local M = {}

---@param s string
---@return string
local function trim_right(s) return (s:gsub('%s+$', '')) end

---@param line string
---@param directive? HttpParser.Directive
---@return string
local function format_comment_or_directive(line, directive)
  if not directive then return trim_right(line) end
  if spec.DIRECTIVES_BY_NAME[directive.name] then
    local lead = line:match('^(%s*)') or ''
    if directive.arg ~= '' then
      local sep = directive.name == 'lang' and '=' or ' '
      return trim_right(string.format('%s%s @%s%s%s', lead, directive.prefix, directive.name, sep, directive.arg))
    end
    return trim_right(string.format('%s%s @%s', lead, directive.prefix, directive.name))
  end
  return trim_right(line)
end

---@param var HttpParser.VarDecl
---@return string
local function format_var_decl(var) return trim_right(string.format('@%s = %s', var.name, var.value)) end

---@param header HttpParser.Header
---@return string
local function format_header(header)
  local info = spec.HEADERS_BY_LOWER[header.name:lower()]
  local canonical = info and info.name or header.name
  return trim_right(string.format('%s: %s', canonical, header.value))
end

---@param req HttpParser.Request
---@param comments { row: integer, raw: string, in_headers?: boolean }[]
---@param indent_width integer
---@return string[]
local function format_request_head(req, comments, indent_width)
  local out = {} ---@type string[]
  local parts = {} ---@type string[]
  if not req.implicit_method and req.method ~= '' then parts[#parts + 1] = req.method end
  if req.url ~= '' then parts[#parts + 1] = req.url end
  if req.http_version and req.http_version ~= '' then parts[#parts + 1] = req.http_version:upper() end
  out[#out + 1] = trim_right(table.concat(parts, ' '))

  local pad = string.rep(' ', indent_width)
  for _, ul in ipairs(req.url_lines) do
    out[#out + 1] = pad .. trim_right(ul.text)
  end

  local header_items = {} ---@type { row: integer, line: string }[]
  for _, h in ipairs(req.headers) do
    header_items[#header_items + 1] = { row = h.row, line = format_header(h) }
  end
  for _, cmt in ipairs(comments) do
    if cmt.in_headers then header_items[#header_items + 1] = { row = cmt.row, line = trim_right(cmt.raw) } end
  end
  table.sort(header_items, function(a, b) return a.row < b.row end)

  for _, item in ipairs(header_items) do
    out[#out + 1] = item.line
  end

  return out
end

---@param text string
---@return string masked
---@return table<string, string> placeholders
local function protect_templates(text)
  local placeholders = {} ---@type table<string, string>
  local idx = 0
  local masked = text:gsub('{{.-}}', function(match)
    idx = idx + 1
    local token = string.format('__HTTP_TPL_%d__', idx)
    placeholders[token] = match
    return token
  end)
  return masked, placeholders
end

---@param text string
---@param placeholders table<string, string>
---@return string
local function restore_templates(text, placeholders)
  return (text:gsub('__HTTP_TPL_%d+__', function(token) return placeholders[token] or token end))
end

local PRETTIER_CFG = vim.fn.stdpath('config') .. '/lua/configs/fmt/prettierrc.json'

---@param code string
---@param ext 'js'|'graphql'
---@param buf_dir? string
---@param indent_width integer
---@return string[]? formatted
---@return boolean had_tool
local function format_with_prettier(code, ext, buf_dir, indent_width)
  local ok, res = false, nil
  local had_tool = false

  if vim.fn.executable('prettierd') == 1 then
    had_tool = true
    local dir = (buf_dir and buf_dir ~= '') and buf_dir or (vim.uv.cwd() or '.')
    local dummy_path = dir .. '/__http_embedded__.' .. ext
    local env_tbl = (not vim.env.PRETTIERD_DEFAULT_CONFIG and vim.fn.filereadable(PRETTIER_CFG) == 1) and { PRETTIERD_DEFAULT_CONFIG = PRETTIER_CFG } or nil
    ok, res = pcall(function() return vim.system({ 'prettierd', dummy_path }, { stdin = code, env = env_tbl, text = true }):wait(2000) end)
  elseif vim.fn.executable('prettier') == 1 then
    had_tool = true
    local parser_name = ext == 'graphql' and 'graphql' or 'babel'
    ok, res = pcall(function() return vim.system({ 'prettier', '--parser', parser_name, '--tab-width', tostring(indent_width) }, { stdin = code, text = true }):wait(2000) end)
  end

  if ok and res and res.code == 0 and res.stdout and res.stdout ~= '' then
    local norm = res.stdout:gsub('\r\n', '\n'):gsub('\r', '')
    local out = vim.split(norm, '\n', { plain = true })
    while #out > 0 and out[#out]:match('^%s*$') do
      table.remove(out)
    end
    return out, true
  end

  return nil, had_tool
end

---@param code_lines string[]
---@param indent_width integer
---@return string[]
function M.format_js_fallback(code_lines, indent_width)
  local out = {} ---@type string[]
  local stack = {} ---@type { ch: string, base: integer }[]
  local depth = 0
  local in_block_comment = false

  for _, raw_line in ipairs(code_lines) do
    local trimmed = vim.trim(raw_line)
    if trimmed == '' then
      out[#out + 1] = ''
    else
      local line_depth = depth
      local seen_code_token = false
      local i = 1
      local len = #trimmed
      local in_quote = nil ---@type string?

      while i <= len do
        local ch = trimmed:sub(i, i)
        local nxt = trimmed:sub(i + 1, i + 1)
        if in_block_comment then
          if ch == '*' and nxt == '/' then
            in_block_comment = false
            i = i + 2
          else
            i = i + 1
          end
        elseif in_quote then
          if ch == '\\' then
            i = i + 2
          elseif ch == in_quote then
            in_quote = nil
            i = i + 1
          else
            i = i + 1
          end
        else
          if ch == '/' and nxt == '/' then
            break
          elseif ch == '/' and nxt == '*' then
            in_block_comment = true
            i = i + 2
          elseif ch == "'" or ch == '"' or ch == '`' then
            seen_code_token = true
            in_quote = ch
            i = i + 1
          elseif ch == '{' or ch == '[' or ch == '(' then
            seen_code_token = true
            stack[#stack + 1] = { ch = ch, base = line_depth }
            i = i + 1
          elseif ch == '}' or ch == ']' or ch == ')' then
            local popped = #stack > 0 and table.remove(stack) or nil
            if popped and not seen_code_token then line_depth = math.min(line_depth, popped.base) end
            i = i + 1
          elseif not ch:match('%s') then
            seen_code_token = true
            i = i + 1
          else
            i = i + 1
          end
        end
      end

      out[#out + 1] = string.rep(' ', line_depth * indent_width) .. trim_right(trimmed)
      depth = (#stack > 0) and (stack[#stack].base + 1) or 0
    end
  end

  while #out > 0 and out[1] == '' do
    table.remove(out, 1)
  end
  while #out > 0 and out[#out] == '' do
    table.remove(out)
  end

  return out
end

---@param script HttpParser.Script
---@param indent_width integer
---@param opts { format_scripts?: boolean, buf_dir?: string }
---@return string[]
local function format_script(script, indent_width, opts)
  if script.kind == 'file' and script.file_path then
    local op = script.phase == 'pre' and '<' or '>'
    return { string.format('%s %s', op, trim_right(script.file_path)) }
  end

  if script.kind ~= 'inline' or script.unclosed or opts.format_scripts == false then
    local out = {} ---@type string[]
    for i, l in ipairs(script.lines) do
      out[i] = trim_right(l)
    end
    return out
  end

  local open_prefix = script.phase == 'pre' and '<' or '>'
  local last_line = trim_right(script.lines[#script.lines] or '')
  local close_delim = last_line:match('%%>%s*$') and '%>' or '%}'

  local inner = table.concat(script.lines, '\n')
  inner = inner:gsub('^%s*[<>]%s*{%%', '', 1)
  inner = inner:gsub('%%[}>]%s*$', '', 1)

  if vim.trim(inner) == '' then
    if #script.lines == 1 then return { string.format('%s {%% %s', open_prefix, close_delim) } end
    return { open_prefix .. ' {%', close_delim }
  end

  local fmt_lines, had_tool = format_with_prettier(inner, 'js', opts.buf_dir, indent_width)
  if not fmt_lines then
    if had_tool then
      local out = {} ---@type string[]
      for i, l in ipairs(script.lines) do
        out[i] = trim_right(l)
      end
      return out
    end
    fmt_lines = M.format_js_fallback(vim.split(vim.trim(inner), '\n', { plain = true }), indent_width)
  end

  if #script.lines == 1 and #fmt_lines == 1 and #fmt_lines[1] <= 100 then return { string.format('%s {%% %s %s', open_prefix, fmt_lines[1], close_delim) } end

  local pad = string.rep(' ', indent_width)
  local out = { open_prefix .. ' {%' } ---@type string[]
  for _, l in ipairs(fmt_lines) do
    out[#out + 1] = l == '' and '' or (pad .. l)
  end
  out[#out + 1] = close_delim
  return out
end

---@param body_lines string[]
---@return string[]
local function format_xml_body(body_lines)
  if vim.fn.executable('xmllint') ~= 1 then
    local out = {}
    for i, l in ipairs(body_lines) do
      out[i] = trim_right(l)
    end
    return out
  end

  local raw = table.concat(body_lines, '\n')
  local had_decl = raw:match('^%s*<%?xml') ~= nil
  local masked, placeholders = protect_templates(raw)
  local ok, res = pcall(function() return vim.system({ 'xmllint', '--format', '-' }, { stdin = masked, text = true }):wait(1500) end)

  if not ok or not res or res.code ~= 0 or not res.stdout or res.stdout == '' then
    local out = {}
    for i, l in ipairs(body_lines) do
      out[i] = trim_right(l)
    end
    return out
  end

  local formatted = restore_templates(res.stdout, placeholders)
  local out = vim.split(formatted, '\n', { plain = true })
  if not had_decl and out[1] and out[1]:match('^<%?xml') then table.remove(out, 1) end
  while #out > 0 and out[#out]:match('^%s*$') do
    table.remove(out)
  end
  return out
end

---@param query_lines string[]
---@param use_prettier boolean
---@param buf_dir? string
---@param indent_width integer
---@return string[]
local function format_graphql_query(query_lines, use_prettier, buf_dir, indent_width)
  if use_prettier then
    local raw = table.concat(query_lines, '\n')
    local masked, placeholders = protect_templates(raw)
    local fmt_lines = format_with_prettier(masked, 'graphql', buf_dir, indent_width)
    if fmt_lines then
      local restored = restore_templates(table.concat(fmt_lines, '\n'), placeholders)
      local out = vim.split(restored, '\n', { plain = true })
      while #out > 0 and out[#out]:match('^%s*$') do
        table.remove(out)
      end
      return out
    end
  end

  local out = {}
  for i, l in ipairs(query_lines) do
    out[i] = trim_right(l)
  end
  return out
end

---@param body HttpParser.Body
---@param indent_width integer
---@param opts { format_xml?: boolean, format_graphql?: boolean, buf_dir?: string }
---@return string[]
local function format_body(body, indent_width, opts)
  if body.kind == 'json' then
    local formatted = json_fmt.format(body.lines, { indent_width = indent_width })
    if formatted then return formatted end
    return body.lines
  end

  if body.kind == 'xml' and opts.format_xml ~= false then return format_xml_body(body.lines) end

  if body.kind == 'graphql' then
    local vstart, vend = body.variables_start_row, body.variables_end_row
    if vstart and vend then
      local rel_start = vstart - body.start_row + 1
      local rel_end = vend - body.start_row + 1
      local query_lines = {}
      for i = 1, rel_start - 1 do
        query_lines[#query_lines + 1] = body.lines[i]
      end
      while #query_lines > 0 and query_lines[#query_lines]:match('^%s*$') do
        table.remove(query_lines)
      end
      local var_lines = {}
      for i = rel_start, rel_end do
        var_lines[#var_lines + 1] = body.lines[i]
      end

      local out = format_graphql_query(query_lines, opts.format_graphql ~= false, opts.buf_dir, indent_width)
      local fmt_vars = json_fmt.format(var_lines, { indent_width = indent_width })
      out[#out + 1] = ''
      vim.list_extend(out, fmt_vars or var_lines)
      return out
    end
    return format_graphql_query(body.lines, opts.format_graphql ~= false, opts.buf_dir, indent_width)
  end

  local out = {} ---@type string[]
  for i, l in ipairs(body.lines) do
    out[i] = trim_right(l)
  end
  return out
end

---@param lines string[]
---@param opts? { indent_width?: integer, format_xml?: boolean, format_graphql?: boolean, format_scripts?: boolean, buf_dir?: string }
---@return string[]
function M.format(lines, opts)
  opts = opts or {}
  local indent_width = (opts.indent_width and opts.indent_width > 0) and opts.indent_width or 2
  local doc = parser.parse(lines)

  local out = {} ---@type string[]

  local function append_lines(tbl)
    for _, l in ipairs(tbl) do
      out[#out + 1] = l
    end
  end

  for sec_idx, sec in ipairs(doc.sections) do
    local sec_lines = {} ---@type string[]

    if sec.separator_row then
      if sec.separator_title ~= '' then
        sec_lines[#sec_lines + 1] = '### ' .. sec.separator_title
      else
        sec_lines[#sec_lines + 1] = '###'
      end
    end

    -- Collect pre-request items in original source order
    local pre_items = {} ---@type { row: integer, lines: string[] }[]
    local directive_by_row = {} ---@type table<integer, HttpParser.Directive>
    for _, d in ipairs(sec.directives) do
      directive_by_row[d.row] = d
    end

    local req = sec.request
    for _, cmt in ipairs(sec.comments) do
      if not req or cmt.row < req.row then
        pre_items[#pre_items + 1] = {
          row = cmt.row,
          lines = { format_comment_or_directive(cmt.raw, directive_by_row[cmt.row]) },
        }
      end
    end

    for _, v in ipairs(sec.vars) do
      pre_items[#pre_items + 1] = { row = v.row, lines = { format_var_decl(v) } }
    end

    for _, rs in ipairs(sec.runs) do
      pre_items[#pre_items + 1] = { row = rs.row, lines = { trim_right(rs.raw) } }
    end

    for _, ps in ipairs(sec.pre_scripts) do
      pre_items[#pre_items + 1] = { row = ps.start_row, lines = format_script(ps, indent_width, opts) }
    end

    table.sort(pre_items, function(a, b) return a.row < b.row end)

    local prev_was_var = false
    for idx_item, item in ipairs(pre_items) do
      local is_var = item.lines[1] and item.lines[1]:match('^@') ~= nil
      if idx_item > 1 and prev_was_var and not is_var and #sec_lines > 0 and sec_lines[#sec_lines] ~= '' then
        -- Keep a clean visual break after a block of @var declarations when followed by non-var metadata
        if item.lines[1]:match('^<') then sec_lines[#sec_lines + 1] = '' end
      end
      for _, l in ipairs(item.lines) do
        sec_lines[#sec_lines + 1] = l
      end
      prev_was_var = is_var
    end

    if req then
      -- Separate file-level / vars-only prelude from request line with 1 blank line if last item was @var
      if #sec_lines > 0 and sec_lines[#sec_lines]:match('^@') then sec_lines[#sec_lines + 1] = '' end
      for _, l in ipairs(format_request_head(req, sec.comments, indent_width)) do
        sec_lines[#sec_lines + 1] = l
      end

      local body = req.body
      if body then
        sec_lines[#sec_lines + 1] = ''
        for _, l in ipairs(format_body(body, indent_width, opts)) do
          sec_lines[#sec_lines + 1] = l
        end
      end
    end

    local post_items = {} ---@type { row: integer, lines: string[] }[]
    for _, ps in ipairs(sec.post_scripts) do
      post_items[#post_items + 1] = { row = ps.start_row, lines = format_script(ps, indent_width, opts) }
    end
    for _, rd in ipairs(sec.redirects) do
      local line = string.format('%s %s', rd.op, rd.file_path)
      post_items[#post_items + 1] = { row = rd.row, lines = { line } }
    end
    table.sort(post_items, function(a, b) return a.row < b.row end)

    if #post_items > 0 then
      if #sec_lines > 0 and sec_lines[#sec_lines] ~= '' then sec_lines[#sec_lines + 1] = '' end
      for _, item in ipairs(post_items) do
        for _, l in ipairs(item.lines) do
          sec_lines[#sec_lines + 1] = l
        end
      end
    end

    -- Trim trailing blank lines inside section
    while #sec_lines > 0 and sec_lines[#sec_lines] == '' do
      table.remove(sec_lines)
    end

    if #sec_lines > 0 then
      if sec_idx > 1 and #out > 0 then out[#out + 1] = '' end
      append_lines(sec_lines)
    end
  end

  while #out > 0 and out[#out] == '' do
    table.remove(out)
  end

  return out
end

return M
