local M = {}

---@param p table
---@param _opts table
function M.apply(p, _opts)
  local groups = {
    -- Standard Vim syntax
    Comment = { fg = p.dimmed3, italic = true },
    Constant = { fg = p.purple },
    String = { fg = p.yellow },
    Character = { fg = p.yellow },
    Number = { fg = p.purple },
    Boolean = { fg = p.purple },
    Float = { fg = p.purple },
    Identifier = { fg = p.text },
    Function = { fg = p.green },
    Statement = { fg = p.red },
    Conditional = { fg = p.red },
    Repeat = { fg = p.red },
    Label = { fg = p.red },
    Operator = { fg = p.red },
    Keyword = { fg = p.red },
    Exception = { fg = p.red },
    PreProc = { fg = p.red },
    Include = { fg = p.red },
    Define = { fg = p.red },
    Macro = { fg = p.red },
    PreCondit = { fg = p.red },
    Type = { fg = p.cyan },
    StorageClass = { fg = p.cyan, italic = true },
    Structure = { fg = p.cyan, italic = true },
    Typedef = { fg = p.cyan },
    Special = { fg = p.purple },
    SpecialChar = { fg = p.purple },
    Tag = { fg = p.red },
    Delimiter = { fg = p.dimmed2 },
    SpecialComment = { fg = p.dimmed2, italic = true },
    Debug = { fg = p.orange },
    Underlined = { underline = true },
    Ignore = { fg = p.dimmed4 },
    Error = { fg = p.red },
    Todo = { fg = p.bg, bg = p.yellow, bold = true },

    -- Treesitter comments
    ['@comment'] = { link = 'Comment' },
    ['@comment.documentation'] = { fg = p.dimmed3, italic = true },
    ['@comment.error'] = { fg = p.bg, bg = p.red, bold = true },
    ['@comment.warning'] = { fg = p.bg, bg = p.yellow, bold = true },
    ['@comment.todo'] = { fg = p.bg, bg = p.green, bold = true },
    ['@comment.note'] = { fg = p.bg, bg = p.cyan, bold = true },
    TSComment = { link = 'Comment' },

    -- Treesitter variables, constants, modules
    ['@variable'] = { fg = p.text },
    ['@variable.builtin'] = { fg = p.dimmed1, italic = true },
    ['@variable.parameter'] = { fg = p.orange, italic = true },
    ['@variable.parameter.builtin'] = { fg = p.orange, italic = true },
    ['@variable.member'] = { fg = p.text },
    ['@constant'] = { fg = p.purple },
    ['@constant.builtin'] = { fg = p.purple },
    ['@constant.macro'] = { fg = p.purple },
    ['@module'] = { fg = p.cyan },
    ['@module.builtin'] = { fg = p.cyan, italic = true },
    ['@label'] = { fg = p.red },

    -- Treesitter literals
    ['@string'] = { fg = p.yellow },
    ['@string.documentation'] = { fg = p.dimmed3, italic = true },
    ['@string.regexp'] = { fg = p.purple },
    ['@string.escape'] = { fg = p.purple },
    ['@string.special'] = { fg = p.purple },
    ['@string.special.symbol'] = { fg = p.purple },
    ['@string.special.url'] = { fg = p.cyan, underline = true },
    ['@string.special.path'] = { fg = p.yellow },
    ['@character'] = { fg = p.yellow },
    ['@character.special'] = { fg = p.purple },
    ['@boolean'] = { fg = p.purple },
    ['@number'] = { fg = p.purple },
    ['@number.float'] = { fg = p.purple },

    -- Treesitter types, attributes, properties
    ['@type'] = { fg = p.cyan },
    ['@type.builtin'] = { fg = p.cyan, italic = true },
    ['@type.definition'] = { fg = p.green },
    ['@attribute'] = { fg = p.cyan, italic = true },
    ['@attribute.builtin'] = { fg = p.cyan, italic = true },
    ['@property'] = { fg = p.text },

    -- Treesitter functions & constructors
    ['@function'] = { fg = p.green },
    ['@function.builtin'] = { fg = p.green },
    ['@function.call'] = { fg = p.green },
    ['@function.macro'] = { fg = p.green },
    ['@function.method'] = { fg = p.green },
    ['@function.method.call'] = { fg = p.green },
    ['@constructor'] = { fg = p.green },

    -- Treesitter keywords & operators
    ['@operator'] = { fg = p.red },
    ['@keyword'] = { fg = p.red },
    ['@keyword.coroutine'] = { fg = p.red },
    ['@keyword.function'] = { fg = p.cyan, italic = true },
    ['@keyword.operator'] = { fg = p.red },
    ['@keyword.import'] = { fg = p.red },
    ['@keyword.type'] = { fg = p.cyan, italic = true },
    ['@keyword.modifier'] = { fg = p.cyan, italic = true },
    ['@keyword.repeat'] = { fg = p.red },
    ['@keyword.return'] = { fg = p.red },
    ['@keyword.debug'] = { fg = p.orange },
    ['@keyword.exception'] = { fg = p.red },
    ['@keyword.conditional'] = { fg = p.red },
    ['@keyword.conditional.ternary'] = { fg = p.red },
    ['@keyword.directive'] = { fg = p.red },
    ['@keyword.directive.define'] = { fg = p.red },

    -- Treesitter punctuation
    ['@punctuation.delimiter'] = { fg = p.dimmed2 },
    ['@punctuation.bracket'] = { fg = p.dimmed2 },
    ['@punctuation.special'] = { fg = p.red },

    -- Treesitter tags (HTML / XML / JSX / Vue)
    ['@tag'] = { fg = p.red },
    ['@tag.builtin'] = { fg = p.red },
    ['@tag.attribute'] = { fg = p.cyan, italic = true },
    ['@tag.delimiter'] = { fg = p.dimmed2 },

    -- Treesitter markup (Markdown / etc.)
    ['@markup.strong'] = { bold = true },
    ['@markup.italic'] = { italic = true },
    ['@markup.strikethrough'] = { strikethrough = true },
    ['@markup.underline'] = { underline = true },
    ['@markup.heading'] = { fg = p.yellow, bold = true },
    ['@markup.heading.1'] = { fg = p.red, bold = true },
    ['@markup.heading.2'] = { fg = p.orange, bold = true },
    ['@markup.heading.3'] = { fg = p.yellow, bold = true },
    ['@markup.heading.4'] = { fg = p.green, bold = true },
    ['@markup.heading.5'] = { fg = p.cyan, bold = true },
    ['@markup.heading.6'] = { fg = p.purple, bold = true },
    ['@markup.quote'] = { fg = p.dimmed2, italic = true },
    ['@markup.math'] = { fg = p.purple },
    ['@markup.link'] = { fg = p.cyan },
    ['@markup.link.label'] = { fg = p.orange },
    ['@markup.link.url'] = { fg = p.cyan, underline = true },
    ['@markup.raw'] = { fg = p.green },
    ['@markup.raw.block'] = { fg = p.text },
    ['@markup.list'] = { fg = p.red },
    ['@markup.list.checked'] = { fg = p.green },
    ['@markup.list.unchecked'] = { fg = p.dimmed2 },

    -- Treesitter diff
    ['@diff.plus'] = { fg = p.green },
    ['@diff.minus'] = { fg = p.red },
    ['@diff.delta'] = { fg = p.orange },

    -- Language-specific Monokai Pro polish
    ['@property.json'] = { fg = p.red },
    ['@property.yaml'] = { fg = p.red },
    ['@property.toml'] = { fg = p.red },
    ['@property.css'] = { fg = p.cyan },
    ['@constructor.lua'] = { fg = p.dimmed2 },
    ['@keyword.function.lua'] = { fg = p.cyan, italic = true },
    ['@attribute.java'] = { fg = p.green, italic = true },
    ['@attribute.python'] = { fg = p.green, italic = true },
    ['@variable.builtin.python'] = { fg = p.dimmed1, italic = true },
    ['@variable.builtin.javascript'] = { fg = p.dimmed1, italic = true },
    ['@variable.builtin.typescript'] = { fg = p.dimmed1, italic = true },
    ['@variable.builtin.java'] = { fg = p.dimmed1, italic = true },

    -- LSP semantic tokens
    ['@lsp.type.variable'] = { link = '@variable' },
    ['@lsp.type.parameter'] = { link = '@variable.parameter' },
    ['@lsp.type.property'] = { link = '@property' },
    ['@lsp.type.function'] = { link = '@function' },
    ['@lsp.type.method'] = { link = '@function.method' },
    ['@lsp.type.keyword'] = { link = '@keyword' },
    ['@lsp.type.type'] = { link = '@type' },
    ['@lsp.type.class'] = { fg = p.green },
    ['@lsp.type.interface'] = { fg = p.cyan, italic = true },
    ['@lsp.type.struct'] = { fg = p.cyan },
    ['@lsp.type.enum'] = { fg = p.green },
    ['@lsp.type.enumMember'] = { fg = p.purple },
    ['@lsp.type.namespace'] = { fg = p.cyan },
    ['@lsp.type.decorator'] = { fg = p.green, italic = true },
    ['@lsp.type.comment'] = { link = 'Comment' },
    ['@lsp.type.string'] = { link = '@string' },
    ['@lsp.type.number'] = { link = '@number' },
    ['@lsp.type.operator'] = { link = '@operator' },
    ['@lsp.typemod.variable.readonly'] = { fg = p.purple },
    ['@lsp.typemod.variable.defaultLibrary'] = { fg = p.dimmed1, italic = true },
    ['@lsp.typemod.function.defaultLibrary'] = { fg = p.cyan },
    ['@lsp.typemod.method.defaultLibrary'] = { fg = p.cyan },
  }

  for name, val in pairs(groups) do
    vim.api.nvim_set_hl(0, name, val)
  end
end

return M
