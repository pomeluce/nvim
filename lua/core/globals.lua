-- 声明 leader 键
vim.g.mapleader = ' '
vim.g.maplocalleader = ' '

-- LuaRocks libraries must be discoverable before vim.pack loads rest.nvim.
local rest_rocks = vim.fn.stdpath('data') .. '/rest-rocks/share/lua/5.1/'
package.path = package.path .. ';' .. rest_rocks .. '?.lua;' .. rest_rocks .. '?/init.lua'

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
