local dap = require('dap')

dap.adapters['pwa-node'] = { type = 'server', host = 'localhost', port = '${port}', executable = { command = 'js-debug', args = { '${port}' } } }

local firefox_debug = os.getenv('VSC_FIREFOX_DEBUG')
if firefox_debug and firefox_debug ~= '' then dap.adapters.firefox = { type = 'executable', command = 'node', args = { firefox_debug .. '/dist/adapter.bundle.js' } } end

dap.configurations.javascript = dap.configurations.javascript or {}

local function input_url(default) return vim.fn.input('Dev server URL: ', default or 'http://localhost:', 'file') end

vim.list_extend(dap.configurations.javascript, {
  { name = 'Node: Debug current file', type = 'pwa-node', request = 'launch', program = '${file}', cwd = '${workspaceFolder}' },
})

if dap.adapters.firefox then
  table.insert(dap.configurations.javascript, {
    name = 'Firefox: Debug Web page',
    type = 'firefox',
    request = 'launch',
    reAttach = true,
    url = function() return vim.g.node_debug_url or input_url('http://localhost:') end,
    webRoot = '${workspaceFolder}',
    firefoxExecutable = vim.fn.exepath('firefox'),
  })
end

dap.configurations.javascriptreact = dap.configurations.javascript
dap.configurations.typescript = dap.configurations.javascript
dap.configurations.typescriptreact = dap.configurations.javascript
dap.configurations.vue = dap.configurations.javascript
