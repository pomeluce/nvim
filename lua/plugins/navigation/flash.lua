local map = vim.keymap.set

local function ensure_loaded()
  return PackUtils.load({ name = 'flash.nvim' }, function() require('flash').setup({ modes = { char = { enabled = false } } }) end)
end

-- flash 代码跳转
local function code_jump()
  if ensure_loaded() then require('flash').jump({ search = { mode = function(str) return '\\<' .. str end } }) end
end

map({ 'n', 'x', 'o' }, 's', code_jump, { desc = 'Flash code jump' })
-- flash 代码选中
map({ 'n', 'x', 'o' }, 'fs', function()
  if ensure_loaded() then require('flash').treesitter() end
end, { desc = 'Flash code select' })
-- flash 跳转复制
map('o', 'r', function()
  if ensure_loaded() then require('flash').remote() end
end, { desc = 'Flash code jump and copy' })
-- flash 选择复制
map({ 'o', 'x' }, 'fr', function()
  if ensure_loaded() then require('flash').treesitter_search() end
end, { desc = 'Flash code select and copy' })
