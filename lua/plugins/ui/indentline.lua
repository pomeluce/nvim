vim.api.nvim_create_autocmd('BufEnter', {
  once = true,
  callback = function()
    PackUtils.load({ name = 'indent-blankline.nvim' }, function()
      local hooks = require('ibl.hooks')
      hooks.register(hooks.type.HIGHLIGHT_SETUP, function()
        local p = require('theme.palette').get()
        vim.api.nvim_set_hl(0, 'RainbowBlue', { default = true, fg = p.cyan, ctermfg = 'Blue' })
        vim.api.nvim_set_hl(0, 'RainbowViolet', { default = true, fg = p.purple, ctermfg = 'Magenta' })
        vim.api.nvim_set_hl(0, 'RainbowRed', { default = true, fg = p.red, ctermfg = 'Red' })
        vim.api.nvim_set_hl(0, 'RainbowYellow', { default = true, fg = p.yellow, ctermfg = 'Yellow' })
        vim.api.nvim_set_hl(0, 'RainbowGreen', { default = true, fg = p.green, ctermfg = 'Green' })
        vim.api.nvim_set_hl(0, 'RainbowOrange', { default = true, fg = p.orange, ctermfg = 'White' })
        vim.api.nvim_set_hl(0, 'RainbowCyan', { default = true, fg = p.cyan, ctermfg = 'Cyan' })
      end)
      hooks.register(hooks.type.SCOPE_HIGHLIGHT, hooks.builtin.scope_highlight_from_extmark)
      local highlight = { 'RainbowBlue', 'RainbowViolet', 'RainbowRed', 'RainbowYellow', 'RainbowGreen', 'RainbowOrange', 'RainbowCyan' }
      require('ibl').setup({ indent = { char = '│' }, scope = { char = '│', highlight = highlight } })
    end)
  end,
})
