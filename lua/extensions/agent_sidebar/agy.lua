local PROMPT_GLYPHS = { '>', '›', '❯' }
local READY_HINTS = { '╭', '╰', '─', '?', '/help', 'Enter' }
local PLACEHOLDER_PREFIXES = { '^ask ', '^type ', '^enter ', '^send ', '^message ', '^what ', '^describe ', '^write ', '^chat ' }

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

return require('extensions.agent_sidebar').create({
  id = 'agy',
  title = 'Antigravity',
  default_title = '󰚩 Antigravity CLI',
  filetype = 'agy-terminal',
  root_var = 'agy_root',
  type_var = 'agy_buffer_type',
  instance_var = 'agy_instance',
  cmd_key = 'agy_cmd',
  args_key = 'agy_args',
  default_cmd = 'agy',
  ref_prefix = '@',
  add_command = 'AgyAdd',
  send_command = 'AgySend',
  continue_args = { '--continue' },
  require_ready = true,
  ready_fallback_ms = 1200,
  extra_slash = {
    model = '/model',
    fork = '/fork',
  },
  looks_ready = function(lines)
    if #lines == 0 then return false end
    if extract_prompt_text(lines) ~= nil then return true end
    for index = #lines, math.max(1, #lines - 9), -1 do
      local line = lines[index]
      for _, hint in ipairs(READY_HINTS) do
        if line:find(hint, 1, true) then return true end
      end
    end
    return false
  end,
  empty_composer = function(session, lines)
    if not session.ready or #lines == 0 then return false end
    local text = extract_prompt_text(lines)
    if text == nil then return false end
    if text == '' then return true end
    local lower = text:lower()
    if lower:find('for shortcuts', 1, true) or lower:find('for commands', 1, true) then return true end
    for _, prefix in ipairs(PLACEHOLDER_PREFIXES) do
      if lower:match(prefix) then return true end
    end
    return false
  end,
  can_interrupt = function(session) return session.job ~= nil end,
  interrupt_fallback = 'No active Antigravity session to interrupt',
})
