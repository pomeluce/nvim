---@class HttpSpec.MethodInfo
---@field name string
---@field doc string

---@class HttpSpec.HeaderInfo
---@field name string
---@field doc string
---@field values? string[]

---@class HttpSpec.DirectiveInfo
---@field name string
---@field snippet? string
---@field doc string
---@field takes_arg? boolean

---@class HttpSpec.DynamicVarInfo
---@field name string
---@field insert_text string
---@field is_snippet boolean
---@field doc string
---@field sample? fun(): string

local M = {}

---@type HttpSpec.MethodInfo[]
M.METHODS = {
  { name = 'GET', doc = 'Retrieve a representation of the specified resource.' },
  { name = 'POST', doc = 'Submit an entity to the specified resource, often causing a state change or side effects.' },
  { name = 'PUT', doc = 'Replace all current representations of the target resource with the request payload.' },
  { name = 'DELETE', doc = 'Delete the specified resource.' },
  { name = 'PATCH', doc = 'Apply partial modifications to a resource.' },
  { name = 'HEAD', doc = 'Ask for a response identical to a GET request, but without the response body.' },
  { name = 'OPTIONS', doc = 'Describe the communication options for the target resource.' },
  { name = 'TRACE', doc = 'Perform a message loop-back test along the path to the target resource.' },
  { name = 'CONNECT', doc = 'Establish a tunnel to the server identified by the target resource.' },
  { name = 'GRAPHQL', doc = 'Execute a GraphQL query or mutation over HTTP (IntelliJ HTTP Client).' },
  { name = 'GRPC', doc = 'Invoke a gRPC unary or streaming service endpoint (IntelliJ HTTP Client).' },
  { name = 'WEBSOCKET', doc = 'Open a WebSocket connection using ws:// or wss:// (IntelliJ HTTP Client).' },
}

---@type table<string, HttpSpec.MethodInfo>
M.METHODS_BY_UPPER = {}
for _, method in ipairs(M.METHODS) do
  M.METHODS_BY_UPPER[method.name] = method
end

---@type string[]
M.HTTP_VERSIONS = { 'HTTP/1.1', 'HTTP/2', 'HTTP/2.0', 'HTTP/1.0', 'HTTP/3' }

---@type table<string, boolean>
M.HTTP_VERSIONS_SET = {}
for _, ver in ipairs(M.HTTP_VERSIONS) do
  M.HTTP_VERSIONS_SET[ver] = true
end

local COMMON_CONTENT_TYPES = {
  'application/json',
  'application/json; charset=utf-8',
  'application/x-www-form-urlencoded',
  'multipart/form-data; boundary=WebAppBoundary',
  'application/xml',
  'text/xml',
  'text/plain',
  'text/html',
  'application/graphql',
  'application/octet-stream',
}

