vim.api.nvim_create_autocmd('CmdlineEnter', {
  pattern = ':',
  once = true,
  callback = function() PackUtils.load({ name = 'vimcdoc' }) end,
})
