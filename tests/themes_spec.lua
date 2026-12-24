-- Themes (themes.lua), and the colors notes get from them (highlights.lua).
local t = require("tests.t")
local highlights = require("notedown.highlights")
local themes = require("notedown.themes")
local config = require("notedown.config")

local function by_id(id)
  for _, entry in ipairs(themes.list()) do
    if entry.id == id then return entry end
  end
end

local function saved()
  local ok, lines = pcall(vim.fn.readfile, config.file())
  return ok and config.read(table.concat(lines, "\n")).theme or nil
end

-- How far apart two colors are: 1 to 21, by WCAG.
local function contrast(a, b)
  local function light(color)
    local sum = 0
    for shift, share in pairs({ [16] = 0.2126, [8] = 0.7152, [0] = 0.0722 }) do
      local c = bit.band(bit.rshift(color, shift), 0xff) / 255
      sum = sum + share * (c <= 0.03928 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4)
    end
    return sum
  end
  local x, y = light(a), light(b)
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05)
end

-- fn(), with no theme on after it.
local function with_default(fn)
  local ok, err = pcall(fn)
  themes.set("default")
  if not ok then error(err, 0) end
end

t.test("every theme can be read: text, headings, links and callouts on its page", function()
  for _, entry in ipairs(themes.list()) do
    if entry.theme then
      local c = highlights.fill(entry.theme)
      for _, name in ipairs({ "fg", "title", "strong", "link", "note", "tip", "important", "warning", "caution" }) do
        t.ok(contrast(c[name], c.bg) >= 4, entry.id .. " " .. name)
      end
      for i = 1, 6 do t.ok(contrast(c.headings[i], c.bg) >= 4, entry.id .. " heading " .. i) end
      t.ok(contrast(c.dim, c.bg) >= 3, entry.id .. " dim")
    end
  end
end)

t.test("two colors are enough: the rest follow", function()
  local c = highlights.fill({ bg = "#000000", fg = "#808080", headings = { "#ff0000" } })
  t.eq({ c.strong, c.link, c.headings[1], c.headings[6], c.dim }, { 0x808080, 0x808080, 0xff0000, 0xff0000, 0x404040 })
end)

t.test("a theme is on in notes' windows only, and off again", function()
  with_default(function()
    t.open({ "# A", "text" })
    local note = vim.api.nvim_get_current_win()
    vim.cmd("vnew")
    local other = vim.api.nvim_get_current_win()
    local before = vim.api.nvim_get_hl(0, { name = "Normal" })
    t.ok(themes.set("Winter"))
    t.eq({ vim.api.nvim_get_hl_ns({ winid = note }) == highlights.NS, vim.api.nvim_get_hl_ns({ winid = other }) == highlights.NS },
      { true, false })
    t.eq(vim.api.nvim_get_hl(0, { name = "Normal" }), before, "nvim's own")
    t.eq({ highlights.get("NotedownH2").fg, highlights.get("NotedownMath").fg }, { 0xd0d0d0, 0xffffff })
    -- A note opened there gets it, and what isn't one loses it.
    t.open({ "b" }, "b")
    t.eq(vim.api.nvim_get_hl_ns({ winid = 0 }), highlights.NS)
    vim.cmd("enew")
    t.ok(vim.api.nvim_get_hl_ns({ winid = 0 }) ~= highlights.NS, "not a note")
    themes.set("default")
    t.ok(vim.api.nvim_get_hl_ns({ winid = note }) ~= highlights.NS, "off")
  end)
end)

t.test(":theme lists them: moving shows one, Esc goes back, Enter keeps", function()
  with_default(function()
    themes.set("default")
    t.open({ "text" })
    t.keys(":theme<CR>")
    t.eq(vim.bo.filetype, "notedown_themes")
    t.keys("jj")
    t.eq({ themes.current, saved() }, { "spring", "default" })
    t.keys("<Esc>")
    t.eq({ themes.current, vim.bo.filetype }, { "default", "notedown" })
    t.keys(":theme<CR>")
    t.keys("j")
    t.keys("<CR>")
    t.eq({ themes.current, saved(), vim.bo.filetype }, { "winter", "winter", "notedown" })
    t.keys(":theme nord<CR>")
    t.eq({ themes.current, saved() }, { "nord", "nord" })
    t.keys(":themes winter<CR>")
    t.eq(themes.current, "winter", ":themes is the same")
    t.keys(":themes<CR>")
    t.eq(vim.bo.filetype, "notedown_themes")
    t.keys("<Esc>")
  end)
end)

t.test("the one kept is on again, and one that's gone isn't", function()
  with_default(function()
    themes.set("default")
    config.values.theme = "gone"
    themes.setup()
    t.eq(themes.current, "default")
    config.values.theme = "sepia"
    themes.setup()
    t.eq(themes.current, "sepia")
  end)
end)

