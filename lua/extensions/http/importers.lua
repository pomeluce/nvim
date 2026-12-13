local formatter = require('extensions.http.formatter')

local M = {}

---@param str string
---@return string
local function b64_encode(str)
  if vim.base64 and vim.base64.encode then return vim.base64.encode(str) end
  local B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
  local out = {} ---@type string[]
  for i = 1, #str, 3 do
    local b1 = str:byte(i) or 0
    local b2 = str:byte(i + 1)
    local b3 = str:byte(i + 2)
    local n = b1 * 65536 + (b2 or 0) * 256 + (b3 or 0)
    out[#out + 1] = B64:sub(math.floor(n / 262144) % 64 + 1, math.floor(n / 262144) % 64 + 1)
    out[#out + 1] = B64:sub(math.floor(n / 4096) % 64 + 1, math.floor(n / 4096) % 64 + 1)
    out[#out + 1] = b2 and B64:sub(math.floor(n / 64) % 64 + 1, math.floor(n / 64) % 64 + 1) or '='
    out[#out + 1] = b3 and B64:sub(n % 64 + 1, n % 64 + 1) or '='
  end
  return table.concat(out)
end

---@param arr? table[]
---@param key string
---@return string?
local function find_kv(arr, key)
  if type(arr) ~= 'table' then return nil end
  for _, item in ipairs(arr) do
    if type(item) == 'table' and item.key == key and item.value ~= nil then return tostring(item.value) end
  end
  return nil
end

---@param s string
---@return string
local function url_encode(s)
  return (tostring(s):gsub('[^%w%-_%.~]', function(c) return string.format('%%%02X', c:byte()) end))
end

---@param raw_url string
---@return string
local function normalize_postman_path_vars(raw_url)
  -- Convert `:param` path segments to `{{param}}` without mangling `http://` or `:8080`
  return (raw_url:gsub('(/):([%a_][%w_]*)', '%1{{%2}}'))
end

---@param url_spec string|table
---@return string
local function build_postman_url(url_spec)
  if type(url_spec) == 'string' then return normalize_postman_path_vars(url_spec) end
  if type(url_spec) ~= 'table' then return 'https://example.com' end

  if type(url_spec.raw) == 'string' and url_spec.raw ~= '' then return normalize_postman_path_vars(url_spec.raw) end

  local proto = (type(url_spec.protocol) == 'string' and url_spec.protocol ~= '') and url_spec.protocol or 'https'
  local host = type(url_spec.host) == 'table' and table.concat(url_spec.host, '.') or tostring(url_spec.host or 'example.com')
  local path_parts = {} ---@type string[]
  if type(url_spec.path) == 'table' then
    for _, seg in ipairs(url_spec.path) do
      local s = tostring(seg)
      if s:sub(1, 1) == ':' then s = '{{' .. s:sub(2) .. '}}' end
      path_parts[#path_parts + 1] = s
    end
  elseif type(url_spec.path) == 'string' then
    path_parts[1] = normalize_postman_path_vars(url_spec.path)
  end

  local url = proto .. '://' .. host
  if #path_parts > 0 then
    local joined = table.concat(path_parts, '/')
    if not vim.startswith(joined, '/') then url = url .. '/' end
    url = url .. joined
  end

  if type(url_spec.query) == 'table' and #url_spec.query > 0 then
    local qparts = {} ---@type string[]
    for _, q in ipairs(url_spec.query) do
      if type(q) == 'table' and not q.disabled and q.key then qparts[#qparts + 1] = tostring(q.key) .. '=' .. tostring(q.value or '') end
    end
    if #qparts > 0 then url = url .. '?' .. table.concat(qparts, '&') end
  end

  return url
end

---@param auth? table
---@param headers { name: string, value: string }[]
---@param url string
---@return string updated_url
local function apply_postman_auth(auth, headers, url)
  if type(auth) ~= 'table' or not auth.type or auth.type == 'noauth' then return url end
  local has_auth = false
  for _, h in ipairs(headers) do
    if h.name:lower() == 'authorization' then
      has_auth = true
      break
    end
  end

  if auth.type == 'bearer' and not has_auth then
    local tok = find_kv(auth.bearer, 'token') or '{{token}}'
    headers[#headers + 1] = { name = 'Authorization', value = 'Bearer ' .. tok }
  elseif auth.type == 'basic' and not has_auth then
    local user = find_kv(auth.basic, 'username') or ''
    local pass = find_kv(auth.basic, 'password') or ''
    if user:find('{{', 1, true) or pass:find('{{', 1, true) then
      headers[#headers + 1] = { name = 'Authorization', value = 'Basic {{credentials}}' }
    else
      headers[#headers + 1] = { name = 'Authorization', value = 'Basic ' .. b64_encode(user .. ':' .. pass) }
    end
  elseif auth.type == 'apikey' then
    local k = find_kv(auth.apikey, 'key')
    local v = find_kv(auth.apikey, 'value') or '{{apiKey}}'
    local where = find_kv(auth.apikey, 'in') or 'header'
    if k and k ~= '' then
      if where == 'query' then
        local sep = url:find('?', 1, true) and '&' or '?'
        url = url .. sep .. k .. '=' .. v
      else
        headers[#headers + 1] = { name = k, value = v }
      end
    end
  end
  return url
end

---@param lines string[]
---@param title string
---@param req table
---@param inherited_auth? table
local function emit_postman_request(lines, title, req, inherited_auth)
  lines[#lines + 1] = '### ' .. title
  local method = type(req.method) == 'string' and req.method:upper() or 'GET'
  local url = build_postman_url(req.url)

  local headers = {} ---@type { name: string, value: string }[]
  local has_ct = false
  if type(req.header) == 'table' then
    for _, h in ipairs(req.header) do
      if type(h) == 'table' and not h.disabled and h.key and h.key ~= '' then
        local name = tostring(h.key)
        headers[#headers + 1] = { name = name, value = tostring(h.value or '') }
        if name:lower() == 'content-type' then has_ct = true end
      end
    end
  end

  local auth = req.auth or inherited_auth
  url = apply_postman_auth(auth, headers, url)

  local body = type(req.body) == 'table' and req.body or nil
  local body_lines = {} ---@type string[]
  if body then
    local mode = body.mode
    if mode == 'raw' and type(body.raw) == 'string' and body.raw ~= '' then
      local lang = type(body.options) == 'table' and type(body.options.raw) == 'table' and body.options.raw.language or nil
      if not has_ct then
        if lang == 'json' then
          headers[#headers + 1] = { name = 'Content-Type', value = 'application/json' }
        elseif lang == 'xml' then
          headers[#headers + 1] = { name = 'Content-Type', value = 'application/xml' }
        end
      end
      body_lines = vim.split(body.raw:gsub('\r\n', '\n'), '\n', { plain = true })
    elseif mode == 'urlencoded' and type(body.urlencoded) == 'table' then
      if not has_ct then headers[#headers + 1] = { name = 'Content-Type', value = 'application/x-www-form-urlencoded' } end
      local parts = {} ---@type string[]
      for _, f in ipairs(body.urlencoded) do
        if type(f) == 'table' and not f.disabled and f.key then parts[#parts + 1] = url_encode(f.key) .. '=' .. url_encode(tostring(f.value or '')) end
      end
      if #parts > 0 then body_lines = { table.concat(parts, '&') } end
    elseif mode == 'formdata' and type(body.formdata) == 'table' then
      local boundary = 'WebAppBoundary'
      if not has_ct then headers[#headers + 1] = { name = 'Content-Type', value = 'multipart/form-data; boundary=' .. boundary } end
      for _, f in ipairs(body.formdata) do
        if type(f) == 'table' and not f.disabled and f.key then
          body_lines[#body_lines + 1] = '--' .. boundary
          if f.type == 'file' then
            local src = tostring(f.src or 'file.bin')
            local fname = vim.fs.basename(src)
            body_lines[#body_lines + 1] = string.format('Content-Disposition: form-data; name="%s"; filename="%s"', tostring(f.key), fname)
            body_lines[#body_lines + 1] = ''
            body_lines[#body_lines + 1] = '< ' .. src
          else
            body_lines[#body_lines + 1] = string.format('Content-Disposition: form-data; name="%s"', tostring(f.key))
            body_lines[#body_lines + 1] = ''
            body_lines[#body_lines + 1] = tostring(f.value or '')
          end
        end
      end
      if #body_lines > 0 then body_lines[#body_lines + 1] = '--' .. boundary .. '--' end
    elseif mode == 'graphql' and type(body.graphql) == 'table' then
      method = 'GRAPHQL'
      local query = tostring(body.graphql.query or '')
      for _, gl in ipairs(vim.split(query:gsub('\r\n', '\n'), '\n', { plain = true })) do
        body_lines[#body_lines + 1] = gl
      end
      local vars = body.graphql.variables
      if type(vars) == 'string' and vim.trim(vars) ~= '' then
        body_lines[#body_lines + 1] = ''
        for _, vl in ipairs(vim.split(vars:gsub('\r\n', '\n'), '\n', { plain = true })) do
          body_lines[#body_lines + 1] = vl
        end
      elseif type(vars) == 'table' and next(vars) ~= nil then
        body_lines[#body_lines + 1] = ''
        body_lines[#body_lines + 1] = vim.json.encode(vars)
      end
    elseif mode == 'file' and type(body.file) == 'table' and body.file.src then
      body_lines = { '< ' .. tostring(body.file.src) }
    end
  end

  if method == 'GRAPHQL' then
    lines[#lines + 1] = string.format('GRAPHQL %s', url)
  else
    lines[#lines + 1] = string.format('%s %s HTTP/1.1', method, url)
  end

  for _, h in ipairs(headers) do
    lines[#lines + 1] = string.format('%s: %s', h.name, h.value)
  end

  if #body_lines > 0 then
    lines[#lines + 1] = ''
    for _, bl in ipairs(body_lines) do
      lines[#lines + 1] = bl
    end
  end
  lines[#lines + 1] = ''
end

---@param items table[]
---@param lines string[]
---@param prefix string
---@param inherited_auth? table
local function walk_postman_items(items, lines, prefix, inherited_auth)
  for _, item in ipairs(items) do
    if type(item) == 'table' then
      local name = tostring(item.name or 'Request')
      local full_name = prefix ~= '' and (prefix .. ' / ' .. name) or name
      local auth = item.auth or inherited_auth
      if type(item.item) == 'table' then
        walk_postman_items(item.item, lines, full_name, auth)
      elseif type(item.request) == 'table' then
        emit_postman_request(lines, full_name, item.request, auth)
      end
    end
  end
end

---Convert a Postman Collection v2.0/v2.1 JSON string or table into formatted `.http` lines.
---@param input string|table
---@return string[]? lines
---@return string? err
function M.from_postman(input)
  local col = input
  if type(input) == 'string' then
    local ok, dec = pcall(vim.json.decode, input)
    if not ok or type(dec) ~= 'table' then return nil, 'Invalid Postman JSON: ' .. tostring(dec) end
    col = dec
  end
  if type(col) ~= 'table' or type(col.item) ~= 'table' then return nil, 'Not a valid Postman Collection v2.x (`item` array missing)' end

  local lines = {} ---@type string[]
  if type(col.info) == 'table' and col.info.name then lines[#lines + 1] = '# Imported Postman Collection: ' .. tostring(col.info.name) end

  if type(col.variable) == 'table' and #col.variable > 0 then
    for _, v in ipairs(col.variable) do
      if type(v) == 'table' and not v.disabled and v.key and v.key ~= '' then lines[#lines + 1] = string.format('@%s = %s', tostring(v.key), tostring(v.value or '')) end
    end
    lines[#lines + 1] = ''
  end

  walk_postman_items(col.item, lines, '', col.auth)
  return formatter.format(lines), nil
end

---Convert a Postman Environment JSON string or table into IntelliJ `http-client.env.json` structure.
---@param input string|table
---@return table? env_tbl
---@return string? err
function M.from_postman_env(input)
  local doc = input
  if type(input) == 'string' then
    local ok, dec = pcall(vim.json.decode, input)
    if not ok or type(dec) ~= 'table' then return nil, 'Invalid Postman environment JSON' end
    doc = dec
  end
  if type(doc) ~= 'table' or type(doc.values) ~= 'table' then return nil, 'Not a valid Postman Environment (`values` array missing)' end

  local env_name = (type(doc.name) == 'string' and doc.name ~= '') and doc.name or 'default'
  local vars = {} ---@type table<string, string>
  for _, v in ipairs(doc.values) do
    if type(v) == 'table' and v.enabled ~= false and v.key and v.key ~= '' then vars[tostring(v.key)] = tostring(v.value or '') end
  end
  return { [env_name] = vars }, nil
end

---@param spec table
---@param ref string
---@return table?
local function resolve_ref(spec, ref)
  if type(ref) ~= 'string' or not vim.startswith(ref, '#/') then return nil end
  local cur = spec
  for part in ref:sub(3):gmatch('[^/]+') do
    local unescaped = part:gsub('~1', '/'):gsub('~0', '~')
    if type(cur) ~= 'table' then return nil end
    cur = cur[unescaped]
  end
  return type(cur) == 'table' and cur or nil
end

---@param spec table
---@param schema? table
---@param depth? integer
---@param visited? table<string, boolean>
---@return any
local function sample_from_schema(spec, schema, depth, visited)
  depth = depth or 0
  visited = visited or {}
  if type(schema) ~= 'table' or depth > 6 then return vim.NIL end

  if type(schema['$ref']) == 'string' then
    local ref = schema['$ref']
    if visited[ref] then return {} end
    local target = resolve_ref(spec, ref)
    if not target then return {} end
    visited[ref] = true
    local res = sample_from_schema(spec, target, depth + 1, visited)
    visited[ref] = nil
    return res
  end

  if schema.example ~= nil then return schema.example end
  if schema.default ~= nil then return schema.default end

  if type(schema.allOf) == 'table' then
    local merged = {} ---@type table<string, any>
    for _, sub in ipairs(schema.allOf) do
      local sv = sample_from_schema(spec, sub, depth + 1, visited)
      if type(sv) == 'table' then
        for k, v in pairs(sv) do
          merged[k] = v
        end
      end
    end
    return merged
  end

  if type(schema.oneOf) == 'table' and schema.oneOf[1] then return sample_from_schema(spec, schema.oneOf[1], depth + 1, visited) end
  if type(schema.anyOf) == 'table' and schema.anyOf[1] then return sample_from_schema(spec, schema.anyOf[1], depth + 1, visited) end

  local t = schema.type
  if type(t) == 'table' then t = t[1] end
  if not t and type(schema.properties) == 'table' then t = 'object' end

  if t == 'object' then
    local obj = {} ---@type table<string, any>
    if type(schema.properties) == 'table' then
      local pkeys = vim.tbl_keys(schema.properties)
      table.sort(pkeys)
      for _, pk in ipairs(pkeys) do
        obj[pk] = sample_from_schema(spec, schema.properties[pk], depth + 1, visited)
      end
    end
    return obj
  elseif t == 'array' then
    if type(schema.items) == 'table' then return { sample_from_schema(spec, schema.items, depth + 1, visited) } end
    return {}
  elseif t == 'integer' then
    return 0
  elseif t == 'number' then
    return 0.0
  elseif t == 'boolean' then
    return true
  elseif t == 'string' then
    if type(schema.enum) == 'table' and schema.enum[1] ~= nil then return schema.enum[1] end
    if schema.format == 'uuid' then return '00000000-0000-4000-8000-000000000000' end
    if schema.format == 'email' then return 'user@example.com' end
    if schema.format == 'date-time' then return '2026-01-01T00:00:00Z' end
    if schema.format == 'date' then return '2026-01-01' end
    return 'string'
  end

  return 'value'
end

---@param spec table
---@return string
local function extract_openapi_base_url(spec)
  if type(spec.servers) == 'table' and type(spec.servers[1]) == 'table' and type(spec.servers[1].url) == 'string' then
    local url = spec.servers[1].url
    local vars = spec.servers[1].variables
    if type(vars) == 'table' then
      url = url:gsub('{([^}]+)}', function(name)
        local v = vars[name]
        if type(v) == 'table' and v.default ~= nil then return tostring(v.default) end
        return '{{' .. name .. '}}'
      end)
    end
    return (url:gsub('/+$', ''))
  end

  if type(spec.host) == 'string' and spec.host ~= '' then
    local scheme = (type(spec.schemes) == 'table' and spec.schemes[1]) or 'https'
    local base_path = type(spec.basePath) == 'string' and spec.basePath or ''
    return (string.format('%s://%s%s', scheme, spec.host, base_path):gsub('/+$', ''))
  end

  return 'https://api.example.com'
end

---Convert a decoded OpenAPI 3.x / Swagger 2.0 table (or JSON string) into formatted `.http` lines.
---@param input string|table
---@return string[]? lines
---@return string? err
function M.from_openapi(input)
  local spec = input
  if type(input) == 'string' then
    local ok, dec = pcall(vim.json.decode, input)
    if not ok or type(dec) ~= 'table' then return nil, 'Invalid OpenAPI JSON' end
    spec = dec
  end
  if type(spec) ~= 'table' or type(spec.paths) ~= 'table' then return nil, 'Not a valid OpenAPI/Swagger specification (`paths` missing)' end

  local lines = {} ---@type string[]
  local title = type(spec.info) == 'table' and spec.info.title or 'OpenAPI Specification'
  local version = type(spec.info) == 'table' and spec.info.version or ''
  lines[#lines + 1] = string.format('# Imported OpenAPI: %s %s', tostring(title), tostring(version))
  lines[#lines + 1] = '@baseUrl = ' .. extract_openapi_base_url(spec)

  -- Detect security schemes
  local sec_schemes = (type(spec.components) == 'table' and spec.components.securitySchemes) or spec.securityDefinitions
  local default_auth_header = nil ---@type { name: string, value: string }?
  if type(sec_schemes) == 'table' then
    local need_token = false
    local api_key_def = nil ---@type { name: string, in_loc: string }?
    for _, sc in pairs(sec_schemes) do
      if type(sc) == 'table' then
        if sc.type == 'http' or sc.type == 'oauth2' or sc.type == 'openIdConnect' then
          need_token = true
        elseif sc.type == 'apiKey' and sc.name then
          api_key_def = { name = tostring(sc.name), in_loc = tostring(sc['in'] or 'header') }
        end
      end
    end
    if need_token then
      lines[#lines + 1] = '@token = replace-with-token'
      default_auth_header = { name = 'Authorization', value = 'Bearer {{token}}' }
    elseif api_key_def and api_key_def.in_loc == 'header' then
      lines[#lines + 1] = '@apiKey = replace-with-api-key'
      default_auth_header = { name = api_key_def.name, value = '{{apiKey}}' }
    end
  end
  lines[#lines + 1] = ''

  local method_order = { 'get', 'post', 'put', 'patch', 'delete', 'head', 'options' }
  local path_keys = vim.tbl_keys(spec.paths)
  table.sort(path_keys)

  for _, raw_path in ipairs(path_keys) do
    local path_item = spec.paths[raw_path]
    if type(path_item) == 'table' then
      local path_params = type(path_item.parameters) == 'table' and path_item.parameters or {}
      for _, m in ipairs(method_order) do
        local op = path_item[m]
        if type(op) == 'table' then
          local tag = (type(op.tags) == 'table' and op.tags[1]) and ('[' .. tostring(op.tags[1]) .. '] ') or ''
          local summary = op.summary or op.operationId or (m:upper() .. ' ' .. raw_path)
          lines[#lines + 1] = '### ' .. tag .. tostring(summary)
          if op.operationId and tostring(op.operationId) ~= '' then lines[#lines + 1] = '# @name ' .. tostring(op.operationId):gsub('[^%w_%.%-]', '_') end

          local merged_params = {} ---@type table<string, table>
          for _, p in ipairs(path_params) do
            if type(p) == 'table' and p.name then merged_params[tostring(p.name) .. ':' .. tostring(p['in'] or '')] = p end
          end
          if type(op.parameters) == 'table' then
            for _, p in ipairs(op.parameters) do
              local rp = type(p) == 'table' and (p['$ref'] and resolve_ref(spec, p['$ref']) or p) or nil
              if type(rp) == 'table' and rp.name then merged_params[tostring(rp.name) .. ':' .. tostring(rp['in'] or '')] = rp end
            end
          end

          local http_path = (raw_path:gsub('{([^}]+)}', '{{%1}}'))
          local query_parts = {} ---@type string[]
          local hdrs = {} ---@type { name: string, value: string }[]
          local body_sample = nil ---@type any
          local body_ct = 'application/json'

          local pkeys = vim.tbl_keys(merged_params)
          table.sort(pkeys)
          for _, pk in ipairs(pkeys) do
            local p = merged_params[pk]
            local loc = p['in']
            local pname = tostring(p.name)
            if loc == 'query' then
              local sval = sample_from_schema(spec, p.schema or p)
              local vstr = (type(sval) == 'string' or type(sval) == 'number' or type(sval) == 'boolean') and tostring(sval) or ('{{' .. pname .. '}}')
              query_parts[#query_parts + 1] = pname .. '=' .. vstr
            elseif loc == 'header' then
              local sval = sample_from_schema(spec, p.schema or p)
              local vstr = (type(sval) == 'string' or type(sval) == 'number' or type(sval) == 'boolean') and tostring(sval) or ('{{' .. pname .. '}}')
              hdrs[#hdrs + 1] = { name = pname, value = vstr }
            elseif loc == 'body' and type(p.schema) == 'table' then
              body_sample = sample_from_schema(spec, p.schema)
            end
          end

          if type(op.requestBody) == 'table' and type(op.requestBody.content) == 'table' then
            local content = op.requestBody.content
            local chosen_ct = content['application/json'] and 'application/json' or nil
            if not chosen_ct then
              for ct_k in pairs(content) do
                chosen_ct = ct_k
                break
              end
            end
            if chosen_ct and type(content[chosen_ct]) == 'table' then
              body_ct = chosen_ct
              if content[chosen_ct].example ~= nil then
                body_sample = content[chosen_ct].example
              elseif type(content[chosen_ct].schema) == 'table' then
                body_sample = sample_from_schema(spec, content[chosen_ct].schema)
              end
            end
          end

          local url = '{{baseUrl}}' .. (vim.startswith(http_path, '/') and http_path or ('/' .. http_path))
          if #query_parts > 0 then url = url .. '?' .. table.concat(query_parts, '&') end
          lines[#lines + 1] = string.format('%s %s HTTP/1.1', m:upper(), url)

          local need_sec = (type(op.security) == 'table' and #op.security > 0) or (op.security == nil and type(spec.security) == 'table' and #spec.security > 0)
          if need_sec and default_auth_header then lines[#lines + 1] = string.format('%s: %s', default_auth_header.name, default_auth_header.value) end
          lines[#lines + 1] = 'Accept: application/json'
          for _, h in ipairs(hdrs) do
            lines[#lines + 1] = string.format('%s: %s', h.name, h.value)
          end

          if body_sample ~= nil and body_sample ~= vim.NIL then
            lines[#lines + 1] = 'Content-Type: ' .. body_ct
            lines[#lines + 1] = ''
            if type(body_sample) == 'table' then
              lines[#lines + 1] = vim.json.encode(body_sample)
            else
              lines[#lines + 1] = tostring(body_sample)
            end
          end
          lines[#lines + 1] = ''
        end
      end
    end
  end

  return formatter.format(lines), nil
end

---@param path string
---@return table? decoded
---@return string? err
function M.load_spec_file(path)
  local abs = vim.fs.normalize(path)
  if vim.fn.filereadable(abs) ~= 1 then return nil, 'File not found: ' .. abs end

  local lower = abs:lower()
  if lower:match('%.ya?ml$') then
    local out = nil
    if vim.fn.executable('yq') == 1 then
      out = vim.system({ 'yq', '-o=json', abs }, { text = true }):wait(5000)
    elseif vim.fn.executable('python3') == 1 then
      out = vim.system({ 'python3', '-c', 'import yaml, json, sys; print(json.dumps(yaml.safe_load(open(sys.argv[1]))))', abs }, { text = true }):wait(5000)
    else
      return nil, 'YAML spec requires `yq` or `python3` with PyYAML installed'
    end
    if not out or out.code ~= 0 then return nil, 'Failed to parse YAML spec: ' .. vim.trim(out and out.stderr or '') end
    local ok, dec = pcall(vim.json.decode, out.stdout or '')
    if not ok or type(dec) ~= 'table' then return nil, 'Invalid JSON after YAML conversion' end
    return dec, nil
  end

  local raw = table.concat(vim.fn.readfile(abs), '\n')
  local ok, dec = pcall(vim.json.decode, raw)
  if not ok or type(dec) ~= 'table' then return nil, 'Invalid JSON file: ' .. tostring(dec) end
  return dec, nil
end

---@param lines string[]
---@param suggested_name string
local function open_generated_buffer(lines, suggested_name)
  vim.cmd('enew')
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.bo[bufnr].filetype = 'http'
  pcall(vim.api.nvim_buf_set_name, bufnr, suggested_name)
end

---@param path? string
function M.import_postman_interactive(path)
  local function do_import(chosen)
    if not chosen or vim.trim(chosen) == '' then return end
    local dec, err = M.load_spec_file(chosen)
    if not dec then
      vim.notify('Postman import failed: ' .. tostring(err), vim.log.levels.ERROR)
      return
    end
    local lines, conv_err = M.from_postman(dec)
    if not lines then
      vim.notify('Postman conversion failed: ' .. tostring(conv_err), vim.log.levels.ERROR)
      return
    end
    open_generated_buffer(lines, vim.fn.fnamemodify(chosen, ':r') .. '.http')
    vim.notify('Imported Postman collection into new .http buffer', vim.log.levels.INFO)
  end

  if path and vim.trim(path) ~= '' then
    do_import(path)
  else
    vim.ui.input({ prompt = 'Postman collection JSON path: ', completion = 'file' }, do_import)
  end
end

---@param path? string
function M.import_openapi_interactive(path)
  local function do_import(chosen)
    if not chosen or vim.trim(chosen) == '' then return end
    local dec, err = M.load_spec_file(chosen)
    if not dec then
      vim.notify('OpenAPI import failed: ' .. tostring(err), vim.log.levels.ERROR)
      return
    end
    local lines, conv_err = M.from_openapi(dec)
    if not lines then
      vim.notify('OpenAPI conversion failed: ' .. tostring(conv_err), vim.log.levels.ERROR)
      return
    end
    open_generated_buffer(lines, vim.fn.fnamemodify(chosen, ':r') .. '.http')
    vim.notify('Imported OpenAPI spec into new .http buffer', vim.log.levels.INFO)
  end

  if path and vim.trim(path) ~= '' then
    do_import(path)
  else
    vim.ui.input({ prompt = 'OpenAPI / Swagger (.json/.yaml) path: ', completion = 'file' }, do_import)
  end
end

return M
