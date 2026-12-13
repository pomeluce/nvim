local curl_import = require('extensions.http.curl_import')
local env = require('extensions.http.env')
local formatter = require('extensions.http.formatter')
local grpc = require('extensions.http.grpc')
local highlight = require('extensions.http.highlight')
local history = require('extensions.http.history')
local importers = require('extensions.http.importers')
local lsp = require('extensions.http.lsp')
local oauth2 = require('extensions.http.oauth2')
local runner = require('extensions.http.runner')
local runtime = require('extensions.http.runtime')
local scripts = require('extensions.http.scripts')
local ui = require('extensions.http.ui')
local ws = require('extensions.http.ws')

local M = {}

---@type { split: 'horizontal'|'vertical', focus_response: boolean, default_timeout: number, default_connect_timeout: number, max_format_bytes: integer, mask_private_inlay: boolean, format_xml: boolean, format_graphql: boolean, format_scripts: boolean, enable_lsp?: boolean }
local defaults = {
  split = 'horizontal',
  focus_response = false,
  default_timeout = 30,
  default_connect_timeout = 10,
  max_format_bytes = 1048576,
  mask_private_inlay = true,
  format_xml = true,
  format_graphql = true,
  format_scripts = true,
  enable_lsp = nil,
}

local cfg = vim.deepcopy(defaults)
local commands_registered = false

---@return boolean
local function is_lsp_enabled()
  if cfg.enable_lsp ~= nil then return cfg.enable_lsp end
  local ok, settings = pcall(require, 'settings')
  if ok and settings and settings.features and settings.features.lsp ~= nil then return settings.features.lsp end
  return true
end

function M.open_scratch()
  local dir = vim.fn.stdpath('state') .. '/http_client'
  if vim.fn.isdirectory(dir) ~= 1 then vim.fn.mkdir(dir, 'p') end
  local path = dir .. '/scratch.http'
  if vim.fn.filereadable(path) ~= 1 then vim.fn.writefile({
    '### Scratch Request',
    'GET https://httpbin.org/get',
    'Accept: application/json',
  }, path) end
  vim.cmd('edit ' .. vim.fn.fnameescape(path))
end

local function show_global_vars()
  local globals = runtime.all_globals()
  local out = { '# HTTP Session Globals', '' }
  local keys = vim.tbl_keys(globals)
  table.sort(keys)
  if #keys == 0 then
    out[#out + 1] = '_No session global variables set._'
  else
    for _, k in ipairs(keys) do
      out[#out + 1] = string.format('- **%s**: `%s`', k, tostring(globals[k]))
    end
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, out)
  vim.bo[buf].filetype = 'markdown'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].modifiable = false

  local width = math.min(72, math.max(44, vim.o.columns - 10))
  local height = math.min(#out + 2, math.max(8, vim.o.lines - 8))
  vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    style = 'minimal',
    border = 'rounded',
    title = ' HTTP Session Globals ',
    title_pos = 'center',
  })
  vim.keymap.set('n', 'q', '<Cmd>close<CR>', { buffer = buf, silent = true })
  vim.keymap.set('n', '<Esc>', '<Cmd>close<CR>', { buffer = buf, silent = true })
end

