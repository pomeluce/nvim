local json_fmt = require('extensions.http.json_fmt')
local ui = require('extensions.http.ui')

local M = {}

local WS_BRIDGE_VERSION = '1'
local ws_ns = vim.api.nvim_create_namespace('http_ws_ui')

local WS_BRIDGE_JS = [[
// http-client WS bridge v]] .. WS_BRIDGE_VERSION .. [[

'use strict';
const http = require('node:http');
const https = require('node:https');
const crypto = require('node:crypto');
const readline = require('node:readline');

let socket = null;
let closingSent = false;
let recvBuf = Buffer.alloc(0);
let fragOpcode = null;
let fragChunks = [];

function emit(obj) {
  process.stdout.write(JSON.stringify(obj) + '\n');
}

function sendFrame(opcode, payloadBuf) {
  if (!socket || socket.destroyed) return;
  const len = payloadBuf.length;
  let headerLen = 2 + 4;
  if (len >= 126 && len <= 65535) headerLen = 4 + 4;
  else if (len > 65535) headerLen = 10 + 4;

  const frame = Buffer.allocUnsafe(headerLen + len);
  frame[0] = 0x80 | (opcode & 0x0f);

  let offset = 2;
  if (len < 126) {
    frame[1] = 0x80 | len;
  } else if (len <= 65535) {
    frame[1] = 0x80 | 126;
    frame.writeUInt16BE(len, 2);
    offset = 4;
  } else {
    frame[1] = 0x80 | 127;
    frame.writeBigUInt64BE(BigInt(len), 2);
    offset = 10;
  }

  const mask = crypto.randomBytes(4);
  mask.copy(frame, offset);
  offset += 4;

  for (let i = 0; i < len; i++) {
    frame[offset + i] = payloadBuf[i] ^ mask[i & 3];
  }
  socket.write(frame);
}

function processFrames() {
  while (recvBuf.length >= 2) {
    const b0 = recvBuf[0];
    const b1 = recvBuf[1];
    const fin = (b0 & 0x80) !== 0;
    const opcode = b0 & 0x0f;
    const masked = (b1 & 0x80) !== 0;
    let payloadLen = b1 & 0x7f;
    let offset = 2;

    if (payloadLen === 126) {
      if (recvBuf.length < offset + 2) return;
      payloadLen = recvBuf.readUInt16BE(offset);
      offset += 2;
    } else if (payloadLen === 127) {
      if (recvBuf.length < offset + 8) return;
      const bigLen = recvBuf.readBigUInt64BE(offset);
      payloadLen = Number(bigLen);
      offset += 8;
    }

    const maskLen = masked ? 4 : 0;
    if (recvBuf.length < offset + maskLen + payloadLen) return;

    let maskKey = null;
    if (masked) {
      maskKey = recvBuf.subarray(offset, offset + 4);
      offset += 4;
    }

    let payload = recvBuf.subarray(offset, offset + payloadLen);
    recvBuf = recvBuf.subarray(offset + payloadLen);

    if (masked && maskKey) {
      const unmasked = Buffer.allocUnsafe(payload.length);
      for (let i = 0; i < payload.length; i++) {
        unmasked[i] = payload[i] ^ maskKey[i & 3];
      }
      payload = unmasked;
    }

    if (opcode === 0x9) {
      // Ping -> Pong
      sendFrame(0x0a, payload);
      continue;
    }
    if (opcode === 0x0a) {
      emit({ type: 'pong', data: payload.toString('utf8') });
      continue;
    }
    if (opcode === 0x08) {
      let code = 1000;
      let reason = '';
      if (payload.length >= 2) {
        code = payload.readUInt16BE(0);
        reason = payload.subarray(2).toString('utf8');
      }
      if (!closingSent) {
        closingSent = true;
        try { sendFrame(0x08, payload.subarray(0, 2)); } catch (_) {}
      }
      emit({ type: 'close', code, reason });
      if (socket && !socket.destroyed) socket.end();
      return;
    }

    if (opcode === 0x01 || opcode === 0x02) {
      if (fin) {
        emit({ type: 'message', opcode, data: payload.toString('utf8') });
      } else {
        fragOpcode = opcode;
        fragChunks = [payload];
      }
    } else if (opcode === 0x00 && fragOpcode !== null) {
      fragChunks.push(payload);
      if (fin) {
        const full = Buffer.concat(fragChunks);
        emit({ type: 'message', opcode: fragOpcode, data: full.toString('utf8') });
        fragOpcode = null;
        fragChunks = [];
      }
    }
  }
}

function connectWs(cfg) {
  let u;
  try {
    u = new URL(cfg.url);
  } catch (e) {
    emit({ type: 'error', message: 'Invalid WebSocket URL: ' + String(cfg.url) });
    process.exit(1);
    return;
  }

  const isSecure = u.protocol === 'wss:' || u.protocol === 'https:';
  const mod = isSecure ? https : http;
  const wsKey = crypto.randomBytes(16).toString('base64');

  const reqHeaders = Object.assign({}, cfg.headers || {}, {
    Connection: 'Upgrade',
    Upgrade: 'websocket',
    'Sec-WebSocket-Version': '13',
    'Sec-WebSocket-Key': wsKey,
  });

  const options = {
    hostname: u.hostname,
    port: u.port ? Number(u.port) : (isSecure ? 443 : 80),
    path: (u.pathname || '/') + (u.search || ''),
    method: 'GET',
    headers: reqHeaders,
  };
  if (isSecure) options.rejectUnauthorized = !cfg.insecure;

  const req = mod.request(options);
  req.on('upgrade', (res, sock, head) => {
    socket = sock;
    if (head && head.length > 0) recvBuf = Buffer.concat([recvBuf, head]);
    emit({ type: 'open', headers: res.headers });

    sock.on('data', (chunk) => {
      recvBuf = Buffer.concat([recvBuf, chunk]);
      processFrames();
    });
    sock.on('error', (err) => {
      emit({ type: 'error', message: err && err.message ? err.message : String(err) });
    });
    sock.on('close', () => {
      emit({ type: 'close', code: 1000, reason: '' });
      process.exit(0);
    });

    processFrames();
  });

  req.on('response', (res) => {
    emit({ type: 'error', message: `Server rejected WebSocket upgrade with HTTP ${res.statusCode} ${res.statusMessage || ''}` });
    process.exit(1);
  });

  req.on('error', (err) => {
    emit({ type: 'error', message: err && err.message ? err.message : String(err) });
    process.exit(1);
  });

  req.end();
}

const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
rl.on('line', (line) => {
  if (!line.trim()) return;
  let cmd;
  try {
    cmd = JSON.parse(line);
  } catch (_) {
    return;
  }
  if (cmd.type === 'connect') {
    connectWs(cmd);
  } else if (cmd.type === 'send') {
    sendFrame(0x01, Buffer.from(String(cmd.data != null ? cmd.data : ''), 'utf8'));
  } else if (cmd.type === 'ping') {
    sendFrame(0x09, Buffer.from(String(cmd.data != null ? cmd.data : ''), 'utf8'));
  } else if (cmd.type === 'close') {
    if (!closingSent) {
      closingSent = true;
      const code = Number(cmd.code || 1000);
      const reasonBuf = Buffer.from(String(cmd.reason || ''), 'utf8');
      const closePayload = Buffer.allocUnsafe(2 + reasonBuf.length);
      closePayload.writeUInt16BE(code, 0);
      reasonBuf.copy(closePayload, 2);
      sendFrame(0x08, closePayload);
    }
    setTimeout(() => process.exit(0), 150);
  }
});
]]

