PackUtils.on_cmd({ 'Neogen' }, { name = 'neogen' }, function() require('neogen').setup({ enabled = true, input_after_comment = true }) end)

vim.keymap.set('n', '<leader>d/', '<cmd>Neogen<cr>', { desc = 'Generate documentation comments' })