local function register_commands()
  if commands_registered then return end
  commands_registered = true

  vim.api.nvim_create_user_command('HttpRun', function(opts)
    local split = (opts.args == 'vertical' or opts.args == 'v') and 'vertical' or ((opts.args == 'horizontal' or opts.args == 'h') and 'horizontal' or nil)
    runner.run_current(0, { split = split })
  end, {
    nargs = '?',
    complete = function() return { 'horizontal', 'vertical' } end,
    desc = 'Run HTTP request under cursor',
  })

  vim.api.nvim_create_user_command('HttpRunAll', function() runner.run_all(0) end, { desc = 'Run all HTTP requests in current buffer' })
  vim.api.nvim_create_user_command('HttpRunLast', function() runner.run_last() end, { desc = 'Replay last HTTP request' })
  vim.api.nvim_create_user_command('HttpStop', function() runner.stop() end, { desc = 'Stop running HTTP request' })
  vim.api.nvim_create_user_command('HttpOpen', function() ui.open() end, { desc = 'Open and focus HTTP response window' })
  vim.api.nvim_create_user_command('HttpToggle', function() ui.toggle() end, { desc = 'Toggle HTTP response window' })
  vim.api.nvim_create_user_command('HttpCopyCurl', function() runner.copy_curl(0) end, { desc = 'Copy current request as cURL command' })

  vim.api.nvim_create_user_command('HttpFromCurl', function(opts)
    local raw = vim.trim(opts.args or '')
    if raw == '' then
      raw = vim.fn.getreg('+')
      if vim.trim(raw) == '' then raw = vim.fn.getreg('"') end
    end
    local lines, err = curl_import.from_curl(raw)
    if not lines then
      vim.notify('cURL import failed: ' .. tostring(err), vim.log.levels.ERROR)
      return
    end
    local bufnr = vim.api.nvim_get_current_buf()
    if vim.bo[bufnr].filetype ~= 'http' then
      M.open_scratch()
      bufnr = vim.api.nvim_get_current_buf()
    end
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local insert = { '', '### Imported from cURL' }
    vim.list_extend(insert, lines)
    vim.api.nvim_buf_set_lines(bufnr, row, row, false, insert)
    vim.notify('Imported cURL request into buffer', vim.log.levels.INFO)
  end, { nargs = '*', desc = 'Import cURL command from argument or clipboard as .http' })

  vim.api.nvim_create_user_command('HttpHistory', function()
    history.pick(function(entry) ui.show_history_entry(entry) end)
  end, { desc = 'Browse HTTP request history' })
  vim.api.nvim_create_user_command('HttpSearch', function() runner.search_requests(0) end, { desc = 'Jump to HTTP request in current buffer' })
  vim.api.nvim_create_user_command('HttpScratch', function() M.open_scratch() end, { desc = 'Open scratch HTTP buffer' })

  vim.api.nvim_create_user_command(
    'HttpSaveResponse',
    function(opts) ui.save_prompt(opts.args) end,
    { nargs = '?', complete = 'file', desc = 'Save last HTTP response body to file' }
  )

  vim.api.nvim_create_user_command('HttpClearCookies', function()
    local _, root = env.get_paths(0)
    if runtime.clear_cookies(root) then
      vim.notify('Cleared HTTP cookie jar for project', vim.log.levels.INFO)
    else
      vim.notify('HTTP cookie jar is already empty', vim.log.levels.INFO)
    end
  end, { desc = 'Clear project HTTP cookie jar' })

  vim.api.nvim_create_user_command('HttpGlobalVars', function() show_global_vars() end, { desc = 'Show HTTP session global variables' })

  vim.api.nvim_create_user_command('HttpAuthClear', function()
    local cleared = oauth2.clear_cache(0)
    vim.notify(string.format('Cleared %d cached OAuth2 token(s)', cleared), vim.log.levels.INFO)
  end, { desc = 'Clear cached OAuth2 tokens for project' })

  vim.api.nvim_create_user_command('HttpWsSend', function(opts)
    local msg = opts.args or ''
    if msg ~= '' then
      if not ws.send(msg) then vim.notify('WebSocket is not connected', vim.log.levels.WARN) end
    else
      vim.ui.input({ prompt = 'WS Send> ' }, function(input)
        if input and input ~= '' and not ws.send(input) then vim.notify('WebSocket is not connected', vim.log.levels.WARN) end
      end)
    end
  end, { nargs = '*', desc = 'Send message to active WebSocket connection' })

  vim.api.nvim_create_user_command('HttpWsClose', function() ws.close() end, { desc = 'Close active WebSocket connection' })

  vim.api.nvim_create_user_command(
    'HttpImportPostman',
    function(opts) importers.import_postman_interactive(opts.args) end,
    { nargs = '?', complete = 'file', desc = 'Import Postman Collection v2.x into .http buffer' }
  )

  vim.api.nvim_create_user_command(
    'HttpImportOpenApi',
    function(opts) importers.import_openapi_interactive(opts.args) end,
    { nargs = '?', complete = 'file', desc = 'Import OpenAPI / Swagger spec into .http buffer' }
  )

  vim.api.nvim_create_user_command('HttpEnv', function(opts)
    local bufnr = vim.api.nvim_get_current_buf()
    local arg = vim.trim(opts.args or '')
    if arg ~= '' then
      if vim.fn.filereadable(arg) == 1 then
        vim.b[bufnr]._rest_nvim_env_file = vim.fs.normalize(arg)
        vim.notify('HTTP .env file set to: ' .. arg, vim.log.levels.INFO)
      else
        env.set_active_env(bufnr, arg)
        vim.notify('HTTP environment set to: ' .. arg, vim.log.levels.INFO)
      end
      lsp.refresh(bufnr)
      return
    end
    env.select(bufnr, function(target_buf) lsp.refresh(target_buf) end)
  end, {
    nargs = '?',
    complete = function(arg_lead)
      local envs = env.list_envs(vim.api.nvim_get_current_buf())
      return vim.tbl_filter(function(name) return vim.startswith(name, arg_lead) end, envs)
    end,
    desc = 'Select IntelliJ or .env HTTP environment',
  })

  vim.api.nvim_create_user_command('HttpEnvInfo', function()
    local bufnr = vim.api.nvim_get_current_buf()
    env.show_info(bufnr, lsp.get_doc(bufnr))
  end, { desc = 'Show active HTTP environment and resolved variables' })

  vim.api.nvim_create_user_command('HttpFormat', function()
    local bufnr = vim.api.nvim_get_current_buf()
    if not vim.api.nvim_buf_is_valid(bufnr) or not vim.bo[bufnr].modifiable then return end
    local sw = vim.bo[bufnr].shiftwidth
    if sw <= 0 then sw = 2 end
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local formatted = formatter.format(lines, {
      indent_width = sw,
      format_xml = cfg.format_xml,
      format_graphql = cfg.format_graphql,
      format_scripts = cfg.format_scripts,
      buf_dir = env.get_paths(bufnr),
    })
    if not vim.deep_equal(formatted, lines) then
      local view = vim.fn.winsaveview()
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, formatted)
      vim.fn.winrestview(view)
    end
  end, { desc = 'Format current HTTP buffer' })
end

---@param opts? table
function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  runner.configure({
    split = cfg.split,
    default_timeout = cfg.default_timeout,
    default_connect_timeout = cfg.default_connect_timeout,
  })
  runner.set_script_runner(scripts.run)
  runner.set_auth_resolver(oauth2.resolve_section_tokens)
  runner.register_protocol('WEBSOCKET', ws.run)
  runner.register_protocol('GRPC', grpc.run)
  runner.set_ws_stop_fn(function()
    if ws.is_active() then
      ws.close()
      return true
    end
    return false
  end)
  ui.configure({
    split = cfg.split,
    focus_response = cfg.focus_response,
    max_format_bytes = cfg.max_format_bytes,
  })
  register_commands()
end

---@param bufnr? integer
function M.attach(bufnr)
  M.setup(cfg)
  highlight.attach(bufnr)
  if is_lsp_enabled() then
    lsp.attach(bufnr, {
      mask_private_inlay = cfg.mask_private_inlay,
      format_xml = cfg.format_xml,
      format_graphql = cfg.format_graphql,
      format_scripts = cfg.format_scripts,
    })
  end
end

return M
