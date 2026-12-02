local registry = require('configs.lsp-servers')

vim.filetype.add({
  filename = { ['docker-compose.yml'] = 'yaml.docker-compose', ['docker-compose.yaml'] = 'yaml.docker-compose' },
  pattern = { ['docker%-compose.*%.ya?ml'] = 'yaml.docker-compose' },
})

vim.lsp.enable('copilot')
vim.lsp.enable(registry.servers)
