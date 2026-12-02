vim.api.nvim_create_autocmd({ 'BufReadPre', 'BufNewFile' }, {
  once = true,
  callback = function()
    PackUtils.load({ name = 'gitsigns.nvim' }, function()
      require('gitsigns').setup({
        signs = {
          add = { text = '┃' },
          change = { text = '┃' },
          delete = { text = '▁' },
          topdelete = { text = '▔' },
          changedelete = { text = '≃' },
          untracked = { text = '┆' },
        },
        signcolumn = true,
        numhl = false,
        linehl = false,
        word_diff = false,
        watch_gitdir = { interval = 1000, follow_files = true },
        attach_to_untracked = true,
        current_line_blame = true,
        current_line_blame_opts = { virt_text = true, virt_text_pos = 'eol', delay = 1000, ignore_whitespace = false },
        current_line_blame_formatter = '<author>, <author_time:%Y-%m-%d> - <summary>',
        sign_priority = 6,
        update_debounce = 100,
        status_formatter = nil,
        max_file_length = 40000,
        preview_config = { style = 'minimal', relative = 'cursor', row = 0, col = 1 },
      })

      -- 查看当前行 git 提交信息
      vim.keymap.set('n', 'C', '<cmd>Gitsigns blame_line full=true<cr>', { desc = 'Show current line git blame' })
      -- 切换当前行 git 提交记录信息
      vim.keymap.set('n', '\\g', '<cmd>Gitsigns toggle_current_line_blame<cr>', { desc = 'Toggle show blame line' })
    end)
  end,
})
