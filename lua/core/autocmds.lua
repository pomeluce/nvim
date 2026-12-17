local function augroup(name) return vim.api.nvim_create_augroup('Lazy' .. name, { clear = true }) end

-- 自动切换输入法
vim.api.nvim_create_autocmd('InsertLeave', {
  group = vim.api.nvim_create_augroup('ToggleInput', { clear = true }),
  pattern = '*',
  callback = function()
    if vim.api.nvim_get_mode().mode == 'n' and vim.fn.executable('busctl') == 1 then
      vim.system({ 'busctl', 'call', '--user', 'org.fcitx.Fcitx5', '/rime', 'org.fcitx.Fcitx.Rime1', 'SetAsciiMode', 'b', '1' })
    end
  end,
})

-- 自动高亮复制的文本
vim.api.nvim_create_autocmd('TextYankPost', {
  desc = 'Highlight when yanking (copying) text',
  group = vim.api.nvim_create_augroup('HighlightYank', { clear = true }),
  callback = function()
    -- NOTE: 兼容 Neovim 0.12 (vim.hl.on_yank 在 0.13 弃用, 0.14 移除); 全面升级至 0.13+ 后可直接调用 vim.hl.hl_op
    if vim.hl.hl_op then
      vim.hl.hl_op({ higroup = 'CurSearch' })
    else
      ---@diagnostic disable-next-line: deprecated
      vim.hl.on_yank({ higroup = 'CurSearch' })
    end
  end,
})

-- 用 o 换行不要延续注释
vim.api.nvim_create_autocmd('FileType', {
  group = vim.api.nvim_create_augroup('WrapComment', { clear = true }),
  pattern = '*',
  callback = function()
    vim.opt_local.formatoptions:remove('o') -- O 和 o, 不要延续注释
    vim.opt_local.formatoptions:append('r') -- 回车延续注释
  end,
})

-- 自动恢复上次编辑位置
vim.api.nvim_create_autocmd('BufReadPost', {
  group = vim.api.nvim_create_augroup('RestoreCursor', { clear = true }),
  callback = function(args)
    local ft = vim.bo[args.buf].filetype
    if ft == 'gitcommit' or ft == 'gitrebase' then return end
    local mark = vim.api.nvim_buf_get_mark(args.buf, '"')
    local lcount = vim.api.nvim_buf_line_count(args.buf)
    if mark[1] > 0 and mark[1] <= lcount then vim.api.nvim_exec2('silent! normal! g`"zv', { output = false }) end
  end,
})

-- 外部文件变动时自动重载
vim.api.nvim_create_autocmd({ 'FocusGained', 'BufEnter', 'CursorHold' }, {
  group = vim.api.nvim_create_augroup('AutoReload', { clear = true }),
  callback = function()
    if vim.fn.mode() ~= 'c' and vim.fn.getcmdwintype() == '' and vim.bo.buftype == '' then vim.cmd('silent! checktime') end
  end,
})

-- 大文件优化
vim.filetype.add({
  pattern = {
    ['.*'] = {
      function(path, buf)
        if vim.bo[buf].filetype ~= 'bigfile' and path and vim.fn.getfsize(path) > vim.g.bigfile_size then
          vim.wo.cursorline = false
          return 'bigfile'
        else
          return nil
        end
      end,
    },
  },
})
vim.api.nvim_create_autocmd({ 'FileType' }, {
  group = augroup('Bigfile'),
  pattern = 'bigfile',
  callback = function(ev)
    vim.b.minianimate_disable = true
    vim.schedule(function()
      if vim.api.nvim_buf_is_valid(ev.buf) then vim.bo[ev.buf].syntax = vim.filetype.match({ buf = ev.buf }) or '' end
    end)
  end,
})

-- 保存折叠状态; 整个 buffer reload 时跳过旧 view, 避免按旧行号恢复折叠.
local foldGroup = vim.api.nvim_create_augroup('PersistFolds', { clear = true })
vim.api.nvim_create_autocmd('BufReadPre', {
  group = foldGroup,
  callback = function(args) vim.b[args.buf].skip_fold_view = vim.b[args.buf].fold_view_initialized == true end,
})
vim.api.nvim_create_autocmd('BufWinLeave', {
  group = foldGroup,
  callback = function(args)
    if args.buf == vim.api.nvim_get_current_buf() and vim.bo[args.buf].buftype == '' and vim.api.nvim_buf_get_name(args.buf) ~= '' then vim.cmd('silent! mkview') end
  end,
})
vim.api.nvim_create_autocmd('BufWinEnter', {
  group = foldGroup,
  callback = function(args)
    if vim.b[args.buf].skip_fold_view then
      vim.b[args.buf].skip_fold_view = false
    elseif args.buf == vim.api.nvim_get_current_buf() and vim.bo[args.buf].buftype == '' and vim.api.nvim_buf_get_name(args.buf) ~= '' then
      vim.cmd('silent! loadview')
    end
    vim.b[args.buf].fold_view_initialized = true
  end,
})

-- 修改终端 buffer 名称
vim.api.nvim_create_autocmd('TermOpen', {
  group = vim.api.nvim_create_augroup('SetTermBufName', { clear = true }),
  pattern = 'term://*',
  callback = function(args)
    local bufnr = args.buf
    local api = vim.api

    for _, win in ipairs(api.nvim_list_wins()) do
      if api.nvim_win_get_buf(win) == bufnr then
        local cfg = api.nvim_win_get_config(win)
        if cfg.relative ~= '' then return end
      end
    end
    api.nvim_buf_set_name(bufnr, string.format('Terminal[%d]', bufnr))
  end,
})

-- 创建文件添加文件头信息（延迟加载 extensions.header）
local header_filetypes = {
  python = true,
  lua = true,
  javascript = true,
  typescript = true,
  javascriptreact = true,
  typescriptreact = true,
  java = true,
  kotlin = true,
  scala = true,
  go = true,
  csharp = true,
  c = true,
  cpp = true,
  rust = true,
  ruby = true,
  bash = true,
  sh = true,
  zsh = true,
  swift = true,
  zig = true,
}
vim.api.nvim_create_autocmd('FileType', {
  group = vim.api.nvim_create_augroup('AutoFileHeader', { clear = true }),
  callback = function(args)
    if not header_filetypes[args.match] then return end
    if vim.bo[args.buf].buftype ~= '' then return end
    local lines = vim.api.nvim_buf_get_lines(args.buf, 0, 2, false)
    if #lines == 1 and lines[1] == '' then require('extensions.header').callback(args) end
  end,
})

-- 转换换行符
vim.api.nvim_create_autocmd('BufWritePre', {
  group = vim.api.nvim_create_augroup('RedoNL', { clear = true }),
  callback = function(args)
    if vim.bo[args.buf].buftype == '' and vim.bo[args.buf].modifiable then vim.bo[args.buf].fileformat = 'unix' end
  end,
})
