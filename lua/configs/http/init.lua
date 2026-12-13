local env = require('configs.http.env')
local formatter = require('configs.http.formatter')
local lsp = require('configs.http.lsp')

local M = {}

---@type { mask_private_inlay: boolean, format_xml: boolean, format_graphql: boolean, enable_lsp?: boolean }
local defaults = {
  mask_private_inlay = true,
  format_xml = true,
  format_graphql = true,
  enable_lsp = nil,
}

local cfg = vim.deepcopy(defaults)
local commands_registered = false

---@return boolean
local function is_lsp_enabled()
  if cfg.enable_lsp ~= nil then return cfg.enable_lsp end
  local ok, settings = pcall(require, 'settings')
  if ok and settings and settings.features and settings.features.lsp ~= nil then return settings.features.lsp end
  return true
end

local function register_commands()
  if commands_registered then return end
  commands_registered = true

  vim.api.nvim_create_user_command('HttpEnv', function(opts)
    local bufnr = vim.api.nvim_get_current_buf()
    local arg = vim.trim(opts.args or '')
    if arg ~= '' then
      if vim.fn.filereadable(arg) == 1 then
        vim.b[bufnr]._rest_nvim_env_file = vim.fs.normalize(arg)
        vim.notify('HTTP .env file set to: ' .. arg, vim.log.levels.INFO)
      else
        env.set_active_env(bufnr, arg)
        vim.notify('HTTP environment set to: ' .. arg, vim.log.levels.INFO)
      end
      lsp.refresh(bufnr)
      return
    end
    env.select(bufnr, function(target_buf) lsp.refresh(target_buf) end)
  end, {
    nargs = '?',
    complete = function(arg_lead)
      local envs = env.list_envs(vim.api.nvim_get_current_buf())
      return vim.tbl_filter(function(name) return vim.startswith(name, arg_lead) end, envs)
    end,
    desc = 'Select IntelliJ or .env HTTP environment',
  })

  vim.api.nvim_create_user_command('HttpEnvInfo', function()
    local bufnr = vim.api.nvim_get_current_buf()
    env.show_info(bufnr, lsp.get_doc(bufnr))
  end, { desc = 'Show active HTTP environment and resolved variables' })

  vim.api.nvim_create_user_command('HttpFormat', function()
    local bufnr = vim.api.nvim_get_current_buf()
    if not vim.api.nvim_buf_is_valid(bufnr) or not vim.bo[bufnr].modifiable then return end
    local sw = vim.bo[bufnr].shiftwidth
    if sw <= 0 then sw = 2 end
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local formatted = formatter.format(lines, {
      indent_width = sw,
      format_xml = cfg.format_xml,
      format_graphql = cfg.format_graphql,
    })
    if not vim.deep_equal(formatted, lines) then
      local view = vim.fn.winsaveview()
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, formatted)
      vim.fn.winrestview(view)
    end
  end, { desc = 'Format current HTTP buffer' })
end

---@param opts? table
function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  register_commands()
end

---@param bufnr? integer
function M.attach(bufnr)
  register_commands()
  if is_lsp_enabled() then lsp.attach(bufnr, {
    mask_private_inlay = cfg.mask_private_inlay,
    format_xml = cfg.format_xml,
    format_graphql = cfg.format_graphql,
  }) end
end

return M
