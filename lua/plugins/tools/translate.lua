PackUtils.on_cmd(
  { 'Translate' },
  { name = 'translate.nvim' },
  function()
    require('translate').setup({
      default = { command = 'translate_shell' },
      preset = { command = { translate_shell = { args = { '-e', 'bing' } } } },
    })
  end
)

local map = vim.keymap.set
map('n', '<leader>tr', 'viw<cmd>Translate ZH -output=replace<cr>', { desc = 'Translate text and replace (normal)' })
map('v', '<leader>tr', ':Translate ZH -output=replace<cr>', { silent = true, desc = 'Translate text and replace (visual)' })
map('n', '<leader>ts', 'viw<cmd>Translate ZH<cr>', { desc = 'Translate text in floating (normal)' })
map('v', '<leader>ts', ':Translate ZH<cr>', { silent = true, desc = 'Translate text in floating (visual)' })
