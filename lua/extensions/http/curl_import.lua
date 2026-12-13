local formatter = require('extensions.http.formatter')

local M = {}

---@param built { method: string, url: string, http_version?: string, headers: { name: string, value: string }[], body_text?: string, body_file?: string, follow_redirects?: boolean, insecure?: boolean }
---@return string
function M.to_curl(built)
  local lines = { 'curl -X ' .. built.method .. ' ' .. vim.fn.shellescape(built.url) }

  if built.http_version == 'HTTP/2' or built.http_version == 'HTTP/2.0' then
    lines[#lines + 1] = '  --http2'
  elseif built.http_version == 'HTTP/1.1' then
    lines[#lines + 1] = '  --http1.1'
  elseif built.http_version == 'HTTP/1.0' then
    lines[#lines + 1] = '  --http1.0'
  end

  if built.follow_redirects then lines[#lines + 1] = '  -L' end
  if built.insecure then lines[#lines + 1] = '  -k' end

  for _, h in ipairs(built.headers or {}) do
    lines[#lines + 1] = '  -H ' .. vim.fn.shellescape(h.name .. ': ' .. h.value)
  end

  if built.body_text and built.body_text ~= '' then
    lines[#lines + 1] = '  -d ' .. vim.fn.shellescape(built.body_text)
  elseif built.body_file then
    lines[#lines + 1] = '  --data-binary ' .. vim.fn.shellescape('@' .. built.body_file)
  end

  return table.concat(lines, ' \\\n')
end

local ANSI_ESCAPES = {
  ['a'] = '\a',
  ['b'] = '\b',
  ['f'] = '\f',
  ['n'] = '\n',
  ['r'] = '\r',
  ['t'] = '\t',
  ['v'] = '\v',
  ['\\'] = '\\',
  ["'"] = "'",
  ['"'] = '"',
}

---@param input string
---@return string[]
local function tokenize_shell(input)
  local normalized = input:gsub('\\\r?\n', ' ')
  local tokens = {} ---@type string[]
  local len = #normalized
  local i = 1

  while i <= len do
    local ch = normalized:sub(i, i)
    if ch:match('%s') then
      i = i + 1
    else
      local buf = {} ---@type string[]
      while i <= len do
        local c = normalized:sub(i, i)
        if c:match('%s') then
          break
        elseif normalized:sub(i, i + 1) == "$'" then
          i = i + 2
          while i <= len do
            local sc = normalized:sub(i, i)
            if sc == "'" then
              i = i + 1
              break
            elseif sc == '\\' then
              local esc = normalized:sub(i + 1, i + 1)
              buf[#buf + 1] = ANSI_ESCAPES[esc] or esc
              i = i + 2
            else
              buf[#buf + 1] = sc
              i = i + 1
            end
          end
        elseif c == "'" then
          i = i + 1
          while i <= len do
            local sc = normalized:sub(i, i)
            if sc == "'" then
              i = i + 1
              break
            end
            buf[#buf + 1] = sc
            i = i + 1
          end
        elseif c == '"' then
          i = i + 1
          while i <= len do
            local sc = normalized:sub(i, i)
            if sc == '"' then
              i = i + 1
              break
            elseif sc == '\\' then
              local nxt = normalized:sub(i + 1, i + 1)
              if nxt == '"' or nxt == '\\' or nxt == '$' or nxt == '`' then
                buf[#buf + 1] = nxt
                i = i + 2
              else
                buf[#buf + 1] = '\\' .. nxt
                i = i + 2
              end
            else
              buf[#buf + 1] = sc
              i = i + 1
            end
          end
        elseif c == '\\' and i < len then
          buf[#buf + 1] = normalized:sub(i + 1, i + 1)
          i = i + 2
        else
          buf[#buf + 1] = c
          i = i + 1
        end
      end
      tokens[#tokens + 1] = table.concat(buf)
    end
  end

  return tokens
end

---Convert a cURL CLI command string into formatted IntelliJ `.http` lines.
---@param text string
---@return string[]? lines
---@return string? err
function M.from_curl(text)
  local tokens = tokenize_shell(text or '')
  if #tokens == 0 then return nil, 'Empty cURL command' end

  local idx = 1
  if tokens[1] == 'curl' then idx = 2 end

  local method = nil ---@type string?
  local url = nil ---@type string?
  local http_ver = nil ---@type string?
  local insecure = false
  local headers = {} ---@type { name: string, value: string }[]
  local data_parts = {} ---@type string[]
  local form_parts = {} ---@type string[]
  local has_data_flag = false

  local function take_next()
    idx = idx + 1
    return tokens[idx]
  end

  while idx <= #tokens do
    local tok = tokens[idx]
    if tok == '-X' or tok == '--request' then
      local val = take_next()
      if val then method = val:upper() end
    elseif tok:match('^%-X(.+)$') then
      method = tok:sub(3):upper()
    elseif tok == '-H' or tok == '--header' then
      local val = take_next()
      if val then
        local colon = val:find(':', 1, true)
        if colon then headers[#headers + 1] = {
          name = vim.trim(val:sub(1, colon - 1)),
          value = vim.trim(val:sub(colon + 1)),
        } end
      end
    elseif tok == '-d' or tok == '--data' or tok == '--data-raw' or tok == '--data-binary' or tok == '--data-urlencode' then
      local val = take_next()
      if val then
        has_data_flag = true
        data_parts[#data_parts + 1] = val
      end
    elseif tok == '-F' or tok == '--form' then
      local val = take_next()
      if val then
        has_data_flag = true
        form_parts[#form_parts + 1] = val
      end
    elseif tok == '-u' or tok == '--user' then
      local val = take_next()
      if val then
        local b64 = vim.base64.encode(val)
        headers[#headers + 1] = { name = 'Authorization', value = 'Basic ' .. b64 }
      end
    elseif tok == '-A' or tok == '--user-agent' then
      local val = take_next()
      if val then headers[#headers + 1] = { name = 'User-Agent', value = val } end
    elseif tok == '-e' or tok == '--referer' then
      local val = take_next()
      if val then headers[#headers + 1] = { name = 'Referer', value = val } end
    elseif tok == '-b' or tok == '--cookie' then
      local val = take_next()
      if val then headers[#headers + 1] = { name = 'Cookie', value = val } end
    elseif tok == '--url' then
      url = take_next()
    elseif tok == '-k' or tok == '--insecure' then
      insecure = true
    elseif tok == '--http1.0' then
      http_ver = 'HTTP/1.0'
    elseif tok == '--http1.1' then
      http_ver = 'HTTP/1.1'
    elseif tok == '--http2' then
      http_ver = 'HTTP/2'
    elseif tok == '-I' or tok == '--head' then
      method = 'HEAD'
    elseif tok == '-L' or tok == '--location' or tok == '--compressed' or tok == '-s' or tok == '--silent' or tok == '-S' or tok == '-v' or tok == '--verbose' then
      -- Recognized boolean flags without argument
    elseif tok:sub(1, 1) ~= '-' and not url then
      url = tok
    end
    idx = idx + 1
  end

  if not url or url == '' then return nil, 'Could not find URL in cURL command' end

  local final_method = method or (has_data_flag and 'POST' or 'GET')
  local out = {} ---@type string[]
  if insecure then out[#out + 1] = '# @insecure' end

  local req_line = final_method .. ' ' .. url
  if http_ver then req_line = req_line .. ' ' .. http_ver end
  out[#out + 1] = req_line

  if #form_parts > 0 then
    local has_ct = false
    for _, h in ipairs(headers) do
      if h.name:lower() == 'content-type' then has_ct = true end
    end
    if not has_ct then headers[#headers + 1] = { name = 'Content-Type', value = 'multipart/form-data; boundary=WebAppBoundary' } end
  end

  for _, h in ipairs(headers) do
    out[#out + 1] = h.name .. ': ' .. h.value
  end

  if #form_parts > 0 then
    out[#out + 1] = ''
    for _, fp in ipairs(form_parts) do
      local k, v = fp:match('^([^=]+)=(.*)$')
      if k and v then
        out[#out + 1] = '--WebAppBoundary'
        if v:sub(1, 1) == '@' then
          local fpath = v:sub(2)
          local bname = vim.fs.basename(fpath)
          out[#out + 1] = string.format('Content-Disposition: form-data; name="%s"; filename="%s"', k, bname)
          out[#out + 1] = ''
          out[#out + 1] = '< ' .. fpath
        else
          out[#out + 1] = string.format('Content-Disposition: form-data; name="%s"', k)
          out[#out + 1] = ''
          out[#out + 1] = v
        end
      end
    end
    out[#out + 1] = '--WebAppBoundary--'
  elseif #data_parts > 0 then
    out[#out + 1] = ''
    local joined = table.concat(data_parts, '&')
    if joined:sub(1, 1) == '@' and #data_parts == 1 then
      out[#out + 1] = '< ' .. joined:sub(2)
    else
      for _, dl in ipairs(vim.split(joined, '\n', { plain = true })) do
        out[#out + 1] = dl
      end
    end
  end

  return formatter.format(out, { indent_width = 2 }), nil
end

return M
