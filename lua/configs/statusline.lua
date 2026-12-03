local utils = require('heirline.utils')
local function get_palette() return require('theme.palette').get() end
local conditions = require('heirline.conditions')

local function get_hl_fg(hl) return vim.api.nvim_get_hl(0, { name = hl }).fg end
local function digits(n)
  n = math.abs(n)
  if n == 0 then return 1 end
  return math.floor(math.log10(n)) + 1
end

local icons = {
  mode = { left = '█', right = '' },
  file = { left = '', right = '' },
  diagnostic = { info = '󰋼 ', warn = ' ', error = ' ', hint = '󰛩 ' },
  cwd = '',
  cur = '',
}

local modes = {
  ['n'] = { 'NORMAL', 'Normal' },
  ['no'] = { 'NORMAL (no)', 'Normal' },
  ['nov'] = { 'NORMAL (nov)', 'Normal' },
  ['noV'] = { 'NORMAL (noV)', 'Normal' },
  ['noCTRL-V'] = { 'NORMAL', 'Normal' },
  ['niI'] = { 'NORMAL i', 'Normal' },
  ['niR'] = { 'NORMAL r', 'Normal' },
  ['niV'] = { 'NORMAL v', 'Normal' },
  ['nt'] = { 'TERMINAL', 'NTerminal' },
  ['ntT'] = { 'TERMINAL (ntT)', 'NTerminal' },

  ['v'] = { 'VISUAL', 'Visual' },
  ['vs'] = { 'V-CHAR (Ctrl O)', 'Visual' },
  ['V'] = { 'V-LINE', 'Visual' },
  ['Vs'] = { 'V-LINE', 'Visual' },
  ['\22'] = { 'V-BLOCK', 'Visual' },
  ['\22s'] = { 'V-BLOCK', 'Visual' },

  ['i'] = { 'INSERT', 'Insert' },
  ['ic'] = { 'INSERT (completion)', 'Insert' },
  ['ix'] = { 'INSERT completion', 'Insert' },

  ['t'] = { 'TERMINAL', 'Terminal' },

  ['R'] = { 'REPLACE', 'Replace' },
  ['Rc'] = { 'REPLACE (Rc)', 'Replace' },
  ['Rx'] = { 'REPLACEa (Rx)', 'Replace' },
  ['Rv'] = { 'V-REPLACE', 'Replace' },
  ['Rvc'] = { 'V-REPLACE (Rvc)', 'Replace' },
  ['Rvx'] = { 'V-REPLACE (Rvx)', 'Replace' },

  ['s'] = { 'SELECT', 'Select' },
  ['S'] = { 'S-LINE', 'Select' },
  ['\19'] = { 'S-BLOCK', 'Select' },
  ['c'] = { 'COMMAND', 'Command' },
  ['cv'] = { 'COMMAND', 'Command' },
  ['ce'] = { 'COMMAND', 'Command' },
  ['cr'] = { 'COMMAND', 'Command' },
  ['r'] = { 'PROMPT', 'Confirm' },
  ['rm'] = { 'MORE', 'Confirm' },
  ['r?'] = { 'CONFIRM', 'Confirm' },
  ['x'] = { 'CONFIRM', 'Confirm' },
  ['!'] = { 'SHELL', 'Terminal' },
}

local mode_hl = {
  ['Normal'] = 'accent',
  ['Insert'] = 'green',
  ['Visual'] = 'purple',
  ['Select'] = 'purple',
  ['Replace'] = 'red',
  ['Terminal'] = 'cyan',
  ['NTerminal'] = 'yellow',
  ['Confirm'] = 'orange',
  ['Command'] = 'red',
}

local function get_mode(m) return modes[m] or { m, 'Normal' } end

local lsp_msg = ''
local redraw_scheduled = false

local function schedule_redrawstatus()
  if redraw_scheduled then return end
  redraw_scheduled = true
  vim.defer_fn(function()
    redraw_scheduled = false
    vim.cmd.redrawstatus()
  end, 50)
end

