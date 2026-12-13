local M = {}

local match_ids = {}

local function clear_win(win)
  local id = match_ids[win]
  if id then
    pcall(vim.fn.matchdelete, id, win)
    match_ids[win] = nil
  end
end

function M.highlight_word()
  local win = vim.api.nvim_get_current_win()
  local word = vim.fn.expand('<cword>')
  clear_win(win)
  if word == '' then return end

  -- \V 非魔法, 避免特殊字符
  local pat = ([[\V\<%s\>]]):format(vim.fn.escape(word, [[\]]))
  match_ids[win] = vim.fn.matchadd('LspReferenceText', pat, 10)
end

function M.clear_word()
  for win, id in pairs(match_ids) do
    if vim.api.nvim_win_is_valid(win) then pcall(vim.fn.matchdelete, id, win) end
    match_ids[win] = nil
  end
end

return M
