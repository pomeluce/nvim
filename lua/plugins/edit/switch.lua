vim.g.switch_custom_definitions = {
  { '> [!TODO]', '> [!WIP]', '> [!DONE]', '> [!FAIL]' },
  { '- [ ]', '- [>]', '- [x]' },
  { 'height', 'width' },
}

PackUtils.on_cmd({ 'Switch' }, { name = 'switch.vim' })

vim.keymap.set('n', '`', '<cmd>Switch<cr>', { desc = 'Switch segments of text with predefined replacements' })