---@alias HttpWs.EntryKind 'system'|'sent'|'recv'|'error'|'pong'

---@class HttpWs.Entry
---@field kind HttpWs.EntryKind
---@field timestamp string
---@field text string

---@class HttpWs.State
---@field status 'idle'|'connecting'|'open'|'closed'|'error'
---@field backend? 'websocat'|'node'
---@field url? string
---@field bufnr? integer
---@field winid? integer
---@field proc? any
---@field sent_count integer
---@field recv_count integer
---@field entries HttpWs.Entry[]
---@field messages_sent string[]
---@field messages_recv string[]
---@field queue { text: string, wait_for_server: boolean }[]
---@field waiting_server boolean
---@field split 'horizontal'|'vertical'
---@field done_cb? fun(ok: boolean)
---@field on_open_cb? fun()

---@type HttpWs.State
local state = {
  status = 'idle',
  sent_count = 0,
  recv_count = 0,
  entries = {},
  messages_sent = {},
  messages_recv = {},
  queue = {},
  waiting_server = false,
  split = 'horizontal',
}

local function ensure_bridge()
  local dir = vim.fn.stdpath('cache') .. '/http_client'
  if vim.fn.isdirectory(dir) ~= 1 then vim.fn.mkdir(dir, 'p') end
  local path = dir .. '/ws_bridge.cjs'
  local needs_write = vim.fn.filereadable(path) ~= 1
  if not needs_write then
    local existing = vim.fn.readfile(path, '', 1)
    if not existing[1] or not existing[1]:find('v' .. WS_BRIDGE_VERSION, 1, true) then needs_write = true end
  end
  if needs_write then
    local f = io.open(path, 'wb')
    if f then
      f:write(WS_BRIDGE_JS)
      f:close()
    end
  end
  return path
