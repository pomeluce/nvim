local function setup_toggleterm()
  local opts = {
    direction = 'float',
    highlights = { FloatBorder = { link = 'FloatBorder' } },
    float_opts = { width = 100, height = 30, title_pos = 'center', border = 'rounded' },
  }
  if require('utils').platform.is_win then opts.shell = 'pwsh.exe -NoLogo -NoProfile' end

  require('toggleterm').setup(opts)

  local term = require('extensions.terminal')
  -- 覆盖插件自带 :TermNew, 纳入 tab 系统(:ToggleTerm 保持原义)
  vim.api.nvim_create_user_command('TermNew', function() term.new_tab() end, { nargs = 0, desc = 'New terminal tab' })
  vim.api.nvim_create_user_command('TermRename', function(o) term.rename_tab(o.args) end, { nargs = '*', desc = 'Rename current terminal tab' })
  vim.api.nvim_create_user_command('TermSelect', function() term.select_tab() end, { nargs = 0, desc = 'Select terminal tab' })
end

local cmds = { 'ToggleTerm', 'TermNew', 'TermRename', 'TermSelect' }
local plugin_spec = { id = 'toggleterm.nvim', name = 'toggleterm.nvim' }

local function ensure_loaded()
  if PackUtils.load(plugin_spec, setup_toggleterm) then return require('extensions.terminal') end
end

PackUtils.on_cmd(cmds, plugin_spec, setup_toggleterm)

local map = vim.keymap.set
-- 隐藏时打开终端; 可见时作为一次性前导键读取一个 tab 操作。
map({ 'n', 't' }, '<C-t>', function()
  local term = ensure_loaded()
  if term then term.toggle_or_prefix() end
end, { desc = 'Terminal toggle/prefix' })

map('n', '<leader>rf', function()
  local term = ensure_loaded()
  if term then term.runFile() end
end, { desc = 'Run current buffer file' })

vim.api.nvim_create_autocmd('FileType', {
  group = vim.api.nvim_create_augroup('DisableTerminalToggleInAgents', { clear = true }),
  pattern = { 'claudecode', 'codex-terminal', 'agy-terminal' },
  callback = function(event) vim.keymap.set('t', '<C-t>', '<C-t>', { buffer = event.buf, remap = false, silent = true }) end,
})
