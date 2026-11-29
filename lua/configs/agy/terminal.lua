local api = vim.api
local M = {}

local PROMPT_GLYPHS = { '>', '›', '❯' }
local READY_HINTS = { '╭', '╰', '─', '?', '/help', 'Enter' }
local PLACEHOLDER_PREFIXES = { '^ask ', '^type ', '^enter ', '^send ', '^message ', '^what ', '^describe ', '^write ', '^chat ' }

function M.visible(session)
  if not session.buf or not api.nvim_buf_is_valid(session.buf) then return end
  local tab = api.nvim_get_current_tabpage()
  for _, win in ipairs(vim.fn.win_findbuf(session.buf)) do
    if api.nvim_win_get_tabpage(win) == tab then return win end
  end
end

function M.winbar_title()
  local win = vim.g.statusline_winid
  local buf = (win and win ~= 0 and api.nvim_win_is_valid(win)) and api.nvim_win_get_buf(win) or 0
  local instance = vim.b[buf].agy_instance or 1
  local title = vim.b[buf].term_title
  if type(title) == 'string' then
    title = vim.trim(title)
    if title ~= '' and not vim.startswith(title, 'term://') and not vim.startswith(title, '/') then return ('%d: %s'):format(instance, title) end
  end
  return ('%d: 󰚩 Antigravity CLI'):format(instance)
end

local WINBAR = "%#Title#%{v:lua.require('configs.agy.terminal').winbar_title()}%*"

local function set_winbar(win)
  if vim.wo[win].winbar ~= WINBAR then vim.wo[win].winbar = WINBAR end
end

local function configure_window(win)
  local options = vim.wo[win]
  options.number = false
  options.relativenumber = false
  options.signcolumn = 'no'
  options.foldcolumn = '0'
  options.statuscolumn = ''
  options.scrolloff = 0
  options.sidescrolloff = 0
  options.winfixwidth = true
  set_winbar(win)
end

local function inner_size(win)
  local info = vim.fn.getwininfo(win)[1]
  if not info then return nil, nil end
  return math.max(1, info.width - info.textoff), math.max(1, info.height)
end

local function hide_window(session, win)
  local tab = api.nvim_win_get_tabpage(win)
  local previous = session.return_to[tab]
  if win == api.nvim_get_current_win() and previous and api.nvim_win_is_valid(previous) then api.nvim_set_current_win(previous) end
  if not pcall(api.nvim_win_hide, win) then
    vim.wo[win].winfixwidth = false
    vim.wo[win].winbar = ''
    api.nvim_win_set_buf(win, api.nvim_create_buf(true, false))
  end
end

function M.hide(session)
  local win = M.visible(session)
  if win then hide_window(session, win) end
end

local function hide_other_agents()
  local tab = api.nvim_get_current_tabpage()
  local has_codex, has_claude = false, false

  for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
    local buf = api.nvim_win_get_buf(win)
    local ft = vim.bo[buf].filetype
    if ft == 'codex-terminal' or vim.b[buf].codex_root then
      has_codex = true
    elseif ft == 'claudecode' then
      has_claude = true
    end
  end

  if has_codex then
    local ok, codex = pcall(require, 'configs.codex')
    if ok and type(codex.close) == 'function' then pcall(codex.close) end
  end

  if has_claude and vim.fn.exists(':ClaudeCodeClose') == 2 then pcall(function() vim.cmd('ClaudeCodeClose') end) end

  for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
    local buf = api.nvim_win_get_buf(win)
    local ft = vim.bo[buf].filetype
    if ft == 'codex-terminal' or vim.b[buf].codex_root or ft == 'claudecode' then pcall(api.nvim_win_hide, win) end
  end
end

function M.send(session, bytes)
  if not session.job then return false end
  local ok, written = pcall(vim.fn.chansend, session.job, bytes)
  return ok and written > 0
end

local function screen_lines(session)
  local win = M.visible(session)
  if not win or not session.buf or not api.nvim_buf_is_valid(session.buf) then return {} end

  local last = api.nvim_buf_line_count(session.buf)
  local first = math.max(0, last - api.nvim_win_get_height(win))
  local lines = api.nvim_buf_get_lines(session.buf, first, last, false)
  while #lines > 0 and vim.trim(lines[#lines]) == '' do
    table.remove(lines)
  end
  return lines
