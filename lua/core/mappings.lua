local map = vim.keymap.set

-- 保存并重新加载配置
map('n', '<leader>U', '<cmd>update<cr> <cmd>source<cr>', { desc = 'Reload config file' })
-- 代码补全
map('i', '<c-space>', '<c-x><c-o>', { desc = 'Trigger completion' })
-- terminal 切换 visual 模式
map('t', '<c-space>', '<c-\\><c-n>', { desc = 'Toggle visual mode in terminal' })
-- 代码保存
map('n', 'S', '<cmd>IntelliSave<cr>', { desc = 'Intelli save file' })
-- 强制退出
map('n', 'Q', '<cmd>q!<cr>', { desc = 'Force quit' })
-- 进入命令模式
map({ 'n', 'v' }, ';', ':', { desc = 'Toggle mode for command' })
-- 重写上下移动
map({ 'n', 'x', 'v' }, 'j', "v:count == 0 ? 'gj' : 'j'", { desc = 'Move cursor down', expr = true })
map({ 'n', 'x', 'v' }, 'k', "v:count == 0 ? 'gk' : 'k'", { desc = 'Move cursor up', expr = true })

-- 设置删除后不复制删除后的文本
map('v', 'c', '"_c', { desc = 'Delete without copy to register' })
-- 粘贴之后不复制被粘贴的文本
map('v', 'p', '"_dhp', { desc = 'Paste without copy to register' })

-- 选中全文
map('n', '<m-a>', 'ggVG', { desc = 'Select all text' })
-- 从当前选中的 { 复制全文
map('n', '<m-s>', 'vi{', { desc = 'Select brackets text' })

-- 全局替换 c-s = :%s/
map('n', '<c-s>', '<cmd>ReplaceWord %<cr>', { desc = 'Buffer literal replace' })
map('v', '<c-s>', "<esc><cmd>ReplaceWord '<,'><cr>", { desc = 'Visual literal replace' })

-- 取消搜索高亮
map('n', '<esc>', '<cmd>nohlsearch<cr>', { desc = 'Disable search highlighting' })

-- 窗口管理 (<leader>w 前缀)
map('n', '<leader>wv', '<cmd>vsp<cr><c-w>w', { desc = 'Split vertical window' })
map('n', '<leader>wp', '<cmd>sp<cr><c-w>w', { desc = 'Split horizontal window' })
map('n', '<leader>wc', '<cmd>close<cr>', { desc = 'Close current window' })
map('n', '<leader>wo', '<cmd>only<cr>', { desc = 'Close other windows' })

-- 设置 window 跳转
map('n', '<c-h>', '<c-w>h', { desc = 'Jump to left window' })
map('n', '<c-l>', '<c-w>l', { desc = 'Jump to right window' })
map('n', '<c-k>', '<c-w>k', { desc = 'Jump to top window' })
map('n', '<c-j>', '<c-w>j', { desc = 'Jump to bottom window' })

-- 调整窗口尺寸
map('n', '<leader>w=', '<c-w>=', { desc = 'Resize all window same size' })
require('extensions.resize').setup({
  timeout = 500,
  step = 10,
  mappings = {
    ['<leader>w.'] = { axis = 'width', sign = 1, primary = '.' },
    ['<leader>w,'] = { axis = 'width', sign = -1, primary = ',' },
    ['<leader>wj'] = { axis = 'height', sign = 1, primary = 'j' },
    ['<leader>wk'] = { axis = 'height', sign = -1, primary = 'k' },
  },
})

-- 插入模式下移动光标
map('i', '<m-h>', '<left>', { desc = 'Move cursor in insert mode' })
map('i', '<m-l>', '<right>', { desc = 'Move cursor in insert mode' })
map('i', '<m-k>', '<up>', { desc = 'Move cursor in insert mode' })
map('i', '<m-j>', '<down>', { desc = 'Move cursor in insert mode' })

-- 向下移动行
map('n', '<c-m-j>', '<cmd>m+<cr>', { desc = 'Move current line down' })
map('i', '<c-m-j>', '<esc><cmd>m+<cr>i', { desc = 'Move current line down' })
map('v', '<c-m-j>', ":move '>+1<cr>gv", { silent = true, desc = 'Move selected lines down' })
map('v', 'J', ":move '>+1<cr>gv", { silent = true, desc = 'Move selected lines down' })

-- 向上移动行
map('n', '<c-m-k>', '<cmd>m-2<cr>', { desc = 'Move current line up' })
map('i', '<c-m-k>', '<esc><cmd>m-2<cr>i', { desc = 'Move current line up' })
map('v', '<c-m-k>', ":move '<-2<cr>gv", { silent = true, desc = 'Move selected lines up' })
map('v', 'K', ":move '<-2<cr>gv", { silent = true, desc = 'Move selected lines up' })

-- 代码连续缩进
map('v', '<', '<gv', { desc = 'Indent left' })
map('v', '>', '>gv', { desc = 'Indent right' })
map('v', '<s-tab>', '<gv', { desc = 'Indent left' })
map('v', '<tab>', '>gv', { desc = 'Indent right' })

-- 跳转到上次编辑位置
map('n', 'ga', '`.', { desc = 'Jump cursor to last edit position' })

-- 行尾添加分号
map('n', 'g;', '$a;<esc>', { desc = 'Add semicolon at end of line' })

-- 查看语法高亮
map('n', 'H', '<cmd>Inspect<cr>', { desc = 'Inspect syntax highlight group under cursor' })

-- 高亮复制选区到剪贴板(富文本 HTML)
map('v', '<leader>y', function()
  -- 退出可视模式以固定 '< / '> 标记为刚结束的选区.
  -- 否则在回调执行时仍处于可视模式,首次触发 '< / '> 可能是
  -- 陈旧/未设置状态(返回 0), 导致 copy() 收到空范围并报"范围为空".
  vim.cmd('normal! \27')
  require('extensions.hlyank').copy({
    start_row = vim.fn.line("'<"),
    end_row = vim.fn.line("'>"),
  })
end, { desc = 'Copy highlighted code (rich HTML) to clipboard' })
