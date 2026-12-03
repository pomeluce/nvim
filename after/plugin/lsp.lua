vim.filetype.add({
  filename = {
    ['docker-compose.yml'] = 'yaml.docker-compose',
    ['docker-compose.yaml'] = 'yaml.docker-compose',
    ['compose.yml'] = 'yaml.docker-compose',
    ['compose.yaml'] = 'yaml.docker-compose',
    ['docker-bake.hcl'] = 'hcl.docker-bake',
    ['docker-bake.override.hcl'] = 'hcl.docker-bake',
  },
  pattern = {
    ['docker%-compose.*%.ya?ml'] = 'yaml.docker-compose',
    ['compose.*%.ya?ml'] = 'yaml.docker-compose',
  },
})

if not require('settings').features.lsp then return end

local registry = require('configs.lsp-servers')
vim.lsp.enable('copilot')
vim.lsp.enable(registry.servers)