end

local function extract_prompt_text(lines)
  for index = #lines, math.max(1, #lines - 9), -1 do
    local line = vim.trim(lines[index])
    if line:sub(1, #'│') == '│' then line = vim.trim(line:sub(#'│' + 1)) end
    if line:sub(-#'│') == '│' then line = vim.trim(line:sub(1, -#'│' - 1)) end
    for _, glyph in ipairs(PROMPT_GLYPHS) do
      if line:sub(1, #glyph) == glyph then
        local rest = line:sub(#glyph + 1)
        if rest == '' or rest:match('^%s') then return vim.trim(rest) end
      end
    end
  end
  return nil
end

local function looks_ready(lines)
  if #lines == 0 then return false end
  if extract_prompt_text(lines) ~= nil then return true end
  for index = #lines, math.max(1, #lines - 9), -1 do
    local line = lines[index]
    for _, hint in ipairs(READY_HINTS) do
      if line:find(hint, 1, true) then return true end
    end
  end
  return false
end

function M.empty_composer(session)
  local win = M.visible(session)
  if not win or not session.job or not session.ready then return false end

  local lines = screen_lines(session)
  if #lines == 0 then return false end

  local text = extract_prompt_text(lines)
  if text == nil then return false end
  if text == '' then return true end

  local lower = text:lower()
  if lower:find('for shortcuts', 1, true) or lower:find('for commands', 1, true) then return true end
  for _, prefix in ipairs(PLACEHOLDER_PREFIXES) do
    if lower:match(prefix) then return true end
  end
  return false
end

function M.paste(session)
  if #session.pending == 0 then return true end

  local text = table.concat(session.pending, '')
  -- A control character from an unsaved selection must remain text inside the paste.
  text = text:gsub('[%z\1-\8\11-\31\127]', function(char) return string.format('\\x%02x', char:byte()) end)
  if not M.send(session, '\27[200~' .. text .. '\27[201~') then return false end
  session.pending = {}
  return true
end

local function flush(session)
  if not session.ready or not session.job then return end
  M.paste(session)
  if session.pending_slash and #session.pending == 0 then
    local command = session.pending_slash
    session.pending_slash = nil
    M.send(session, command .. '\r')
  end
end

local function refresh_view(session, resize)
  local win = M.visible(session)
  if not win or not session.job then return end

  -- A full-screen TUI can leave a stale horizontal offset after the PTY size changes.
  if resize then
    local cols, rows = inner_size(win)
    if cols and rows then pcall(vim.fn.jobresize, session.job, cols, rows) end
  end
  local reset = false
  api.nvim_win_call(win, function()
    local view = vim.fn.winsaveview()
    if view.leftcol == 0 and view.skipcol == 0 then return end
    view.leftcol = 0
    view.skipcol = 0
    vim.fn.winrestview(view)
    reset = true
  end)
  if reset then vim.schedule(function()
    if M.visible(session) then vim.cmd.redraw({ bang = true }) end
  end) end
end

local function watch_terminal(session, buf)
  local scheduled = false
  local function schedule_flush()
    if scheduled or (session.ready and #session.pending == 0 and not session.pending_slash) then return end
    scheduled = true
    local delay = session.ready and 50 or 150
    vim.defer_fn(function()
      scheduled = false
      if session.buf ~= buf or not session.job then return end
      if not session.ready and looks_ready(screen_lines(session)) then session.ready = true end
      flush(session)
    end, delay)
  end

  api.nvim_create_autocmd('WinEnter', {
    buffer = buf,
    callback = function()
      local win = api.nvim_get_current_win()
      if session.job and api.nvim_win_get_buf(win) == buf then
        configure_window(win)
        api.nvim_win_call(win, function() vim.cmd.startinsert() end)
      end
    end,
  })

  api.nvim_create_autocmd('TermLeave', {
    buffer = buf,
    callback = function()
      vim.wo.scrolloff = 0
      vim.wo.sidescrolloff = 0
    end,
  })

  api.nvim_create_autocmd({ 'WinResized', 'VimResized' }, {
    buffer = buf,
    callback = function() refresh_view(session, true) end,
  })

  api.nvim_create_autocmd('TermRequest', {
    buffer = buf,
    callback = function(event)
      if session.buf ~= buf then return end
      if event.data.sequence:match('^\27%][02];') then vim.schedule(function()
        if M.visible(session) then vim.cmd.redrawstatus() end
      end) end
    end,
  })

  api.nvim_buf_attach(buf, false, { on_lines = schedule_flush })
end

local function buffer_for(session)
  if not session.buf or not api.nvim_buf_is_valid(session.buf) then
    session.job, session.ready = nil, false
    session.buf = api.nvim_create_buf(false, true)
    vim.b[session.buf].agy_root = session.root
    vim.b[session.buf].agy_buffer_type = 'agy'
    vim.b[session.buf].agy_instance = session.instance_sequence
    vim.bo[session.buf].bufhidden = 'hide'
  end
  return session.buf
end

local function start(session, config, win, args)
  local argv = { config.agy_cmd }
  vim.list_extend(argv, config.agy_args)
  vim.list_extend(argv, args or {})
  local buf = session.buf
  session.ready = false
  local job = api.nvim_win_call(win, function()
    return vim.fn.jobstart(argv, {
      cwd = session.root,
      term = true,
      on_exit = function(id, code)
        if session.job ~= id then return end
        session.job, session.ready, session.pending, session.pending_slash = nil, false, {}, nil
        vim.schedule(function()
          if session.buf ~= buf or not api.nvim_buf_is_valid(buf) then return end
          for _, target in ipairs(vim.fn.win_findbuf(buf)) do
            if api.nvim_win_is_valid(target) and api.nvim_win_get_buf(target) == buf then hide_window(session, target) end
          end
          if code ~= 0 then vim.notify(('Antigravity exited with code %d'):format(code), vim.log.levels.WARN, { title = 'Antigravity' }) end
        end)
      end,
    })
  end)
  if job <= 0 then error('Could not start the Antigravity executable', 0) end
  session.job = job
  vim.bo[buf].filetype = 'agy-terminal'
  watch_terminal(session, buf)

  -- Fallback readiness timer so cold-start queues never stall if TUI chrome changes.
  vim.defer_fn(function()
    if session.buf == buf and session.job == job and not session.ready then
      session.ready = true
      flush(session)
    end
  end, 1200)
end

function M.show(session, config, focus, args)
  hide_other_agents()

  local tab = api.nvim_get_current_tabpage()
  local current = api.nvim_get_current_win()
  local current_buf = api.nvim_win_get_buf(current)
  if api.nvim_win_get_config(current).relative == '' and not vim.b[current_buf].agy_root and not vim.b[current_buf].codex_root and vim.bo[current_buf].filetype ~= 'claudecode' then
    session.return_to[tab] = current
  end

  local win = M.visible(session)
  if session.buf and api.nvim_buf_is_valid(session.buf) and vim.bo[session.buf].buftype == 'terminal' and not session.job then
    local previous = session.buf
    session.buf = nil
    if win then api.nvim_win_set_buf(win, buffer_for(session)) end
    api.nvim_buf_delete(previous, { force = true })
  end

  local buf = buffer_for(session)
  if not win then
    local width = math.max(1, math.floor(vim.o.columns * config.split_width_percentage))
    if session.job then
      local placeholder = api.nvim_create_buf(false, true)
      win = api.nvim_open_win(placeholder, false, { split = 'right', win = -1, width = width })
      configure_window(win)
      vim.cmd.redraw()
      api.nvim_win_set_buf(win, buf)
      if api.nvim_buf_is_valid(placeholder) then api.nvim_buf_delete(placeholder, { force = true }) end
    else
      win = api.nvim_open_win(buf, false, { split = 'right', win = -1, width = width })
      configure_window(win)
      vim.cmd.redraw()
    end
  else
    configure_window(win)
  end
  if not session.job then start(session, config, win, args) end
  refresh_view(session, false)
  if focus then
    api.nvim_set_current_win(win)
    vim.cmd.startinsert()
  end
  vim.defer_fn(function()
    if session.buf == buf and session.ready then flush(session) end
  end, 50)
end

return M
