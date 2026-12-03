local utils = require('utils')

---@class settings.Session
---@field projects string[]
---@field ignore_dir string[]

---@class settings.Lsp.Jdtls.Maven
---@field userSettings? string
---@field globalSettings? string

---@class settings.Lsp.Jdtls.Runtime
---@field name string
---@field path string
---@field default? boolean

---@class settings.Lsp.Jdtls
---@field maven settings.Lsp.Jdtls.Maven
---@field runtimes settings.Lsp.Jdtls.Runtime[]

---@class settings.Lsp
---@field jdtls? settings.Lsp.Jdtls

---@class settings.Mason
---@field enable boolean

---@class settings.Database
---@field query_location string

---@class settings.File
---@field run_cmd table<string, string>

---@class settings.Theme
---@field filter 'default'|'machine'|'octagon'|'ristretto'|'spectrum'|'classic'|'light'|'sun'
---@field transparent boolean
---@field transparent_light boolean

---@class settings.Treesitter
---@field ensure_installed? string[]

---@class settings.Features
---@field lsp boolean
---@field dap boolean
---@field formatters boolean

---@class settings.Header.Tmpl
---@field python? string
---@field lua? string
---@field javascript? string
---@field java? string
---@field kotlin? string
---@field scala? string
---@field go? string
---@field csharp? string
---@field c? string
---@field rust? string
---@field ruby? string
---@field bash? string
---@field swift? string
---@field zig? string

---@class settings.Header
---@field env? table<string, string> 占位符变量覆盖, 优先于环境变量 (如 {USER})
---@field tmpl? settings.Header.Tmpl 各语言文件头模板

---@class settings.Root
---@field header settings.Header
---@field session settings.Session
---@field lsp settings.Lsp
---@field mason settings.Mason
---@field database settings.Database
---@field file settings.File
---@field theme settings.Theme
---@field treesitter settings.Treesitter
---@field features settings.Features

local tomlua = require('tomlua')

---@type settings.Root
local defaults = {
  header = { env = {}, tmpl = {} },
  session = {
    projects = {},
    ignore_dir = {},
  },
  lsp = {
    jdtls = {
      maven = {},
      runtimes = {},
    },
  },
  mason = { enable = false },
  database = { query_location = vim.fn.stdpath('data') .. '/db_ui/queries' },
  file = { run_cmd = {} },
  theme = {
    filter = 'ristretto',
    transparent = true,
    transparent_light = false,
  },
  treesitter = {},
  features = { lsp = true, dap = true, formatters = true },
}

local function load_toml()
  local content = utils.read_file(vim.fn.stdpath('config') .. '/settings.toml')
  if not content then return defaults end
  local data, err = tomlua.decode(content, defaults)
  if err then
    vim.notify('settings.toml parse error: ' .. err, vim.log.levels.ERROR)
    return defaults
  end
  return data
end

return load_toml()