t.test("one of your own, and what's wrong with one that can't be used", function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir .. "/lua/notedown/themes", "p")
  local function file(name, text) vim.fn.writefile({ text }, dir .. "/lua/notedown/themes/" .. name .. ".lua") end
  file("mine", 'return { name = "Mine", bg = "#000000", fg = "#ffffff" }')
  file("bad", 'return { bg = "#000000", fg = "white" }')
  file("empty", "return {}")
  local notify, said = vim.notify, {}
  vim.notify = function(text) said[#said + 1] = text end
  vim.opt.rtp:append(dir)
  local mine, bad = by_id("mine"), by_id("bad")
  vim.opt.rtp:remove(dir)
  vim.notify = notify
  t.eq({ mine.name, bad }, { "Mine" })
  table.sort(said)
  t.ok(said[1]:find('bad: fg isn\'t a color like "#1a2b3c"', 1, true), said[1])
  t.ok(said[#said]:find("empty: it has no bg", 1, true), said[#said])
end)

t.test("a drawing made for a dark page is turned around on a light one, and no other is", function()
  local convert = require("notedown.images.convert")
  with_default(function()
    themes.set("winter")
    t.eq(convert.turned("\\node[fill=darkgray] {a};"), "")
    themes.set("print")
    for _, drawing in ipairs({ "\\node[fill=darkgray] {a};", "\\node[right, white] {a};", "\\draw[double=black] (0,0) -- (1,1);" }) do
      local colors = convert.turned(drawing)
      t.ok(colors:find("{white}{HTML}{000000}", 1, true), drawing)
      t.ok(colors:find("{black}{HTML}{FFFFFF}", 1, true), drawing)
      t.ok(colors:find("{darkgray}{HTML}{BFBFBF}", 1, true), drawing)
    end
    for _, drawing in ipairs({ "\\node[fill=white] {a};", "\\fill[black] (0,0) circle (1);", "\\node[fill=lightgray] {a};",
      "\\node[fill=blue, text=white] {a};", "\\draw[darkgray] (0,0) -- (1,1);" }) do
      t.eq(convert.turned(drawing), "", drawing)
    end
  end)
end)

t.test("colors changes a theme's, and only in notes", function()
  local function fg(name) return ("#%06x"):format(highlights.get(name).fg) end
  local function colors(value)
    config.values.colors = value
    themes.apply()
  end
  with_default(function()
    local own, bullet = highlights.colorscheme("NotedownFootnoteRef").fg, highlights.get("NotedownBullet")
    local normal = vim.api.nvim_get_hl(0, { name = "Normal" })
    vim.cmd("new")
    local other = vim.api.nvim_get_current_win()
    vim.cmd("wincmd p")
    t.open({ "# A", "[a](b)" })
    local win = vim.api.nvim_get_current_win()
    local function used(w) return vim.api.nvim_get_hl_ns({ winid = w }) == highlights.NS end

    -- On the colorscheme.
    colors({ link = "#123456", headings = { [3] = "#654321" } })
    t.eq({ fg("NotedownFootnoteRef"), fg("NotedownH3"), used(win), used(other) }, { "#123456", "#654321", true, false })
    t.eq(highlights.get("NotedownBullet"), bullet, "the others stay")
    t.eq({ highlights.colorscheme("NotedownFootnoteRef").fg, vim.api.nvim_get_hl(0, { name = "Normal" }) }, { own, normal }, "outside of notes")
    vim.cmd("colorscheme habamax")
    t.eq({ fg("NotedownFootnoteRef"), used(win) }, { "#123456", true })
    vim.cmd("colorscheme default")
    colors({ bg = "#202020" })
    t.eq({ highlights.page(), highlights.get("Normal").bg }, { 0x202020, 0x202020 })
    colors({})
    t.eq({ highlights.get("NotedownFootnoteRef").fg, used(win) }, { own, false })

    -- On a theme, which follows them.
    config.values.theme = "winter"
    colors({ headings = { "#ff0000" }, note = "#00ff00" })
    t.eq({ fg("NotedownH1"), fg("NotedownH2"), fg("NotedownNote"), used(win) }, { "#ff0000", "#d0d0d0", "#00ff00", true })
    t.eq(highlights.with(by_id("print").theme, function() return fg("NotedownH1") end), "#000000", "not in a printed page")
    t.eq(fg("NotedownH1"), "#ff0000")
    config.values.theme, config.values.colors = nil, nil
    themes.apply()
  end)
  t.eq({ themes.check({ linc = "#123456" }), themes.check({ link = "red" }), themes.check({ link = "#123456" }) },
    { "there's no color linc", 'link isn\'t a color like "#1a2b3c"' })
end)
