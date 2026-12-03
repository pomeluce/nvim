local lsp_enabled = require('settings').features.lsp
local completion_group = vim.api.nvim_create_augroup('CompletionSetup', { clear = true })

vim.api.nvim_create_autocmd({ 'BufReadPre', 'BufNewFile', 'FileType', 'InsertEnter', 'CmdlineEnter', 'LspAttach' }, {
  group = completion_group,
  callback = function()
    local deps = { 'colorful-menu.nvim', 'LuaSnip', 'friendly-snippets', 'blink-cmp-words' }
    if lsp_enabled then table.insert(deps, 2, 'blink-copilot') end

    local loaded = PackUtils.load({
      name = 'blink.cmp',
      deps = deps,
    }, function()
      local providers = {
        lsp = {
          name = 'lsp',
          module = 'blink.cmp.sources.lsp',
          transform_items = function(ctx, items)
            local has_yamlls = false
            if ctx and ctx.bufnr and vim.bo[ctx.bufnr].filetype == 'yaml.docker-compose' then
              for _, item in ipairs(items) do
                if item.client_name == 'yamlls' then
                  has_yamlls = true
                  break
                end
              end
            end
            local filtered = {}
            for _, item in ipairs(items) do
              if not (has_yamlls and item.client_name == 'docker_language_server') then
                if item.client_name == 'emmet_ls' or item.client_name == 'emmet_language_server' then item.score_offset = item.score_offset - 10 end
                filtered[#filtered + 1] = item
              end
            end
            return filtered
          end,
        },
        snippets = { should_show_items = function(ctx) return ctx.trigger.initial_kind ~= 'trigger_character' end },
        thesaurus = {
          name = 'blink-cmp-words',
          module = 'blink-cmp-words.thesaurus',
          opts = {
            score_offset = 0,
            definition_pointers = { '!', '&', '^' },
            similarity_pointers = { '&', '^' },
            similarity_depth = 2,
          },
        },
        dictionary = {
          name = 'blink-cmp-words',
          module = 'blink-cmp-words.dictionary',
          opts = {
            dictionary_search_threshold = 3,
            score_offset = 0,
            definition_pointers = { '!', '&', '^' },
          },
        },
        dadbod = { name = 'Dadbod', module = 'vim_dadbod_completion.blink' },
      }
      if lsp_enabled then providers.copilot = { name = 'copilot', module = 'blink-copilot', async = true, opts = { kind_hl = 'BlinkCmpItemKindCopilot' } } end

      require('blink.cmp').setup({
        completion = {
          trigger = { show_on_trigger_character = false },
          documentation = { auto_show = true, window = { border = 'rounded', scrollbar = true } },
          menu = {
            border = 'rounded',
            auto_show = true,
            auto_show_delay_ms = 0,
            scrollbar = true,
            max_height = 14,
            draw = {
              columns = { { 'label', gap = 3 }, { 'kind_icon' }, { 'kind' }, { 'source_name' } },
              components = {
                label = { text = function(ctx) return require('colorful-menu').blink_components_text(ctx) end },
                source_name = {
                  text = function(ctx)
                    if not ctx.source_name or ctx.source_name == '' then return '' end
                    return '[' .. ctx.source_name .. ']'
                  end,
                },
              },
            },
          },
          ghost_text = { enabled = true },
          list = { selection = { preselect = true, auto_insert = true } },
        },
        snippets = { preset = 'luasnip' },
        signature = { enabled = true },
        keymap = {
          preset = 'none',
          ['<c-space>'] = { 'show', 'hide' },
          ['<tab>'] = { 'select_next', 'snippet_forward', 'fallback' },
          ['<s-tab>'] = { 'select_prev', 'snippet_backward', 'fallback' },
          ['<C-u>'] = { 'scroll_documentation_up', 'fallback' },
          ['<C-d>'] = { 'scroll_documentation_down', 'fallback' },
          ['<C-k>'] = { 'show_signature', 'hide_signature', 'fallback' },
          ['<cr>'] = { 'select_and_accept', 'fallback' },
        },
        cmdline = { keymap = { preset = 'inherit' }, completion = { menu = { auto_show = true } } },
        sources = {
          default = lsp_enabled and { 'lsp', 'snippets', 'copilot', 'path', 'buffer' } or { 'snippets', 'path', 'buffer' },
          providers = providers,
          per_filetype = {
            mysql = { 'snippets', 'dadbod', 'buffer' },
            text = { 'dictionary' },
            markdown = lsp_enabled and { 'lsp', 'thesaurus' } or { 'thesaurus' },
            plsql = { 'snippets', 'dadbod', 'buffer' },
            sql = { 'snippets', 'dadbod', 'buffer' },
            typst = lsp_enabled and { 'lsp', 'snippets', 'dictionary' } or { 'snippets', 'dictionary' },
            tex = { 'dictionary', 'thesaurus' },
          },
        },
      })
      require('colorful-menu').setup({
        ls = { gopls = { align_type_to_right = true, preserve_type_when_truncate = true } },
        max_width = 0.20,
      })
      require('luasnip.loaders.from_vscode').lazy_load()
      require('luasnip.loaders.from_vscode').lazy_load({ paths = { vim.fn.stdpath('config') .. '/snippets' } })
    end)
    if loaded then vim.api.nvim_clear_autocmds({ group = completion_group }) end
  end,
})

vim.api.nvim_create_autocmd('InsertEnter', {
  once = true,
  callback = function()
    PackUtils.load(
      { name = 'nvim-autopairs' },
      function()
        require('nvim-autopairs').setup({
          disable_filetype = { 'snacks_picker_input' },
          check_ts = true,
          ts_config = { lua = { 'string' }, javascript = { 'template_string' }, java = false },
        })
      end
    )
  end,
})
