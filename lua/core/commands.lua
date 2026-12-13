local register = vim.api.nvim_create_user_command

-- 文件保存
register('IntelliSave', function()
  local dir = vim.fn.expand('%:p:h')
  -- 如果目录不存在, 创建目录,  如果路径以 nvim-pack: 开头则不进行处理
  if (not vim.startswith(dir, 'nvim-pack:')) and vim.fn.isdirectory(dir) == 0 then vim.fn.mkdir(dir, 'p') end
  -- 写入文件
  vim.cmd('w')
end, { nargs = 0, desc = 'file intelligence saving' })

-- 文本替换命令
register('ReplaceWord', function(opts)
  local range = opts.args
  -- 输入查找词
  vim.ui.input({ prompt = 'Replace: ' }, function(pattern)
    if not pattern or pattern == '' then return end

    -- 输入替换词
    vim.ui.input({ prompt = 'With: ' }, function(repl)
      if repl == nil then return end

      -- 询问是否确认每次替换
      local want_confirm = vim.fn.confirm('Confirm each replacement?', '&Yes\n&No', 2) == 1

      -- 使用 \V (very nomagic) 使 pattern 被视为字面内容, 不需要转义
      -- 使用 vim.fn.escape 给 pattern/repl 处理分隔符和替换中特殊符号(如 &、/、\ 等)
      local pat_esc = vim.fn.escape(pattern, '\\/')
      local repl_esc = vim.fn.escape(repl, '\\/&')

      local flags = 'g'
      if want_confirm then flags = flags .. 'c' end

      -- 构造并执行命令
      local cmd = string.format('%s s/\\V%s/%s/%s', range, pat_esc, repl_esc, flags)
      -- 如果是全缓冲范围, range = '%' -> "% s/..."
      -- 如果是可视范围, range = "'<,'>" -> "'<,'> s/..."
      vim.cmd(cmd)
    end)
  end)
end, { nargs = 1, range = true, desc = 'replace word with confirm' })

-- 重设tab长度
register('SetTab', function(opts)
  local raw = opts.args
  if raw == '' then raw = vim.fn.input('input shiftwidth: ') end
  local tab_len = tonumber(raw)
  if not tab_len or tab_len <= 0 then
    if raw ~= '' then vim.notify('Invalid tab width: ' .. raw, vim.log.levels.WARN) end
    return
  end

  vim.bo.shiftwidth = tab_len
  vim.bo.softtabstop = tab_len
  vim.bo.tabstop = tab_len

  vim.cmd('redraw!')
  print('shiftwidth: ' .. vim.bo.shiftwidth)
end, { nargs = '?', desc = 'set tab width' })

-- 设置高亮
register('SetHL', function(opts)
  local fn, err = loadstring('return ' .. opts.args)
  if not fn then
    vim.notify('SetHL syntax error: ' .. tostring(err), vim.log.levels.ERROR)
    return
  end
  local ok, hls = pcall(fn)
  if not ok or type(hls) ~= 'table' then
    vim.notify('SetHL expected a table: ' .. tostring(hls), vim.log.levels.ERROR)
    return
  end
  local colormode = vim.o.termguicolors and '' or 'cterm'
  for group, color in pairs(hls) do
    local opt = {}
    if color.fg then opt[colormode .. 'fg'] = color.fg end
    if color.bg then opt[colormode .. 'bg'] = color.bg end
    opt.bold = color.bold
    opt.underline = color.underline
    opt.italic = color.italic
    opt.strikethrough = color.strikethrough
    vim.api.nvim_set_hl(0, group, opt)
  end
end, { nargs = 1, desc = 'set highlight groups' })

-- 高亮复制:把选区/整文件以富文本 HTML 写入剪贴板,粘贴到 Word 等保留语法颜色
register('CopyHighlighted', function(opts)
  local s, e
  if opts.range > 0 then
    s, e = opts.line1, opts.line2
  end
  require('extensions.hlyank').copy({ start_row = s, end_row = e })
end, { range = true, desc = 'copy highlighted code (rich HTML) to clipboard' })
