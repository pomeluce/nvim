local env = require('extensions.http.env')

---@class HttpOAuth2.TokenEntry
---@field access_token? string
---@field id_token? string
---@field refresh_token? string
---@field expires_at? integer

local M = {}

local B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'

---@param bytes string
---@return string
local function base64_encode(bytes)
  local out = {} ---@type string[]
  local len = #bytes
  for i = 1, len, 3 do
    local b1 = bytes:byte(i) or 0
    local b2 = bytes:byte(i + 1)
    local b3 = bytes:byte(i + 2)
    local n = b1 * 65536 + (b2 or 0) * 256 + (b3 or 0)
    local c1 = math.floor(n / 262144) % 64 + 1
    local c2 = math.floor(n / 4096) % 64 + 1
    local c3 = math.floor(n / 64) % 64 + 1
    local c4 = n % 64 + 1
    out[#out + 1] = B64:sub(c1, c1)
    out[#out + 1] = B64:sub(c2, c2)
    out[#out + 1] = b2 and B64:sub(c3, c3) or '='
    out[#out + 1] = b3 and B64:sub(c4, c4) or '='
  end
  return table.concat(out)
end

---@param bytes string
---@return string
local function base64url_encode(bytes)
  local b64 = base64_encode(bytes)
  return (b64:gsub('%+', '-'):gsub('/', '_'):gsub('=+$', ''))
end

---@param hex string
---@return string
local function hex_to_bytes(hex)
  return (hex:gsub('%x%x', function(cc) return string.char(tonumber(cc, 16) or 0) end))
end

---@param s string
---@return string
local function url_encode(s)
  return (tostring(s):gsub('[^%w%-_%.~]', function(c) return string.format('%%%02X', c:byte()) end))
end

---@param s string
---@return string
local function url_decode(s)
  s = s:gsub('%+', ' ')
  return (s:gsub('%%(%x%x)', function(h) return string.char(tonumber(h, 16) or 0) end))
end

---@param params table<string, string>
---@return string
local function encode_form(params)
  local keys = vim.tbl_keys(params)
  table.sort(keys)
  local parts = {} ---@type string[]
  for _, k in ipairs(keys) do
    local v = params[k]
    if v ~= nil and v ~= '' then parts[#parts + 1] = url_encode(k) .. '=' .. url_encode(tostring(v)) end
  end
  return table.concat(parts, '&')
end

---@return string
local function cache_file_path()
  local dir = vim.fn.stdpath('state') .. '/http_client'
  if vim.fn.isdirectory(dir) ~= 1 then vim.fn.mkdir(dir, 'p') end
  return dir .. '/oauth_tokens.json'
end

---@return table<string, HttpOAuth2.TokenEntry>
local function load_cache()
  local path = cache_file_path()
  if vim.fn.filereadable(path) ~= 1 then return {} end
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or type(lines) ~= 'table' then return {} end
  local ok_dec, decoded = pcall(vim.json.decode, table.concat(lines, '\n'))
  if ok_dec and type(decoded) == 'table' then return decoded end
  return {}
end

---@param tbl table<string, HttpOAuth2.TokenEntry>
local function save_cache(tbl)
  local path = cache_file_path()
  local ok, encoded = pcall(vim.json.encode, tbl)
  if not ok then return end
  pcall(vim.fn.writefile, { encoded }, path)
end

---@param bufnr? integer
---@param config_id string
---@return string
local function make_cache_key(bufnr, config_id)
  local _, root = env.get_paths(bufnr)
  local active = env.get_active_env(bufnr) or 'default'
  return root .. '::' .. active .. '::' .. config_id
end

---@param cfg table
---@param key string
---@return any
local function get_field(cfg, key)
  if cfg[key] ~= nil then return cfg[key] end
  local norm = key:gsub('[%s_%-]', ''):lower()
  for k, v in pairs(cfg) do
    if type(k) == 'string' and k:gsub('[%s_%-]', ''):lower() == norm then return v end
  end
  return nil
end

---@param raw_grant any
---@return string
local function normalize_grant_type(raw_grant)
  local s = tostring(raw_grant or 'client_credentials'):gsub('[%s_%-]', ''):lower()
  if s == 'clientcredentials' then return 'client_credentials' end
  if s == 'authorizationcode' then return 'authorization_code' end
  if s == 'password' then return 'password' end
  if s == 'refreshtoken' then return 'refresh_token' end
  return tostring(raw_grant or 'client_credentials')
end

---@return string verifier
---@return string challenge
local function make_pkce()
  local hr = vim.uv and vim.uv.hrtime and vim.uv.hrtime() or os.time()
  math.randomseed(os.time() + math.floor(hr % 1000000))
  local chars = {} ---@type string[]
  local alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~'
  for i = 1, 64 do
    local idx = math.random(1, #alphabet)
    chars[i] = alphabet:sub(idx, idx)
  end
  local verifier = table.concat(chars)
  local sha_hex = vim.fn.sha256(verifier)
  local challenge = base64url_encode(hex_to_bytes(sha_hex))
  return verifier, challenge
end

---@param token_url string
---@param cfg table
---@param form_params table<string, string>
---@param done fun(ok: boolean, entry?: HttpOAuth2.TokenEntry, err?: string)
local function post_token_request(token_url, cfg, form_params, done)
  local custom = get_field(cfg, 'Custom Request Parameters')
  if type(custom) == 'table' then
    for k, v in pairs(custom) do
      if type(k) == 'string' and v ~= nil and form_params[k] == nil then form_params[k] = tostring(v) end
    end
  end

  local client_id = get_field(cfg, 'Client ID')
  local client_secret = get_field(cfg, 'Client Secret')
  local creds_mode = tostring(get_field(cfg, 'Client Credentials') or 'in body'):lower()
  local use_basic = creds_mode:find('basic', 1, true) ~= nil

  local argv = {
    'curl',
    '-sS',
    '-X',
    'POST',
    '-H',
    'Accept: application/json',
    '-H',
    'Content-Type: application/x-www-form-urlencoded',
  }

  if use_basic and client_id then
    argv[#argv + 1] = '-u'
    argv[#argv + 1] = tostring(client_id) .. ':' .. tostring(client_secret or '')
  else
    if client_id and form_params.client_id == nil then form_params.client_id = tostring(client_id) end
    if client_secret and form_params.client_secret == nil then form_params.client_secret = tostring(client_secret) end
  end

  local scope = get_field(cfg, 'Scope')
  if scope and scope ~= '' and form_params.scope == nil then form_params.scope = tostring(scope) end

  argv[#argv + 1] = '--data'
  argv[#argv + 1] = encode_form(form_params)
  argv[#argv + 1] = token_url

  vim.system(argv, { text = true, timeout = 15000 }, function(out)
    vim.schedule(function()
      if out.code ~= 0 then
        done(false, nil, 'OAuth2 token request failed (cURL ' .. tostring(out.code) .. '): ' .. vim.trim(out.stderr or ''))
        return
      end
      local ok_dec, decoded = pcall(vim.json.decode, out.stdout or '')
      if not ok_dec or type(decoded) ~= 'table' then
        done(false, nil, 'Invalid JSON from OAuth2 token endpoint: ' .. vim.trim(out.stdout or ''))
        return
      end
      if decoded.error then
        done(false, nil, 'OAuth2 error: ' .. tostring(decoded.error) .. (decoded.error_description and (' — ' .. tostring(decoded.error_description)) or ''))
        return
      end

      local expires_in = tonumber(decoded.expires_in)
      ---@type HttpOAuth2.TokenEntry
      local entry = {
        access_token = decoded.access_token,
        id_token = decoded.id_token,
        refresh_token = decoded.refresh_token or form_params.refresh_token,
        expires_at = expires_in and (os.time() + math.floor(expires_in)) or nil,
      }
      done(true, entry, nil)
    end)
  end)
end

---@param cfg table
---@param token_url string
---@param done fun(ok: boolean, entry?: HttpOAuth2.TokenEntry, err?: string)
local function run_authorization_code_flow(cfg, token_url, done)
  local auth_url = get_field(cfg, 'Auth URL')
  if not auth_url or auth_url == '' then
    done(false, nil, 'OAuth2 Authorization Code flow requires `Auth URL` in Security.Auth config')
    return
  end

  local redirect_url = tostring(get_field(cfg, 'Redirect URL') or 'http://127.0.0.1:8765/callback')
  local host, port_str, path = redirect_url:match('^https?://([^:/]+):?(%d*)(/.*)$')
  if not host then
    host = '127.0.0.1'
    port_str = '8765'
    path = '/callback'
  end
  local port = tonumber(port_str) or 8765
  local listen_host = (host == 'localhost') and '127.0.0.1' or host

  local state_nonce = tostring(math.random(100000, 999999)) .. tostring(os.time())
  local client_id = tostring(get_field(cfg, 'Client ID') or '')
  local query = {
    response_type = 'code',
    client_id = client_id,
    redirect_uri = redirect_url,
    state = state_nonce,
  }
  local scope = get_field(cfg, 'Scope')
  if scope and scope ~= '' then query.scope = tostring(scope) end

  local use_pkce = get_field(cfg, 'PKCE') ~= nil and get_field(cfg, 'PKCE') ~= false
  local pkce_verifier = nil ---@type string?
  if use_pkce then
    local challenge
    pkce_verifier, challenge = make_pkce()
    query.code_challenge = challenge
    query.code_challenge_method = 'S256'
  end

  local server = vim.uv.new_tcp()
  if not server then
    done(false, nil, 'Failed to create TCP loopback server for OAuth2 callback')
    return
  end

  local finished = false
  local timeout_timer = vim.uv.new_timer()

  local function cleanup()
    if timeout_timer then
      pcall(function()
        timeout_timer:stop()
        timeout_timer:close()
      end)
      timeout_timer = nil
    end
    pcall(function() server:close() end)
  end

  local ok_bind, bind_err = server:bind(listen_host, port)
  if not ok_bind then
    cleanup()
    done(false, nil, 'OAuth2 callback bind failed on ' .. listen_host .. ':' .. tostring(port) .. ' (' .. tostring(bind_err) .. ')')
    return
  end

  server:listen(16, function(listen_err)
    if listen_err or finished then return end
    local client = vim.uv.new_tcp()
    if not client then return end
    server:accept(client)
    local buf = ''
    client:read_start(function(rerr, chunk)
      if rerr or not chunk then
        pcall(function() client:close() end)
        return
      end
      buf = buf .. chunk
      if buf:find('\r\n\r\n', 1, true) or buf:find('\n\n', 1, true) then
        local req_path = buf:match('^GET%s+(%S+)%s+HTTP/') or ''
        local qs = req_path:match('%?(.*)$') or ''
        local params = {} ---@type table<string, string>
        for pair in qs:gmatch('[^&]+') do
          local k, v = pair:match('^([^=]+)=?(.*)$')
          if k then params[url_decode(k)] = url_decode(v) end
        end

        local code = params.code
        local body_html = code and '<html><body><h2>OAuth2 Login Complete</h2><p>You may close this tab and return to Neovim.</p></body></html>'
          or '<html><body><h2>OAuth2 Login Failed</h2><p>Missing authorization code.</p></body></html>'
        local resp = string.format(
          'HTTP/1.1 %s\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s',
          code and '200 OK' or '400 Bad Request',
          #body_html,
          body_html
        )
        client:write(resp, function()
          pcall(function() client:close() end)
        end)

        if (req_path:sub(1, #path) == path or path == '/') and not finished then
          finished = true
          vim.schedule(function()
            cleanup()
            if not code or code == '' then
              done(false, nil, 'OAuth2 callback did not include authorization code')
              return
            end
            if params.state and params.state ~= state_nonce then
              done(false, nil, 'OAuth2 callback state mismatch')
              return
            end
            local form = {
              grant_type = 'authorization_code',
              code = code,
              redirect_uri = redirect_url,
            }
            if pkce_verifier then form.code_verifier = pkce_verifier end
            post_token_request(token_url, cfg, form, done)
          end)
        end
      end
    end)
  end)

  if timeout_timer then
    timeout_timer:start(120000, 0, function()
      if not finished then
        finished = true
        vim.schedule(function()
          cleanup()
          done(false, nil, 'Timed out waiting for OAuth2 browser callback (120s)')
        end)
      end
    end)
  end

  local sep = auth_url:find('?', 1, true) and '&' or '?'
  local full_auth_url = auth_url .. sep .. encode_form(query)
  vim.notify('OAuth2 browser login required: ' .. full_auth_url, vim.log.levels.INFO)
  if vim.ui.open then pcall(vim.ui.open, full_auth_url) end
end

---@param bufnr? integer
---@param config_id string
---@param kind 'token'|'idToken'
---@param done fun(ok: boolean, token?: string, err?: string)
function M.acquire_token(bufnr, config_id, kind, done)
  local cfg = env.get_auth_config(bufnr, config_id)
  if not cfg then
    done(false, nil, string.format('OAuth2 config `%s` not found under Security.Auth', config_id))
    return
  end

  local cache = load_cache()
  local ckey = make_cache_key(bufnr, config_id)
  local cached = cache[ckey]
  if cached then
    local val = (kind == 'idToken') and cached.id_token or cached.access_token
    if val and val ~= '' and (not cached.expires_at or cached.expires_at > os.time() + 30) then
      done(true, val, nil)
      return
    end
  end

  local token_url = get_field(cfg, 'Token URL')
  if not token_url or token_url == '' then
    done(false, nil, string.format('OAuth2 config `%s` is missing `Token URL`', config_id))
    return
  end

  local function finish_entry(ok, entry, err)
    if not ok or not entry then
      done(false, nil, err)
      return
    end
    local cur_cache = load_cache()
    cur_cache[ckey] = entry
    save_cache(cur_cache)
    local tok = (kind == 'idToken') and entry.id_token or entry.access_token
    if not tok or tok == '' then
      done(false, nil, string.format('OAuth2 response did not contain `%s`', kind == 'idToken' and 'id_token' or 'access_token'))
      return
    end
    done(true, tok, nil)
  end

  -- Attempt refresh_token grant if cached entry expired and refresh_token is available
  if cached and cached.refresh_token and cached.refresh_token ~= '' then
    post_token_request(token_url, cfg, {
      grant_type = 'refresh_token',
      refresh_token = cached.refresh_token,
    }, function(ok_ref, ref_entry)
      if ok_ref and ref_entry then
        finish_entry(true, ref_entry, nil)
        return
      end
      -- Fallback to primary grant flow if refresh failed
      local grant = normalize_grant_type(get_field(cfg, 'Grant Type'))
      if grant == 'client_credentials' then
        post_token_request(token_url, cfg, { grant_type = 'client_credentials' }, finish_entry)
      elseif grant == 'password' then
        post_token_request(token_url, cfg, {
          grant_type = 'password',
          username = tostring(get_field(cfg, 'Username') or ''),
          password = tostring(get_field(cfg, 'Password') or ''),
        }, finish_entry)
      elseif grant == 'authorization_code' then
        run_authorization_code_flow(cfg, token_url, finish_entry)
      else
        finish_entry(false, nil, 'Refresh token grant failed and no fallback grant matched')
      end
    end)
    return
  end

  local grant = normalize_grant_type(get_field(cfg, 'Grant Type'))
  if grant == 'client_credentials' then
    post_token_request(token_url, cfg, { grant_type = 'client_credentials' }, finish_entry)
  elseif grant == 'password' then
    post_token_request(token_url, cfg, {
      grant_type = 'password',
      username = tostring(get_field(cfg, 'Username') or ''),
      password = tostring(get_field(cfg, 'Password') or ''),
    }, finish_entry)
  elseif grant == 'refresh_token' then
    local rt = get_field(cfg, 'Refresh Token')
    if not rt or rt == '' then
      done(false, nil, 'OAuth2 Refresh Token grant requires `Refresh Token` in config')
      return
    end
    post_token_request(token_url, cfg, { grant_type = 'refresh_token', refresh_token = tostring(rt) }, finish_entry)
  elseif grant == 'authorization_code' then
    run_authorization_code_flow(cfg, token_url, finish_entry)
  else
    done(false, nil, 'Unsupported OAuth2 Grant Type: ' .. tostring(get_field(cfg, 'Grant Type')))
  end
end

---@param sec HttpParser.Section
---@return { expr: string, kind: 'token'|'idToken', id: string }[]
function M.find_auth_refs(sec)
  local req = sec.request
  if not req then return {} end

  local texts = { req.url } ---@type string[]
  for _, ul in ipairs(req.url_lines) do
    texts[#texts + 1] = ul.text
  end
  for _, h in ipairs(req.headers) do
    texts[#texts + 1] = h.value
  end
  if req.body and req.body.lines then
    for _, l in ipairs(req.body.lines) do
      texts[#texts + 1] = l
    end
  end

  local seen = {} ---@type table<string, boolean>
  local refs = {} ---@type { expr: string, kind: 'token'|'idToken', id: string }[]
  for _, line in ipairs(texts) do
    for inner in line:gmatch('{{(.-)}}') do
      local trimmed = vim.trim(inner)
      local fn_kind, arg = trimmed:match('^%$auth%.([%w]+)%s*%((.-)%)$')
      if (fn_kind == 'token' or fn_kind == 'idToken') and arg then
        local id = vim.trim(arg)
        local q = id:sub(1, 1)
        if (q == '"' or q == "'") and id:sub(-1) == q and #id >= 2 then id = id:sub(2, -2) end
        if id ~= '' and not seen[trimmed] then
          seen[trimmed] = true
          refs[#refs + 1] = { expr = trimmed, kind = fn_kind, id = id }
        end
      end
    end
  end
  return refs
end

---@param _ HttpParser.Document
---@param sec HttpParser.Section
---@param bufnr integer
---@param done fun(ok: boolean, tokens: table<string, string>, err?: string)
function M.resolve_section_tokens(_, sec, bufnr, done)
  local refs = M.find_auth_refs(sec)
  if #refs == 0 then
    done(true, {}, nil)
    return
  end

  local tokens = {} ---@type table<string, string>
  local idx = 1
  local function step()
    if idx > #refs then
      done(true, tokens, nil)
      return
    end
    local ref = refs[idx]
    idx = idx + 1
    M.acquire_token(bufnr, ref.id, ref.kind, function(ok, tok, err)
      if not ok or not tok then
        done(false, {}, err or ('Failed to acquire OAuth2 token for ' .. ref.id))
        return
      end
      tokens[ref.expr] = tok
      step()
    end)
  end
  step()
end

---@param bufnr? integer
---@return integer cleared
function M.clear_cache(bufnr)
  if not bufnr then
    local cache = load_cache()
    local count = vim.tbl_count(cache)
    pcall(os.remove, cache_file_path())
    return count
  end

  local _, root = env.get_paths(bufnr)
  local prefix = root .. '::'
  local cache = load_cache()
  local cleared = 0
  for k in pairs(cache) do
    if vim.startswith(k, prefix) then
      cache[k] = nil
      cleared = cleared + 1
    end
  end
  save_cache(cache)
  return cleared
end

return M
