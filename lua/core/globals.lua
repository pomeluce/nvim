-- 声明 leader 键
vim.g.mapleader = ' '
vim.g.maplocalleader = ' '

-- 禁用语言的默认提供者
vim.g.loaded_node_provider = 0
vim.g.loaded_python3_provider = 0
vim.g.loaded_perl_provider = 0
vim.g.loaded_ruby_provider = 0

-- 禁用未使用的内置插件
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1
vim.g.loaded_tutor_mode_plugin = 1
vim.g.loaded_2html_plugin = 1

-- 大文件限制
vim.g.bigfile_size = 1024 * 1024 * 1.5 -- 1.5 MB

-- NOTE: 兼容未迁移的第三方插件 (LuaSnip、dropbar.nvim、toggleterm.nvim、plenary.nvim);
-- Neovim 0.13 弃用了 vim.F.* (计划 0.15 移除), 待上述插件全部迁移后可移除此垫片
if vim.fn.has('nvim-0.13') == 1 and vim.F then
  ---@diagnostic disable: deprecated, duplicate-set-field
  if vim.nonnil then vim.F.if_nil = vim.nonnil end
  if vim.npcall then
    vim.F.npcall = vim.npcall
    vim.F.nil_wrap = function(fn)
      return function(...) return vim.npcall(fn, ...) end
    end
  end
  vim.F.ok_or_nil = function(status, ...)
    if not status then return end
    return ...
  end
  ---@diagnostic enable: deprecated, duplicate-set-field
end
