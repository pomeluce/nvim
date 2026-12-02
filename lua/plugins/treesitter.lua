-- windows 使用 gcc 而不是 msvc
if require('utils').platform.is_win then vim.env.CC = 'gcc' end

local function has_parser(lang) return lang ~= nil and lang ~= '' and pcall(vim.treesitter.language.inspect, lang) end

vim.api.nvim_create_autocmd({ 'BufReadPre', 'BufNewFile' }, {
  once = true,
  callback = function()
    PackUtils.load({ name = 'nvim-treesitter', deps = { 'nvim-treesitter-context', 'nvim-treesitter-textobjects' } }, function()
      local map = vim.keymap.set
      ---@param lhs string
      ---@param capture string
      ---@param query_group? string
      local function map_textobj(lhs, capture, query_group)
        local function _rhs() require('nvim-treesitter-textobjects.select').select_textobject(capture, query_group or 'textobjects') end
        map({ 'o', 'x' }, lhs, _rhs, { desc = 'Treesitter select: ' .. lhs })
      end

      local ensure_installed = {
        'c',
        'cmake',
        'cpp',
        'css',
        'go',
        'http',
        'java',
        'javascript',
        'json',
        'lua',
        'markdown',
        'markdown_inline',
        'python',
        'rust',
        'scss',
        'toml',
        'typescript',
        'tsx',
        'vue',
        'yaml',
      }

      local ts = require('nvim-treesitter')
      local missing = {}
      for _, lang in ipairs(ensure_installed) do
        if not has_parser(lang) then table.insert(missing, lang) end
      end
      if #missing > 0 then ts.install(missing) end

      -- 按需安装缺失 parser 并启动高亮
      vim.api.nvim_create_autocmd('FileType', {
        group = vim.api.nvim_create_augroup('AutoInstallTreesitter', { clear = true }),
        callback = function(event)
          if event.match == 'bigfile' or vim.bo[event.buf].buftype ~= '' then return end
          local lang = vim.treesitter.language.get_lang(event.match)
          if not lang then return end

          if has_parser(lang) then
            pcall(vim.treesitter.start, event.buf)
            return
          end

          local parsers = require('nvim-treesitter.parsers')
          if not parsers[lang] or not ts.install then return end
          ts.install({ lang }):await(function(err)
            if err then
              vim.notify('Treesitter install error for ft: ' .. event.match .. ' err: ' .. err)
              return
            end
            if vim.api.nvim_buf_is_valid(event.buf) then pcall(vim.treesitter.start, event.buf) end
          end)
        end,
      })

      require('nvim-treesitter-textobjects').setup({
        select = {
          lookahead = true,
          selection_modes = {
            ['@parameter.outer'] = 'v',
            ['@function.outer'] = 'V',
            ['@class.outer'] = '<c-v>',
          },
          include_surrounding_whitespace = false,
        },
      })
      map_textobj('af', '@function.outer')
      map_textobj('if', '@function.inner')
      map_textobj('ac', '@class.outer')
      map_textobj('ic', '@class.inner')
      map_textobj('as', '@local.scope', 'locals')

      require('treesitter-context').setup({ separator = nil, max_lines = 5, multiwindow = true, min_window_height = 15 })
    end)
  end,
})
