local parser = require('extensions.http.parser')

local M = {}

local NS = vim.api.nvim_create_namespace('http_client_syntax')
M.NS = NS

local colorscheme_hooked = false

local PRIO_JSON = 110
local PRIO_ESCAPE = 112
local PRIO_TEMPLATE = 115

function M.ensure_highlights()
  vim.api.nvim_set_hl(0, 'HttpTemplateBracket', { link = '@punctuation.special', default = true })
  vim.api.nvim_set_hl(0, 'HttpTemplateVar', { link = '@variable.parameter', default = true })
  vim.api.nvim_set_hl(0, 'HttpTemplateDynamicVar', { link = '@string.special', default = true })
end

---@param bufnr integer
---@param lines string[]
---@param row0 integer
---@param col0 integer
---@param end_col0 integer
---@param hl_group string
---@param priority integer
local function set_mark(bufnr, lines, row0, col0, end_col0, hl_group, priority)
  local line = lines[row0 + 1]
  if not line then return end
  local s = math.max(0, col0)
  local e = math.min(#line, end_col0)
  if e <= s then return end
  vim.api.nvim_buf_set_extmark(bufnr, NS, row0, s, {
    end_row = row0,
    end_col = e,
    hl_group = hl_group,
    priority = priority,
  })
end

---@param bufnr integer
---@param lines string[]
---@param row0 integer
---@param text string
---@param base_col0 integer
---@param priority integer
local function highlight_template_span(bufnr, lines, row0, text, base_col0, priority)
  local i = 1
  local len = #text
  while i <= len do
    local open_s = text:find('{{', i, true)
    if not open_s then break end
    local close_s, close_e = text:find('}}', open_s + 2, true)
    if not close_s or not close_e then break end

    -- `{{`
    set_mark(bufnr, lines, row0, base_col0 + open_s - 1, base_col0 + open_s + 1, 'HttpTemplateBracket', priority)

    -- Inner variable / dynamic var
    local inner = text:sub(open_s + 2, close_s - 1)
    local lead_ws = #(inner:match('^(%s*)') or '')
    local trail_ws = #(inner:match('(%s*)$') or '')
    local inner_s = base_col0 + (open_s + 1) + lead_ws
    local inner_e = base_col0 + (close_s - 1) - trail_ws
    if inner_e > inner_s then
      local trimmed = vim.trim(inner)
      local hl = trimmed:sub(1, 1) == '$' and 'HttpTemplateDynamicVar' or 'HttpTemplateVar'
      set_mark(bufnr, lines, row0, inner_s, inner_e, hl, priority)
    end

    -- `}}`
    set_mark(bufnr, lines, row0, base_col0 + close_s - 1, base_col0 + close_e, 'HttpTemplateBracket', priority)
    i = close_e + 1
  end
end

---@param bufnr integer
---@param lines string[]
---@param start_row integer 0-indexed inclusive
---@param end_row integer 0-indexed inclusive
local function highlight_templates_in_range(bufnr, lines, start_row, end_row)
  for row0 = start_row, end_row do
    local line = lines[row0 + 1]
    if line and line:find('{{', 1, true) then highlight_template_span(bufnr, lines, row0, line, 0, PRIO_TEMPLATE) end
  end
end

---@class HttpHighlight.Token
---@field kind 'STRING'|'TEMPLATE'|'NUMBER'|'BOOLEAN'|'NULL'|'BRACKET'|'DELIM'
---@field row integer 0-indexed
---@field col integer 0-indexed
---@field end_col integer 0-indexed
---@field text string
---@field escapes? { [1]: integer, [2]: integer }[]

---@param lines string[]
---@param start_row integer 0-indexed
---@param end_row integer 0-indexed
---@return HttpHighlight.Token[]
local function lex_json_lines(lines, start_row, end_row)
  local tokens = {} ---@type HttpHighlight.Token[]

  for row0 = start_row, end_row do
    local line = lines[row0 + 1] or ''
    local len = #line
    local i = 1

    while i <= len do
      local ch = line:sub(i, i)
      local col0 = i - 1

      if ch == ' ' or ch == '\t' or ch == '\r' then
        i = i + 1
      elseif line:sub(i, i + 1) == '{{' then
        local close_s, close_e = line:find('}}', i + 2, true)
        if close_s and close_e then
          tokens[#tokens + 1] = {
            kind = 'TEMPLATE',
            row = row0,
            col = col0,
            end_col = close_e,
            text = line:sub(i, close_e),
          }
          i = close_e + 1
        else
          i = i + 2
        end
      elseif ch == '"' then
        local start_i = i
        local escapes = {} ---@type { [1]: integer, [2]: integer }[]
        i = i + 1
        while i <= len do
          local sc = line:sub(i, i)
          if sc == '"' then
            i = i + 1
            break
          elseif sc == '\\' then
            local esc = line:sub(i + 1, i + 1)
            if esc == '' then
              escapes[#escapes + 1] = { i - 1, i }
              i = i + 1
              break
            elseif esc == 'u' then
              local hex = line:sub(i + 2, i + 5)
              local esc_end = hex:match('^%x%x%x%x$') and (i + 5) or (i + 1)
              escapes[#escapes + 1] = { i - 1, esc_end }
              i = esc_end + 1
            else
              escapes[#escapes + 1] = { i - 1, i + 1 }
              i = i + 2
            end
          else
            i = i + 1
          end
        end
        tokens[#tokens + 1] = {
          kind = 'STRING',
          row = row0,
          col = col0,
          end_col = i - 1,
          text = line:sub(start_i, i - 1),
          escapes = escapes,
        }
      elseif ch == '{' or ch == '}' or ch == '[' or ch == ']' then
        tokens[#tokens + 1] = { kind = 'BRACKET', row = row0, col = col0, end_col = i, text = ch }
        i = i + 1
      elseif ch == ':' or ch == ',' then
        tokens[#tokens + 1] = { kind = 'DELIM', row = row0, col = col0, end_col = i, text = ch }
        i = i + 1
      elseif ch == '-' or ch:match('%d') then
        local start_i = i
        local num_i = ch == '-' and (i + 1) or i
        if num_i <= len and line:sub(num_i, num_i):match('%d') then
          while num_i <= len and line:sub(num_i, num_i):match('%d') do
            num_i = num_i + 1
          end
          if num_i <= len and line:sub(num_i, num_i) == '.' and num_i + 1 <= len and line:sub(num_i + 1, num_i + 1):match('%d') then
            num_i = num_i + 1
            while num_i <= len and line:sub(num_i, num_i):match('%d') do
              num_i = num_i + 1
            end
          end
          if num_i <= len and (line:sub(num_i, num_i) == 'e' or line:sub(num_i, num_i) == 'E') then
            local exp_i = num_i + 1
            if exp_i <= len and (line:sub(exp_i, exp_i) == '+' or line:sub(exp_i, exp_i) == '-') then exp_i = exp_i + 1 end
            if exp_i <= len and line:sub(exp_i, exp_i):match('%d') then
              num_i = exp_i
              while num_i <= len and line:sub(num_i, num_i):match('%d') do
                num_i = num_i + 1
              end
            end
          end
          tokens[#tokens + 1] = { kind = 'NUMBER', row = row0, col = col0, end_col = num_i - 1, text = line:sub(start_i, num_i - 1) }
          i = num_i
        else
          i = i + 1
        end
      else
        local prev_ch = i > 1 and line:sub(i - 1, i - 1) or ''
        local not_word_prev = prev_ch == '' or not prev_ch:match('[%w_]')
        if not_word_prev and line:sub(i, i + 3) == 'true' and (i + 4 > len or not line:sub(i + 4, i + 4):match('[%w_]')) then
          tokens[#tokens + 1] = { kind = 'BOOLEAN', row = row0, col = col0, end_col = i + 3, text = 'true' }
          i = i + 4
        elseif not_word_prev and line:sub(i, i + 4) == 'false' and (i + 5 > len or not line:sub(i + 5, i + 5):match('[%w_]')) then
          tokens[#tokens + 1] = { kind = 'BOOLEAN', row = row0, col = col0, end_col = i + 4, text = 'false' }
          i = i + 5
        elseif not_word_prev and line:sub(i, i + 3) == 'null' and (i + 4 > len or not line:sub(i + 4, i + 4):match('[%w_]')) then
          tokens[#tokens + 1] = { kind = 'NULL', row = row0, col = col0, end_col = i + 3, text = 'null' }
          i = i + 4
        else
          i = i + 1
        end
      end
    end
  end

  return tokens
end

---@param bufnr integer
---@param lines string[]
---@param start_row integer 0-indexed
---@param end_row integer 0-indexed
local function highlight_json_range(bufnr, lines, start_row, end_row)
  local has_template = false
  for row0 = start_row, end_row do
    local line = lines[row0 + 1]
    if line and line:find('{{', 1, true) then
      has_template = true
      break
    end
  end
  if not has_template then return end

  local tokens = lex_json_lines(lines, start_row, end_row)
  local n = #tokens
  for idx = 1, n do
    local tok = tokens[idx]
    if tok.kind == 'STRING' then
      local next_tok = tokens[idx + 1]
      local is_key = next_tok and next_tok.kind == 'DELIM' and next_tok.text == ':'
      local hl = is_key and '@property.json' or '@string.json'
      set_mark(bufnr, lines, tok.row, tok.col, tok.end_col, hl, PRIO_JSON)

      if tok.escapes then
        for _, span in ipairs(tok.escapes) do
          set_mark(bufnr, lines, tok.row, span[1], span[2], '@string.escape.json', PRIO_ESCAPE)
        end
      end
      if tok.text:find('{{', 1, true) then highlight_template_span(bufnr, lines, tok.row, tok.text, tok.col, PRIO_TEMPLATE) end
    elseif tok.kind == 'TEMPLATE' then
      highlight_template_span(bufnr, lines, tok.row, tok.text, tok.col, PRIO_TEMPLATE)
    elseif tok.kind == 'NUMBER' then
      set_mark(bufnr, lines, tok.row, tok.col, tok.end_col, '@number.json', PRIO_JSON)
    elseif tok.kind == 'BOOLEAN' then
      set_mark(bufnr, lines, tok.row, tok.col, tok.end_col, '@boolean.json', PRIO_JSON)
    elseif tok.kind == 'NULL' then
      set_mark(bufnr, lines, tok.row, tok.col, tok.end_col, '@constant.builtin.json', PRIO_JSON)
    elseif tok.kind == 'BRACKET' then
      set_mark(bufnr, lines, tok.row, tok.col, tok.end_col, '@punctuation.bracket.json', PRIO_JSON)
    elseif tok.kind == 'DELIM' then
      set_mark(bufnr, lines, tok.row, tok.col, tok.end_col, '@punctuation.delimiter.json', PRIO_JSON)
    end
  end
end

---@param bufnr integer
---@param lines string[]
---@param start_row integer 0-indexed
---@param end_row integer 0-indexed
local function highlight_raw_frames(bufnr, lines, start_row, end_row)
  local f_start = start_row
  for row0 = start_row, end_row + 1 do
    local is_sep = row0 > end_row or ((lines[row0 + 1] or ''):match('^===') ~= nil)
    if is_sep then
      local f_end = row0 - 1
      if f_end >= f_start then
        local first_char = ''
        for r = f_start, f_end do
          local t = vim.trim(lines[r + 1] or '')
          if t ~= '' then
            first_char = t:sub(1, 1)
            break
          end
        end
        if first_char == '{' or first_char == '[' then
          highlight_json_range(bufnr, lines, f_start, f_end)
        else
          highlight_templates_in_range(bufnr, lines, f_start, f_end)
        end
      end
      f_start = row0 + 1
    end
  end
end

---@param bufnr integer
---@param doc? HttpParser.Document
function M.apply(bufnr, doc)
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= 'http' then return end
  vim.api.nvim_buf_clear_namespace(bufnr, NS, 0, -1)

  local lines = doc and doc.lines or vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local parsed = doc or parser.parse(lines)

  for _, sec in ipairs(parsed.sections) do
    local req = sec.request
    local body = req and req.body or nil
    if body then
      if body.kind == 'json' then
        highlight_json_range(bufnr, lines, body.start_row, body.end_row)
      elseif body.kind == 'graphql' then
        local vstart = body.variables_start_row
        local vend = body.variables_end_row
        if vstart and vend then
          if vstart > body.start_row then highlight_templates_in_range(bufnr, lines, body.start_row, vstart - 1) end
          highlight_json_range(bufnr, lines, vstart, vend)
        else
          highlight_templates_in_range(bufnr, lines, body.start_row, body.end_row)
        end
      elseif body.kind == 'raw' then
        highlight_raw_frames(bufnr, lines, body.start_row, body.end_row)
      else
        highlight_templates_in_range(bufnr, lines, body.start_row, body.end_row)
      end
    end
  end
end

---@param bufnr? integer
function M.attach(bufnr)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return end

  M.ensure_highlights()
  M.apply(bufnr)

  if not colorscheme_hooked then
    colorscheme_hooked = true
    vim.api.nvim_create_autocmd('ColorScheme', {
      group = vim.api.nvim_create_augroup('HttpClientHighlightGlobal', { clear = true }),
      callback = function() M.ensure_highlights() end,
    })
  end

  if vim.b[bufnr]._http_hl_attached then return end
  vim.b[bufnr]._http_hl_attached = true

  local group = vim.api.nvim_create_augroup('HttpClientHighlight', { clear = false })
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI', 'BufWinEnter', 'BufWritePost' }, {
    group = group,
    buffer = bufnr,
    callback = function(ev) M.apply(ev.buf) end,
  })
end

return M
