local function get_palette() return require('theme.palette').get() end
local tabufs = require('extensions.tabufs')

local function build_display_names(bufs)
  local by_base = {}
  for _, buf in ipairs(bufs) do
    local filename = vim.api.nvim_buf_get_name(buf)
    if filename ~= '' then
      local base = vim.fn.fnamemodify(filename, ':t')
      by_base[base] = by_base[base] or {}
      table.insert(by_base[base], { buf = buf, filename = filename, parts = vim.split(vim.fn.fnamemodify(filename, ':h'), '/', { plain = true }) })
    end
  end

  local names = {}
  for _, buf in ipairs(bufs) do
    local filename = vim.api.nvim_buf_get_name(buf)
    if filename == '' then
      names[buf] = 'No Name'
    else
      local base = vim.fn.fnamemodify(filename, ':t')
      local group = by_base[base]
      if not group or #group <= 1 then
        names[buf] = base
      else
        local my_parts = vim.split(vim.fn.fnamemodify(filename, ':h'), '/', { plain = true })
        local start_idx = #my_parts
        for _, other in ipairs(group) do
          if other.buf ~= buf and other.filename ~= filename then
            for i = #my_parts, 1, -1 do
              local other_idx = #other.parts - (#my_parts - i)
              if other_idx < 1 or my_parts[i] ~= other.parts[other_idx] then
                if i < start_idx then start_idx = i end
                break
              end
            end
          end
        end
        names[buf] = table.concat(my_parts, '/', start_idx, #my_parts) .. '/' .. base
      end
    end
  end
  return names
end

return {
  {
    condition = function(self)
      local win = vim.api.nvim_tabpage_list_wins(0)[1]
      local bufnr = vim.api.nvim_win_get_buf(win)
      self.winid = win
      if vim.bo[bufnr].filetype == 'NvimTree' then
        self.title = ''
        return true
      end
    end,
    provider = function(self)
      if not self.winid or not vim.api.nvim_win_is_valid(self.winid) then return '' end
      local title = self.title or ''
      local width = vim.api.nvim_win_get_width(self.winid)
      local pad = math.max(0, math.ceil(width - #title) - 2)
      return '   ' .. title .. string.rep(' ', pad)
    end,
    hl = function(self) return vim.api.nvim_get_current_win() == self.winid and { fg = get_palette().purple } or {} end,
  },
  -- buffer
  {
    init = function(self) self.display_names = build_display_names(tabufs.get_bufs()) end,
    require('heirline.utils').make_buflist(
      {
        -- filename
        {
          init = function(self) self.filename = vim.api.nvim_buf_get_name(self.bufnr) end,
          hl = function(self)
            local p = get_palette()
            return { fg = self.is_active and p.text or p.dimmed2 }
          end,
          on_click = {
            callback = function(_, minwid, _, button)
              if button == 'm' then
                vim.schedule(function() tabufs.close_buf(minwid) end)
              elseif vim.api.nvim_buf_is_valid(minwid) then
                vim.api.nvim_win_set_buf(0, minwid)
              end
            end,
            minwid = function(self) return self.bufnr end,
            name = 'tabline_cb',
          },
          -- space
          { provider = string.rep(' ', 2) },
          -- icon
          {
            init = function(self)
              local name = vim.fn.fnamemodify(self.filename, ':t')
              local micons_present, micons = pcall(require, 'mini.icons')
              if micons_present then
                local ft_icon, ft_icon_hl = micons.get('file', name)
                self.icon = (ft_icon ~= nil and ft_icon) or '󰈚'
                self.icon_hl = (ft_icon_hl ~= nil and ft_icon_hl) or 'Normal'
              end
            end,
            provider = function(self) return self.icon and (' ' .. self.icon .. ' ') end,
            hl = function(self) return { fg = vim.api.nvim_get_hl(0, { name = self.icon_hl, link = false }).fg } end,
          },
          -- name
          {
            provider = function(self) return (self.display_names and self.display_names[self.bufnr]) or 'No Name' end,
            hl = function(self) return { bold = self.is_active or self.is_visible } end,
          },
          -- modify
          {
            condition = function(self) return vim.api.nvim_get_option_value('modified', { buf = self.bufnr }) end,
            provider = ' ',
            hl = function() return { fg = get_palette().green } end,
          },
        },
        -- close
        {
          -- space
          { provider = string.rep(' ', 1) },
          {
            condition = function(self) return not vim.api.nvim_get_option_value('modified', { buf = self.bufnr }) end,
            { provider = string.rep(' ', 1) },
            {
              provider = '',
              hl = function(self)
                local p = get_palette()
                return { fg = self.is_active and p.red or p.dimmed2 }
              end,
              on_click = {
                callback = function(_, minwid)
                  vim.schedule(function() tabufs.close_buf(minwid) end)
                end,
                minwid = function(self) return self.bufnr end,
                name = 'bufclose_cb',
              },
            },
          },
        },
      },
      -- 左截断
      {
        provider = '  ',
        hl = function(self)
          local p = get_palette()
          return { fg = self.is_active and p.dimmed2 or p.text }
        end,
      },
      -- 右截断
      {
        provider = '  ',
        hl = function(self)
          local p = get_palette()
          return { fg = self.is_active and p.dimmed2 or p.text }
        end,
      },
      tabufs.get_bufs,
      false
    ),
    { provider = '%=' },
  },
  -- tab
  {
    condition = function() return #vim.api.nvim_list_tabpages() >= 2 end,
    require('heirline.utils').make_tablist({
      provider = function(self) return '%' .. self.tabnr .. 'T ' .. self.tabnr .. ' %T' end,
      hl = function(self)
        local p = get_palette()
        return self.is_active and { bg = p.purple, fg = p.bg } or { fg = p.dimmed2, bg = p.surface }
      end,
      -- 关闭按钮
      {
        condition = function(self) return self.is_active end,
        provider = '󰅙 ',
        on_click = {
          callback = function()
            -- 关闭当前 tab，包括其所有 buffer
            vim.cmd('tabclose')
          end,
          name = 'tabclose_cb',
        },
      },
    }),
  },
}
