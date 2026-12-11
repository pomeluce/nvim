vim.g.nvim_tree_firsttime = 1

local cmds = { 'NvimTreeToggle', 'NvimTreeOpen', 'NvimTreeFocus', 'NvimTreeFindFile' }
local plugin_spec = { id = 'nvim-tree.lua', name = 'nvim-tree.lua' }

local function setup_nvim_tree()
  local api = require('nvim-tree.api')

  local last_active_path = nil
  local function get_active_path()
    local buf = vim.api.nvim_get_current_buf()
    if vim.bo[buf].buftype == '' and vim.bo[buf].filetype ~= 'NvimTree' then
      local name = vim.api.nvim_buf_get_name(buf)
      last_active_path = name ~= '' and (vim.uv.fs_realpath(name) or name) or nil
    end
    return last_active_path
  end
  get_active_path()

  local ActiveFileDecorator = api.Decorator:extend()
  function ActiveFileDecorator:new()
    self.enabled = true
    self.highlight_range = 'name'
    self.icon_placement = 'none'
    self.active_path = get_active_path()
  end
  function ActiveFileDecorator:highlight_group(node)
    if self.active_path and node.type ~= 'directory' and (node.absolute_path == self.active_path or node.link_to == self.active_path) then return 'NvimTreeOpenedFile' end
  end

  require('nvim-tree').setup({
    sort_by = 'case_sensitive',
    actions = { open_file = { window_picker = { enable = false } } },
    on_attach = function(bufnr)
      local map = vim.keymap.set
      local opts = function(desc) return { desc = 'nvim-tree: ' .. desc, buffer = bufnr, noremap = true, silent = true, nowait = true } end
      api.config.mappings.default_on_attach(bufnr)
      map('n', '<Esc>', api.tree.close, opts('Close'))
      map('n', '<Tab>', api.node.open.edit, opts('Open'))
      map('n', '(', api.node.navigate.git.prev, opts('Prev Git'))
      map('n', ')', api.node.navigate.git.next, opts('Next Git'))
      map('n', '>', api.node.navigate.diagnostics.next, opts('Next Diagnostic'))
      map('n', '<', api.node.navigate.diagnostics.prev, opts('Prev Diagnostic'))
      map('n', 'n', api.node.navigate.sibling.next, opts('Next Sibling'))
      map('n', 'N', api.node.navigate.sibling.prev, opts('Previous Sibling'))
      map('n', '?', api.tree.toggle_help, opts('Help'))
    end,
    view = { width = 30, preserve_window_proportions = true },
    update_focused_file = { enable = true, update_root = false, ignore_list = {} },
    renderer = {
      root_folder_label = false,
      highlight_git = true,
      highlight_opened_files = 'none',
      decorators = { 'Git', 'Hidden', 'Modified', 'Bookmark', 'Diagnostics', 'Copied', 'Cut', ActiveFileDecorator },
      group_empty = true,
      indent_markers = { enable = true },
      icons = {
        git_placement = 'after',
        webdev_colors = true,
        glyphs = {
          default = '󰈚',
          folder = { default = '', empty = '', empty_open = '', open = '', symlink = '' },
          git = { unstaged = '~', staged = '✓', unmerged = '', renamed = '+', untracked = '?', deleted = '', ignored = ' ' },
        },
      },
    },
    filters = { dotfiles = false },
    diagnostics = { enable = true, show_on_dirs = true, debounce_delay = 50, icons = { hint = '', info = '', warning = '', error = '' } },
    disable_netrw = true,
    hijack_cursor = true,
    sync_root_with_cwd = true,
    respect_buf_cwd = true,
  })

  api.events.subscribe(api.events.Event.TreePreOpen, function()
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.api.nvim_win_get_config(win).relative == '' then
        local buf = vim.api.nvim_win_get_buf(win)
        if vim.bo[buf].buftype == '' then vim.wo[win].winfixwidth = false end
      end
    end
  end)

  vim.api.nvim_create_autocmd('BufEnter', {
    group = vim.api.nvim_create_augroup('NvimTreeActiveFile', { clear = true }),
    callback = function()
      local prev = last_active_path
      local cur = get_active_path()
      if cur ~= prev and api.tree.is_visible() then
        vim.schedule(function()
          local explorer = require('nvim-tree.core').get_explorer()
          if explorer and api.tree.is_visible() then explorer.renderer:draw() end
        end)
      end
    end,
  })
end

local function ensure_loaded() return PackUtils.load(plugin_spec, setup_nvim_tree) end

PackUtils.on_cmd(cmds, plugin_spec, setup_nvim_tree)

vim.api.nvim_create_autocmd('BufEnter', {
  group = vim.api.nvim_create_augroup('NvimTreeLazyDir', { clear = true }),
  callback = function(ev)
    local name = vim.api.nvim_buf_get_name(ev.buf)
    if name ~= '' and vim.fn.isdirectory(name) == 1 then
      if ensure_loaded() then
        vim.g.nvim_tree_firsttime = 0
        require('nvim-tree.api').tree.open({ path = name, current_window = true })
      end
      return true
    end
  end,
})

vim.keymap.set('n', 'T', function()
  if not ensure_loaded() then return end
  if vim.g.nvim_tree_firsttime ~= 1 then
    vim.cmd('NvimTreeToggle')
  else
    vim.g.nvim_tree_firsttime = 0
    vim.cmd('NvimTreeToggle ' .. vim.fn.fnameescape(vim.fn.getcwd()))
  end
end, { desc = 'Toggle file tree' })
