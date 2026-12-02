local uv = vim.uv

local function realpath(p)
  if not p or p == '' then return nil end
  local ok, r = pcall(function() return uv.fs_realpath(p) end)
  if ok then return r end
  return nil
end

local exe_real = realpath(vim.fn.exepath('vue-language-server'))
local candidates = {}

if exe_real and exe_real ~= '' then
  local store_root = vim.fn.fnamemodify(exe_real, ':h:h')
  table.insert(candidates, store_root .. '/lib/language-tools')
  table.insert(candidates, store_root .. '/lib/language-tools/packages/language-server')
  table.insert(candidates, store_root .. '/lib/language-tools/node_modules/@vue/language-server')
  table.insert(candidates, store_root .. '/lib/node_modules/@vue/language-server')
end

-- Mason 安装方式
table.insert(candidates, vim.fn.stdpath('data') .. '/mason/packages/vue-language-server/node_modules/@vue/language-server')

local function exists(path) return path and path ~= '' and uv.fs_stat(path) ~= nil end
local function has_package_json(path) return exists(path) and uv.fs_stat(path .. '/package.json') ~= nil end

local typescript_plugin_path = nil
for _, p in ipairs(candidates) do
  if has_package_json(p) then
    typescript_plugin_path = p
    break
  end
end

if not typescript_plugin_path then
  for _, p in ipairs(candidates) do
    if exists(p) then
      typescript_plugin_path = p
      break
    end
  end
end

local plugins = {}
if typescript_plugin_path then plugins = { { name = '@vue/typescript-plugin', location = typescript_plugin_path, languages = { 'vue' }, configNamespace = 'typescript' } } end

---@type vim.lsp.Config
return require('utils').lsp.config_merge('ts_ls', {
  filetypes = { 'javascript', 'javascriptreact', 'typescript', 'typescriptreact', 'vue' },
  init_options = { plugins = plugins },
  on_init = function()
    if not typescript_plugin_path then vim.notify_once('vue-language-server plugin path not found; Vue TypeScript plugin disabled', vim.log.levels.WARN) end
  end,
})