end

---@return string
local function esc_statusline(s) return (s:gsub('%%', '%%%%')) end

local function update_winbar()
  local winid = state.winid
  if not winid or not vim.api.nvim_win_is_valid(winid) then return end

  local dot_hl = 'HttpStatus3xx'
  local dot_txt = '○ WS CONNECTING'
  if state.status == 'open' then
    dot_hl = 'HttpUiPass'
    dot_txt = '● WS CONNECTED'
  elseif state.status == 'closed' then
    dot_hl = 'HttpUiMuted'
    dot_txt = '■ WS CLOSED'
  elseif state.status == 'error' then
    dot_hl = 'HttpUiFail'
    dot_txt = '✗ WS ERROR'
  end

  local u = state.url or ''
  if #u > 44 then u = u:sub(1, 41) .. '...' end
  local left = string.format('%%#%s#%s%%* %s · Sent: %d · Recv: %d', dot_hl, dot_txt, esc_statusline(u), state.sent_count, state.recv_count)
  local right = '[i] Send  [p] Ping  [x] Close  [c] Clear  [q] Quit'
  vim.wo[winid].winbar = left .. '%=' .. esc_statusline(right)
end

---@param text string
---@return string[]
local function format_payload_lines(text)
  local raw_lines = vim.split(text:gsub('\r\n', '\n'), '\n', { plain = true })
  local t = vim.trim(text)
  if (t:sub(1, 1) == '{' or t:sub(1, 1) == '[') and #t <= 65536 then
    local formatted = json_fmt.format(raw_lines, { indent_width = 2 })
    if formatted then return formatted end
  end
  return raw_lines
end

