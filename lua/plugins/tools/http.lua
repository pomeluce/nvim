vim.filetype.add({ extension = { rest = 'http' } })

vim.api.nvim_create_user_command('HttpScratch', function() require('extensions.http').open_scratch() end, { desc = 'Open scratch HTTP buffer' })

vim.api.nvim_create_user_command(
  'HttpImportPostman',
  function(opts) require('extensions.http.importers').import_postman_interactive(opts.args) end,
  { nargs = '?', complete = 'file', desc = 'Import Postman Collection v2.x into .http buffer' }
)

vim.api.nvim_create_user_command(
  'HttpImportOpenApi',
  function(opts) require('extensions.http.importers').import_openapi_interactive(opts.args) end,
  { nargs = '?', complete = 'file', desc = 'Import OpenAPI / Swagger spec into .http buffer' }
)

vim.api.nvim_create_autocmd('FileType', {
  pattern = 'http',
  callback = function(event)
    local buf = event.buf
    if vim.bo[buf].buftype ~= '' then return end
    if vim.bo[buf].commentstring == '' then vim.bo[buf].commentstring = '# %s' end
    vim.opt_local.comments:remove('n:>')

    require('extensions.http').attach(buf)

    local map = function(lhs, rhs, desc) vim.keymap.set('n', lhs, rhs, { buffer = buf, silent = true, desc = desc }) end
    map('<C-CR>', '<Cmd>HttpRun<CR>', 'Send HTTP request')
    map('<leader>Rs', '<Cmd>HttpRun<CR>', 'Send HTTP request')
    map('<leader>Ra', '<Cmd>HttpRunAll<CR>', 'Run all HTTP requests in file')
    map('<leader>Rl', '<Cmd>HttpRunLast<CR>', 'Replay last HTTP request')
    map('<leader>Rx', '<Cmd>HttpStop<CR>', 'Stop running HTTP request')
    map('<leader>Ro', '<Cmd>HttpOpen<CR>', 'Focus HTTP response window')
    map('<leader>Rt', '<Cmd>HttpToggle<CR>', 'Toggle HTTP response window')
    map('<leader>Re', '<Cmd>HttpEnv<CR>', 'Select HTTP environment')
    map('<leader>Ri', '<Cmd>HttpEnvInfo<CR>', 'Show HTTP environment info')
    map('<leader>Rh', '<Cmd>HttpHistory<CR>', 'Browse HTTP request history')
    map('<leader>Rc', '<Cmd>HttpCopyCurl<CR>', 'Copy request as cURL')
    map('<leader>Rp', '<Cmd>HttpFromCurl<CR>', 'Import cURL from clipboard')
    map('<leader>Rq', '<Cmd>HttpSearch<CR>', 'Jump to HTTP request')
    map(']r', function() require('extensions.http.runner').jump_request(buf, 1) end, 'Next HTTP request')
    map('[r', function() require('extensions.http.runner').jump_request(buf, -1) end, 'Previous HTTP request')
  end,
})
