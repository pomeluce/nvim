local function ensure_loaded()
  return PackUtils.load({ name = 'mini.files' }, function()
    _G.MiniFiles = require('mini.files')
    MiniFiles.setup({
      mappings = { close = '<esc>', go_in_plus = '<cr>', synchronize = 'S' },
      windows = { width_focus = 25, width_nofocus = 20 },
    })
  end)
end

vim.keymap.set('n', '<bs>', function()
  if ensure_loaded() then MiniFiles.open() end
end, { desc = 'Open mini file explorer' })