local function render_console()
  update_winbar()
  local bufnr = state.bufnr
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return end

  local lines = {} ---@type string[]
  local spans = {} ---@type { row: integer, col_start: integer, col_end: integer, hl: string }[]

  if #state.entries == 0 then
    lines[1] = '(waiting for WebSocket events...)'
    spans[1] = { row = 0, col_start = 0, col_end = #lines[1], hl = 'HttpUiMuted' }
  else
    for _, ent in ipairs(state.entries) do
      local arrow = '•'
      local hl = 'HttpUiMuted'
      if ent.kind == 'sent' then
        arrow = '→'
        hl = 'HttpUiReqArrow'
      elseif ent.kind == 'recv' then
        arrow = '←'
        hl = 'HttpUiResArrow'
      elseif ent.kind == 'pong' then
        arrow = '◈'
        hl = 'HttpUiPass'
      elseif ent.kind == 'error' then
        arrow = '✗'
        hl = 'HttpUiFail'
      end

      local plines = format_payload_lines(ent.text)
      local first = plines[1] or ''
      local head_row = #lines
      local head_line = string.format('[%s] %s %s', ent.timestamp, arrow, first)
      lines[#lines + 1] = head_line
      spans[#spans + 1] = { row = head_row, col_start = 0, col_end = #ent.timestamp + 2, hl = 'HttpUiMuted' }
      local arrow_start = #ent.timestamp + 3
      spans[#spans + 1] = { row = head_row, col_start = arrow_start, col_end = arrow_start + #arrow, hl = hl }
      if ent.kind == 'error' or ent.kind == 'system' then spans[#spans + 1] = { row = head_row, col_start = arrow_start + #arrow + 1, col_end = #head_line, hl = hl } end

      for i = 2, #plines do
        lines[#lines + 1] = string.rep(' ', #ent.timestamp + 3) .. plines[i]
      end
    end
  end

  vim.bo[bufnr].modifiable = true
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.bo[bufnr].modifiable = false

  vim.api.nvim_buf_clear_namespace(bufnr, ws_ns, 0, -1)
  for _, sp in ipairs(spans) do
    if sp.col_end > sp.col_start then
      pcall(vim.api.nvim_buf_set_extmark, bufnr, ws_ns, sp.row, sp.col_start, {
        end_row = sp.row,
        end_col = sp.col_end,
        hl_group = sp.hl,
      })
    end
  end

  if state.winid and vim.api.nvim_win_is_valid(state.winid) then pcall(vim.api.nvim_win_set_cursor, state.winid, { #lines, 0 }) end
end

---@param kind HttpWs.EntryKind
---@param text string
local function append_entry(kind, text)
  state.entries[#state.entries + 1] = {
    kind = kind,
    timestamp = tostring(os.date('%H:%M:%S')),
    text = text,
  }
  render_console()
end

local function install_ws_keymaps(bufnr)
  local map = function(lhs, rhs, desc) vim.keymap.set('n', lhs, rhs, { buffer = bufnr, silent = true, desc = desc }) end
  local send_prompt = function()
    if state.status ~= 'open' then
      vim.notify('WebSocket is not connected', vim.log.levels.WARN)
      return
    end
    vim.ui.input({ prompt = 'WS Send> ' }, function(text)
      if text ~= nil and text ~= '' then M.send(text) end
    end)
  end
  map('i', send_prompt, 'Send WebSocket message')
  map('m', send_prompt, 'Send WebSocket message')
  map('<CR>', send_prompt, 'Send WebSocket message')
  map('p', function() M.ping('ping') end, 'Send WebSocket ping')
  map('x', function() M.close() end, 'Close WebSocket connection')
  map('c', function()
    state.entries = {}
    render_console()
  end, 'Clear WebSocket transcript')
  map('y', function()
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local joined = table.concat(lines, '\n')
    vim.fn.setreg('"', joined)
    pcall(vim.fn.setreg, '+', joined)
    vim.notify('Copied WebSocket transcript to clipboard', vim.log.levels.INFO)
  end, 'Copy WebSocket transcript')
  map('q', function()
    if state.winid and vim.api.nvim_win_is_valid(state.winid) then vim.api.nvim_win_close(state.winid, true) end
    state.winid = nil
    M.close()
  end, 'Close WebSocket console')
end

---@param split_mode? 'horizontal'|'vertical'
local function ensure_ws_window(split_mode)
  ui.ensure_highlights()
  local caller_win = vim.api.nvim_get_current_win()
  if not state.bufnr or not vim.api.nvim_buf_is_valid(state.bufnr) then
    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.bo[bufnr].buftype = 'nofile'
    vim.bo[bufnr].bufhidden = 'hide'
    vim.bo[bufnr].swapfile = false
    vim.bo[bufnr].modifiable = false
    vim.bo[bufnr].filetype = 'http_ws'
    vim.b[bufnr].completion = false
    pcall(vim.diagnostic.enable, false, { bufnr = bufnr })
    pcall(vim.api.nvim_buf_set_name, bufnr, 'http://websocket')
    install_ws_keymaps(bufnr)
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

  if state.winid and vim.api.nvim_win_is_valid(state.winid) then vim.api.nvim_set_current_win(state.winid) end
  if not state.winid and vim.api.nvim_win_is_valid(caller_win) then vim.api.nvim_set_current_win(caller_win) end
end

---@param body_text? string
---@return { text: string, wait_for_server: boolean }[]
function M.parse_scripted_messages(body_text)
  if not body_text or vim.trim(body_text) == '' then return {} end
  local steps = {} ---@type { text: string, wait_for_server: boolean }[]
  local cur = {} ---@type string[]
  local wait_next = false

  local function flush()
    local joined = vim.trim(table.concat(cur, '\n'))
    cur = {}
    if joined ~= '' then steps[#steps + 1] = { text = joined, wait_for_server = wait_next } end
    wait_next = false
  end

  for _, line in ipairs(vim.split(body_text:gsub('\r\n', '\n'), '\n', { plain = true })) do
    local sep_arg = line:match('^===%s*(.*)$')
    if sep_arg ~= nil then
      flush()
      if vim.trim(sep_arg):lower() == 'wait-for-server' then wait_next = true end
    else
      cur[#cur + 1] = line
    end
  end
  flush()
  return steps
end

local function pump_queue()
  if state.status ~= 'open' then return end
  while #state.queue > 0 do
    local nxt = state.queue[1]
    if nxt.wait_for_server and state.waiting_server then return end
    table.remove(state.queue, 1)
    M.send(nxt.text)
    if #state.queue > 0 and state.queue[1].wait_for_server then
      state.waiting_server = true
      return
    end
  end
end

---@param text string
---@return boolean ok
function M.send(text)
  if not state.proc or state.status ~= 'open' then return false end
  if state.backend == 'node' then
    local ok_enc, line = pcall(vim.json.encode, { type = 'send', data = text })
    if not ok_enc then return false end
    state.proc:write(line .. '\n')
  else
    -- websocat -t sends newline-delimited messages; collapse embedded newlines cleanly
    state.proc:write((text:gsub('\n', ' ')) .. '\n')
  end
  state.sent_count = state.sent_count + 1
  state.messages_sent[#state.messages_sent + 1] = text
  append_entry('sent', text)
  return true
end

---@param data? string
function M.ping(data)
  if not state.proc or state.status ~= 'open' then return end
  if state.backend == 'node' then state.proc:write(vim.json.encode({ type = 'ping', data = data or 'ping' }) .. '\n') end
  append_entry('system', 'Sent ping')
end

function M.close()
  local proc = state.proc
  if not proc then return end
  state.proc = nil
  if state.status == 'open' or state.status == 'connecting' then
    state.status = 'closed'
    append_entry('system', 'Closing WebSocket connection...')
  end
  if state.backend == 'node' then
    pcall(function() proc:write(vim.json.encode({ type = 'close', code = 1000, reason = 'client close' }) .. '\n') end)
    pcall(function() proc:write(nil) end)
  else
    pcall(function() proc:write(nil) end)
    pcall(function() proc:kill(15) end)
  end
  local cb = state.done_cb
  if cb then
    state.done_cb = nil
    cb(true)
  end
end

---@return boolean
function M.is_active() return state.proc ~= nil and (state.status == 'connecting' or state.status == 'open') end

---@return HttpWs.State
function M.get_state() return state end

---@param built { url: string, insecure?: boolean, headers?: { name: string, value: string }[] }
---@return string[] argv
function M.build_websocat_argv(built)
  local argv = { 'websocat', '-t' }
  if built.insecure then argv[#argv + 1] = '-k' end
  for _, h in ipairs(built.headers or {}) do
    argv[#argv + 1] = '-H'
    argv[#argv + 1] = h.name .. ': ' .. h.value
  end
  argv[#argv + 1] = '--'
  argv[#argv + 1] = built.url
  return argv
end

---@param doc HttpParser.Document
---@param sec HttpParser.Section
---@param bufnr integer
---@param opts? table
---@param done? fun(ok: boolean)
function M.run(doc, sec, bufnr, opts, done)
  opts = opts or {}
  if M.is_active() then M.close() end

  local built = opts.built
  if not built then
    local build_err
    built, build_err = require('extensions.http.runner').build_request(doc, sec, bufnr, opts)
    if not built then
      vim.notify('WebSocket build failed: ' .. tostring(build_err), vim.log.levels.ERROR)
      if done then done(false) end
      return
    end
  end

  local show_ui = opts.show_ui ~= false
  state.status = 'connecting'
  state.url = built.url
  state.sent_count = 0
  state.recv_count = 0
  state.entries = {}
  state.messages_sent = {}
  state.messages_recv = {}
  state.queue = M.parse_scripted_messages(built.body_text)
  state.waiting_server = (#state.queue > 0 and state.queue[1].wait_for_server) or false
  state.done_cb = done
  state.on_open_cb = opts.on_open
  if opts.split then state.split = opts.split end

  for _, f in ipairs(built.cleanup_files or {}) do
    pcall(os.remove, f)
  end

  if show_ui then ensure_ws_window(opts.split) end

  local backend = opts.backend
  if not backend or backend == 'auto' then
    if vim.fn.executable('websocat') == 1 then
      backend = 'websocat'
    elseif vim.fn.executable('node') == 1 then
      backend = 'node'
    else
      state.status = 'error'
      append_entry('error', 'Neither `websocat` nor `node` is available for WebSocket connections.')
      local cb = state.done_cb
      if cb then
        state.done_cb = nil
        cb(false)
      end
      return
    end
  end

  state.backend = backend
  append_entry('system', string.format('Connecting to %s (%s)...', built.url, backend))

  if backend == 'node' then
    local bridge = ensure_bridge()
    local line_buf = ''
    local hdr_map = {} ---@type table<string, string>
    for _, h in ipairs(built.headers or {}) do
      hdr_map[h.name] = h.value
    end

    state.proc = vim.system({ 'node', bridge }, {
      stdin = true,
      text = false,
      stdout = function(err, data)
        if err or not data then return end
        vim.schedule(function()
          line_buf = line_buf .. data
          while true do
            local nl = line_buf:find('\n', 1, true)
            if not nl then break end
            local raw = line_buf:sub(1, nl - 1)
            line_buf = line_buf:sub(nl + 1)
            if raw ~= '' then
              local ok_dec, ev = pcall(vim.json.decode, raw)
              if ok_dec and type(ev) == 'table' then
                if ev.type == 'open' then
                  state.status = 'open'
                  append_entry('system', 'Connected!')
                  pump_queue()
                  local ocb = state.on_open_cb
                  if ocb then
                    state.on_open_cb = nil
                    ocb()
                  end
                elseif ev.type == 'message' then
                  local msg = tostring(ev.data or '')
                  state.recv_count = state.recv_count + 1
                  state.messages_recv[#state.messages_recv + 1] = msg
                  append_entry('recv', msg)
                  if state.waiting_server then
                    state.waiting_server = false
                    pump_queue()
                  end
                elseif ev.type == 'pong' then
                  append_entry('pong', 'Pong: ' .. tostring(ev.data or ''))
                elseif ev.type == 'close' then
                  state.status = 'closed'
                  state.proc = nil
                  append_entry('system', string.format('Disconnected (code=%s%s)', tostring(ev.code or 1000), ev.reason and ev.reason ~= '' and (', ' .. ev.reason) or ''))
                  local cb = state.done_cb
                  if cb then
                    state.done_cb = nil
                    cb(true)
                  end
                elseif ev.type == 'error' then
                  state.status = 'error'
                  append_entry('error', tostring(ev.message or 'WebSocket error'))
                end
              end
            end
          end
        end)
      end,
      stderr = function(err, data)
        if not err and data and vim.trim(data) ~= '' then vim.schedule(function() append_entry('error', vim.trim(data)) end) end
      end,
    }, function(out)
      vim.schedule(function()
        state.proc = nil
        if state.status ~= 'closed' and state.status ~= 'error' then
          state.status = (out.code == 0) and 'closed' or 'error'
          append_entry(out.code == 0 and 'system' or 'error', 'WebSocket process exited (code ' .. tostring(out.code) .. ')')
        end
        local cb = state.done_cb
        if cb then
          state.done_cb = nil
          cb(out.code == 0 or state.status == 'closed')
        end
      end)
    end)

    local connect_cmd = vim.json.encode({
      type = 'connect',
      url = built.url,
      headers = hdr_map,
      insecure = built.insecure == true,
    })
    state.proc:write(connect_cmd .. '\n')
  else
    local argv = M.build_websocat_argv(built)

    local line_buf = ''
    state.proc = vim.system(argv, {
      stdin = true,
      text = false,
      stdout = function(err, data)
        if err or not data then return end
        vim.schedule(function()
          line_buf = line_buf .. data
          while true do
            local nl = line_buf:find('\n', 1, true)
            if not nl then break end
            local msg = line_buf:sub(1, nl - 1)
            line_buf = line_buf:sub(nl + 1)
            state.recv_count = state.recv_count + 1
            state.messages_recv[#state.messages_recv + 1] = msg
            append_entry('recv', msg)
            if state.waiting_server then
              state.waiting_server = false
              pump_queue()
            end
          end
        end)
      end,
      stderr = function(err, data)
        if not err and data and vim.trim(data) ~= '' then vim.schedule(function() append_entry('error', vim.trim(data)) end) end
      end,
    }, function(out)
      vim.schedule(function()
        state.proc = nil
        state.status = (out.code == 0) and 'closed' or 'error'
        append_entry(out.code == 0 and 'system' or 'error', 'websocat exited (code ' .. tostring(out.code) .. ')')
        local cb = state.done_cb
        if cb then
          state.done_cb = nil
          cb(out.code == 0 or state.status == 'closed')
        end
      end)
    end)

    vim.defer_fn(function()
      if state.proc and state.status == 'connecting' then
        state.status = 'open'
        append_entry('system', 'Connected (websocat)')
        pump_queue()
        local ocb = state.on_open_cb
        if ocb then
          state.on_open_cb = nil
          ocb()
        end
      end
    end, 80)
  end
end

return M
