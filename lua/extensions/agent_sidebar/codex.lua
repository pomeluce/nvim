return require('extensions.agent_sidebar').create({
  id = 'codex',
  title = 'Codex',
  default_title = ' Codex CLI',
  filetype = 'codex-terminal',
  root_var = 'codex_root',
  type_var = 'codex_buffer_type',
  instance_var = 'codex_instance',
  cmd_key = 'codex_cmd',
  args_key = 'codex_args',
  default_cmd = 'codex',
  ref_prefix = '',
  add_command = 'CodexAdd',
  send_command = 'CodexSend',
  resume_args = { 'resume' },
  continue_args = { 'resume', '--last' },
  require_ready = false,
  on_term_request = function(session, sequence, schedule_flush)
    local data = sequence:match('^\27%]7501;state=(.*)$')
    if not data then return end
    local state, app, detail = data:match('^(%a+):app=(%w+)(.*)$')
    if app == 'codex' then
      session.status = state
      session.prompt_kind = detail:match('^:kind=(%a+)$')
      schedule_flush()
    elseif data == 'clear' then
      session.status, session.prompt_kind = nil, nil
    end
  end,
  empty_composer = function(session, lines)
    if session.status ~= 'idle' then return false end
    if not lines[#lines] or not lines[#lines]:find('? for shortcuts', 1, true) then return false end
    for index = #lines - 1, math.max(1, #lines - 6), -1 do
      local line = vim.trim(lines[index])
      if line:find('›', 1, true) == 1 then return line == '› Ask Codex to do anything' end
    end
    return false
  end,
  can_interrupt = function(session) return session.status == 'working' end,
  interrupt_fallback = 'Focus Codex and use its interrupt key',
})
