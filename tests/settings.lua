package.path = './lua/?.lua;./lua/?/init.lua;' .. package.path

local settings_content = '[mason]\nenable = false'
package.loaded.utils = { read_file = function() return settings_content end }

local load_settings = assert(loadfile('./lua/settings.lua'))

-- 1. Treesitter defaults & overrides
local omitted = load_settings()
assert(omitted.treesitter ~= nil, 'treesitter section must exist')
assert(omitted.treesitter.ensure_installed == nil, 'omitted treesitter.ensure_installed must stay nil so built-in defaults apply')
assert(omitted.features ~= nil, 'features section must exist')
assert(omitted.features.lsp == true, 'features.lsp must default to true')
assert(omitted.features.dap == true, 'features.dap must default to true')
assert(omitted.features.formatters == true, 'features.formatters must default to true')

settings_content = '[treesitter]\nensure_installed = []'
local minimal_ts = load_settings()
assert(type(minimal_ts.treesitter.ensure_installed) == 'table', 'empty treesitter.ensure_installed must decode to a table')
assert(#minimal_ts.treesitter.ensure_installed == 0, 'empty treesitter.ensure_installed must stay empty')

settings_content = '[treesitter]\nensure_installed = ["bash", "lua"]'
local custom_ts = load_settings()
assert(vim.deep_equal(custom_ts.treesitter.ensure_installed, { 'bash', 'lua' }), 'custom treesitter.ensure_installed must preserve configured parsers')

-- 2. Features partial and all-false overrides
settings_content = '[features]\nlsp = false'
local partial_features = load_settings()
assert(partial_features.features.lsp == false, 'features.lsp false must override default true')
assert(partial_features.features.dap == true, 'omitted features.dap must stay true')
assert(partial_features.features.formatters == true, 'omitted features.formatters must stay true')

settings_content = '[features]\nlsp = false\ndap = false\nformatters = false'
local all_off = load_settings()
assert(all_off.features.lsp == false, 'features.lsp must be false')
assert(all_off.features.dap == false, 'features.dap must be false')
assert(all_off.features.formatters == false, 'features.formatters must be false')

-- 3. lua/specs.lua feature gating verification
package.loaded.settings = all_off
local specs = assert(loadfile('./lua/specs.lua'))()
local by_name = {}
for _, spec in ipairs(specs) do
  local name = spec.src:match('([^/]+)$'):gsub('%.git$', '')
  by_name[name] = spec
end

assert(by_name['nvim-lspconfig'].enabled == false, 'nvim-lspconfig must be disabled when features.lsp = false')
assert(by_name['nvim-jdtls'].enabled == false, 'nvim-jdtls must be disabled when features.lsp = false')
assert(by_name['blink-copilot'].enabled == false, 'blink-copilot must be disabled when features.lsp = false')
assert(by_name['mason-lspconfig.nvim'].enabled == false, 'mason-lspconfig.nvim must be disabled when features.lsp = false')

assert(by_name['nvim-dap'].enabled == false, 'nvim-dap must be disabled when features.dap = false')
assert(by_name['nvim-dap-ui'].enabled == false, 'nvim-dap-ui must be disabled when features.dap = false')
assert(by_name['nvim-dap-virtual-text'].enabled == false, 'nvim-dap-virtual-text must be disabled when features.dap = false')
assert(by_name['mason-nvim-dap.nvim'].enabled == false, 'mason-nvim-dap.nvim must be disabled when features.dap = false')
assert(by_name['nvim-nio'].enabled == nil, 'nvim-nio must remain enabled for rest.nvim when features.dap = false')

assert(by_name['conform.nvim'].enabled == false, 'conform.nvim must be disabled when features.formatters = false')

assert(by_name['blink.cmp'].enabled == nil, 'blink.cmp must stay enabled in minimal profile')
assert(by_name['img-clip.nvim'].enabled == nil, 'img-clip.nvim must stay enabled in minimal profile')
assert(by_name['http.nvim'].enabled == nil, 'http.nvim must stay enabled in minimal profile')
assert(by_name['smart-translate.nvim'].enabled == nil, 'smart-translate.nvim must stay enabled in minimal profile')

-- 4. treesitter has_c_compiler regression when vim.env.CC is nil
---@diagnostic disable: duplicate-set-field
local orig_cc = vim.env.CC
local orig_executable = vim.fn.executable
local orig_notify_once = vim.notify_once
local orig_inspect = vim.treesitter.language.inspect
local orig_pack_utils = _G.PackUtils
local orig_utils_mod = package.loaded.utils
local orig_ts_mod = package.loaded['nvim-treesitter']
local orig_ts_textobjects = package.loaded['nvim-treesitter-textobjects']
local orig_ts_context = package.loaded['treesitter-context']
local orig_settings_mod = package.loaded.settings

local function run_treesitter_check(executable_fn)
  local installed_args = nil
  local warned = false
  vim.env.CC = nil
  vim.fn.executable = executable_fn
  vim.notify_once = function(msg)
    if tostring(msg):find('No C compiler found', 1, true) then warned = true end
  end
  vim.treesitter.language.inspect = function() error('missing parser') end
  package.loaded.utils = { platform = { is_win = false } }
  package.loaded.settings = { treesitter = { ensure_installed = { 'lua' } } }
  package.loaded['nvim-treesitter'] = {
    install = function(langs)
      installed_args = langs
      return { await = function() end }
    end,
  }
  package.loaded['nvim-treesitter-textobjects'] = { setup = function() end }
  package.loaded['treesitter-context'] = { setup = function() end }
  _G.PackUtils = {
    load = function(_, fn)
      if fn then fn() end
      return true
    end,
  }

  local ts_group = vim.api.nvim_create_augroup('TestTreesitterCompilerCheck', { clear = true })
  local orig_create_autocmd = vim.api.nvim_create_autocmd
  vim.api.nvim_create_autocmd = function(events, opts)
    opts.group = ts_group
    return orig_create_autocmd(events, opts)
  end
  local ok_load, err = pcall(function() assert(loadfile('./lua/plugins/treesitter.lua'))() end)
  vim.api.nvim_create_autocmd = orig_create_autocmd
  assert(ok_load, err)

  vim.api.nvim_exec_autocmds('BufReadPre', {})
  vim.api.nvim_del_augroup_by_id(ts_group)
  pcall(vim.api.nvim_del_augroup_by_name, 'AutoInstallTreesitter')
  return installed_args, warned
end

local installed_with_cc, warned_with_cc = run_treesitter_check(function(cmd) return cmd == 'cc' and 1 or 0 end)
assert(vim.deep_equal(installed_with_cc, { 'lua' }), 'has_c_compiler must still check cc when vim.env.CC is nil')
assert(not warned_with_cc, 'must not warn when cc is executable')

local installed_without_cc, warned_without_cc = run_treesitter_check(function() return 0 end)
assert(installed_without_cc == nil, 'ts.install must not run when no C compiler is executable')
assert(warned_without_cc, 'must warn when no C compiler is executable')

vim.env.CC = orig_cc
vim.fn.executable = orig_executable
vim.notify_once = orig_notify_once
vim.treesitter.language.inspect = orig_inspect
_G.PackUtils = orig_pack_utils
package.loaded.utils = orig_utils_mod
package.loaded['nvim-treesitter'] = orig_ts_mod
package.loaded['nvim-treesitter-textobjects'] = orig_ts_textobjects
package.loaded['treesitter-context'] = orig_ts_context
package.loaded.settings = orig_settings_mod
---@diagnostic enable: duplicate-set-field

print('settings & feature gating tests passed')
