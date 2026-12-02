PackUtils.on_cmd({ 'CodeDiff' }, { name = 'codediff.nvim', deps = { 'nui.nvim' } }, function() require('codediff').setup() end)
