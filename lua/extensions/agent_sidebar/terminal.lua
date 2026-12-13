local api = vim.api
local M = {}

local registry = {}

function M.register(entry) registry[entry.id] = entry end

function M.visible(session)
  if not session.buf or not api.nvim_buf_is_valid(session.buf) then return end
  local tab = api.nvim_get_current_tabpage()
  if session.win and api.nvim_win_is_valid(session.win) and api.nvim_win_get_tabpage(session.win) == tab and api.nvim_win_get_buf(session.win) == session.buf then
    return session.win
  end
  for _, win in ipairs(vim.fn.win_findbuf(session.buf)) do
    if api.nvim_win_get_tabpage(win) == tab then return win end
  end
end

function M.winbar_title(adapter_id)
  local entry = registry[adapter_id]
  local adapter = entry and entry.adapter
  local win = vim.g.statusline_winid
  local buf = (win and win ~= 0 and api.nvim_win_is_valid(win)) and api.nvim_win_get_buf(win) or 0
  local instance = (adapter and vim.b[buf][adapter.instance_var]) or 1
  local title = vim.b[buf].term_title
  if type(title) == 'string' then
    title = vim.trim(title)
    if title ~= '' and not vim.startswith(title, 'term://') and not vim.startswith(title, '/') then return ('%d: %s'):format(instance, title) end
  end
  return ('%d: %s'):format(instance, adapter and adapter.default_title or 'Agent CLI')
end

local function winbar_expr(adapter) return ("%%#Title#%%{v:lua.require('extensions.agent_sidebar.terminal').winbar_title('%s')}%%*"):format(adapter.id) end

local function set_winbar(win, adapter)
  local expr = winbar_expr(adapter)
  if vim.wo[win].winbar ~= expr then vim.wo[win].winbar = expr end
end

local function configure_window(win, adapter, lock_buf)
  local options = vim.wo[win]
  options.number = false
  options.relativenumber = false
  options.signcolumn = 'no'
  options.foldcolumn = '0'
  options.statuscolumn = ''
  options.scrolloff = 0
  options.sidescrolloff = 0
  options.winfixwidth = true
  options.winfixbuf = lock_buf ~= false
  set_winbar(win, adapter)
end

local function inner_size(win)
  local info = vim.fn.getwininfo(win)[1]
  if not info then return nil, nil end
  return math.max(1, info.width - info.textoff), math.max(1, info.height)
end

local function hide_window(session, win)
  local tab = api.nvim_win_get_tabpage(win)
  local previous = session.return_to[tab]
  if session.win == win then session.win = nil end
  if win == api.nvim_get_current_win() and previous and api.nvim_win_is_valid(previous) then api.nvim_set_current_win(previous) end
  if not pcall(api.nvim_win_hide, win) then
    vim.wo[win].winfixbuf = false
    vim.wo[win].winfixwidth = false
    vim.wo[win].winbar = ''
    api.nvim_win_set_buf(win, api.nvim_create_buf(true, false))
  end
end

function M.hide(session)
  local win = M.visible(session)
  if win then hide_window(session, win) end
end

local function is_any_agent_buf(buf)
  local ft = vim.bo[buf].filetype
  if ft == 'claudecode' then return true end
  for _, entry in pairs(registry) do
    local adapter = entry.adapter
    if ft == adapter.filetype or vim.b[buf][adapter.root_var] then return true end
  end
  return false
end

local function hide_other_agents(current_id)
  local tab = api.nvim_get_current_tabpage()
  local current_entry = registry[current_id]
  local current_adapter = current_entry and current_entry.adapter
  local found_other = {}
  local has_claude = false

  for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
    local buf = api.nvim_win_get_buf(win)
    local ft = vim.bo[buf].filetype
    if ft == 'claudecode' then
      has_claude = true
    else
      for id, entry in pairs(registry) do
        if id ~= current_id and (ft == entry.adapter.filetype or vim.b[buf][entry.adapter.root_var]) then found_other[id] = entry end
      end
    end
  end

  for _, entry in pairs(found_other) do
    if type(entry.close) == 'function' then pcall(entry.close) end
  end

  if has_claude and vim.fn.exists(':ClaudeCodeClose') == 2 then pcall(function() vim.cmd('ClaudeCodeClose') end) end

  for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
    local buf = api.nvim_win_get_buf(win)
    local ft = vim.bo[buf].filetype
    if ft == 'claudecode' then
      pcall(api.nvim_win_hide, win)
    elseif current_adapter and ft ~= current_adapter.filetype and not vim.b[buf][current_adapter.root_var] and is_any_agent_buf(buf) then
      pcall(api.nvim_win_hide, win)
    end
  end
end

function M.send(session, bytes)
  if not session.job then return false end
  local ok, written = pcall(vim.fn.chansend, session.job, bytes)
  return ok and written > 0
end

function M.screen_lines(session)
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

function M.empty_composer(adapter, session)
  if adapter.empty_composer then return adapter.empty_composer(session, M.screen_lines(session)) end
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

function M.flush(adapter, session)
  if adapter.require_ready and not session.ready then return end
  if not session.job then return end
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

