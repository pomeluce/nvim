local M = {}

M.filters = {
  'default',
  'machine',
  'octagon',
  'ristretto',
  'spectrum',
  'classic',
  'light',
  'sun',
}

M.labels = {
  spectrum = { name = 'Filter Spectrum', desc = '纯黑高对比' },
  default = { name = 'Monokai Pro', desc = '经典默认' },
  machine = { name = 'Filter Machine', desc = '冷蓝灰机械感' },
  octagon = { name = 'Filter Octagon', desc = '柔和深蓝灰' },
  ristretto = { name = 'Filter Ristretto', desc = '暖调意式浓缩' },
  classic = { name = 'Monokai Classic', desc = '经典复古' },
  sun = { name = 'Light Filter Sun', desc = '暖米纸浅色' },
  light = { name = 'Monokai Pro Light', desc = '纯净浅色' },
}

M.raw = {
  spectrum = {
    is_light = false,
    dark2 = '#131313',
    dark1 = '#191919',
    bg = '#222222',
    dimmed5 = '#363537',
    dimmed4 = '#525053',
    dimmed3 = '#69676c',
    dimmed2 = '#8b888f',
    dimmed1 = '#bab6c0',
    text = '#f7f1ff',
    red = '#fc618d',
    orange = '#fd9353',
    yellow = '#fce566',
    green = '#7bd88f',
    cyan = '#5ad4e6',
    purple = '#948ae3',
  },
  default = {
    is_light = false,
    dark2 = '#19181a',
    dark1 = '#221f22',
    bg = '#2d2a2e',
    dimmed5 = '#403e41',
    dimmed4 = '#5b595c',
    dimmed3 = '#727072',
    dimmed2 = '#939293',
    dimmed1 = '#c1c0c0',
    text = '#fcfcfa',
    red = '#ff6188',
    orange = '#fc9867',
    yellow = '#ffd866',
    green = '#a9dc76',
    cyan = '#78dce8',
    purple = '#ab9df2',
  },
  machine = {
    is_light = false,
    dark2 = '#161b1e',
    dark1 = '#1d2528',
    bg = '#273136',
    dimmed5 = '#3a4449',
    dimmed4 = '#545f62',
    dimmed3 = '#6b7678',
    dimmed2 = '#8b9798',
    dimmed1 = '#b8c4c3',
    text = '#f2fffc',
    red = '#ff6d7e',
    orange = '#ffb270',
    yellow = '#ffed72',
    green = '#a2e57b',
    cyan = '#7cd5f1',
    purple = '#baa0f8',
  },
  octagon = {
    is_light = false,
    dark2 = '#161821',
    dark1 = '#1e1f2b',
    bg = '#282a3a',
    dimmed5 = '#3a3d4b',
    dimmed4 = '#535763',
    dimmed3 = '#696d77',
    dimmed2 = '#888d94',
    dimmed1 = '#b2b9bd',
    text = '#eaf2f1',
    red = '#ff657a',
    orange = '#ff9b5e',
    yellow = '#ffd76d',
    green = '#bad761',
    cyan = '#9cd1bb',
    purple = '#c39ac9',
  },
  ristretto = {
    is_light = false,
    dark2 = '#191515',
    dark1 = '#211c1c',
    bg = '#2c2525',
    dimmed5 = '#403838',
    dimmed4 = '#5b5353',
    dimmed3 = '#72696a',
    dimmed2 = '#948a8b',
    dimmed1 = '#c3b7b8',
    text = '#fff1f3',
    red = '#fd6883',
    orange = '#f38d70',
    yellow = '#f9cc6c',
    green = '#adda78',
    cyan = '#85dacc',
    purple = '#a8a9eb',
  },
  classic = {
    is_light = false,
    dark2 = '#161613',
    dark1 = '#1d1e19',
    bg = '#272822',
    dimmed5 = '#3b3c35',
    dimmed4 = '#57584f',
    dimmed3 = '#75715e',
    dimmed2 = '#919288',
    dimmed1 = '#c0c1b5',
    text = '#fdfff1',
    red = '#f92672',
    orange = '#fd971f',
    yellow = '#e6db74',
    green = '#a6e22e',
    cyan = '#66d9ef',
    purple = '#ae81ff',
  },
  sun = {
    is_light = true,
    dark2 = '#e6dccf',
    dark1 = '#efe5d9',
    bg = '#f8efe7',
    dimmed5 = '#e5dbd0',
    dimmed4 = '#c6bbb0',
    dimmed3 = '#9f948a',
    dimmed2 = '#6d635c',
    dimmed1 = '#4c4246',
    text = '#2c232e',
    red = '#ce4770',
    orange = '#d4572b',
    yellow = '#b16803',
    green = '#218871',
    cyan = '#2473b6',
    purple = '#6851a2',
  },
  light = {
    is_light = true,
    dark2 = '#e6e4e6',
    dark1 = '#f0eef0',
    bg = '#fafafa',
    dimmed5 = '#e5e3e5',
    dimmed4 = '#c8c6c9',
    dimmed3 = '#a59fa0',
    dimmed2 = '#706b6e',
    dimmed1 = '#4d484b',
    text = '#29242a',
    red = '#e14775',
    orange = '#e16032',
    yellow = '#cc7a0a',
    green = '#269d69',
    cyan = '#1c8ca8',
    purple = '#7058be',
  },
}

--- Blend two hex colors linearly.
---@param fg string
---@param bg string
---@param alpha number
---@return string
function M.blend(fg, bg, alpha)
  local function rgb(hex)
    hex = hex:gsub('#', '')
    return tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16)
  end
  local fr, fg_c, fb = rgb(fg)
  local br, bg_c, bb = rgb(bg)
  local function mix(f, b) return math.floor(math.min(math.max(0, alpha * f + (1 - alpha) * b), 255) + 0.5) end
  return string.format('#%02x%02x%02x', mix(fr, br), mix(fg_c, bg_c), mix(fb, bb))
end

---@param filter? string
---@return table
function M.build(filter)
  local name = M.raw[filter] and filter or 'ristretto'
  local c = vim.deepcopy(M.raw[name])
  c.name = name
  c.accent = c.yellow
  c.surface = M.blend(c.dimmed5, c.bg, 0.55)
  c.bg_visual = M.blend(c.text, c.bg, c.is_light and 0.14 or 0.12)
  c.bg_cursorline = M.blend(c.text, c.bg, 0.05)
  c.bg_search = M.blend(c.yellow, c.bg, c.is_light and 0.28 or 0.24)
  c.bg_diff_add = M.blend(c.green, c.bg, c.is_light and 0.16 or 0.14)
  c.bg_diff_change = M.blend(c.orange, c.bg, c.is_light and 0.16 or 0.14)
  c.bg_diff_delete = M.blend(c.red, c.bg, c.is_light and 0.16 or 0.14)
  c.bg_diff_text = M.blend(c.cyan, c.bg, c.is_light and 0.24 or 0.22)
  c.bg_diag_error = M.blend(c.red, c.bg, 0.12)
  c.bg_diag_warn = M.blend(c.yellow, c.bg, 0.12)
  c.bg_diag_info = M.blend(c.cyan, c.bg, 0.12)
  c.bg_diag_hint = M.blend(c.purple, c.bg, 0.12)
  c.bg_diag_ok = M.blend(c.green, c.bg, 0.12)
  c.bg_lsp_ref = M.blend(c.text, c.bg, 0.12)
  return c
end

M.current = M.build('ristretto')

---@param filter string
---@return table
function M.set(filter)
  M.current = M.build(filter)
  return M.current
end

---@return table
function M.get() return M.current end

return M
