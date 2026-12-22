PackUtils.on_cmd(
  { 'Translate' },
  { name = 'smart-translate.nvim', deps = { 'http.nvim' } },
  function()
    require('smart-translate').setup({
      default = {
        cmds = {
          source = 'auto',
          target = 'zh-CN',
          handle = 'float',
          engine = 'google',
        },
        cache = true,
      },
    })
  end
)

local map = vim.keymap.set
map('n', '<leader>tr', 'viw:Translate --handle=replace<cr>', { silent = true, desc = 'Translate text and replace (normal)' })
map('v', '<leader>tr', ':Translate --handle=replace<cr>', { silent = true, desc = 'Translate text and replace (visual)' })
map('n', '<leader>ts', 'viw:Translate --handle=float<cr>', { silent = true, desc = 'Translate text in floating (normal)' })
map('v', '<leader>ts', ':Translate --handle=float<cr>', { silent = true, desc = 'Translate text in floating (visual)' })