---@type HttpSpec.HeaderInfo[]
M.HEADERS = {
  { name = 'Accept', doc = 'Media types that are acceptable for the response.', values = { 'application/json', 'application/xml', 'text/plain', 'text/html', '*/*' } },
  { name = 'Accept-Charset', doc = 'Character sets that are acceptable.', values = { 'utf-8', 'iso-8859-1' } },
  { name = 'Accept-Encoding', doc = 'Acceptable content encodings.', values = { 'gzip, deflate, br', 'gzip', 'br', 'identity' } },
  { name = 'Accept-Language', doc = 'Natural languages preferred in the response.', values = { 'en-US,en;q=0.9', 'zh-CN,zh;q=0.9,en;q=0.8' } },
  { name = 'Authorization', doc = 'Authentication credentials for HTTP authentication.', values = { 'Bearer {{token}}', 'Basic {{credentials}}', 'ApiKey {{apiKey}}' } },
  { name = 'Cache-Control', doc = 'Directives for caching mechanisms in both requests and responses.', values = { 'no-cache', 'no-store', 'max-age=0' } },
  { name = 'Connection', doc = 'Controls whether the network connection stays open.', values = { 'keep-alive', 'close' } },
  {
    name = 'Content-Disposition',
    doc = 'Indicates if content is expected inline or as attachment / form-data field.',
    values = { 'form-data; name="field"', 'form-data; name="file"; filename="file.txt"' },
  },
  { name = 'Content-Encoding', doc = 'Compression encodings applied to the request payload.', values = { 'gzip', 'deflate', 'br' } },
  { name = 'Content-Length', doc = 'Size of the request body in octets (8-bit bytes).' },
  { name = 'Content-Type', doc = 'Media type of the resource / request body.', values = COMMON_CONTENT_TYPES },
  { name = 'Cookie', doc = 'Stored HTTP cookies previously sent by the server with Set-Cookie.' },
  { name = 'Date', doc = 'Date and time at which the message was originated.' },
  { name = 'ETag', doc = 'Identifier for a specific version of a resource.' },
  { name = 'Expect', doc = 'Expectations that need to be fulfilled by the server.', values = { '100-continue' } },
  { name = 'Forwarded', doc = 'Discloses original information of a client connecting through an HTTP proxy.' },
  { name = 'From', doc = 'Internet email address for the human user controlling the requesting user agent.' },
  { name = 'Host', doc = 'Domain name and optional TCP port of the server.' },
  { name = 'If-Match', doc = 'Makes the request conditional on matching an ETag.' },
  { name = 'If-Modified-Since', doc = 'Allows a 304 Not Modified response if content is unchanged since date.' },
  { name = 'If-None-Match', doc = 'Makes the request conditional on not matching an ETag.', values = { '*' } },
  { name = 'If-Range', doc = 'Creates a conditional range request.' },
  { name = 'If-Unmodified-Since', doc = 'Makes the request conditional on not being modified since date.' },
  { name = 'Origin', doc = 'Indicates where a fetch originates from.' },
  { name = 'Pragma', doc = 'Implementation-specific header for backwards compatibility.', values = { 'no-cache' } },
  { name = 'Proxy-Authorization', doc = 'Credentials to authenticate a user agent to a proxy server.' },
  { name = 'Range', doc = 'Indicates the part of a document that the server should return.', values = { 'bytes=0-1023' } },
  { name = 'Referer', doc = 'Address of the previous web page from which a link was followed.' },
  { name = 'TE', doc = 'Transfer encodings the user agent is willing to accept.', values = { 'trailers', 'deflate', 'gzip' } },
  { name = 'Transfer-Encoding', doc = 'Form of encoding used to safely transfer the payload body.', values = { 'chunked', 'compress', 'deflate', 'gzip' } },
  { name = 'Upgrade', doc = 'Ask the server to upgrade to another protocol.', values = { 'websocket', 'h2c' } },
  { name = 'User-Agent', doc = 'Characteristic string identifying the client application.', values = { 'IntelliJ-HTTP-Client', 'Mozilla/5.0', 'curl/8.0' } },
  { name = 'Via', doc = 'Added by proxies to track message forwards and protocol capabilities.' },
  { name = 'Warning', doc = 'General warning information about possible problems.' },
  { name = 'X-API-Key', doc = 'Custom API key authentication header.' },
  { name = 'X-Correlation-ID', doc = 'Correlates HTTP requests between a client and server.', values = { '{{$uuid}}' } },
  { name = 'X-Forwarded-For', doc = 'De-facto standard header for identifying the originating IP address of a client.' },
  { name = 'X-Forwarded-Host', doc = 'Identifies the original host requested by the client in the Host header.' },
  { name = 'X-Forwarded-Proto', doc = 'Identifies the protocol (HTTP or HTTPS) that a client used.', values = { 'https', 'http' } },
  { name = 'X-Request-ID', doc = 'Unique identifier for tracing a single HTTP request.', values = { '{{$uuid}}' } },
  { name = 'X-Requested-With', doc = 'Identifies Ajax requests.', values = { 'XMLHttpRequest' } },
}

---@type table<string, HttpSpec.HeaderInfo>
M.HEADERS_BY_LOWER = {}
for _, header in ipairs(M.HEADERS) do
  M.HEADERS_BY_LOWER[header.name:lower()] = header
end

---@type table<string, boolean>
M.MULTI_VALUE_HEADERS = {
  ['accept'] = true,
  ['accept-encoding'] = true,
  ['accept-language'] = true,
  ['cache-control'] = true,
  ['cookie'] = true,
  ['link'] = true,
  ['set-cookie'] = true,
  ['via'] = true,
  ['warning'] = true,
  ['x-forwarded-for'] = true,
}

