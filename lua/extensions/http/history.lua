---@class HttpHistory.Entry
---@field id string
---@field timestamp string
---@field name? string
---@field method string
---@field url string
---@field status? integer
---@field status_text? string
---@field duration_ms integer
---@field size_bytes integer
---@field ok boolean
---@field error_msg? string
---@field curl_code? integer
---@field request { method: string, url: string, headers: table<string, string>, body?: string }
---@field response? { http_version?: string, status: integer, status_text: string, headers: table<string, string>, body: string, raw_headers?: string, verbose?: string, stats?: table }

local M = {}

local MAX_ENTRIES = 100
local MAX_DISK_BODY = 65536

---@type HttpHistory.Entry[]?
local entries = nil

---@return string
local function history_path()
  local dir = vim.fn.stdpath('state') .. '/http_client'
  if vim.fn.isdirectory(dir) ~= 1 then vim.fn.mkdir(dir, 'p') end
  return dir .. '/history.json'
end

---@param text? string
---@return string?
local function truncate_for_disk(text)
  if not text then return nil end
  if #text <= MAX_DISK_BODY then return text end
  return text:sub(1, MAX_DISK_BODY) .. '\n... [truncated on disk]'
end

local function ensure_loaded()
  if entries ~= nil then return end
  entries = {}
  local path = history_path()
  if vim.fn.filereadable(path) ~= 1 then return end
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or type(lines) ~= 'table' then return end
  local dec_ok, decoded = pcall(vim.json.decode, table.concat(lines, '\n'))
  if dec_ok and type(decoded) == 'table' then entries = decoded end
end

local function save_to_disk()
  if not entries then return end
  local serialized = {} ---@type HttpHistory.Entry[]
  for i = 1, math.min(#entries, MAX_ENTRIES) do
    local e = entries[i]
    local copy = {
      id = e.id,
      timestamp = e.timestamp,
      name = e.name,
      method = e.method,
      url = e.url,
      status = e.status,
      status_text = e.status_text,
      duration_ms = e.duration_ms,
      size_bytes = e.size_bytes,
      ok = e.ok,
      error_msg = e.error_msg,
      curl_code = e.curl_code,
      request = {
        method = e.request.method,
        url = e.request.url,
        headers = e.request.headers,
        body = truncate_for_disk(e.request.body),
      },
      response = e.response and {
        http_version = e.response.http_version,
        status = e.response.status,
        status_text = e.response.status_text,
        headers = e.response.headers,
        body = truncate_for_disk(e.response.body) or '',
        raw_headers = e.response.raw_headers,
        stats = e.response.stats,
      } or nil,
    }
    serialized[#serialized + 1] = copy
  end

  local ok, encoded = pcall(vim.json.encode, serialized)
  if ok and encoded then pcall(vim.fn.writefile, { encoded }, history_path()) end
end

---@param entry HttpHistory.Entry
function M.add(entry)
  ensure_loaded()
  assert(entries)
  table.insert(entries, 1, entry)
  while #entries > MAX_ENTRIES do
    table.remove(entries)
  end
  save_to_disk()
end

---@return HttpHistory.Entry[]
function M.list()
  ensure_loaded()
  return entries or {}
end

---@return HttpHistory.Entry?
function M.last()
  ensure_loaded()
  return entries and entries[1] or nil
end

function M.clear()
  entries = {}
  local path = history_path()
  if vim.fn.filereadable(path) == 1 then os.remove(path) end
end

---@param entry HttpHistory.Entry
---@return string
local function format_label(entry)
  local badge = entry.ok and tostring(entry.status or 200) or 'ERR'
  return string.format('[%s] %-7s %s (%d ms) · %s', badge, entry.method, entry.url, entry.duration_ms or 0, entry.timestamp or '')
end

---@param entry HttpHistory.Entry
---@return string[]
local function build_preview_lines(entry)
  local lines = {
    '# ' .. entry.method .. ' ' .. entry.url,
    '',
    '- **Time**: ' .. (entry.timestamp or ''),
    string.format('- **Duration**: %d ms', entry.duration_ms or 0),
  }
  if entry.ok and entry.response then
    lines[#lines + 1] = string.format('- **Status**: %d %s', entry.response.status, entry.response.status_text or '')
    lines[#lines + 1] = ''
    lines[#lines + 1] = '## Body'
    lines[#lines + 1] = '```'
    local body_lines = vim.split(entry.response.body or '', '\n', { plain = true })
    for i = 1, math.min(#body_lines, 120) do
      lines[#lines + 1] = body_lines[i]
    end
    lines[#lines + 1] = '```'
  else
    lines[#lines + 1] = '- **Error**: ' .. (entry.error_msg or 'Unknown error')
  end
  return lines
end

---@param on_select? fun(entry: HttpHistory.Entry)
function M.pick(on_select)
  local list = M.list()
  if #list == 0 then
    vim.notify('No HTTP request history yet', vim.log.levels.INFO)
    return
  end

  local snacks = rawget(_G, 'Snacks')
  if snacks and snacks.picker and snacks.picker.pick then
    local picker_items = {} ---@type table[]
    for idx, entry in ipairs(list) do
      picker_items[#picker_items + 1] = {
        idx = idx,
        text = format_label(entry),
        entry = entry,
      }
    end
    snacks.picker.pick({
      title = 'HTTP Request History',
      items = picker_items,
      format = 'text',
      preview = function(ctx)
        local item = ctx.item
        local preview_lines = item and item.entry and build_preview_lines(item.entry) or {}
        ctx.preview:set_lines(preview_lines)
        ctx.preview:highlight({ ft = 'markdown' })
      end,
      confirm = function(picker, picked)
        picker:close()
        if picked and picked.entry and on_select then on_select(picked.entry) end
      end,
    })
  else
    vim.ui.select(list, {
      prompt = 'HTTP Request History:',
      format_item = format_label,
    }, function(choice)
      if choice and on_select then on_select(choice) end
    end)
  end
end

return M
