local context = require('extensions.agent_sidebar.context')
local terminal = require('extensions.agent_sidebar.terminal')

local M = {}

function M.create(adapter)
  local api_mod = {}
  local defaults = {
    [adapter.cmd_key] = adapter.default_cmd,
    [adapter.args_key] = {},
    split_width_percentage = 0.40,
  }
  local config = vim.deepcopy(defaults)
  local configured = false
  local sessions = {}
  local next_instance_sequence = 0

  function api_mod.is_configured() return configured end

  function api_mod.setup(opts)
    local updated = vim.tbl_extend('force', defaults, opts or {})
    vim.validate(adapter.cmd_key, updated[adapter.cmd_key], 'string')
    vim.validate(adapter.args_key, updated[adapter.args_key], 'table')
    vim.validate(
      'split_width_percentage',
      updated.split_width_percentage,
      function(value) return type(value) == 'number' and value > 0 and value < 1 end,
      'a fraction between 0 and 1'
    )
    updated[adapter.cmd_key] = vim.fn.expand(updated[adapter.cmd_key])
    config = updated
    configured = true
  end

  local function session_for(root)
    root = root or context.root(adapter.root_var)
    if not sessions[root] then
      next_instance_sequence = next_instance_sequence + 1
      sessions[root] = {
        root = root,
        pending = {},
        pending_slash = nil,
        return_to = {},
        ready = false,
        instance_sequence = next_instance_sequence,
      }
    end
    return sessions[root]
  end

  local function notify(message, level) vim.notify(message, level or vim.log.levels.INFO, { title = adapter.title }) end

  local function show(session, focus, args)
    for _, other in pairs(sessions) do
      if other ~= session then terminal.hide(other) end
    end
    local ok, err = pcall(terminal.show, adapter, session, config, focus, args)
    if not ok then
      terminal.hide(session)
      notify(('Cannot open %s sidebar: %s'):format(adapter.title, err), vim.log.levels.ERROR)
    end
    return ok
  end

  function api_mod.toggle()
    local session = session_for()
    if terminal.visible(session) then
      terminal.hide(session)
    else
      show(session, true)
    end
  end

  function api_mod.focus() show(session_for(), true) end

  function api_mod.close()
    for _, session in pairs(sessions) do
      if terminal.visible(session) then
        session.pending = {}
        session.pending_slash = nil
        terminal.hide(session)
        return
      end
    end
  end

  local function slash(session, command)
    if adapter.require_ready and not session.ready then
      session.pending_slash = command
      return
    end
    if terminal.empty_composer(adapter, session) and terminal.send(session, command .. '\r') then return end
    notify(('Use %s in the %s composer'):format(command, adapter.title))
  end

  function api_mod.new()
    local session = session_for()
    local active = session.job ~= nil
    if show(session, true) and active then slash(session, '/new') end
  end

  function api_mod.resume()
    local session = session_for()
    local active = session.job ~= nil
    if adapter.resume_args then
      if show(session, true, adapter.resume_args) and active then slash(session, '/resume') end
    else
      if show(session, true) then slash(session, '/resume') end
    end
  end

  function api_mod.continue() show(session_for(), true, adapter.continue_args) end

  local function add_to_draft(session, text)
    table.insert(session.pending, text)
    show(session, false)
  end

  local function add_path(session, path) add_to_draft(session, context.path_reference(session.root, path, nil, nil, adapter.ref_prefix)) end

  function api_mod.add(opts)
    local session = session_for()
    local name = opts.args
    local path = name ~= '' and name ~= '%' and vim.fs.abspath(name) or context.buffer_path()
    if path then
      add_path(session, path)
    else
      notify(('Open a file or supply a path to :%s'):format(adapter.add_command), vim.log.levels.WARN)
    end
  end

  function api_mod.selection(opts)
    local text, path, start_line, end_line = context.selection(opts)
    local session = session_for()
    if text and path then
      add_to_draft(session, context.path_reference(session.root, path, start_line, end_line, adapter.ref_prefix))
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
    else
      notify(('Select text or supply a line range to :%s'):format(adapter.send_command), vim.log.levels.WARN)
    end
  end

  function api_mod.tree()
    local path = context.tree_path()
    if path then
      add_path(session_for(context.root(adapter.root_var, path)), path)
    else
      notify('No local file explorer entry under the cursor', vim.log.levels.WARN)
    end
  end

  function api_mod.interrupt()
    local session = session_for()
    if adapter.can_interrupt(session) and terminal.send(session, '\27') then return end
    notify(adapter.interrupt_fallback or ('No active %s session to interrupt'):format(adapter.title), vim.log.levels.WARN)
  end

  function api_mod.diff()
    local session = session_for()
    if show(session, true) then slash(session, '/diff') end
  end

  if adapter.extra_slash then
    for action_name, command in pairs(adapter.extra_slash) do
      api_mod[action_name] = function()
        local session = session_for()
        if show(session, true) then slash(session, command) end
      end
    end
  end

  terminal.register({
    id = adapter.id,
    adapter = adapter,
    close = api_mod.close,
  })

  return api_mod
end

return M
