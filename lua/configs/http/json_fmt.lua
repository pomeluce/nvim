---@class HttpJsonFmt.Error
---@field row integer 0-indexed line number
---@field col integer 0-indexed byte column
---@field message string

---@class HttpJsonFmt.Token
---@field kind string
---@field lexeme string
---@field row integer 0-indexed
---@field col integer 0-indexed

local M = {}

local PUNCT = {
  ['{'] = 'LBRACE',
  ['}'] = 'RBRACE',
  ['['] = 'LBRACKET',
  [']'] = 'RBRACKET',
  [':'] = 'COLON',
  [','] = 'COMMA',
}

local VALID_ESCAPES = {
  ['"'] = true,
  ['\\'] = true,
  ['/'] = true,
  ['b'] = true,
  ['f'] = true,
  ['n'] = true,
  ['r'] = true,
  ['t'] = true,
}

---@param lines string[]
---@return HttpJsonFmt.Token[]? tokens
---@return HttpJsonFmt.Error? err
local function tokenize(lines)
  local tokens = {} ---@type HttpJsonFmt.Token[]

  for row0 = 0, #lines - 1 do
    local line = lines[row0 + 1] or ''
    local len = #line
    local i = 1

    while i <= len do
      local ch = line:sub(i, i)
      local col0 = i - 1

      if ch == ' ' or ch == '\t' or ch == '\r' then
        i = i + 1
      elseif line:sub(i, i + 1) == '{{' then
        local close_start, close_end = line:find('}}', i + 2, true)
        if not close_start or not close_end then return nil, { row = row0, col = col0, message = 'Unclosed template expression `{{`' } end
        local inner = vim.trim(line:sub(i + 2, close_start - 1))
        if inner == '' then return nil, { row = row0, col = col0, message = 'Empty template expression `{{}}`' } end
        tokens[#tokens + 1] = { kind = 'TEMPLATE', lexeme = line:sub(i, close_end), row = row0, col = col0 }
        i = close_end + 1
      elseif PUNCT[ch] then
        tokens[#tokens + 1] = { kind = PUNCT[ch], lexeme = ch, row = row0, col = col0 }
        i = i + 1
      elseif ch == '"' then
        local start_i = i
        i = i + 1
        local closed = false
        while i <= len do
          local sc = line:sub(i, i)
          if sc == '"' then
            closed = true
            i = i + 1
            break
          elseif sc == '\\' then
            local esc = line:sub(i + 1, i + 1)
            if esc == '' then return nil, { row = row0, col = i - 1, message = 'Unterminated escape sequence in string' } end
            if esc == 'u' then
              local hex = line:sub(i + 2, i + 5)
              if #hex < 4 or not hex:match('^%x%x%x%x$') then return nil, { row = row0, col = i - 1, message = 'Invalid Unicode escape sequence in JSON string' } end
              i = i + 6
            elseif VALID_ESCAPES[esc] then
              i = i + 2
            else
              return nil, { row = row0, col = i - 1, message = string.format('Invalid escape `\\%s` in JSON string', esc) }
            end
          elseif sc:byte() < 0x20 then
            return nil, { row = row0, col = i - 1, message = 'Unescaped control character in JSON string' }
          else
            i = i + 1
          end
        end
        if not closed then return nil, { row = row0, col = col0, message = 'Unterminated JSON string literal' } end
        tokens[#tokens + 1] = { kind = 'STRING', lexeme = line:sub(start_i, i - 1), row = row0, col = col0 }
      elseif ch == '-' or ch:match('%d') then
        local start_i = i
        if ch == '-' then
          i = i + 1
          if i > len or not line:sub(i, i):match('%d') then return nil, { row = row0, col = col0, message = 'Invalid JSON number after `-`' } end
        end
        if line:sub(i, i) == '0' then
          i = i + 1
          if i <= len and line:sub(i, i):match('%d') then return nil, { row = row0, col = col0, message = 'Leading zeros are not allowed in JSON numbers' } end
        else
          while i <= len and line:sub(i, i):match('%d') do
            i = i + 1
          end
        end
        if i <= len and line:sub(i, i) == '.' then
          i = i + 1
          if i > len or not line:sub(i, i):match('%d') then return nil, { row = row0, col = i - 1, message = 'Expected digit after decimal point in JSON number' } end
          while i <= len and line:sub(i, i):match('%d') do
            i = i + 1
          end
        end
        if i <= len and (line:sub(i, i) == 'e' or line:sub(i, i) == 'E') then
          i = i + 1
          if i <= len and (line:sub(i, i) == '+' or line:sub(i, i) == '-') then i = i + 1 end
          if i > len or not line:sub(i, i):match('%d') then return nil, { row = row0, col = i - 1, message = 'Expected digit in JSON number exponent' } end
          while i <= len and line:sub(i, i):match('%d') do
            i = i + 1
          end
        end
        tokens[#tokens + 1] = { kind = 'NUMBER', lexeme = line:sub(start_i, i - 1), row = row0, col = col0 }
      elseif line:sub(i, i + 3) == 'true' and (i + 4 > len or not line:sub(i + 4, i + 4):match('[%w_]')) then
        tokens[#tokens + 1] = { kind = 'LITERAL', lexeme = 'true', row = row0, col = col0 }
        i = i + 4
      elseif line:sub(i, i + 4) == 'false' and (i + 5 > len or not line:sub(i + 5, i + 5):match('[%w_]')) then
        tokens[#tokens + 1] = { kind = 'LITERAL', lexeme = 'false', row = row0, col = col0 }
        i = i + 5
      elseif line:sub(i, i + 3) == 'null' and (i + 4 > len or not line:sub(i + 4, i + 4):match('[%w_]')) then
        tokens[#tokens + 1] = { kind = 'LITERAL', lexeme = 'null', row = row0, col = col0 }
        i = i + 4
      else
        local bad = line:sub(i, math.min(len, i + 12)):match('^%S+') or ch
        return nil, { row = row0, col = col0, message = string.format('Unexpected token `%s` in JSON body', bad) }
      end
    end
  end

  return tokens, nil
end

---@param lines string[]
---@return boolean ok
---@return table|HttpJsonFmt.Error result
function M.validate(lines)
  local tokens, tok_err = tokenize(lines)
  if not tokens then
    return false, tok_err --[[@as HttpJsonFmt.Error]]
  end

  if #tokens == 0 then return false, { row = 0, col = 0, message = 'Empty JSON body' } end

  local pos = 1
  local n = #tokens
  local last_tok = tokens[n]

  local function peek() return tokens[pos] end

  local function eof_err(msg) return { row = last_tok.row, col = last_tok.col + #last_tok.lexeme, message = msg } end

  local parse_value

  local function parse_object()
    local open_tok = tokens[pos]
    pos = pos + 1
    local entries = {}
    local cur = peek()
    if not cur then return nil, eof_err('Unclosed JSON object `{`') end
    if cur.kind == 'RBRACE' then
      pos = pos + 1
      return { kind = 'object', entries = entries }, nil
    end

    while true do
      local key_tok = peek()
      if not key_tok then return nil, eof_err('Expected JSON object key or `}`') end
      if key_tok.kind == 'RBRACE' then return nil, { row = key_tok.row, col = key_tok.col, message = 'Trailing comma is not allowed in JSON object' } end
      if key_tok.kind ~= 'STRING' then
        return nil, { row = key_tok.row, col = key_tok.col, message = string.format('Expected string key in JSON object, got `%s`', key_tok.lexeme) }
      end
      pos = pos + 1

      local colon_tok = peek()
      if not colon_tok then return nil, eof_err('Expected `:` after JSON object key') end
      if colon_tok.kind ~= 'COLON' then return nil, { row = colon_tok.row, col = colon_tok.col, message = string.format('Expected `:` after key, got `%s`', colon_tok.lexeme) } end
      pos = pos + 1

      local val, val_err = parse_value()
      if not val then return nil, val_err end

      entries[#entries + 1] = { key = key_tok.lexeme, value = val }

      local sep_tok = peek()
      if not sep_tok then return nil, { row = open_tok.row, col = open_tok.col, message = 'Unclosed JSON object `{`' } end
      if sep_tok.kind == 'RBRACE' then
        pos = pos + 1
        return { kind = 'object', entries = entries }, nil
      elseif sep_tok.kind == 'COMMA' then
        pos = pos + 1
      else
        return nil, { row = sep_tok.row, col = sep_tok.col, message = string.format('Expected `,` or `}` in JSON object, got `%s`', sep_tok.lexeme) }
      end
    end
  end

  local function parse_array()
    local open_tok = tokens[pos]
    pos = pos + 1
    local items = {}
    local cur = peek()
    if not cur then return nil, eof_err('Unclosed JSON array `[`') end
    if cur.kind == 'RBRACKET' then
      pos = pos + 1
      return { kind = 'array', items = items }, nil
    end

    while true do
      local item_tok = peek()
      if item_tok and item_tok.kind == 'RBRACKET' then return nil, { row = item_tok.row, col = item_tok.col, message = 'Trailing comma is not allowed in JSON array' } end

      local val, val_err = parse_value()
      if not val then return nil, val_err end
      items[#items + 1] = val

      local sep_tok = peek()
      if not sep_tok then return nil, { row = open_tok.row, col = open_tok.col, message = 'Unclosed JSON array `[`' } end
      if sep_tok.kind == 'RBRACKET' then
        pos = pos + 1
        return { kind = 'array', items = items }, nil
      elseif sep_tok.kind == 'COMMA' then
        pos = pos + 1
      else
        return nil, { row = sep_tok.row, col = sep_tok.col, message = string.format('Expected `,` or `]` in JSON array, got `%s`', sep_tok.lexeme) }
      end
    end
  end

  parse_value = function()
    local tok = peek()
    if not tok then return nil, eof_err('Unexpected end of JSON input') end
    if tok.kind == 'LBRACE' then
      return parse_object()
    elseif tok.kind == 'LBRACKET' then
      return parse_array()
    elseif tok.kind == 'STRING' or tok.kind == 'NUMBER' or tok.kind == 'LITERAL' or tok.kind == 'TEMPLATE' then
      pos = pos + 1
      return { kind = 'primitive', lexeme = tok.lexeme }, nil
    else
      return nil, { row = tok.row, col = tok.col, message = string.format('Unexpected `%s` where a JSON value was expected', tok.lexeme) }
    end
  end

  local ast, parse_err = parse_value()
  if not ast then
    return false, parse_err --[[@as HttpJsonFmt.Error]]
  end

  if pos <= n then
    local extra = tokens[pos]
    return false, { row = extra.row, col = extra.col, message = string.format('Unexpected trailing token `%s` after JSON value', extra.lexeme) }
  end

  return true, ast
end

---@param node table
---@param indent_width integer
---@param level integer
---@param out string[]
local function emit_node(node, indent_width, level, out)
  if node.kind == 'primitive' then
    out[#out + 1] = node.lexeme
    return
  end

  local pad = string.rep(' ', indent_width * level)
  local inner_pad = string.rep(' ', indent_width * (level + 1))

  if node.kind == 'object' then
    local entries = node.entries
    if #entries == 0 then
      out[#out + 1] = '{}'
      return
    end
    out[#out + 1] = '{\n'
    for idx, entry in ipairs(entries) do
      out[#out + 1] = inner_pad
      out[#out + 1] = entry.key
      out[#out + 1] = ': '
      emit_node(entry.value, indent_width, level + 1, out)
      if idx < #entries then out[#out + 1] = ',' end
      out[#out + 1] = '\n'
    end
    out[#out + 1] = pad
    out[#out + 1] = '}'
    return
  end

  if node.kind == 'array' then
    local items = node.items
    if #items == 0 then
      out[#out + 1] = '[]'
      return
    end
    out[#out + 1] = '[\n'
    for idx, item in ipairs(items) do
      out[#out + 1] = inner_pad
      emit_node(item, indent_width, level + 1, out)
      if idx < #items then out[#out + 1] = ',' end
      out[#out + 1] = '\n'
    end
    out[#out + 1] = pad
    out[#out + 1] = ']'
  end
end

---@param lines string[]
---@param opts? { indent_width?: integer }
---@return string[]? formatted_lines
---@return HttpJsonFmt.Error? err
function M.format(lines, opts)
  local ok, res = M.validate(lines)
  if not ok then
    return nil, res --[[@as HttpJsonFmt.Error]]
  end

  local indent_width = (opts and opts.indent_width and opts.indent_width > 0) and opts.indent_width or 2
  local buf = {} ---@type string[]
  emit_node(res --[[@as table]], indent_width, 0, buf)
  local text = table.concat(buf)
  return vim.split(text, '\n', { plain = true }), nil
end

return M
