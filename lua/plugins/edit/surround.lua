vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufNewFile' }, {
  once = true,
  callback = function()
    PackUtils.load({ name = 'nvim-surround' }, function() require('nvim-surround').setup({}) end)
  end,
})