---@type HttpSpec.DirectiveInfo[]
M.DIRECTIVES = {
  { name = 'name', snippet = 'name ${1:requestName}', takes_arg = true, doc = 'Assigns an identifier to the request so its response or `run #requestName` can reference it.' },
  { name = 'no-redirect', doc = 'Prevents automatically following HTTP 3xx redirects.' },
  { name = 'no-cookie-jar', doc = 'Prevents saving cookies from the response or sending stored cookies.' },
  { name = 'no-log', doc = 'Prevents saving the request and response to the HTTP requests history.' },
  { name = 'no-auto-encoding', doc = 'Prevents automatic URL encoding of the request URL.' },
  { name = 'timeout', snippet = 'timeout ${1:60}', takes_arg = true, doc = 'Sets the request read timeout (e.g. `60` or `500 ms` or `2 m`).' },
  { name = 'connection-timeout', snippet = 'connection-timeout ${1:10 s}', takes_arg = true, doc = 'Sets the TCP connection timeout.' },
  { name = 'prompt', snippet = 'prompt ${1:varName} ${2:Enter value}', takes_arg = true, doc = 'Prompts interactively for a variable value before sending the request.' },
  { name = 'lang', snippet = 'lang=${1:json}', takes_arg = true, doc = 'Overrides the injected language used for the request body (e.g. `json`, `xml`, `graphql`).' },
  { name = 'insecure', doc = 'Disables TLS/SSL certificate verification for this request.' },
  { name = 'grpc-plaintext', doc = 'Uses plaintext (non-TLS) transport for gRPC requests.' },
  { name = 'grpc-import-path', snippet = 'grpc-import-path ${1:./proto}', takes_arg = true, doc = 'Adds a directory to search for `.proto` imports in gRPC requests.' },
}

---@type table<string, HttpSpec.DirectiveInfo>
M.DIRECTIVES_BY_NAME = {}
for _, directive in ipairs(M.DIRECTIVES) do
  M.DIRECTIVES_BY_NAME[directive.name] = directive
end

---@return string
local function gen_uuid()
  math.randomseed(os.time() + math.floor((vim.uv.hrtime() % 1000000)))
  local template = 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'
  return (template:gsub('[xy]', function(c)
    local v = (c == 'x') and math.random(0, 15) or math.random(8, 11)
    return string.format('%x', v)
  end))
end

