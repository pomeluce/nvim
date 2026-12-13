local env = require('extensions.http.env')
local runtime = require('extensions.http.runtime')

---@class HttpScripts.TestResult
---@field name string
---@field passed boolean
---@field error? string
---@field duration_ms? number

---@class HttpScripts.Report
---@field phase? 'pre'|'post'|'combined'
---@field ok boolean
---@field exited boolean
---@field tests HttpScripts.TestResult[]
---@field logs string[]
---@field errors string[]
---@field globals_set? table<string, any>
---@field globals_cleared? table<string, boolean>
---@field globals_cleared_all? boolean
---@field request_vars? table<string, any>
---@field pre_count? integer
---@field post_count? integer

local M = {}

local HARNESS_VERSION = '2'

local HARNESS_JS = [[
// http-client JS harness v]] .. HARNESS_VERSION .. [[

'use strict';
const fs = require('node:fs');
const nodeCrypto = require('node:crypto');
const util = require('node:util');

class ClientExitSignal extends Error {
  constructor() { super('client.exit()'); }
}

function makeHashBuilder(alg) {
  const h = nodeCrypto.createHash(alg);
  const api = {
    updateWithText(text) { h.update(String(text), 'utf8'); return api; },
    updateWithHex(hex) { h.update(Buffer.from(String(hex), 'hex')); return api; },
    digest() {
      const buf = h.digest();
      return {
        toHex() { return buf.toString('hex'); },
        toBase64() { return buf.toString('base64'); },
      };
    },
  };
  return api;
}

function makeHmacBuilder(alg) {
  let secret = null;
  const chunks = [];
  const api = {
    withTextSecret(text) { secret = Buffer.from(String(text), 'utf8'); return api; },
    withHexSecret(hex) { secret = Buffer.from(String(hex), 'hex'); return api; },
    updateWithText(text) { chunks.push(Buffer.from(String(text), 'utf8')); return api; },
    updateWithHex(hex) { chunks.push(Buffer.from(String(hex), 'hex')); return api; },
    digest() {
      const hm = nodeCrypto.createHmac(alg, secret || Buffer.alloc(0));
      for (const c of chunks) hm.update(c);
      const buf = hm.digest();
      return {
        toHex() { return buf.toString('hex'); },
        toBase64() { return buf.toString('base64'); },
      };
    },
  };
  return api;
}

function main() {
  const rawInput = fs.readFileSync(0, 'utf8');
  const payload = JSON.parse(rawInput);

  const logs = [];
  const tests = [];
  const errors = [];
  let exited = false;

  const globals = Object.assign({}, payload.globals || {});
  const globalsSet = {};
  const globalsCleared = {};
  let globalsClearedAll = false;

  const reqVars = Object.assign({}, payload.request_vars || {});
  const envMap = Object.assign({}, payload.env || {});

  const appendLog = (...args) => {
    const line = args.map((a) => (typeof a === 'string' ? a : util.inspect(a, { depth: 4 }))).join(' ');
    logs.push(line);
  };

  const customConsole = {
    log: (...args) => appendLog(...args),
    info: (...args) => appendLog(...args),
    warn: (...args) => appendLog('[WARN]', ...args),
    error: (...args) => appendLog('[ERROR]', ...args),
    debug: (...args) => appendLog(...args),
  };

  const client = {
    global: {
      set(k, v) {
        const key = String(k);
        globals[key] = v;
        globalsSet[key] = v;
        delete globalsCleared[key];
      },
      get(k) {
        const key = String(k);
        return Object.prototype.hasOwnProperty.call(globals, key) ? globals[key] : undefined;
      },
      isEmpty() { return Object.keys(globals).length === 0; },
      clear(k) {
        const key = String(k);
        delete globals[key];
        delete globalsSet[key];
        globalsCleared[key] = true;
      },
      clearAll() {
        for (const k of Object.keys(globals)) delete globals[k];
        for (const k of Object.keys(globalsSet)) delete globalsSet[k];
        for (const k of Object.keys(globalsCleared)) delete globalsCleared[k];
        globalsClearedAll = true;
      },
    },
    test(name, fn) {
      const start = Date.now();
      try {
        fn();
        tests.push({ name: String(name), passed: true, duration_ms: Date.now() - start });
      } catch (e) {
        if (e instanceof ClientExitSignal) throw e;
        tests.push({
          name: String(name),
          passed: false,
          error: e && e.message ? String(e.message) : String(e),
          duration_ms: Date.now() - start,
        });
      }
    },
    assert(cond, msg) {
      if (!cond) throw new Error(msg ? String(msg) : 'Assertion failed');
    },
    log(...args) { appendLog(...args); },
    exit() {
      exited = true;
      throw new ClientExitSignal();
    },
  };

  const reqPayload = payload.request || {};
  const reqHeadersRaw = Array.isArray(reqPayload.headers) ? reqPayload.headers : [];
  const makeHeaderWrap = (h) => ({
    name: h.name,
    value: h.value,
    getRawValue() { return h.value; },
    tryGetSubstituted() { return h.value; },
    toString() { return h.value; },
  });

  const request = {
    method: reqPayload.method || 'GET',
    url: {
      getRaw() { return reqPayload.raw_url || reqPayload.url || ''; },
      tryGetSubstituted() { return reqPayload.url || ''; },
    },
    headers: {
      findByName(name) {
        const low = String(name).toLowerCase();
        const found = reqHeadersRaw.find((h) => String(h.name).toLowerCase() === low);
        return found ? makeHeaderWrap(found) : null;
      },
      all() { return reqHeadersRaw.map(makeHeaderWrap); },
    },
    body: {
      getRaw() { return reqPayload.raw_body || reqPayload.body || ''; },
      tryGetSubstituted() { return reqPayload.body || ''; },
    },
    environment: {
      get(name) {
        const key = String(name);
        return Object.prototype.hasOwnProperty.call(envMap, key) ? envMap[key] : null;
      },
    },
    variables: {
      set(k, v) { reqVars[String(k)] = v; },
      get(k) {
        const key = String(k);
        return Object.prototype.hasOwnProperty.call(reqVars, key) ? reqVars[key] : undefined;
      },
      isEmpty() { return Object.keys(reqVars).length === 0; },
      clear(k) { delete reqVars[String(k)]; },
      clearAll() { for (const k of Object.keys(reqVars)) delete reqVars[k]; },
    },
    iteration() { return Number(payload.iteration || 0); },
  };

  let response = null;
  if (payload.response) {
    const resP = payload.response;
    const resHeadersRaw = Array.isArray(resP.headers) ? resP.headers : [];
    const ctObj = resP.content_type || {};
    const mime = String(ctObj.mimeType || '');
    const rawBody = resP.raw_body != null ? String(resP.raw_body) : '';
    let parsedBody = rawBody;
    const trimmed = rawBody.trim();
    if (mime.toLowerCase().includes('json') || trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        if (trimmed !== '') parsedBody = JSON.parse(rawBody);
      } catch (_) {}
    }
    response = {
      status: Number(resP.status || 0),
      statusText: String(resP.status_text || ''),
      contentType: { mimeType: mime, charset: ctObj.charset || 'utf-8' },
      headers: {
        valueOf(name) {
          const low = String(name).toLowerCase();
          const found = resHeadersRaw.find((h) => String(h.name).toLowerCase() === low);
          return found ? found.value : null;
        },
        valuesOf(name) {
          const low = String(name).toLowerCase();
          return resHeadersRaw.filter((h) => String(h.name).toLowerCase() === low).map((h) => h.value);
        },
        all() { return resHeadersRaw.map((h) => ({ name: h.name, value: h.value })); },
      },
      body: parsedBody,
      rawBody,
    };
  }

  const cryptoObj = {
    sha1: () => makeHashBuilder('sha1'),
    sha256: () => makeHashBuilder('sha256'),
    sha512: () => makeHashBuilder('sha512'),
    md5: () => makeHashBuilder('md5'),
    hmac: {
      sha1: () => makeHmacBuilder('sha1'),
      sha256: () => makeHmacBuilder('sha256'),
      sha512: () => makeHmacBuilder('sha512'),
      md5: () => makeHmacBuilder('md5'),
    },
  };

  const btoaFn = (str) => Buffer.from(String(str), 'binary').toString('base64');
  const atobFn = (b64) => Buffer.from(String(b64), 'base64').toString('binary');

  for (const sc of (payload.scripts || [])) {
    try {
      const fn = new Function(
        'client',
        'request',
        'response',
        'crypto',
        'console',
        'Buffer',
        'btoa',
        'atob',
        'URL',
        'require',
        String(sc.code || '')
      );
      fn(client, request, response, cryptoObj, customConsole, Buffer, btoaFn, atobFn, URL, require);
    } catch (e) {
      if (e instanceof ClientExitSignal) break;
      const prefix = sc.filename ? `[${sc.filename}] ` : '';
      errors.push(prefix + (e && e.stack ? String(e.stack).split('\n')[0] : String(e)));
      break;
    }
  }

  const out = {
    ok: errors.length === 0,
    exited,
    tests,
    logs,
    errors,
    globals_set: globalsSet,
    globals_cleared: globalsCleared,
    globals_cleared_all: globalsClearedAll,
    request_vars: reqVars,
  };
  process.stdout.write(JSON.stringify(out));
}

main();
]]