local function watch_terminal(adapter, session, buf)
  local scheduled = false
  local function schedule_flush()
    local has_work = #session.pending > 0 or session.pending_slash ~= nil
    if scheduled or ((not adapter.require_ready or session.ready) and not has_work) then return end
    scheduled = true
    local delay = (not adapter.require_ready or session.ready) and 50 or 150
    vim.defer_fn(function()
      scheduled = false
      if session.buf ~= buf or not session.job then return end
      if adapter.require_ready and not session.ready and adapter.looks_ready and adapter.looks_ready(M.screen_lines(session)) then session.ready = true end
      M.flush(adapter, session)
    end, delay)
  end

  api.nvim_create_autocmd('WinEnter', {
    buffer = buf,
    callback = function()
      local win = api.nvim_get_current_win()
      if session.job and win == M.visible(session) and api.nvim_win_get_buf(win) == buf then
        configure_window(win, adapter)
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
      if event.data.sequence:match('^\27%][02];') then
        vim.schedule(function()
          if M.visible(session) then vim.cmd.redrawstatus() end
        end)
        return
      end
      if adapter.on_term_request then adapter.on_term_request(session, event.data.sequence, schedule_flush) end
    end,
  })

  api.nvim_buf_attach(buf, false, { on_lines = schedule_flush })
end

local function buffer_for(adapter, session)
  if not session.buf or not api.nvim_buf_is_valid(session.buf) then
    session.job, session.ready, session.status, session.prompt_kind = nil, false, nil, nil
    session.buf = api.nvim_create_buf(false, true)
    vim.b[session.buf][adapter.root_var] = session.root
    vim.b[session.buf][adapter.type_var] = adapter.id
    vim.b[session.buf][adapter.instance_var] = session.instance_sequence
    vim.bo[session.buf].bufhidden = 'hide'
  end
  return session.buf
end

local function start(adapter, session, config, win, args)
  local argv = { config[adapter.cmd_key] }
  vim.list_extend(argv, config[adapter.args_key])
  vim.list_extend(argv, args or {})
  local buf = session.buf
  session.ready = false
  local job = api.nvim_win_call(win, function()
    return vim.fn.jobstart(argv, {
      cwd = session.root,
      term = true,
      on_exit = function(id, code)
        if session.job ~= id then return end
        session.job, session.ready, session.status, session.prompt_kind, session.pending, session.pending_slash = nil, false, nil, nil, {}, nil
        vim.schedule(function()
          if session.buf ~= buf or not api.nvim_buf_is_valid(buf) then return end
          for _, target in ipairs(vim.fn.win_findbuf(buf)) do
            if api.nvim_win_is_valid(target) and api.nvim_win_get_buf(target) == buf then hide_window(session, target) end
          end
          if code ~= 0 then vim.notify(('%s exited with code %d'):format(adapter.title, code), vim.log.levels.WARN, { title = adapter.title }) end
        end)
      end,
    })
  end)
  if job <= 0 then error(('Could not start the %s executable'):format(adapter.title), 0) end
  session.job = job
  vim.bo[buf].filetype = adapter.filetype
  watch_terminal(adapter, session, buf)

  if adapter.ready_fallback_ms then
    vim.defer_fn(function()
      if session.buf == buf and session.job == job and not session.ready then
        session.ready = true
        M.flush(adapter, session)
      end
    end, adapter.ready_fallback_ms)
  end
end

function M.show(adapter, session, config, focus, args)
  hide_other_agents(adapter.id)

  local tab = api.nvim_get_current_tabpage()
  local current = api.nvim_get_current_win()
  local current_buf = api.nvim_win_get_buf(current)
  if api.nvim_win_get_config(current).relative == '' and not is_any_agent_buf(current_buf) then session.return_to[tab] = current end

  local win = M.visible(session)
  if session.buf and api.nvim_buf_is_valid(session.buf) and vim.bo[session.buf].buftype == 'terminal' and not session.job then
    local previous = session.buf
    session.buf = nil
    if win then
      vim.wo[win].winfixbuf = false
      api.nvim_win_set_buf(win, buffer_for(adapter, session))
    end
    api.nvim_buf_delete(previous, { force = true })
  end

  local buf = buffer_for(adapter, session)
  if not win then
    local width = math.max(1, math.floor(vim.o.columns * config.split_width_percentage))
    if session.job then
      local placeholder = api.nvim_create_buf(false, true)
      win = api.nvim_open_win(placeholder, false, { split = 'right', win = -1, width = width })
      configure_window(win, adapter, false)
      vim.cmd.redraw()
      api.nvim_win_set_buf(win, buf)
      vim.wo[win].winfixbuf = true
      if api.nvim_buf_is_valid(placeholder) then api.nvim_buf_delete(placeholder, { force = true }) end
    else
      win = api.nvim_open_win(buf, false, { split = 'right', win = -1, width = width })
      configure_window(win, adapter)
      vim.cmd.redraw()
    end
  else
    configure_window(win, adapter)
  end
  session.win = win
  if not session.job then start(adapter, session, config, win, args) end
  refresh_view(session, false)
  if focus then
    api.nvim_set_current_win(win)
    vim.cmd.startinsert()
  end
  vim.defer_fn(function()
    if session.buf == buf then M.flush(adapter, session) end
  end, 50)
end

return M
