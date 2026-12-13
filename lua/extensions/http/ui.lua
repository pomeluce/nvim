local json_fmt = require('extensions.http.json_fmt')
local runtime = require('extensions.http.runtime')

local M = {}

local TABS = {
  { id = 'body', label = '1 Body' },
  { id = 'headers', label = '2 Headers' },
  { id = 'stats', label = '3 Stats' },
  { id = 'verbose', label = '4 Verbose' },
  { id = 'scripts', label = '5 Scripts' },
  { id = 'raw', label = '6 Raw' },
}

local SPINNER = { '⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏' }
local ui_ns = vim.api.nvim_create_namespace('http_response_ui')

local hl_initialized = false

local function ensure_highlights()
  if hl_initialized then return end
  hl_initialized = true
  vim.api.nvim_set_hl(0, 'HttpStatus2xx', { default = true, link = 'DiagnosticOk' })
  vim.api.nvim_set_hl(0, 'HttpStatus3xx', { default = true, link = 'DiagnosticInfo' })
  vim.api.nvim_set_hl(0, 'HttpStatus4xx', { default = true, link = 'DiagnosticWarn' })
  vim.api.nvim_set_hl(0, 'HttpStatus5xx', { default = true, link = 'DiagnosticError' })
  vim.api.nvim_set_hl(0, 'HttpStatusErr', { default = true, link = 'DiagnosticError' })
  vim.api.nvim_set_hl(0, 'HttpTabActive', { default = true, link = 'TabLineSel' })
  vim.api.nvim_set_hl(0, 'HttpTabInactive', { default = true, link = 'TabLine' })

  vim.api.nvim_set_hl(0, 'HttpUiTitle', { default = true, link = 'Title' })
  vim.api.nvim_set_hl(0, 'HttpUiDivider', { default = true, link = 'Comment' })
  vim.api.nvim_set_hl(0, 'HttpUiKey', { default = true, link = 'Identifier' })
  vim.api.nvim_set_hl(0, 'HttpUiValue', { default = true, link = 'String' })
  vim.api.nvim_set_hl(0, 'HttpUiMuted', { default = true, link = 'Comment' })
  vim.api.nvim_set_hl(0, 'HttpUiMethod', { default = true, link = 'Keyword' })
  vim.api.nvim_set_hl(0, 'HttpUiUrl', { default = true, link = 'Underlined' })
  vim.api.nvim_set_hl(0, 'HttpUiNumber', { default = true, link = 'Number' })
  vim.api.nvim_set_hl(0, 'HttpUiBarFill', { default = true, link = 'DiagnosticInfo' })
  vim.api.nvim_set_hl(0, 'HttpUiBarEmpty', { default = true, link = 'Comment' })
  vim.api.nvim_set_hl(0, 'HttpUiReqArrow', { default = true, link = 'DiagnosticInfo' })
  vim.api.nvim_set_hl(0, 'HttpUiResArrow', { default = true, link = 'DiagnosticOk' })
  vim.api.nvim_set_hl(0, 'HttpUiPass', { default = true, link = 'DiagnosticOk' })
  vim.api.nvim_set_hl(0, 'HttpUiFail', { default = true, link = 'DiagnosticError' })
end

M.ensure_highlights = ensure_highlights

---@alias HttpUi.KvRow { [1]: string, [2]: string, [3]?: string }

---@type { bufnr?: integer, winid?: integer, mode: 'idle'|'loading'|'response'|'error', active_tab: string, result?: table, error_info?: table, loading_info?: table, timer?: any, spinner_idx: integer, start_hr?: number, stream_lines: string[], max_format_bytes: integer, split: 'horizontal'|'vertical', focus_response: boolean }
local state = {
  mode = 'idle',
  active_tab = 'body',
  spinner_idx = 1,
  stream_lines = {},
  max_format_bytes = 1048576,
  split = 'horizontal',
  focus_response = false,
}

---@type fun()?
local replay_fn = nil

---@param fn fun()
function M.set_replay_fn(fn) replay_fn = fn end

---@param text string
---@return string
local function esc_statusline(text) return (text:gsub('%%', '%%%%')) end

---@param bytes integer
---@return string
local function format_bytes(bytes)
  if bytes < 1024 then return string.format('%d B', bytes) end
  if bytes < 1048576 then return string.format('%.1f KB', bytes / 1024) end
  return string.format('%.2f MB', bytes / 1048576)
end

local function stop_timer()
  if state.timer then
    local t = state.timer
    state.timer = nil
    pcall(function()
      t:stop()
      t:close()
    end)
  end
end

---@param status? integer
---@return string
local function status_hl(status)
  if not status or status == 0 then return 'HttpStatusErr' end
  if status >= 200 and status < 300 then return 'HttpStatus2xx' end
  if status >= 300 and status < 400 then return 'HttpStatus3xx' end
  if status >= 400 and status < 500 then return 'HttpStatus4xx' end
  return 'HttpStatus5xx'
end

---@param bufnr integer
---@param row0 integer
---@param col_start integer
---@param col_end integer
---@param hl_group string
local function add_hl(bufnr, row0, col_start, col_end, hl_group)
  if col_end <= col_start then return end
  pcall(vim.api.nvim_buf_set_extmark, bufnr, ui_ns, row0, col_start, {
    end_row = row0,
    end_col = col_end,
    hl_group = hl_group,
  })
end