---@return string
local function ensure_harness()
  local dir = vim.fn.stdpath('cache') .. '/http_client'
  if vim.fn.isdirectory(dir) ~= 1 then vim.fn.mkdir(dir, 'p') end
  local path = dir .. '/script_harness.cjs'
  local needs_write = vim.fn.filereadable(path) ~= 1
  if not needs_write then
    local existing = vim.fn.readfile(path, '', 1)
    if not existing[1] or not existing[1]:find('v' .. HARNESS_VERSION, 1, true) then needs_write = true end
  end
  if needs_write then
    local f = io.open(path, 'wb')
    if f then
      f:write(HARNESS_JS)
      f:close()
    end
  end
  return path
end

---@param preferred? 'node'|'bun'|'deno'
---@return { bin: string, argv: string[] }?
function M.detect_runtime(preferred)
  local harness = ensure_harness()
  local candidates = preferred and { preferred } or { 'bun', 'node', 'deno' }
  for _, name in ipairs(candidates) do
    if vim.fn.executable(name) == 1 then
      if name == 'node' then
        return { bin = 'node', argv = { 'node', harness } }
      elseif name == 'bun' then
        return { bin = 'bun', argv = { 'bun', 'run', harness } }
      elseif name == 'deno' then
        return { bin = 'deno', argv = { 'deno', 'run', '--allow-read', '--allow-env', harness } }
      end
    end
  end
  return nil
