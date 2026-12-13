local function get_agy()
  local agy = require('extensions.agent_sidebar.agy')
  if not agy.is_configured() then agy.setup({
    agy_cmd = vim.fn.exepath('agy') ~= '' and vim.fn.exepath('agy') or 'agy',
    split_width_percentage = 0.40,
  }) end
  return agy
end

local commands = {
  Agy = { 'toggle', desc = 'Toggle the Antigravity terminal sidebar' },
  AgyFocus = { 'focus', desc = 'Focus the Antigravity terminal' },
  AgyClose = { 'close', desc = 'Hide the Antigravity terminal' },
  AgyNew = { 'new', desc = 'Start a fresh Antigravity conversation' },
  AgyResume = { 'resume', desc = 'Open the Antigravity session picker' },
  AgyContinue = { 'continue', desc = 'Focus Antigravity or continue the most recent session' },
  AgyAdd = { 'add', nargs = '?', complete = 'file', desc = 'Add a path to the Antigravity composer' },
  AgySend = { 'selection', range = true, desc = 'Add the current selection to the Antigravity composer' },
  AgyTreeAdd = { 'tree', desc = 'Add the file explorer entry to the Antigravity composer' },
  AgyInterrupt = { 'interrupt', desc = 'Interrupt the active Antigravity turn' },
  AgyDiff = { 'diff', desc = 'Run the Antigravity diff command' },
  AgyModel = { 'model', desc = 'Select the Antigravity model' },
  AgyFork = { 'fork', desc = 'Fork the active Antigravity conversation' },
}

for name, spec in pairs(commands) do
  local action = spec[1]
  vim.api.nvim_create_user_command(name, function(opts) get_agy()[action](opts) end, {
    nargs = spec.nargs,
    complete = spec.complete,
    range = spec.range,
    desc = spec.desc,
  })
end

local map = vim.keymap.set
map('n', '<leader>gc', '<cmd>Agy<cr>', { desc = 'Toggle Antigravity' })
map('n', '<leader>gf', '<cmd>AgyFocus<cr>', { desc = 'Focus Antigravity' })
map('n', '<leader>gn', '<cmd>AgyNew<cr>', { desc = 'New Antigravity session' })
map('n', '<leader>gr', '<cmd>AgyResume<cr>', { desc = 'Resume Antigravity' })
map('n', '<leader>gC', '<cmd>AgyContinue<cr>', { desc = 'Continue Antigravity' })
map('n', '<leader>gq', '<cmd>AgyClose<cr>', { desc = 'Hide Antigravity' })
map('n', '<leader>gb', '<cmd>AgyAdd %<cr>', { desc = 'Add current file to Antigravity' })
map('x', '<leader>gs', '<cmd>AgySend<cr>', { desc = 'Add selection to Antigravity' })
map('n', '<leader>gi', '<cmd>AgyInterrupt<cr>', { desc = 'Interrupt Antigravity' })
map('n', '<leader>gd', '<cmd>AgyDiff<cr>', { desc = 'Open Antigravity diff' })
map('n', '<leader>gm', '<cmd>AgyModel<cr>', { desc = 'Select Antigravity model' })
map('n', '<leader>gk', '<cmd>AgyFork<cr>', { desc = 'Fork Antigravity session' })

vim.api.nvim_create_autocmd('FileType', {
  group = vim.api.nvim_create_augroup('AgyExplorerMappings', { clear = true }),
  pattern = { 'NvimTree', 'neo-tree', 'oil', 'minifiles', 'netrw' },
  callback = function(event) map('n', '<leader>gs', '<cmd>AgyTreeAdd<cr>', { buffer = event.buf, desc = 'Add file to Antigravity' }) end,
})
