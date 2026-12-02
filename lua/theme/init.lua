local palette = require('theme.palette')
local editor = require('theme.highlights.editor')
local syntax = require('theme.highlights.syntax')
local plugins = require('theme.highlights.plugins')

local M = {}

M.config = {
  filter = 'ristretto',
  transparent = true,
  transparent_light = false,
}

---@param opts? table
function M.setup(opts) M.config = vim.tbl_deep_extend('force', M.config, opts or {}) end

---@param filter? string
function M.load(filter)
  filter = filter or M.config.filter
  if not palette.raw[filter] then
    vim.notify('Unknown Monokai Pro filter: ' .. tostring(filter), vim.log.levels.WARN)
    return
  end

  M.config.filter = filter
  local p = palette.set(filter)

  vim.cmd('hi clear')
  if vim.fn.exists('syntax_on') == 1 then vim.cmd('syntax reset') end

  vim.o.termguicolors = true
  vim.o.background = p.is_light and 'light' or 'dark'
  vim.g.colors_name = 'monokai-pro-' .. filter

  editor.apply(p, M.config)
  syntax.apply(p, M.config)
  plugins.apply(p, M.config)

  pcall(function() require('heirline').reset_highlights() end)
  vim.cmd.redrawstatus()
  vim.cmd.redrawtabline()

  pcall(function()
    if require('nvim-tree.view').is_visible() then
      local explorer = require('nvim-tree.core').get_explorer()
      if explorer then explorer.renderer:draw() end
    end
  end)
end

function M.apply_plugins()
  local p = palette.get()
  plugins.apply(p, M.config)
end

function M.toggle_transparent()
  local p = palette.get()
  local state
  if p.is_light then
    M.config.transparent_light = not M.config.transparent_light
    state = M.config.transparent_light
  else
    M.config.transparent = not M.config.transparent
    state = M.config.transparent
  end

  vim.cmd.colorscheme('monokai-pro-' .. M.config.filter)
  vim.notify('Monokai Pro transparent: ' .. (state and 'ON' or 'OFF'), vim.log.levels.INFO)
end

return M