end

---@param base_dir string
---@param rel_path string
---@return string
local function resolve_rel_path(base_dir, rel_path)
  if vim.startswith(rel_path, '/') or rel_path:match('^%a:[/\\]') then return rel_path end
  return vim.fs.normalize(base_dir .. '/' .. rel_path)
end

---@param raw_lines? string[]
---@return string
local function extract_inline_code(raw_lines)
  local code = table.concat(raw_lines or {}, '\n')
  code = code:gsub('^%s*[<>]%s*{%%', '', 1)
  code = code:gsub('%%[}>]%s*$', '', 1)
  return vim.trim(code)
end

---@param base_dir string
---@param script_blocks HttpParser.Script[]
---@return { code: string, filename: string }[]?, string? err
local function collect_scripts(base_dir, script_blocks)
  local out = {} ---@type { code: string, filename: string }[]
  for idx, sb in ipairs(script_blocks) do
    if sb.kind == 'file' and sb.file_path then
      local abs = resolve_rel_path(base_dir, sb.file_path)
      local f = io.open(abs, 'rb')
      if not f then return nil, 'Script file not found: ' .. abs end
      local code = f:read('*a') or ''
      f:close()
      out[#out + 1] = { code = code, filename = vim.fs.basename(abs) }
    else
      out[#out + 1] = {
        code = extract_inline_code(sb.lines),
        filename = 'inline#' .. tostring(idx),
      }
    end
  end
  return out, nil
end

---@param headers table<string, string>?
---@return { mimeType: string, charset: string }
local function parse_content_type(headers)
  local raw = ''
  for k, v in pairs(headers or {}) do
    if k:lower() == 'content-type' then
      raw = v
      break
    end
  end
  if raw == '' then return { mimeType = '', charset = 'utf-8' } end
  local mime = vim.trim((raw:match('^([^;]+)') or raw))
  local charset = raw:match('charset=([%w_%-]+)') or 'utf-8'
  return { mimeType = mime, charset = charset }
end

---@param phase 'pre'|'post'
---@param ctx { doc: HttpParser.Document, sec: HttpParser.Section, bufnr: integer, built?: table, result?: table, request_vars?: table<string, any>, iteration?: integer }
---@param done fun(ok: boolean, report?: HttpScripts.Report)
function M.run(phase, ctx, done)
  local sec = ctx.sec
  local blocks = phase == 'pre' and sec.pre_scripts or sec.post_scripts
  if not blocks or #blocks == 0 then
    done(true, nil)
    return
  end

  local rt_info = M.detect_runtime()
  if not rt_info then
    done(false, {
      phase = phase,
      ok = false,
      exited = false,
      tests = {},
      logs = {},
      errors = { 'No JS runtime executable found (install node, bun, or deno).' },
    })
    return
  end

  local dir = env.get_paths(ctx.bufnr)
  local scripts, s_err = collect_scripts(dir, blocks)
  if not scripts then
    done(false, {
      phase = phase,
      ok = false,
      exited = false,
      tests = {},
      logs = {},
      errors = { s_err or 'Failed to read script file' },
    })
    return
  end

  local resolved_env = env.all_vars(ctx.doc, ctx.bufnr, sec.start_row)
  local env_map = {} ---@type table<string, string>
  for k, entry in pairs(resolved_env) do
    env_map[k] = entry.value
  end

  local req = sec.request
  local raw_url = ''
  local raw_body = ''
  if req then
    local url_parts = { req.url }
    for _, ul in ipairs(req.url_lines) do
      url_parts[#url_parts + 1] = ul.text
    end
    raw_url = table.concat(url_parts, '')
    if req.body and req.body.lines then raw_body = table.concat(req.body.lines, '\n') end
  end

  local built = ctx.built
  local req_headers = {} ---@type { name: string, value: string }[]
  if built and built.headers then
    req_headers = built.headers
  elseif req and req.headers then
    for _, h in ipairs(req.headers) do
      req_headers[#req_headers + 1] = { name = h.name, value = h.value }
    end
  end

  local req_vars = {} ---@type table<string, any>
  for _, v in ipairs(sec.vars) do
    if not v.is_file_level then req_vars[v.name] = v.value end
  end
  if ctx.request_vars then
    for k, v in pairs(ctx.request_vars) do
      req_vars[k] = v
    end
  end

  local payload = {
    phase = phase,
    iteration = ctx.iteration or 0,
    scripts = scripts,
    globals = runtime.all_globals(),
    env = env_map,
    request_vars = req_vars,
    request = {
      method = (built and built.method) or (req and req.method) or 'GET',
      raw_url = raw_url,
      url = (built and built.url) or raw_url,
      headers = req_headers,
      raw_body = raw_body,
      body = (built and built.body_text) or raw_body,
    },
  }

  local res = ctx.result
  if phase == 'post' and res then
    local rheaders = {} ---@type { name: string, value: string }[]
    local hkeys = vim.tbl_keys(res.headers or {})
    table.sort(hkeys)
    for _, k in ipairs(hkeys) do
      rheaders[#rheaders + 1] = { name = k, value = tostring(res.headers[k]) }
    end
    payload.response = {
      status = res.status or 0,
      status_text = res.status_text or '',
      content_type = parse_content_type(res.headers),
      headers = rheaders,
      raw_body = res.body or '',
    }
  end

  local ok_enc, encoded = pcall(vim.json.encode, payload)
  if not ok_enc then
    done(false, {
      phase = phase,
      ok = false,
      exited = false,
      tests = {},
      logs = {},
      errors = { 'Failed to encode script payload: ' .. tostring(encoded) },
    })
    return
  end

  vim.system(rt_info.argv, { stdin = encoded, text = true, timeout = 15000 }, function(out)
    vim.schedule(function()
      if out.code ~= 0 or not out.stdout or vim.trim(out.stdout) == '' then
        local msg = out.stderr and vim.trim(out.stderr) ~= '' and vim.trim(out.stderr) or ('Script runner exited with code ' .. tostring(out.code))
        done(false, {
          phase = phase,
          ok = false,
          exited = false,
          tests = {},
          logs = {},
          errors = { msg },
        })
        return
      end

      local ok_dec, decoded = pcall(vim.json.decode, out.stdout)
      if not ok_dec or type(decoded) ~= 'table' then
        done(false, {
          phase = phase,
          ok = false,
          exited = false,
          tests = {},
          logs = {},
          errors = { 'Invalid JSON output from script harness' },
        })
        return
      end

      -- Sync client.global mutations back into Lua session runtime
      if decoded.globals_cleared_all then runtime.clear_all_globals() end
      if type(decoded.globals_cleared) == 'table' then
        for k, flag in pairs(decoded.globals_cleared) do
          if flag then runtime.clear_global(k) end
        end
      end
      if type(decoded.globals_set) == 'table' then
        for k, v in pairs(decoded.globals_set) do
          runtime.set_global(k, v)
        end
      end

      ---@type HttpScripts.Report
      local report = {
        phase = phase,
        ok = decoded.ok == true,
        exited = decoded.exited == true,
        tests = decoded.tests or {},
        logs = decoded.logs or {},
        errors = decoded.errors or {},
        request_vars = decoded.request_vars,
      }

      local should_continue = report.ok and not (phase == 'pre' and report.exited)
      done(should_continue, report)
    end)
  end)
end

---@param pre_rep? HttpScripts.Report
---@param post_rep? HttpScripts.Report
---@param pre_count? integer
---@param post_count? integer
---@return HttpScripts.Report?
function M.merge_reports(pre_rep, post_rep, pre_count, post_count)
  if not pre_rep and not post_rep then return nil end
  ---@type HttpScripts.Report
  local merged = {
    phase = 'combined',
    ok = true,
    exited = false,
    tests = {},
    logs = {},
    errors = {},
    pre_count = pre_count or 0,
    post_count = post_count or 0,
  }
  local reps = {} ---@type HttpScripts.Report[]
  if pre_rep then reps[#reps + 1] = pre_rep end
  if post_rep then reps[#reps + 1] = post_rep end
  for _, rep in ipairs(reps) do
    if not rep.ok then merged.ok = false end
    if rep.exited then merged.exited = true end
    vim.list_extend(merged.tests, rep.tests or {})
    vim.list_extend(merged.logs, rep.logs or {})
    vim.list_extend(merged.errors, rep.errors or {})
  end
  return merged
end

return M
