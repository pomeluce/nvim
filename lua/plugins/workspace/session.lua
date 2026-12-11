vim.o.sessionoptions = 'blank,buffers,folds,help,tabpages,winsize,winpos,terminal,localoptions'

local startup = require('core.startup')

local transient_sidebar_filetypes = {
  NvimTree = true,
  ['agy-terminal'] = true,
  ['codex-terminal'] = true,
  claudecode = true,
}

local function clear_normal_window_fixes()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative == '' then
      local buf = vim.api.nvim_win_get_buf(win)
      if vim.bo[buf].buftype == '' then
        vim.wo[win].winfixwidth = false
        vim.wo[win].winfixheight = false
      end
    end
  end
end

local function close_transient_sidebars()
  local nvim_tree_api = package.loaded['nvim-tree.api']
  if nvim_tree_api and nvim_tree_api.tree and nvim_tree_api.tree.close_in_all_tabs then pcall(nvim_tree_api.tree.close_in_all_tabs) end
  if package.loaded['claudecode'] and vim.fn.exists(':ClaudeCodeClose') == 2 then pcall(function() vim.cmd('ClaudeCodeClose') end) end
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative == '' then
      local ft = vim.bo[vim.api.nvim_win_get_buf(win)].filetype
      if transient_sidebar_filetypes[ft] then
        if ft == 'NvimTree' then
          pcall(vim.api.nvim_win_close, win, false)
        else
          pcall(vim.api.nvim_win_hide, win)
        end
      end
    end
  end
end

local cleanup_group = vim.api.nvim_create_augroup('SessionWindowCleanup', { clear = true })
vim.api.nvim_create_autocmd('VimLeavePre', {
  group = cleanup_group,
  callback = function()
    close_transient_sidebars()
    clear_normal_window_fixes()
  end,
})
vim.api.nvim_create_autocmd('User', {
  group = cleanup_group,
  pattern = 'SessionSavePre',
  callback = function()
    close_transient_sidebars()
    clear_normal_window_fixes()
  end,
})
vim.api.nvim_create_autocmd('SessionLoadPost', {
  group = cleanup_group,
  callback = clear_normal_window_fixes,
})
vim.api.nvim_create_autocmd('User', {
  group = cleanup_group,
  pattern = 'SessionLoadPost',
  callback = clear_normal_window_fixes,
})

startup.on_resolved(function()
  PackUtils.load({ name = 'neovim-project', deps = { 'neovim-session-manager', 'plenary.nvim' } }, function()
    require('neovim-project').setup({
      projects = require('settings').session.projects,
      datapath = vim.fn.stdpath('data'),
      last_session_on_startup = false,
      dashboard_mode = startup.is_tool_launch(),
      filetype_autocmd_timeout = 200,
      session_manager_opts = {
        autosave_ignore_filetypes = { 'gitcommit', 'gitrebase', 'NvimTree', 'agy-terminal', 'codex-terminal', 'claudecode' },
        autosave_ignore_dirs = vim.list_extend({ vim.fn.expand('~'), '/' }, require('settings').session.ignore_dir),
      },
      picker = {
        type = 'snacks',
        preview = { enabled = true, git_status = true, git_fetch = false, show_hidden = true },
        opts = { layout = 'dropdown' },
      },
    })

    local map = vim.keymap.set
    map('n', '<leader>sl', '<cmd>NeovimProjectLoadRecent<cr>', { desc = 'Load last project session' })
    map('n', '<leader>sp', '<cmd>NeovimProjectDiscover<cr>', { desc = 'Select project session for discover' })
    map('n', '<leader>sh', '<cmd>NeovimProjectHistory<cr>', { desc = 'Select project session for history' })
  end)
end)