---@type HttpSpec.DynamicVarInfo[]
M.DYNAMIC_VARS = {
  { name = '$uuid', insert_text = '$uuid', is_snippet = false, doc = 'Generates a universally unique identifier (UUID v4).', sample = gen_uuid },
  { name = '$random.uuid', insert_text = '$random.uuid', is_snippet = false, doc = 'Generates a random UUID v4.', sample = gen_uuid },
  {
    name = '$timestamp',
    insert_text = '$timestamp',
    is_snippet = false,
    doc = 'Generates the current UNIX timestamp in seconds.',
    sample = function() return tostring(os.time()) end,
  },
  {
    name = '$isoTimestamp',
    insert_text = '$isoTimestamp',
    is_snippet = false,
    doc = 'Generates the current UTC timestamp in ISO-8601 format.',
    sample = function() return tostring(os.date('!%Y-%m-%dT%H:%M:%SZ')) end,
  },
  {
    name = '$randomInt',
    insert_text = '$randomInt',
    is_snippet = false,
    doc = 'Generates a random integer between 0 and 1000.',
    sample = function() return tostring(math.random(0, 1000)) end,
  },
  {
    name = '$random.integer',
    insert_text = '$random.integer(${1:0}, ${2:100})',
    is_snippet = true,
    doc = 'Generates a random integer between `from` (inclusive) and `to` (exclusive).',
  },
  {
    name = '$random.float',
    insert_text = '$random.float(${1:0.0}, ${2:1.0})',
    is_snippet = true,
    doc = 'Generates a random floating-point number between `from` and `to`.',
  },
  {
    name = '$random.alphabetic',
    insert_text = '$random.alphabetic(${1:10})',
    is_snippet = true,
    doc = 'Generates a random uppercase/lowercase alphabetic string of length `n`.',
  },
  {
    name = '$random.alphanumeric',
    insert_text = '$random.alphanumeric(${1:10})',
    is_snippet = true,
    doc = 'Generates a random alphanumeric string (including `_`) of length `n`.',
  },
  {
    name = '$random.hexadecimal',
    insert_text = '$random.hexadecimal(${1:16})',
    is_snippet = true,
    doc = 'Generates a random hexadecimal string of length `n`.',
  },
  { name = '$random.email', insert_text = '$random.email', is_snippet = false, doc = 'Generates a random email address.' },
  { name = '$random.ipv4', insert_text = '$random.ipv4', is_snippet = false, doc = 'Generates a random IPv4 address.' },
  { name = '$random.ipv6', insert_text = '$random.ipv6', is_snippet = false, doc = 'Generates a random IPv6 address.' },
  { name = '$exampleServerPort', insert_text = '$exampleServerPort', is_snippet = false, doc = 'Port of IntelliJ built-in example HTTP server.' },
  {
    name = '$auth.token',
    insert_text = '$auth.token("${1:configId}")',
    is_snippet = true,
    doc = 'Retrieves an OAuth 2.0 access token using `Security.Auth` config from `http-client.env.json`.',
  },
  {
    name = '$auth.idToken',
    insert_text = '$auth.idToken("${1:configId}")',
    is_snippet = true,
    doc = 'Retrieves an OpenID Connect ID token using `Security.Auth` config from `http-client.env.json`.',
  },
  { name = '$env', insert_text = '$env.${1:VAR_NAME}', is_snippet = true, doc = 'Reads an operating system environment variable (`$env.VAR`).' },
  { name = '$dotenv', insert_text = '$dotenv.${1:VAR_NAME}', is_snippet = true, doc = 'Reads a variable from the `.env` file (`$dotenv.VAR`).' },
  { name = '$processEnv', insert_text = '$processEnv.${1:VAR_NAME}', is_snippet = true, doc = 'Reads a variable from the current process environment (`$processEnv.VAR`).' },
  { name = '$projectRoot', insert_text = '$projectRoot', is_snippet = false, doc = 'Absolute path to the current project root directory.' },
  { name = '$historyFolder', insert_text = '$historyFolder', is_snippet = false, doc = 'Path to the `.idea/httpRequests` history directory.' },
}

---@type table<string, HttpSpec.DynamicVarInfo>
M.DYNAMIC_VARS_BY_NAME = {}
for _, dvar in ipairs(M.DYNAMIC_VARS) do
  M.DYNAMIC_VARS_BY_NAME[dvar.name] = dvar
end

---Check whether a raw `{{...}}` inner expression matches an IntelliJ dynamic variable (including parameterized calls).
---@param raw string
---@return HttpSpec.DynamicVarInfo? info
---@return string? base_name
---@return string? arg
function M.match_dynamic_var(raw)
  local trimmed = vim.trim(raw)
  if trimmed:sub(1, 1) ~= '$' then return nil, nil, nil end

  if M.DYNAMIC_VARS_BY_NAME[trimmed] then return M.DYNAMIC_VARS_BY_NAME[trimmed], trimmed, nil end

  -- Parameterized function call form: $random.integer(1, 100), $auth.token("id")
  local fn_name, fn_arg = trimmed:match('^($[%w%.]+)%s*%((.*)%)%s*$')
  if fn_name and M.DYNAMIC_VARS_BY_NAME[fn_name] then return M.DYNAMIC_VARS_BY_NAME[fn_name], fn_name, fn_arg end

  -- Dotted env lookup form: $env.FOO, $dotenv.BAR, $processEnv.BAZ
  local prefix, key = trimmed:match('^($%a+)%.([%w_%.%-]+)$')
  if (prefix == '$env' or prefix == '$dotenv' or prefix == '$processEnv') and M.DYNAMIC_VARS_BY_NAME[prefix] then return M.DYNAMIC_VARS_BY_NAME[prefix], prefix, key end

  return nil, nil, nil
end

return M
