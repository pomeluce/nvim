local M = {}

---@type string[]
M.servers = {
  'bashls',
  'clangd',
  'cmake',
  'cssls',
  'docker_language_server',
  'dockerls',
  'emmet_language_server',
  'html',
  'jsonls',
  'kotlin_language_server',
  'lemminx',
  'lua_ls',
  'marksman',
  'nixd',
  'rust_analyzer',
  'tailwindcss',
  'taplo',
  'ts_ls',
  'ty',
  'vue_ls',
  'yamlls',
}

function M.mason_servers() return vim.deepcopy(M.servers) end

return M