local spinners = { '', '󰪞', '󰪟', '󰪠', '󰪡', '󰪢', '󰪣', '󰪤', '󰪥', '' }
vim.api.nvim_create_autocmd('LspProgress', {
  pattern = { 'begin', 'report', 'end' },
  callback = function(args)
    -- Ensure params exists before accessing its fields
    local data = args.data and args.data.params and args.data.params.value
    if not data then return end
    local progress = ''

    if type(data.percentage) == 'number' then
      local idx = math.min(#spinners, math.max(1, math.floor(data.percentage / 10)))
      local icon = spinners[idx]
      progress = icon .. ' ' .. data.percentage .. '%% '
    end

    local loaded_count = data.message and string.match(data.message, '^(%d+/%d+)') or ''
    local str = progress .. (data.title or '') .. ' ' .. (loaded_count or '')
    lsp_msg = data.kind == 'end' and '' or str
    schedule_redrawstatus()
  end,
})

return {
  utils.insert(
    {
      init = function(self)
        self.mode = vim.fn.mode(1)
        self.mode_info = get_mode(self.mode)
        self.filename = vim.api.nvim_buf_get_name(0)
      end,
    },
    -- mode
    {
      { provider = icons.mode.left, hl = function(self) return { fg = get_palette()[mode_hl[self.mode_info[2]]] } end },
      {
        provider = function(self) return ' %2(' .. self.mode_info[1] .. '%)' end,
        hl = function(self)
          local p = get_palette()
          return { fg = p.bg, bg = p[mode_hl[self.mode_info[2]]], bold = true }
        end,
      },
      {
        provider = icons.mode.right,
        hl = function(self)
          local p = get_palette()
          return { fg = p[mode_hl[self.mode_info[2]]], bg = p.dimmed4 }
        end,
      },
    },
    -- filename
    {
      {
        provider = icons.file.left,
        hl = function()
          local p = get_palette()
          return { fg = p.surface, bg = p.dimmed4 }
        end,
      },
      {
        init = function(self)
          local name = vim.fn.fnamemodify(self.filename, ':t')
          local micons_present, micons = pcall(require, 'mini.icons')
          if micons_present then
            local ft_icon = micons.get('file', name)
            self.icon = (ft_icon ~= nil and ft_icon) or '󰈚'
          end
        end,
        provider = function(self) return self.icon and (' ' .. self.icon .. ' ') end,
        hl = function()
          local p = get_palette()
          return { fg = p.text, bg = p.surface }
        end,
      },
      {
        provider = function(self)
          local name = vim.fn.fnamemodify(self.filename, ':t')
          if name == '' then return 'Empty ' end
          if not conditions.width_percent_below(#name, 0.25) then name = vim.fn.pathshorten(name) end
          return name .. ' '
        end,
        hl = function()
          local p = get_palette()
          return { fg = p.text, bg = p.surface }
        end,
      },
      { provider = icons.file.right, hl = function() return { fg = get_palette().surface } end },
    },
    -- git-branch
    {
      condition = conditions.is_git_repo,
      init = function(self) self.status_dict = vim.b.gitsigns_status_dict end,
      hl = function() return { fg = get_palette().dimmed2 } end,
      -- branch name
      {
        provider = function(self)
          local head = self.status_dict and self.status_dict.head or ''
          return head ~= '' and ('  %2(' .. head .. '%) ') or ''
        end,
        hl = { bold = true },
      },
      {
        provider = function(self)
          local count = self.status_dict and self.status_dict.added or 0
          return count > 0 and (' ' .. count .. ' ')
        end,
      },
      {
        provider = function(self)
          local count = self.status_dict and self.status_dict.removed or 0
          return count > 0 and (' ' .. count .. ' ')
        end,
      },
      {
        provider = function(self)
          local count = self.status_dict and self.status_dict.changed or 0
          return count > 0 and (' ' .. count .. ' ')
        end,
      },
    },
    { provider = '%=' },
    -- lsp_msg
    { provider = function() return vim.o.columns < 120 and '' or lsp_msg end, hl = function() return { fg = get_palette().text } end },
    { provider = '%=' },
    -- diagnostics
    {
      condition = conditions.has_diagnostics,
      static = { ierror = icons.diagnostic.error, iwarn = icons.diagnostic.warn, iinfo = icons.diagnostic.info, ihint = icons.diagnostic.hint },
      init = function(self)
        self.errors = #vim.diagnostic.get(0, { severity = vim.diagnostic.severity.ERROR })
        self.warns = #vim.diagnostic.get(0, { severity = vim.diagnostic.severity.WARN })
        self.hints = #vim.diagnostic.get(0, { severity = vim.diagnostic.severity.HINT })
        self.infos = #vim.diagnostic.get(0, { severity = vim.diagnostic.severity.INFO })
      end,
      { provider = function(self) return self.infos > 0 and (self.iinfo .. self.infos .. ' ') end, hl = function() return { fg = get_hl_fg('DiagnosticSignInfo') } end },
      { provider = function(self) return self.warns > 0 and (self.iwarn .. self.warns .. ' ') end, hl = function() return { fg = get_hl_fg('DiagnosticSignWarn') } end },
      { provider = function(self) return self.errors > 0 and (self.ierror .. self.errors .. ' ') end, hl = function() return { fg = get_hl_fg('DiagnosticError') } end },
      { provider = function(self) return self.hints > 0 and (self.ihint .. self.hints .. ' ') end, hl = function() return { fg = get_hl_fg('DiagnosticSignHint') } end },
    },
    -- lsp
    {
      condition = conditions.lsp_attached,
      update = { 'LspAttach', 'LspDetach' },
      provider = function()
        local clients = vim.lsp.get_clients({ bufnr = 0 })
        if #clients == 0 then return '' end
        if vim.o.columns <= 100 then return '   LSP ' end
        local primary = {}
        local fallback = {}
        for _, client in ipairs(clients) do
          if client.name == 'copilot' then
            table.insert(fallback, client.name)
          else
            table.insert(primary, client.name)
          end
        end
        local names = #primary > 0 and primary or fallback
        return '  LSP ~ ' .. table.concat(names, ', ') .. ' '
      end,
      hl = function() return { fg = get_palette().green, bold = true } end,
    },
    -- 目录
    {
      condition = function() return vim.uv.cwd() ~= nil end,
      { provider = icons.cwd, hl = function() return { fg = get_palette().red } end },
      {
        provider = '󰉋 ',
        hl = function()
          local p = get_palette()
          return { fg = p.bg, bg = p.red }
        end,
      },
      {
        provider = function()
          local name = vim.uv.cwd()
          return name and ' ' .. (name:match('([^/\\]+)[/\\]*$') or name) .. ' '
        end,
        hl = function()
          local p = get_palette()
          return { fg = p.text, bg = p.dimmed5 }
        end,
      },
    },
    -- cursor
    {
      {
        provider = icons.cur,
        hl = function()
          local p = get_palette()
          return { fg = p.orange, bg = p.dimmed5 }
        end,
      },
      {
        provider = '󱉯 ',
        hl = function()
          local p = get_palette()
          return { fg = p.bg, bg = p.orange }
        end,
      },
      {
        provider = function()
          local line = vim.fn.line('.')
          local col = vim.fn.charcol('.')
          return string.format('%' .. digits(line) + 1 .. 'd:%-' .. digits(col) + 1 .. 'd', line, col)
        end,
        hl = function()
          local p = get_palette()
          return { fg = p.text, bg = p.dimmed5 }
        end,
      },
    }
  ),
}
