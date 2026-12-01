local M = {}

---@param p table
---@param opts table
function M.apply(p, opts)
  local use_transparent = opts.transparent and (not p.is_light or opts.transparent_light)
  local bg = use_transparent and 'NONE' or p.bg
  local float_bg = use_transparent and 'NONE' or p.dark1

  local groups = {
    -- Core editor UI
    Normal = { fg = p.text, bg = bg },
    NormalNC = { fg = p.text, bg = bg },
    NormalFloat = { fg = p.text, bg = float_bg },
    FloatBorder = { fg = p.dimmed4, bg = float_bg },
    FloatTitle = { fg = p.accent, bg = float_bg, bold = true },
    FloatFooter = { fg = p.dimmed2, bg = float_bg },
    SignColumn = { fg = p.dimmed3, bg = bg },
    FoldColumn = { fg = p.dimmed3, bg = bg },
    LineNr = { fg = p.dimmed4, bg = bg },
    LineNrAbove = { link = 'LineNr' },
    LineNrBelow = { link = 'LineNr' },
    CursorLine = { bg = p.bg_cursorline },
    CursorLineNr = { fg = p.accent, bg = bg, bold = true },
    CursorColumn = { bg = p.bg_cursorline },
    ColorColumn = { bg = p.dark1 },
    Cursor = { fg = p.bg, bg = p.text },
    lCursor = { link = 'Cursor' },
    CursorIM = { link = 'Cursor' },
    TermCursor = { link = 'Cursor' },
    TermCursorNC = { fg = p.bg, bg = p.dimmed2 },

    -- Selection & search
    Visual = { bg = p.bg_visual },
    VisualNOS = { bg = p.bg_visual },
    Search = { fg = p.text, bg = p.bg_search },
    IncSearch = { fg = p.bg, bg = p.accent, bold = true },
    CurSearch = { fg = p.bg, bg = p.orange, bold = true },
    Substitute = { fg = p.bg, bg = p.red, bold = true },
    MatchParen = { fg = p.accent, bold = true, underline = true },

    -- Whitespace & folds
    NonText = { fg = p.dimmed4, bg = bg },
    EndOfBuffer = { fg = p.dimmed4, bg = bg },
    Whitespace = { fg = p.dimmed4 },
    SpecialKey = { fg = p.dimmed4 },
    Conceal = { fg = p.dimmed3 },
    Folded = { fg = p.dimmed2, bg = use_transparent and 'NONE' or p.surface },

    -- Popup menu
    Pmenu = { fg = p.dimmed1, bg = float_bg },
    PmenuSel = { fg = p.bg, bg = p.accent, bold = true },
    PmenuSbar = { bg = p.surface },
    PmenuThumb = { bg = p.dimmed4 },
    PmenuMatch = { fg = p.accent, bold = true },
    PmenuMatchSel = { fg = p.bg, bg = p.accent, bold = true },

    -- Bars & splits
    StatusLine = { fg = p.dimmed1, bg = use_transparent and 'NONE' or p.dark1 },
    StatusLineNC = { fg = p.dimmed3, bg = use_transparent and 'NONE' or p.dark2 },
    TabLine = { fg = p.dimmed2, bg = use_transparent and 'NONE' or p.dark2 },
    TabLineFill = { bg = use_transparent and 'NONE' or p.dark2 },
    TabLineSel = { fg = p.bg, bg = p.accent, bold = true },
    WinBar = { fg = p.dimmed2, bg = bg },
    WinBarNC = { fg = p.dimmed3, bg = bg },
    WinBarNc = { link = 'WinBarNC' },
    WinSeparator = { fg = p.dimmed4, bg = bg },
    VertSplit = { link = 'WinSeparator' },

    -- Messages & titles
    Title = { fg = p.accent, bold = true },
    Directory = { fg = p.accent },
    ErrorMsg = { fg = p.red, bold = true },
    WarningMsg = { fg = p.orange, bold = true },
    MoreMsg = { fg = p.green, bold = true },
    ModeMsg = { fg = p.text, bold = true },
    Question = { fg = p.cyan },
    MsgArea = { fg = p.text, bg = bg },

    -- Spell & quickfix
    SpellBad = { sp = p.red, undercurl = true },
    SpellCap = { sp = p.yellow, undercurl = true },
    SpellLocal = { sp = p.cyan, undercurl = true },
    SpellRare = { sp = p.purple, undercurl = true },
    QuickFixLine = { bg = p.bg_visual, bold = true },
    qfFileName = { fg = p.cyan },
    qfLineNr = { fg = p.yellow },

    -- Diff
    DiffAdd = { bg = p.bg_diff_add },
    DiffChange = { bg = p.bg_diff_change },
    DiffDelete = { fg = p.red, bg = p.bg_diff_delete },
    DiffText = { bg = p.bg_diff_text, bold = true },
    Added = { fg = p.green },
    Changed = { fg = p.orange },
    Removed = { fg = p.red },

    -- Diagnostics
    DiagnosticError = { fg = p.red },
    DiagnosticWarn = { fg = p.yellow },
    DiagnosticInfo = { fg = p.cyan },
    DiagnosticHint = { fg = p.purple },
    DiagnosticOk = { fg = p.green },
    DiagnosticVirtualTextError = { fg = p.red, bg = p.bg_diag_error },
    DiagnosticVirtualTextWarn = { fg = p.yellow, bg = p.bg_diag_warn },
    DiagnosticVirtualTextInfo = { fg = p.cyan, bg = p.bg_diag_info },
    DiagnosticVirtualTextHint = { fg = p.purple, bg = p.bg_diag_hint },
    DiagnosticVirtualTextOk = { fg = p.green, bg = p.bg_diag_ok },
    DiagnosticUnderlineError = { sp = p.red, undercurl = true },
    DiagnosticUnderlineWarn = { sp = p.yellow, undercurl = true },
    DiagnosticUnderlineInfo = { sp = p.cyan, undercurl = true },
    DiagnosticUnderlineHint = { sp = p.purple, undercurl = true },
    DiagnosticUnderlineOk = { sp = p.green, undercurl = true },
    DiagnosticSignError = { fg = p.red, bg = 'NONE' },
    DiagnosticSignWarn = { fg = p.yellow, bg = 'NONE' },
    DiagnosticSignInfo = { fg = p.cyan, bg = 'NONE' },
    DiagnosticSignHint = { fg = p.purple, bg = 'NONE' },
    DiagnosticSignOk = { fg = p.green, bg = 'NONE' },
    DiagnosticFloatingError = { fg = p.red, bg = float_bg },
    DiagnosticFloatingWarn = { fg = p.yellow, bg = float_bg },
    DiagnosticFloatingInfo = { fg = p.cyan, bg = float_bg },
    DiagnosticFloatingHint = { fg = p.purple, bg = float_bg },
    DiagnosticFloatingOk = { fg = p.green, bg = float_bg },

    -- LSP
    LspReferenceText = { bg = p.bg_lsp_ref },
    LspReferenceRead = { bg = p.bg_lsp_ref },
    LspReferenceWrite = { bg = p.bg_lsp_ref, underline = true },
    LspSignatureActiveParameter = { fg = p.orange, bold = true, underline = true },
    LspInlayHint = { fg = p.dimmed3, bg = bg, italic = true },
    LspCodeLens = { fg = p.dimmed3, italic = true },
  }

  for name, val in pairs(groups) do
    vim.api.nvim_set_hl(0, name, val)
  end

  -- Terminal ANSI 16 colors
  local term_colors = {
    [0] = p.is_light and p.dimmed5 or p.dark2,
    [1] = p.red,
    [2] = p.green,
    [3] = p.yellow,
    [4] = p.orange,
    [5] = p.purple,
    [6] = p.cyan,
    [7] = p.text,
    [8] = p.dimmed3,
    [9] = p.red,
    [10] = p.green,
    [11] = p.yellow,
    [12] = p.orange,
    [13] = p.purple,
    [14] = p.cyan,
    [15] = p.dimmed1,
  }
  for idx, color in pairs(term_colors) do
    vim.g['terminal_color_' .. idx] = color
  end
end

return M
