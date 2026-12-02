local M = {}

---@param path string
---@return string|nil
function M.read_file(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then return nil end
  return table.concat(lines, '\n')
end

---@param file string
---@return nil|table
function M.read_json(file)
  local f = io.open(file, 'r')
  if not f then return nil end

  local file_content = f:read('*all') -- Read entire file contents
  f:close()

  local ok, json = pcall(vim.json.decode, file_content)
  if not ok then return nil end

  return json
end

M.lsp = {
  ---@param name  string
  ---@param config vim.lsp.Config
  ---@return vim.lsp.Config
  config_merge = function(name, config)
    local is_ok, project_config = pcall(dofile, vim.fn.getcwd() .. '/.nvim/' .. name .. '.lua')
    return vim.tbl_deep_extend('force', config, is_ok and project_config or {})
  end,
}

local is_win = vim.fn.has('win32') ~= 0
local is_mac = vim.fn.has('macunix') ~= 0
M.platform = {
  is_win = is_win,
  is_mac = is_mac,
  is_unix = vim.fn.has('unix') ~= 0 and not is_mac,
}

return M
