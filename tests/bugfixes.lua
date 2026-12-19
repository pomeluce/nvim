package.path = './lua/?.lua;./lua/?/init.lua;' .. package.path

---@diagnostic disable: duplicate-set-field

-- 1. nvim-ufo safe treesitter fallback on query errors
do
  local orig_ufo = package.loaded.ufo
  local orig_pack = _G.PackUtils
  local orig_notify_once = vim.notify_once
  local orig_create_autocmd = vim.api.nvim_create_autocmd

  local captured_opts
  local warnings = {}
  local get_folds_impl

  local ufo_group = vim.api.nvim_create_augroup('TestUfoSafeFallback', { clear = true })
  vim.api.nvim_create_autocmd = function(events, opts)
    opts.group = ufo_group
    return orig_create_autocmd(events, opts)
  end

  package.loaded.ufo = {
    setup = function(opts) captured_opts = opts end,
    getFolds = function(bufnr, provider) return get_folds_impl(bufnr, provider) end,
    hasAttached = function() return true end,
    attach = function() end,
    applyFolds = function() return 1 end,
    enableFold = function() end,
  }
  _G.PackUtils = {
    load = function(_, fn)
      if fn then fn() end
      return true
    end,
  }
  vim.notify_once = function(msg, level) table.insert(warnings, { msg = tostring(msg), level = level }) end

  local ok_ufo, err_ufo = pcall(function() assert(loadfile('./lua/plugins/layout/ufo.lua'))() end)
  vim.api.nvim_create_autocmd = orig_create_autocmd
  assert(ok_ufo, err_ufo)

  vim.api.nvim_exec_autocmds('BufReadPost', {})
  vim.api.nvim_del_augroup_by_id(ufo_group)
  pcall(vim.api.nvim_del_augroup_by_name, 'UfoReload')

  assert(captured_opts and type(captured_opts.provider_selector) == 'function', 'ufo setup must register provider_selector')
  local providers = captured_opts.provider_selector()
  assert(type(providers) == 'table' and type(providers[1]) == 'function' and providers[2] == 'indent', 'provider_selector must wrap treesitter with indent fallback')

  local test_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[test_buf].filetype = 'zsh'

  -- Success case returns ranges
  get_folds_impl = function(_, provider)
    assert(provider == 'treesitter')
    return { { startLine = 0, endLine = 2 } }
  end
  local ranges = providers[1](test_buf)
  assert(#ranges == 1 and ranges[1].endLine == 2, 'safe treesitter provider must return valid fold ranges')

  -- Expected UfoFallbackException passes through without warning
  get_folds_impl = function() error('UfoFallbackException') end
  local ok_fb, err_fb = pcall(providers[1], test_buf)
  assert(not ok_fb and tostring(err_fb):match('UfoFallbackException'), 'UfoFallbackException must propagate for indent fallback')
  assert(#warnings == 0, 'normal UfoFallbackException must not emit a warning')

  -- Query error emits one-time warning and triggers indent fallback
  get_folds_impl = function() error('Query error at 6:4. Invalid node type "foreach_statement"') end
  local ok_q, err_q = pcall(providers[1], test_buf)
  assert(not ok_q and tostring(err_q):match('UfoFallbackException'), 'query error must convert to UfoFallbackException')
  assert(#warnings == 1, 'query error must notify once')
  assert(warnings[1].level == vim.log.levels.WARN, 'query error notification must be WARN')
  assert(warnings[1].msg:find('zsh', 1, true) and warnings[1].msg:find(':TSUpdate', 1, true), 'warning must mention filetype and :TSUpdate')

  vim.api.nvim_buf_delete(test_buf, { force = true })
  package.loaded.ufo = orig_ufo
  _G.PackUtils = orig_pack
  vim.notify_once = orig_notify_once
end

-- 2. tabufs multi-tab closing and tabpage handle handling
do
  local tabufs = require('extensions.tabufs')
  local first_tab = vim.api.nvim_get_current_tabpage()

  -- Create tab 2 and tab 3, then close tab 2 so handles diverge from 1..N tab numbers
  vim.cmd('tabnew')
  local middle_tab = vim.api.nvim_get_current_tabpage()
  vim.cmd('tabnew')
  local third_tab = vim.api.nvim_get_current_tabpage()
  vim.api.nvim_set_current_tabpage(middle_tab)
  vim.cmd('tabclose!')
  vim.api.nvim_set_current_tabpage(third_tab)
  assert(#vim.api.nvim_list_tabpages() == 2 and third_tab > 2, 'tabpage handle must exceed tab count for regression check')

  -- With > 2 listed buffers in third_tab, close_buf must still delete the buffer instead of skipping
  local b1 = vim.api.nvim_create_buf(true, true)
  local b2 = vim.api.nvim_create_buf(true, true)
  local b3 = vim.api.nvim_create_buf(true, true)
  vim.api.nvim_buf_set_name(b1, 'tabufs_test_1.lua')
  vim.api.nvim_buf_set_name(b2, 'tabufs_test_2.lua')
  vim.api.nvim_buf_set_name(b3, 'tabufs_test_3.lua')
  vim.api.nvim_win_set_buf(0, b1)
  vim.api.nvim_win_set_buf(0, b2)
  vim.api.nvim_win_set_buf(0, b3)
  vim.t[third_tab].bufs = { b1, b2, b3 }

  tabufs.close_buf(b3)
  assert(not vim.api.nvim_buf_is_valid(b3), 'close_buf must delete buffer when > 2 buffers exist in a multi-tab setup')

  -- With <= 2 buffers left in third_tab, closing must switch via tabpage handle cleanly without E474
  vim.t[third_tab].bufs = { b1, b2 }
  vim.api.nvim_win_set_buf(0, b2)
  tabufs.close_buf(b2)
  assert(vim.api.nvim_get_current_tabpage() == first_tab, 'close_buf with <= 2 buffers must switch to remaining tabpage handle cleanly')
  assert(not vim.api.nvim_buf_is_valid(b2), 'closed buffer must be deleted after tab switch')

  if vim.api.nvim_tabpage_is_valid(third_tab) then
    vim.api.nvim_set_current_tabpage(third_tab)
    vim.cmd('tabclose!')
  end
  if vim.api.nvim_buf_is_valid(b1) then vim.api.nvim_buf_delete(b1, { force = true }) end
end

-- 3. after/ftplugin/markdown.lua gx link handling
do
  local orig_open = vim.ui.open
  local orig_rm = package.loaded['render-markdown']
  local orig_pack = _G.PackUtils
  local orig_rm_setup = vim.g._render_markdown_setup

  local opened = {}
  vim.ui.open = function(target) table.insert(opened, target) end
  vim.g._render_markdown_setup = true

  local md_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(md_buf)
  vim.api.nvim_buf_set_lines(md_buf, 0, -1, false, {
    '[note] plain text (not-a-link)',
    '[title](https://example.com)',
    'https://bare.example.com',
  })
  vim.b[md_buf].load_md_plugin = nil
  assert(loadfile('./after/ftplugin/markdown.lua'))()

  local gx = vim.fn.maparg('gx', 'n', false, true)
  assert(type(gx.callback) == 'function', 'markdown ftplugin must define buffer-local gx callback')

  -- Line 1: [note] must NOT pair with distant (not-a-link); falls back to <cfile>
  vim.api.nvim_win_set_cursor(0, { 1, 2 })
  gx.callback()
  assert(opened[1] == 'note', 'unrelated brackets and parens must not be treated as markdown link: got ' .. tostring(opened[1]))

  -- Line 2: real markdown link opens URL
  vim.api.nvim_win_set_cursor(0, { 2, 2 })
  gx.callback()
  assert(opened[2] == 'https://example.com', 'markdown link must open its target URL')

  -- Line 3: bare URL falls back to vim.ui.open(<cfile>) instead of no-op normal! gx
  vim.api.nvim_win_set_cursor(0, { 3, 2 })
  gx.callback()
  assert(opened[3] == 'https://bare.example.com', 'bare URL must open via vim.ui.open fallback')

  vim.api.nvim_buf_delete(md_buf, { force = true })
  vim.ui.open = orig_open
  package.loaded['render-markdown'] = orig_rm
  _G.PackUtils = orig_pack
  vim.g._render_markdown_setup = orig_rm_setup
end

-- 4. statusline LspProgress clamping & unborn git head guards
do
  local orig_hu = package.loaded['heirline.utils']
  local orig_hc = package.loaded['heirline.conditions']
  local orig_tp = package.loaded['theme.palette']

  local progress_cb
  local orig_create_autocmd = vim.api.nvim_create_autocmd
  local sl_group = vim.api.nvim_create_augroup('TestStatuslineGuards', { clear = true })
  vim.api.nvim_create_autocmd = function(events, opts)
    if events == 'LspProgress' then progress_cb = opts.callback end
    opts.group = sl_group
    return orig_create_autocmd(events, opts)
  end

  package.loaded['heirline.utils'] = { insert = function(...) return { ... } end }
  package.loaded['heirline.conditions'] = {
    is_git_repo = function() return true end,
    width_percent_below = function() return true end,
    has_diagnostics = function() return false end,
    lsp_attached = function() return false end,
  }
  package.loaded['theme.palette'] = {
    get = function()
      return {
        accent = '#ffffff',
        green = '#ffffff',
        purple = '#ffffff',
        red = '#ffffff',
        cyan = '#ffffff',
        yellow = '#ffffff',
        orange = '#ffffff',
        bg = '#000000',
        dimmed4 = '#111111',
        dimmed2 = '#222222',
        dimmed5 = '#333333',
        surface = '#444444',
        text = '#ffffff',
      }
    end,
  }

  local ok_sl, mod_or_err = pcall(function() return assert(loadfile('./lua/configs/heirline/statusline.lua'))() end)
  vim.api.nvim_create_autocmd = orig_create_autocmd
  assert(ok_sl, mod_or_err)
  assert(type(progress_cb) == 'function', 'statusline must register LspProgress callback')

  -- Should not error when percentage > 100 or value is nil
  progress_cb({ data = { params = { value = { kind = 'report', percentage = 110, title = 'Indexing' } } } })
  progress_cb({ data = { params = { value = nil } } })

  -- Git branch component with head = nil (unborn repository)
  local git_component = mod_or_err[1][4]
  local self = {}
  vim.b.gitsigns_status_dict = { head = nil }
  git_component.init(self)
  assert(git_component[1].provider(self) == '', 'unborn git head must render empty string instead of crashing')
  assert(git_component[2].provider(self) == false, 'nil added count must evaluate safely')
  vim.b.gitsigns_status_dict = nil

  vim.api.nvim_del_augroup_by_id(sl_group)
  package.loaded['heirline.utils'] = orig_hu
  package.loaded['heirline.conditions'] = orig_hc
  package.loaded['theme.palette'] = orig_tp
end

-- 5. specs.lua nvim-treesitter build hook
do
  local orig_settings = package.loaded.settings
  local orig_ts = package.loaded['nvim-treesitter']
  local orig_executable = vim.fn.executable
  local orig_cc = vim.env.CC

  package.loaded.settings = { mason = { enable = false }, features = { lsp = true, dap = true, formatters = true } }
  local specs = assert(loadfile('./lua/specs.lua'))()
  local ts_spec
  for _, spec in ipairs(specs) do
    if spec.src:find('nvim%-treesitter$') then
      ts_spec = spec
      break
    end
  end
  assert(ts_spec and type(ts_spec.build) == 'function', 'nvim-treesitter spec must define a build function')

  local update_calls = 0
  local last_update_targets
  local installed_parsers = {}
  local available_parsers
  package.loaded['nvim-treesitter'] = {
    get_installed = function() return installed_parsers end,
    get_available = function() return available_parsers end,
    update = function(targets)
      update_calls = update_calls + 1
      last_update_targets = targets
    end,
  }

  -- 0 installed parsers -> no-op returns true
  available_parsers = { 'lua', 'http' }
  vim.fn.executable = function() return 0 end
  assert(ts_spec.build() == true, 'build must succeed cleanly with 0 installed parsers')
  assert(update_calls == 0, 'ts.update must not run with 0 installed parsers')

  -- Only orphaned/unsupported parsers -> no-op returns true even without C compiler
  installed_parsers = { 'kulala_http' }
  assert(ts_spec.build() == true, 'build must skip orphaned unsupported parsers')
  assert(update_calls == 0, 'ts.update must not run when only unsupported parsers are installed')

  -- Installed parsers without C compiler -> returns false + warning message
  installed_parsers = { 'lua', 'kulala_http' }
  vim.env.CC = nil
  local res_no_cc, err_no_cc = ts_spec.build()
  assert(res_no_cc == false and tostring(err_no_cc):find('No C compiler', 1, true), 'build must return false with message when C compiler is missing')
  assert(update_calls == 0, 'ts.update must not run without C compiler')

  -- Installed parsers with cc -> invokes ts.update with only available parsers and returns true
  vim.fn.executable = function(cmd) return cmd == 'cc' and 1 or 0 end
  assert(ts_spec.build() == true, 'build must return true when C compiler is present')
  assert(update_calls == 1, 'ts.update must run when parsers are installed and cc is available')
  assert(vim.deep_equal(last_update_targets, { 'lua' }), 'ts.update must filter out unsupported parsers like kulala_http')

  vim.env.CC = orig_cc
  vim.fn.executable = orig_executable
  package.loaded['nvim-treesitter'] = orig_ts
  package.loaded.settings = orig_settings
end

---@diagnostic enable: duplicate-set-field

print('bugfix regression tests passed')
