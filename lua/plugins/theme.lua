local theme = require('theme')
local palette = require('theme.palette')
local settings = require('settings')

local function resolve_filter(configured)
  if type(configured) == 'string' and configured ~= '' then
    local normalized = configured:lower()
    if palette.raw[normalized] then return normalized end
    vim.notify(string.format("Unknown theme filter '%s' in settings.toml, falling back to 'ristretto'", configured), vim.log.levels.WARN)
  end
  return 'ristretto'
end

local theme_cfg = settings.theme or {}
local default_filter = resolve_filter(theme_cfg.filter)

theme.setup({
  filter = default_filter,
  transparent = theme_cfg.transparent,
  transparent_light = theme_cfg.transparent_light,
})

vim.cmd.colorscheme('monokai-pro-' .. default_filter)

vim.api.nvim_create_autocmd('UIEnter', {
  group = vim.api.nvim_create_augroup('SetupTheme', { clear = true }),
  callback = function() theme.apply_plugins() end,
})

local max_name_width = 0
for _, name in ipairs(palette.filters) do
  local width = vim.fn.strdisplaywidth(palette.labels[name].name)
  if width > max_name_width then max_name_width = width end
end

local function apply_filter(filter)
  vim.cmd.colorscheme('monokai-pro-' .. filter)
  local info = palette.labels[filter]
  vim.notify(string.format('Monokai Pro: %s (%s)', info.name, info.desc), vim.log.levels.INFO)
end

vim.api.nvim_create_user_command('MonokaiPro', function(opts)
  if opts.args ~= '' then
    if not palette.raw[opts.args] then
      vim.notify('Unknown Monokai Pro filter: ' .. opts.args, vim.log.levels.WARN)
      return
    end
    apply_filter(opts.args)
    return
  end

  local current = palette.get().name
  vim.ui.select(palette.filters, {
    prompt = 'Monokai Pro Filter',
    format_item = function(item)
      local info = palette.labels[item]
      local marker = item == current and '● ' or '  '
      local pad = string.rep(' ', max_name_width - vim.fn.strdisplaywidth(info.name))
      return string.format('%s%s%s  :  %s', marker, info.name, pad, info.desc)
    end,
  }, function(choice)
    if choice then apply_filter(choice) end
  end)
end, {
  nargs = '?',
  desc = 'Switch Monokai Pro colorscheme filter',
  complete = function(arg_lead)
    local matches = {}
    local lead = arg_lead:lower()
    for _, name in ipairs(palette.filters) do
      if name:lower():find(lead, 1, true) == 1 then table.insert(matches, name) end
    end
    return matches
  end,
})

vim.api.nvim_create_user_command('MonokaiTransparent', function() theme.toggle_transparent() end, {
  nargs = 0,
  desc = 'Toggle Monokai Pro transparent background',
})