local function update_winbar()
  local winid = state.winid
  if not winid or not vim.api.nvim_win_is_valid(winid) then return end

  local left = ''
  local linfo = state.loading_info
  local einfo = state.error_info
  local r = state.result
  if state.mode == 'loading' and linfo then
    local elapsed = state.start_hr and math.floor((vim.uv.hrtime() - state.start_hr) / 1e6) or 0
    local spin = SPINNER[state.spinner_idx] or '⠋'
    local url_short = linfo.url or ''
    if #url_short > 48 then url_short = url_short:sub(1, 45) .. '...' end
    left = string.format('%%#HttpStatus3xx#%s Running %s %s (%d ms)%%*', spin, esc_statusline(linfo.method or 'HTTP'), esc_statusline(url_short), elapsed)
  elseif state.mode == 'error' and einfo then
    left = string.format('%%#HttpStatusErr#✗ ERROR (exit %s) · %d ms%%*', tostring(einfo.curl_code or '?'), einfo.duration_ms or 0)
  elseif state.mode == 'response' and r then
    local hl = status_hl(r.status)
    left = string.format(
      '%%#%s#%s %d %s%%* · %d ms · %s',
      hl,
      esc_statusline(r.http_version or 'HTTP'),
      r.status or 0,
      esc_statusline(r.status_text or ''),
      r.duration_ms or 0,
      format_bytes(r.size_bytes or #(r.body or ''))
    )
    local sr = r.script_result
    if sr and sr.tests and #sr.tests > 0 then
      local passed = 0
      for _, t in ipairs(sr.tests) do
        if t.passed then passed = passed + 1 end
      end
      local thl = (passed == #sr.tests) and 'HttpUiPass' or 'HttpUiFail'
      local ticon = (passed == #sr.tests) and '✓' or '✗'
      left = left .. string.format(' · %%#%s#%s %d/%d%%*', thl, ticon, passed, #sr.tests)
    end
  else
    left = 'HTTP Response'
  end

  local tabs_parts = {} ---@type string[]
  for _, tab in ipairs(TABS) do
    local hl = (tab.id == state.active_tab) and 'HttpTabActive' or 'HttpTabInactive'
    tabs_parts[#tabs_parts + 1] = string.format('%%#%s# %s %%*', hl, tab.label)
  end

  vim.wo[winid].winbar = left .. '%=' .. table.concat(tabs_parts, ' ')
end

---@param lines string[]
---@param spans? { row: integer, col_start: integer, col_end: integer, hl: string }[]
---@param ts_lang? string
local function set_buf_content(lines, spans, ts_lang)
  local bufnr = state.bufnr
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return end

  pcall(vim.treesitter.stop, bufnr)
  vim.api.nvim_buf_clear_namespace(bufnr, ui_ns, 0, -1)

  vim.bo[bufnr].modifiable = true
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.bo[bufnr].modifiable = false

  local ts_attached = false
  if ts_lang and ts_lang ~= '' and ts_lang ~= 'text' then ts_attached = pcall(vim.treesitter.start, bufnr, ts_lang) end

  if spans then
    for _, sp in ipairs(spans) do
      add_hl(bufnr, sp.row, sp.col_start, sp.col_end, sp.hl)
    end
  end

  return ts_attached
end

---@param lines string[]
---@param start_row0 integer
---@param spans table[]
local function highlight_json_lines(lines, start_row0, spans)
  for idx, line in ipairs(lines) do
    local row0 = start_row0 + idx - 1
    local len = #line
    local i = 1
    while i <= len do
      local ch = line:sub(i, i)
      if ch == '"' then
        local s = i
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
        local is_key = line:sub(i):match('^%s*:') ~= nil
        spans[#spans + 1] = { row = row0, col_start = s - 1, col_end = i - 1, hl = is_key and 'HttpUiKey' or 'HttpUiValue' }
      elseif ch:match('[%-%d]') then
        local s, e = line:find('^%-?%d+%.?%d*[eE]?[%+%-]?%d*', i)
        if s and e then
          spans[#spans + 1] = { row = row0, col_start = s - 1, col_end = e, hl = 'HttpUiNumber' }
          i = e + 1
        else
          i = i + 1
        end
      elseif line:sub(i, i + 3) == 'true' or line:sub(i, i + 3) == 'null' then
        local kw = line:sub(i, i + 3)
        spans[#spans + 1] = { row = row0, col_start = i - 1, col_end = i + 3, hl = kw == 'null' and 'HttpUiMuted' or 'HttpUiMethod' }
        i = i + 4
      elseif line:sub(i, i + 4) == 'false' then
        spans[#spans + 1] = { row = row0, col_start = i - 1, col_end = i + 4, hl = 'HttpUiMethod' }
        i = i + 5
      else
        i = i + 1
      end
    end
  end
end

---@param content_type? string
---@param body string
---@param status? integer
---@param status_text? string
---@return string[] lines
---@return string? ts_lang
---@return boolean is_json
local function format_response_body(content_type, body, status, status_text)
  if not body or body == '' then
    local msg = string.format('(empty response body — HTTP %s %s)', tostring(status or 0), status_text or '')
    return { msg }, nil, false
  end
  local ct = (content_type or ''):lower()
  local raw_lines = vim.split(body, '\n', { plain = true })
  if #raw_lines > 0 and raw_lines[#raw_lines] == '' and body:sub(-1) == '\n' then table.remove(raw_lines) end

  local trimmed = vim.trim(body)
  local looks_json = ct:find('json', 1, true) ~= nil or trimmed:sub(1, 1) == '{' or trimmed:sub(1, 1) == '['
  local looks_xml = ct:find('xml', 1, true) ~= nil or (not ct:find('html', 1, true) and trimmed:sub(1, 1) == '<' and not trimmed:lower():match('^<!doctype html'))
  local looks_html = ct:find('html', 1, true) ~= nil or trimmed:lower():match('^<!doctype html') ~= nil

  if #body > state.max_format_bytes then
    local lang = looks_json and 'json' or (looks_xml and 'xml' or (looks_html and 'html' or nil))
    return raw_lines, lang, looks_json
  end

  if looks_json then
    local fmt_lines = json_fmt.format(raw_lines, { indent_width = 2 })
    return fmt_lines or raw_lines, 'json', true
  end

  if looks_xml then
    if vim.fn.executable('xmllint') == 1 then
      local ok, res = pcall(function() return vim.system({ 'xmllint', '--format', '-' }, { stdin = body, text = true }):wait(1500) end)
      if ok and res and res.code == 0 and res.stdout and res.stdout ~= '' then
        local out = vim.split(res.stdout, '\n', { plain = true })
        while #out > 0 and out[#out] == '' do
          table.remove(out)
        end
        return out, 'xml', false
      end
    end
    return raw_lines, 'xml', false
  end

  if looks_html then return raw_lines, 'html', false end
  if ct:find('javascript', 1, true) then return raw_lines, 'javascript', false end
  if ct:find('yaml', 1, true) then return raw_lines, 'yaml', false end
  return raw_lines, nil, false
end

---@param headers table<string, string>?
---@return string?
local function find_content_type(headers)
  for k, v in pairs(headers or {}) do
    if k:lower() == 'content-type' then return v end
  end
  return nil
end

---@param raw_headers string
---@return { status_line: string, headers: { name: string, value: string }[] }[]
local function parse_raw_header_blocks(raw_headers)
  local normalized = (raw_headers or ''):gsub('\r\n', '\n')
  local blocks = {} ---@type { status_line: string, headers: { name: string, value: string }[] }[]
  local cur_lines = {} ---@type string[]

  local function flush()
    if #cur_lines == 0 then return end
    local hdrs = {} ---@type { name: string, value: string }[]
    for i = 2, #cur_lines do
      local k, v = cur_lines[i]:match('^([^:]+):%s*(.*)$')
      if k then hdrs[#hdrs + 1] = { name = k, value = vim.trim(v) } end
    end
    blocks[#blocks + 1] = { status_line = cur_lines[1] or '', headers = hdrs }
    cur_lines = {}
  end

  for _, line in ipairs(vim.split(normalized, '\n', { plain = true })) do
    if line == '' then
      flush()
    else
      cur_lines[#cur_lines + 1] = line
    end
  end
  flush()
  return blocks
end

---@param lines string[]
---@param spans table[]
---@param status_line string
local function push_status_line(lines, spans, status_line)
  local row0 = #lines
  lines[#lines + 1] = status_line
  local ver, code_str = status_line:match('^(HTTP/%S+)%s+(%d+)')
  if ver and code_str then
    spans[#spans + 1] = { row = row0, col_start = 0, col_end = #ver, hl = 'HttpUiMethod' }
    local code = tonumber(code_str)
    spans[#spans + 1] = { row = row0, col_start = #ver + 1, col_end = #status_line, hl = status_hl(code) }
  else
    spans[#spans + 1] = { row = row0, col_start = 0, col_end = #status_line, hl = 'HttpUiTitle' }
  end
end

---@param lines string[]
---@param spans table[]
---@param hdrs { name: string, value: string }[]
---@param indent? string
local function push_aligned_headers(lines, spans, hdrs, indent)
  local pad = indent or ''
  local max_len = 0
  for _, h in ipairs(hdrs) do
    if #h.name > max_len then max_len = #h.name end
  end
  max_len = math.min(max_len, 32)
  for _, h in ipairs(hdrs) do
    local row0 = #lines
    local key_padded = h.name .. string.rep(' ', math.max(0, max_len - #h.name))
    local line = string.format('%s%s : %s', pad, key_padded, h.value)
    lines[#lines + 1] = line
    spans[#spans + 1] = { row = row0, col_start = #pad, col_end = #pad + #h.name, hl = 'HttpUiKey' }
    local colon_col = #pad + #key_padded + 1
    spans[#spans + 1] = { row = row0, col_start = colon_col, col_end = colon_col + 1, hl = 'HttpUiMuted' }
    spans[#spans + 1] = { row = row0, col_start = colon_col + 2, col_end = #line, hl = 'HttpUiValue' }
  end
end

---@param lines string[]
---@param spans table[]
---@param title string
local function push_section_banner(lines, spans, title)
  local row0 = #lines
  local text = '── ' .. title .. ' ──'
  lines[#lines + 1] = text
  spans[#spans + 1] = { row = row0, col_start = 0, col_end = #text, hl = 'HttpUiTitle' }
end

---@param lines string[]
---@param spans table[]
---@param kv_rows HttpUi.KvRow[]
local function push_kv_rows(lines, spans, kv_rows)
  local max_k = 0
  for _, item in ipairs(kv_rows) do
    if #item[1] > max_k then max_k = #item[1] end
  end
  for _, item in ipairs(kv_rows) do
    local row0 = #lines
    local k, v, vhl = item[1], item[2], item[3] or 'HttpUiValue'
    local pad_k = '  ' .. k .. string.rep(' ', math.max(1, max_k - #k + 2))
    local line = pad_k .. v
    lines[#lines + 1] = line
    spans[#spans + 1] = { row = row0, col_start = 2, col_end = 2 + #k, hl = 'HttpUiKey' }
    spans[#spans + 1] = { row = row0, col_start = #pad_k, col_end = #line, hl = vhl }
  end
end

---@param lines string[]
---@param spans table[]
---@param raw_lines string[]
local function push_verbose_lines(lines, spans, raw_lines)
  for _, l in ipairs(raw_lines) do
    local row0 = #lines
    lines[#lines + 1] = l
    local first = l:sub(1, 1)
    if l:match('^curl:') then
      spans[#spans + 1] = { row = row0, col_start = 0, col_end = #l, hl = 'HttpStatusErr' }
    elseif first == '*' then
      spans[#spans + 1] = { row = row0, col_start = 0, col_end = #l, hl = 'HttpUiMuted' }
    elseif first == '>' then
      spans[#spans + 1] = { row = row0, col_start = 0, col_end = 1, hl = 'HttpUiReqArrow' }
      local k, v = l:match('^>%s*([^:%s]+):(.*)$')
      if k and v then
        local ks = l:find(k, 2, true) or 3
        spans[#spans + 1] = { row = row0, col_start = ks - 1, col_end = ks - 1 + #k, hl = 'HttpUiKey' }
        spans[#spans + 1] = { row = row0, col_start = ks + #k, col_end = #l, hl = 'HttpUiValue' }
      else
        local m, path = l:match('^>%s*(%u+)%s+(%S+)')
        if m and path then
          local ms = l:find(m, 2, true) or 3
          spans[#spans + 1] = { row = row0, col_start = ms - 1, col_end = ms - 1 + #m, hl = 'HttpUiMethod' }
          local ps = l:find(path, ms + #m, true)
          if ps then spans[#spans + 1] = { row = row0, col_start = ps - 1, col_end = ps - 1 + #path, hl = 'HttpUiUrl' } end
        end
      end
    elseif first == '<' then
      spans[#spans + 1] = { row = row0, col_start = 0, col_end = 1, hl = 'HttpUiResArrow' }
      local ver, code_str = l:match('^<%s*(HTTP/%S+)%s+(%d+)')
      if ver and code_str then
        local vs = l:find(ver, 2, true) or 3
        spans[#spans + 1] = { row = row0, col_start = vs - 1, col_end = vs - 1 + #ver, hl = 'HttpUiMethod' }
        spans[#spans + 1] = { row = row0, col_start = vs + #ver, col_end = #l, hl = status_hl(tonumber(code_str)) }
      else
        local k, v = l:match('^<%s*([^:%s]+):(.*)$')
        if k and v then
          local ks = l:find(k, 2, true) or 3
          spans[#spans + 1] = { row = row0, col_start = ks - 1, col_end = ks - 1 + #k, hl = 'HttpUiKey' }
          spans[#spans + 1] = { row = row0, col_start = ks + #k, col_end = #l, hl = 'HttpUiValue' }
        end
      end
    elseif first == '{' or first == '}' then
      spans[#spans + 1] = { row = row0, col_start = 0, col_end = #l, hl = 'HttpUiNumber' }
    end
  end
end

local function render_headers_tab(r)
  local lines = {} ---@type string[]
  local spans = {} ---@type table[]

  local blocks = parse_raw_header_blocks(r.raw_headers or '')
  if #blocks == 0 then
    push_section_banner(lines, spans, 'Response Headers')
    push_status_line(lines, spans, string.format('%s %d %s', r.http_version or 'HTTP/1.1', r.status or 0, r.status_text or ''))
    local keys = vim.tbl_keys(r.headers or {})
    table.sort(keys)
    local hlist = {} ---@type { name: string, value: string }[]
    for _, k in ipairs(keys) do
      hlist[#hlist + 1] = { name = k, value = r.headers[k] }
    end
    push_aligned_headers(lines, spans, hlist, '  ')
  else
    for i, blk in ipairs(blocks) do
      if i > 1 then lines[#lines + 1] = '' end
      local title = (#blocks == 1) and 'Response Headers' or (i == #blocks and 'Final Response' or ('Redirect ' .. tostring(i)))
      push_section_banner(lines, spans, title)
      push_status_line(lines, spans, blk.status_line)
      push_aligned_headers(lines, spans, blk.headers, '  ')
    end
  end

  lines[#lines + 1] = ''
  push_section_banner(lines, spans, 'Request Sent')
  local req_row = #lines
  local req_line = string.format('%s %s', r.method or 'GET', r.url or '')
  lines[#lines + 1] = req_line
  local mlen = #(r.method or 'GET')
  spans[#spans + 1] = { row = req_row, col_start = 0, col_end = mlen, hl = 'HttpUiMethod' }
  spans[#spans + 1] = { row = req_row, col_start = mlen + 1, col_end = #req_line, hl = 'HttpUiUrl' }

  if r.request_headers and #r.request_headers > 0 then
    push_aligned_headers(lines, spans, r.request_headers, '  ')
  else
    local empty_row = #lines
    lines[#lines + 1] = '  (no custom request headers)'
    spans[#spans + 1] = { row = empty_row, col_start = 0, col_end = #lines[empty_row + 1], hl = 'HttpUiMuted' }
  end

  set_buf_content(lines, spans)
end

local function render_stats_tab(r)
  local lines = {} ---@type string[]
  local spans = {} ---@type table[]
  local s = type(r.stats) == 'table' and r.stats or {}

  push_section_banner(lines, spans, 'Overview')
  local overview = {} ---@type HttpUi.KvRow[]
  if r.name and r.name ~= '' then overview[#overview + 1] = { 'Name', tostring(r.name), 'HttpUiTitle' } end
  overview[#overview + 1] = { 'Request', string.format('%s %s', r.method or '', r.url or ''), 'HttpUiUrl' }
  if s.url_effective and s.url_effective ~= '' and s.url_effective ~= r.url then overview[#overview + 1] = { 'Effective URL', tostring(s.url_effective), 'HttpUiUrl' } end
  overview[#overview + 1] = { 'Status', string.format('%s %d %s', r.http_version or 'HTTP', r.status or 0, r.status_text or ''), status_hl(r.status) }
  if r.timestamp then overview[#overview + 1] = { 'Timestamp', tostring(r.timestamp), 'HttpUiMuted' } end
  if s.remote_ip and s.remote_ip ~= '' then overview[#overview + 1] = { 'Remote', string.format('%s:%s', tostring(s.remote_ip), tostring(s.remote_port or '')), 'HttpUiValue' } end
  if s.num_redirects ~= nil then overview[#overview + 1] = { 'Redirects', tostring(s.num_redirects), 'HttpUiNumber' } end
  push_kv_rows(lines, spans, overview)

  lines[#lines + 1] = ''
  push_section_banner(lines, spans, 'Transfer')
  local body_bytes = r.size_bytes or #(r.body or '')
  local ct = find_content_type(r.headers) or 'unknown'
  local transfer = {
    { 'Response Body', string.format('%s (%d bytes)', format_bytes(body_bytes), body_bytes), 'HttpUiNumber' },
  }
  if s.size_header then transfer[#transfer + 1] = { 'Response Headers', format_bytes(tonumber(s.size_header) or 0), 'HttpUiNumber' } end
  if s.size_request then transfer[#transfer + 1] = { 'Request Size', format_bytes(tonumber(s.size_request) or 0), 'HttpUiNumber' } end
  if s.speed_download then transfer[#transfer + 1] = { 'Download Speed', format_bytes(math.floor(tonumber(s.speed_download) or 0)) .. '/s', 'HttpUiNumber' } end
  transfer[#transfer + 1] = { 'Content-Type', ct, 'HttpUiValue' }
  push_kv_rows(lines, spans, transfer)

  lines[#lines + 1] = ''
  push_section_banner(lines, spans, 'Timing Waterfall')

  local dns = tonumber(s.time_namelookup) or 0
  local conn_cum = tonumber(s.time_connect) or dns
  local app_cum = tonumber(s.time_appconnect) or 0
  local start_cum = tonumber(s.time_starttransfer) or math.max(conn_cum, app_cum)
  local total = tonumber(s.time_total) or ((r.duration_ms or 0) / 1000)
  if total <= 0 then total = math.max(0.001, (r.duration_ms or 1) / 1000) end

  local tcp_delta = math.max(0, conn_cum - dns)
  local tls_delta = (app_cum > 0) and math.max(0, app_cum - conn_cum) or 0
  local pre_base = (app_cum > 0) and app_cum or conn_cum
  local ttfb_delta = math.max(0, start_cum - pre_base)
  local xfer_delta = math.max(0, total - start_cum)

  local phases = {
    { 'DNS Lookup', dns },
    { 'TCP Connect', tcp_delta },
    { 'TLS Handshake', tls_delta },
    { 'Server Wait (TTFB)', ttfb_delta },
    { 'Content Transfer', xfer_delta },
    { 'Total', total },
  }

  local bar_width = 20
  for idx, ph in ipairs(phases) do
    local label, sec_val = ph[1], ph[2]
    local ms = sec_val * 1000
    local ratio = math.min(1, math.max(0, sec_val / total))
    local filled = math.floor(ratio * bar_width + 0.5)
    if sec_val > 0 and filled == 0 then filled = 1 end
    local empty = bar_width - filled
    local bar_fill = string.rep('█', filled)
    local bar_empty = string.rep('░', empty)
    local pad_label = '  ' .. label .. string.rep(' ', 20 - #label)
    local stats_txt = string.format('  %7.2f ms  (%5.1f%%)', ms, ratio * 100)
    local row0 = #lines
    local line = pad_label .. bar_fill .. bar_empty .. stats_txt
    lines[#lines + 1] = line

    spans[#spans + 1] = { row = row0, col_start = 2, col_end = 2 + #label, hl = idx == #phases and 'HttpUiTitle' or 'HttpUiKey' }
    local fill_start = #pad_label
    local fill_end = fill_start + #bar_fill
    local empty_end = fill_end + #bar_empty
    spans[#spans + 1] = { row = row0, col_start = fill_start, col_end = fill_end, hl = idx == #phases and 'HttpStatus2xx' or 'HttpUiBarFill' }
    spans[#spans + 1] = { row = row0, col_start = fill_end, col_end = empty_end, hl = 'HttpUiBarEmpty' }
    spans[#spans + 1] = { row = row0, col_start = empty_end, col_end = #line, hl = 'HttpUiNumber' }
  end

  set_buf_content(lines, spans)
end

local function render_scripts_tab(r)
  local lines = {} ---@type string[]
  local spans = {} ---@type table[]

  push_section_banner(lines, spans, 'Scripts & Tests')
  local sr = r.script_result
  if sr then
    local tests = sr.tests or {}
    if #tests > 0 then
      local passed = 0
      for _, t in ipairs(tests) do
        if t.passed then passed = passed + 1 end
      end
      local all_ok = (passed == #tests)
      push_kv_rows(lines, spans, {
        { 'Test Suite', string.format('%s (%d/%d passed)', all_ok and 'PASS' or 'FAIL', passed, #tests), all_ok and 'HttpUiPass' or 'HttpUiFail' },
      })
      for _, t in ipairs(tests) do
        local row0 = #lines
        local icon = t.passed and '✓' or '✗'
        local dur = t.duration_ms and string.format(' (%d ms)', t.duration_ms) or ''
        local line = string.format('  %s %s%s', icon, t.name or 'unnamed test', dur)
        lines[#lines + 1] = line
        spans[#spans + 1] = { row = row0, col_start = 2, col_end = 2 + #icon, hl = t.passed and 'HttpUiPass' or 'HttpUiFail' }
        spans[#spans + 1] = { row = row0, col_start = 3 + #icon, col_end = #line - #dur, hl = t.passed and 'HttpUiValue' or 'HttpUiFail' }
        if dur ~= '' then spans[#spans + 1] = { row = row0, col_start = #line - #dur, col_end = #line, hl = 'HttpUiMuted' } end
        if not t.passed and t.error and t.error ~= '' then
          for _, el in ipairs(vim.split(tostring(t.error), '\n', { plain = true })) do
            local erow = #lines
            lines[#lines + 1] = '    ↳ ' .. el
            spans[#spans + 1] = { row = erow, col_start = 4, col_end = #lines[erow + 1], hl = 'HttpUiFail' }
          end
        end
      end
    else
      local r0 = #lines
      lines[#lines + 1] = '  (no client.test() assertions recorded)'
      spans[#spans + 1] = { row = r0, col_start = 0, col_end = #lines[r0 + 1], hl = 'HttpUiMuted' }
    end

    local logs = sr.logs or {}
    if #logs > 0 then
      lines[#lines + 1] = ''
      push_section_banner(lines, spans, 'Console Logs')
      for _, l in ipairs(logs) do
        for _, sub in ipairs(vim.split(tostring(l), '\n', { plain = true })) do
          local lrow = #lines
          lines[#lines + 1] = '  • ' .. sub
          spans[#spans + 1] = { row = lrow, col_start = 2, col_end = 5, hl = 'HttpUiMuted' }
        end
      end
    end

    local errs = sr.errors or {}
    if #errs > 0 then
      lines[#lines + 1] = ''
      push_section_banner(lines, spans, 'Script Errors')
      for _, e in ipairs(errs) do
        for _, sub in ipairs(vim.split(tostring(e), '\n', { plain = true })) do
          local erow = #lines
          lines[#lines + 1] = '  ✗ ' .. sub
          spans[#spans + 1] = { row = erow, col_start = 2, col_end = #lines[erow + 1], hl = 'HttpUiFail' }
        end
      end
    end
  elseif r.script_report and #r.script_report > 0 then
    for _, sl in ipairs(r.script_report) do
      local row0 = #lines
      lines[#lines + 1] = sl
      if sl:find('✓', 1, true) or sl:find('PASS', 1, true) then
        spans[#spans + 1] = { row = row0, col_start = 0, col_end = #sl, hl = 'HttpUiPass' }
      elseif sl:find('✗', 1, true) or sl:find('FAIL', 1, true) then
        spans[#spans + 1] = { row = row0, col_start = 0, col_end = #sl, hl = 'HttpUiFail' }
      end
    end
  else
    local pre_n = r.pre_script_count or 0
    local post_n = r.post_script_count or 0
    push_kv_rows(lines, spans, {
      { 'Pre-request scripts', tostring(pre_n), pre_n > 0 and 'HttpUiNumber' or 'HttpUiMuted' },
      { 'Post-request scripts', tostring(post_n), post_n > 0 and 'HttpUiNumber' or 'HttpUiMuted' },
    })
    if pre_n + post_n == 0 then
      local note_row = #lines
      lines[#lines + 1] = '  (no scripts attached to this request)'
      spans[#spans + 1] = { row = note_row, col_start = 0, col_end = #lines[note_row + 1], hl = 'HttpUiMuted' }
    end
  end

  lines[#lines + 1] = ''
  push_section_banner(lines, spans, 'Session Globals')
  local globals = runtime.all_globals()
  local gkeys = vim.tbl_keys(globals)
  table.sort(gkeys)
  if #gkeys == 0 then
    local r0 = #lines
    lines[#lines + 1] = '  (no session globals set)'
    spans[#spans + 1] = { row = r0, col_start = 0, col_end = #lines[r0 + 1], hl = 'HttpUiMuted' }
  else
    local rows = {} ---@type HttpUi.KvRow[]
    for _, k in ipairs(gkeys) do
      rows[#rows + 1] = { k, tostring(globals[k]), 'HttpUiValue' }
    end
    push_kv_rows(lines, spans, rows)
  end

  lines[#lines + 1] = ''
  push_section_banner(lines, spans, 'Cached Named Requests')
  local cached = runtime.list_results()
  if #cached == 0 then
    local r0 = #lines
    lines[#lines + 1] = '  (no named request responses cached yet)'
    spans[#spans + 1] = { row = r0, col_start = 0, col_end = #lines[r0 + 1], hl = 'HttpUiMuted' }
  else
    local rows = {} ---@type HttpUi.KvRow[]
    for _, item in ipairs(cached) do
      rows[#rows + 1] = {
        item.name,
        string.format('[%s] %s %s', tostring(item.status or '?'), item.method or '', item.url or ''),
        status_hl(item.status),
      }
    end
    push_kv_rows(lines, spans, rows)
  end

  set_buf_content(lines, spans)
end

local function render_raw_tab(r)
  local lines = {} ---@type string[]
  local spans = {} ---@type table[]

  local blocks = parse_raw_header_blocks(r.raw_headers or '')
  if #blocks == 0 then
    push_status_line(lines, spans, string.format('%s %d %s', r.http_version or 'HTTP/1.1', r.status or 0, r.status_text or ''))
    local keys = vim.tbl_keys(r.headers or {})
    table.sort(keys)
    local hlist = {} ---@type { name: string, value: string }[]
    for _, k in ipairs(keys) do
      hlist[#hlist + 1] = { name = k, value = r.headers[k] }
    end
    push_aligned_headers(lines, spans, hlist, '')
  else
    for i, blk in ipairs(blocks) do
      if i > 1 then lines[#lines + 1] = '' end
      push_status_line(lines, spans, blk.status_line)
      for _, h in ipairs(blk.headers) do
        local row0 = #lines
        local line = h.name .. ': ' .. h.value
        lines[#lines + 1] = line
        spans[#spans + 1] = { row = row0, col_start = 0, col_end = #h.name, hl = 'HttpUiKey' }
        spans[#spans + 1] = { row = row0, col_start = #h.name + 2, col_end = #line, hl = 'HttpUiValue' }
      end
    end
  end

  lines[#lines + 1] = ''
  local body_start_row0 = #lines
  local body_lines, _, is_json = format_response_body(find_content_type(r.headers), r.body or '', r.status, r.status_text)
  for _, bl in ipairs(body_lines) do
    lines[#lines + 1] = bl
  end
  if is_json and (r.body and r.body ~= '') then highlight_json_lines(body_lines, body_start_row0, spans) end

  set_buf_content(lines, spans)
end

local function render_active_tab()
  update_winbar()

  if state.mode == 'idle' then
    local lines = {
      'HTTP Response',
      '',
      '  Open an .http / .rest file and press <C-CR> or <leader>Rs to execute a request.',
    }
    set_buf_content(lines, {
      { row = 0, col_start = 0, col_end = #lines[1], hl = 'HttpUiTitle' },
      { row = 2, col_start = 0, col_end = #lines[3], hl = 'HttpUiMuted' },
    })
    return
  end

  if state.mode == 'loading' then
    if #state.stream_lines > 0 then
      set_buf_content(state.stream_lines)
    else
      local info = state.loading_info or {}
      local line0 = string.format('Sending %s %s', info.method or 'HTTP', info.url or '')
      local lines = { line0, '', '  Waiting for response...' }
      set_buf_content(lines, {
        { row = 0, col_start = 0, col_end = 7, hl = 'HttpUiTitle' },
        { row = 0, col_start = 8, col_end = 8 + #(info.method or 'HTTP'), hl = 'HttpUiMethod' },
        { row = 2, col_start = 0, col_end = #lines[3], hl = 'HttpUiMuted' },
      })
    end
    return
  end

  local einfo = state.error_info
  if state.mode == 'error' and einfo then
    if state.active_tab == 'verbose' then
      local vlines = vim.split((einfo.stderr or '(no stderr)'):gsub('\r\n', '\n'), '\n', { plain = true })
      local spans = {} ---@type table[]
      local out_lines = {} ---@type string[]
      push_verbose_lines(out_lines, spans, vlines)
      set_buf_content(out_lines, spans)
      return
    end

    local lines = {} ---@type string[]
    local spans = {} ---@type table[]
    lines[#lines + 1] = 'Request Failed'
    spans[#spans + 1] = { row = 0, col_start = 0, col_end = #lines[1], hl = 'HttpStatusErr' }
    lines[#lines + 1] = ''
    push_kv_rows(lines, spans, {
      { 'Request', string.format('%s %s', einfo.method or '', einfo.url or ''), 'HttpUiUrl' },
      { 'Exit Code', tostring(einfo.curl_code or '?'), 'HttpStatusErr' },
      { 'Reason', einfo.message or 'Unknown error', 'HttpUiValue' },
      { 'Duration', string.format('%d ms', einfo.duration_ms or 0), 'HttpUiNumber' },
    })

    if einfo.stderr and vim.trim(einfo.stderr) ~= '' then
      lines[#lines + 1] = ''
      local output_title = (einfo.method == 'GRPC') and 'gRPC Output' or 'cURL Output'
      push_section_banner(lines, spans, output_title)
      local err_lines = vim.split(vim.trim(einfo.stderr):gsub('\r\n', '\n'), '\n', { plain = true })
      push_verbose_lines(lines, spans, err_lines)
    end
    set_buf_content(lines, spans)
    return
  end

  local r = state.result
  if state.mode ~= 'response' or not r then return end

  if state.active_tab == 'body' then
    local ct = find_content_type(r.headers)
    local lines, ts_lang, is_json = format_response_body(ct, r.body or '', r.status, r.status_text)
    local spans = {} ---@type table[]
    if not r.body or r.body == '' then spans[#spans + 1] = { row = 0, col_start = 0, col_end = #lines[1], hl = 'HttpUiMuted' } end
    local ts_attached = set_buf_content(lines, spans, ts_lang)
    if not ts_attached and is_json and r.body and r.body ~= '' then
      local fallback_spans = {} ---@type table[]
      highlight_json_lines(lines, 0, fallback_spans)
      local bufnr = state.bufnr
      if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
        for _, sp in ipairs(fallback_spans) do
          add_hl(bufnr, sp.row, sp.col_start, sp.col_end, sp.hl)
        end
      end
    end
  elseif state.active_tab == 'headers' then
    render_headers_tab(r)
  elseif state.active_tab == 'stats' then
    render_stats_tab(r)
  elseif state.active_tab == 'verbose' then
    local lines = {} ---@type string[]
    local spans = {} ---@type table[]
    local vlines = vim.split((r.verbose or '(no verbose trace)'):gsub('\r\n', '\n'), '\n', { plain = true })
    push_verbose_lines(lines, spans, vlines)
    set_buf_content(lines, spans)
  elseif state.active_tab == 'scripts' then
    render_scripts_tab(r)
  elseif state.active_tab == 'raw' then
    render_raw_tab(r)
  end
end

---@param delta integer
local function cycle_tab(delta)
  local idx = 1
  for i, t in ipairs(TABS) do
    if t.id == state.active_tab then
      idx = i
      break
    end
  end
  local next_idx = ((idx - 1 + delta) % #TABS) + 1
  state.active_tab = TABS[next_idx].id
  render_active_tab()
end

---@param tab_id string
function M.select_tab(tab_id)
  state.active_tab = tab_id
  render_active_tab()
end

local function install_keymaps(bufnr)
  local map = function(lhs, rhs, desc) vim.keymap.set('n', lhs, rhs, { buffer = bufnr, silent = true, desc = desc }) end

  map('<Tab>', function() cycle_tab(1) end, 'Next HTTP response tab')
  map('<S-Tab>', function() cycle_tab(-1) end, 'Previous HTTP response tab')
  for i, tab in ipairs(TABS) do
    map(tostring(i), function() M.select_tab(tab.id) end, 'Switch to ' .. tab.label)
  end

  map('q', function()
    if state.winid and vim.api.nvim_win_is_valid(state.winid) then vim.api.nvim_win_close(state.winid, true) end
  end, 'Close HTTP response window')

  map('y', function()
    local body = state.result and state.result.body or ''
    if body == '' then
      vim.notify('No response body to yank', vim.log.levels.INFO)
      return
    end
    vim.fn.setreg('"', body)
    pcall(vim.fn.setreg, '+', body)
    vim.notify('Copied response body to clipboard', vim.log.levels.INFO)
  end, 'Yank response body')

  map('s', function() M.save_prompt() end, 'Save response body to file')

  map('r', function()
    if replay_fn then replay_fn() end
  end, 'Replay last HTTP request')
end

---@param split_mode? 'horizontal'|'vertical'
---@param force_focus? boolean
local function ensure_window(split_mode, force_focus)
  ensure_highlights()
  local caller_win = vim.api.nvim_get_current_win()
  local should_focus = force_focus or state.focus_response

  if not state.bufnr or not vim.api.nvim_buf_is_valid(state.bufnr) then
    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.bo[bufnr].buftype = 'nofile'
    vim.bo[bufnr].bufhidden = 'hide'
    vim.bo[bufnr].swapfile = false
    vim.bo[bufnr].modifiable = false
    vim.bo[bufnr].filetype = 'http_response'
    vim.b[bufnr].completion = false
    pcall(vim.diagnostic.enable, false, { bufnr = bufnr })
    pcall(vim.api.nvim_buf_set_name, bufnr, 'http://response')
    install_keymaps(bufnr)
    state.bufnr = bufnr
  end

  if not state.winid or not vim.api.nvim_win_is_valid(state.winid) then
    local mode = split_mode or state.split
    if mode == 'vertical' then
      vim.cmd('botright vsplit')
    else
      vim.cmd('botright split')
    end
    local winid = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(winid, state.bufnr)
    vim.wo[winid].wrap = true
    vim.wo[winid].number = false
    vim.wo[winid].relativenumber = false
    vim.wo[winid].signcolumn = 'no'
    state.winid = winid
  else
    vim.api.nvim_win_set_buf(state.winid, state.bufnr)
  end

  if should_focus then
    if state.winid and vim.api.nvim_win_is_valid(state.winid) then vim.api.nvim_set_current_win(state.winid) end
  elseif vim.api.nvim_win_is_valid(caller_win) then
    vim.api.nvim_set_current_win(caller_win)
  end
end

function M.open()
  ensure_window(nil, true)
  render_active_tab()
end

function M.toggle()
  if state.winid and vim.api.nvim_win_is_valid(state.winid) then
    vim.api.nvim_win_close(state.winid, true)
  else
    M.open()
  end
end

---@param opts? { split?: 'horizontal'|'vertical', focus_response?: boolean, max_format_bytes?: integer }
function M.configure(opts)
  if not opts then return end
  if opts.split then state.split = opts.split end
  if opts.focus_response ~= nil then state.focus_response = opts.focus_response end
  if opts.max_format_bytes then state.max_format_bytes = opts.max_format_bytes end
end

---@param req_info { method: string, url: string }
---@param opts? { split?: 'horizontal'|'vertical' }
function M.show_loading(req_info, opts)
  stop_timer()
  state.mode = 'loading'
  state.loading_info = req_info
  state.stream_lines = {}
  state.spinner_idx = 1
  state.start_hr = vim.uv.hrtime()
  ensure_window(opts and opts.split)
  render_active_tab()

  local timer = vim.uv.new_timer()
  if timer then
    state.timer = timer
    timer:start(100, 100, function()
      vim.schedule(function()
        if state.mode ~= 'loading' then
          stop_timer()
          return
        end
        state.spinner_idx = (state.spinner_idx % #SPINNER) + 1
        update_winbar()
      end)
    end)
  end
end

---@param chunk string
function M.append_stream(chunk)
  if not chunk or chunk == '' then return end
  local parts = vim.split(chunk:gsub('\r\n', '\n'), '\n', { plain = true })
  if #state.stream_lines == 0 then
    state.stream_lines = parts
  else
    state.stream_lines[#state.stream_lines] = state.stream_lines[#state.stream_lines] .. parts[1]
    for i = 2, #parts do
      state.stream_lines[#state.stream_lines + 1] = parts[i]
    end
  end
  if state.mode == 'loading' then set_buf_content(state.stream_lines) end
end

---@param result table
function M.show_response(result)
  stop_timer()
  state.mode = 'response'
  state.result = result
  state.active_tab = 'body'
  ensure_window()
  render_active_tab()
end

---@param err_info { method?: string, url?: string, curl_code?: integer, message?: string, stderr?: string, duration_ms?: integer }
function M.show_error(err_info)
  stop_timer()
  state.mode = 'error'
  state.error_info = err_info
  state.active_tab = 'body'
  ensure_window()
  render_active_tab()
end

---@param entry HttpHistory.Entry
function M.show_history_entry(entry)
  if entry.ok and entry.response then
    local req_hdrs = {} ---@type { name: string, value: string }[]
    local hkeys = vim.tbl_keys(entry.request and entry.request.headers or {})
    table.sort(hkeys)
    for _, k in ipairs(hkeys) do
      req_hdrs[#req_hdrs + 1] = { name = k, value = entry.request.headers[k] }
    end

    M.show_response({
      name = entry.name,
      timestamp = entry.timestamp,
      method = entry.method,
      url = entry.url,
      request_headers = req_hdrs,
      http_version = entry.response.http_version,
      status = entry.response.status,
      status_text = entry.response.status_text,
      headers = entry.response.headers,
      raw_headers = entry.response.raw_headers,
      body = entry.response.body,
      verbose = entry.response.verbose,
      stats = entry.response.stats,
      duration_ms = entry.duration_ms,
      size_bytes = entry.size_bytes,
    })
  else
    M.show_error({
      method = entry.method,
      url = entry.url,
      curl_code = entry.curl_code,
      message = entry.error_msg,
      duration_ms = entry.duration_ms,
    })
  end
end

---@return table?
function M.get_last_result() return state.result end

---@param path? string
function M.save_prompt(path)
  local body = state.result and state.result.body
  if not body then
    vim.notify('No HTTP response body to save', vim.log.levels.WARN)
    return
  end

  local function write_to(target)
    if not target or vim.trim(target) == '' then return end
    local abs = vim.fs.normalize(target)
    vim.fn.mkdir(vim.fs.dirname(abs), 'p')
    local f = io.open(abs, 'wb')
    if not f then
      vim.notify('Failed to open file for writing: ' .. abs, vim.log.levels.ERROR)
      return
    end
    f:write(body)
    f:close()
    vim.notify('Saved response body to: ' .. abs, vim.log.levels.INFO)
  end

  if path and vim.trim(path) ~= '' then
    write_to(path)
  else
    vim.ui.input({ prompt = 'Save response body to: ', default = 'response.json' }, write_to)
  end
end

return M
