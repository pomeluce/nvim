---@type vim.lsp.Config
return {
  cmd = { 'lua-language-server' },
  filetypes = { 'lua' },
  on_init = function(client)
    if client.workspace_folders then
      local path = client.workspace_folders[1].name
      if path ~= vim.fn.stdpath('config') and (vim.uv.fs_stat(path .. '/.luarc.json') or vim.uv.fs_stat(path .. '/.luarc.jsonc')) then return end
    end

    local library = {
      vim.env.VIMRUNTIME,
      vim.fs.joinpath(vim.fn.stdpath('config'), 'types'),
    }
    local ok, plugins = pcall(vim.pack.get, nil, { info = false })
    if ok and plugins then
      for _, plugin in ipairs(plugins) do
        if plugin.path and vim.uv.fs_stat(vim.fs.joinpath(plugin.path, 'lua')) then table.insert(library, plugin.path) end
      end
    end

    ---@diagnostic disable-next-line: param-type-mismatch
    client.config.settings.Lua = vim.tbl_deep_extend('force', client.config.settings.Lua, {
      runtime = { version = 'LuaJIT', path = { 'lua/?.lua', 'lua/?/init.lua' } },
      workspace = {
        checkThirdParty = false,
        library = library,
      },
    })
  end,
  settings = {
    Lua = {
      -- 告诉语言服务器使用的 lua 版本是 LuaJIT
      runtime = { version = 'LuaJIT' },
      workspace = { checkThirdParty = false },
      -- 不发送测试数据
      telemetry = { enable = false },
    },
  },
}
