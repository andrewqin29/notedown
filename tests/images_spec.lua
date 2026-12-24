-- Images (images/): which are found in a note, where each goes, and what's
-- sent to the terminal, with a pretend one. How they look can't be checked
-- here: tests/manual/images.nd.
local t = require("tests.t")
local find = require("notedown.images.find")
local layout = require("notedown.images.layout")
local store = require("notedown.images.store")
local terminal = require("notedown.images.terminal")

local PICTURE = t.root .. "/tests/manual/picture.png"

local function found(lines)
  local buf = t.open(lines)
  return vim.tbl_map(function(item)
    return ("%s %d-%d %s"):format(item.type, item.first, item.last, item.source.text or item.source.path)
  end, find.items(buf))
end

t.test("finds headings, blocks, pictures and inline math", function()
  t.eq(found({ "# A *title*", "### small", ">> latex", "x", "y", "<<", ">> mermaid", "graph LR", "<<",
    ">> image", PICTURE, "<<", "![a](" .. PICTURE .. ") and $z^2$" }), {
    "heading 0-0 A title",
    "math 2-5 \\begin{gather*}\nx \\\\\ny\n\\end{gather*}",
    "chart 6-8 graph LR",
    "picture 9-11 " .. PICTURE,
    "math 12-12 z^2",
  })
end)

t.test("a picture's caption is in quotes after the tag, with a size and a side or without", function()
  local function read(title)
    local item = find.items(t.open({ "- a", "  >> image " .. title, "", "  " .. PICTURE, "  <<", ">> image", "<<" }))[1]
    return { item.caption or false, item.share or false, item.align, item.source.path == PICTURE }
  end
  t.eq(read('40 left "This is $x$ and *more*"'), { "This is $x$ and *more*", 0.4, "left", true })
  t.eq(read('"The right 50, \'so\' "called""'), { "The right 50, 'so' \"called\"", false, "center", true })
  t.eq(read('""'), { false, false, "center", true })
  t.eq(read('right "not clo'), { false, false, "right", true })
end)

t.test("a video takes the same, and what a caption says isn't a word for it", function()
  local item = find.items(t.open({ '>> video loop 60 right "auto $x$"', "a.mp4", "<<" }))[1]
  t.eq({ item.caption, item.share, item.align }, { "auto $x$", 0.6, "right" })
  t.eq({ item.source.loop, item.source.auto, item.source.sound, item.source.large }, { true, false, true, true })
end)

t.test("lines from a \\begin to its \\end are one formula, a display is typeset as it is", function()
  t.eq(found({ ">> latex", "\\begin{align*}", "x", "\\end{align*}", "<<", ">> latex", "", "<<" }),
    { "math 0-4 \\begin{align*}\nx\n\\end{align*}" })
  t.eq(found({ ">> latex", "\\begin{aligned}", "x &= y \\\\", "z", "\\end{aligned}", "<<" }),
    { "math 0-5 \\begin{gather*}\n\\begin{aligned}\nx &= y \\\\\nz\n\\end{aligned}\n\\end{gather*}" })
  t.eq(found({ ">> latex", "f = \\begin{cases}", "\\begin{array}{l} a \\end{array} \\\\", "b", "\\end{cases}", "y", "<<" }),
    { "math 0-6 \\begin{gather*}\nf = \\begin{cases}\n\\begin{array}{l} a \\end{array} \\\\\nb\n\\end{cases} \\\\\ny\n\\end{gather*}" })
end)

t.test("math in text is typeset for the line, alone on one as a formula", function()
  t.eq(found({ "a $x$ b", "", "$x$", "", "$5 or $6", "", "## Heading $x$", "", "### Small $x$" }),
    { "math 0-0 x", "math 2-2 \\[x\\]", "heading 6-6 Heading $x$", "math 8-8 x" })
end)

-- An item's marks, one line each: images as <width>, spaces as their number.
local function marks(item, at)
  item = vim.tbl_extend("keep", item, { type = "math", first = 0, last = #at.lines - 1, col = 0,
    end_col = #at.lines[#at.lines] })
  at = vim.tbl_extend("keep", at, { group = "G", columns = 20, wraps = false, callouts = {}, hidden = false })
  local function text(chunks)
    return table.concat(vim.tbl_map(function(chunk)
      if chunk[1]:find("\u{10EEEE}", 1, true) then return "<" .. vim.fn.strchars(chunk[1]) / 3 .. ">" end
      return chunk[1]:match("^ *$") and tostring(#chunk[1]) or chunk[1]
    end, chunks), " ")
  end
  return vim.tbl_map(function(mark)
    local opts = mark[3]
    local out = { mark[1] .. ":" .. mark[2] }
    if opts.conceal then out[#out + 1] = "hide" end
    if opts.conceal_lines then out[#out + 1] = "hide lines to " .. opts.end_row end
    if opts.virt_text then
      out[#out + 1] = (opts.virt_text_win_col and "at " .. opts.virt_text_win_col or opts.virt_text_pos)
        .. " " .. text(opts.virt_text)
    end
    for _, line in ipairs(opts.virt_lines or {}) do out[#out + 1] = "/ " .. text(line) end
    return table.concat(out, " ")
  end, layout.marks(item, at))
end

t.test("an image over its lines, centered, with more below", function()
  t.eq(marks({}, { lines = { "a", "b" }, width = 4, height = 3 }), { "0:0 hide at 8 <4>", "1:0 at 8 <4>", "1:0 / 8 <4>" })
end)

t.test("an image in a line of text: in it when one row tall, else below", function()
  local item = { col = 2, end_col = 3 }
  t.eq(marks(item, { lines = { "a b c" }, width = 4, height = 1 }), { "0:2 hide inline <4>" })
  t.eq(marks(item, { lines = { "a b c" }, width = 4, height = 2 }),
    { "0:2 hide inline \u{f0a9a}  / 0 <4> / 0 <4>" })
end)

t.test("with the cursor on it: a picture below its line, others blank", function()
  t.eq(marks({ type = "picture", caption = "cap" }, { lines = { "a" }, width = 4, height = 2, hidden = true }),
    { "0:0 / 8 <4> / 8 <4> / 8 cap" })
  t.eq(marks({ type = "picture", caption = "cap" }, { lines = { "a", "b" }, width = 4, height = 1 })[3], "0:0 / 8 cap",
    "the caption shows below a small one too")
  t.eq(marks({}, { lines = { "a" }, width = 4, height = 2, hidden = true }), { "0:0 / 0" })
  t.eq(marks({}, { lines = { "a", "b", "c" }, width = 4, height = 1, hidden = true }), {})
end)

t.test("sizes keep an image's shape", function()
  local cell = terminal.cell()
  local image = { width = 40 * cell.width, height = 10 * cell.height }
  t.eq({ store.size(image, 80, 20) }, { 40, 10 })
  t.eq({ store.size(image, 20, 20) }, { 20, 5 })
  t.eq({ store.size(image, 80, 5) }, { 20, 5 })
  image.height = 2 * cell.height
  t.eq({ store.size(image, 80, 20, true) }, { 22, 1 })
  image.height = 10 * cell.height
  t.eq({ store.size(image, 80, 30, false, true) }, { 80, 20 }, "enlarged")
  t.eq({ store.size(image, 80, 10, false, true) }, { 40, 10 }, "to the height")
end)

t.test("a picture and its caption are on the left, on the right or in the center", function()
  local function placed(title, lines)
    local item = find.items(t.open(lines or { ">> image " .. title .. ' "cap"', "a.png", "<<" }))[1]
    return marks(item, { lines = { "a" }, width = 4, height = 2, hidden = true })
  end
  t.eq(placed(""), { "2:0 / 8 <4> / 8 <4> / 8 cap" })
  t.eq(placed("50 center"), placed(""))
  t.eq(placed("left 50"), { "2:0 / 0 <4> / 0 <4> / 0 cap" })
  t.eq(placed("50 right"), { "2:0 / 16 <4> / 16 <4> / 17 cap" })
  t.eq(placed("", { "- a", "  >> image left", "  a.png", "  <<" }), { "3:0 / 4 <4> / 4 <4>" }, "under the item's text")
end)

t.test("a number after >> image is its share of the width, from 1 to 100", function()
  for title, share in pairs({ ["50"] = 0.5, ["5%"] = 0.05, ["100"] = 1, [""] = false, ["0"] = false, ["101"] = false, big = false }) do
    t.eq(find.items(t.open({ ">> image " .. title, "a.png", "<<" }))[1].share or false, share, title)
  end
end)

-- Run fn with a terminal that shows images; what's sent to it is in sent.
local function with_terminal(fn)
  local sent = {}
  store.resend()
  t.with({
    { terminal, "supported", function() return true end },
    { terminal, "write", function(data) sent[#sent + 1] = data end },
  }, fn, sent)
end

local function image_marks(buf)
  local ns = vim.api.nvim_get_namespaces()["notedown.images"]
  return vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
end

local function count(sent, pattern)
  return #vim.tbl_filter(function(data) return data:find(pattern) ~= nil end, sent)
end

t.test("a picture is sent and placed once, however often it's shown", function()
  with_terminal(function(sent)
    local buf = t.open({ ">> image", PICTURE, "<<", "", '>> image "one"', PICTURE, "<<", "" })
    t.eq({ count(sent, "a=t"), count(sent, "a=p") }, { 1, 1 })
    t.ok(#image_marks(buf) >= 4)
    t.cursor(1)
    t.cursor(4)
    t.cursor(7)
    t.eq({ count(sent, "a=t"), count(sent, "a=p") }, { 1, 1 }, "after moving over it")
    store.resend()
    t.cursor(8)
    t.eq(count(sent, "a=t"), 2, "after the terminal lost it")
  end)
end)

t.test("each size of an image has its own number, by which the terminal tells them apart", function()
  with_terminal(function(sent)
    local image = store.get({ kind = "picture", path = PICTURE }, 80)
    local big, small = store.show(image, 20, 10), store.show(image, 1, 1)
    t.ok(vim.api.nvim_get_hl(0, { name = big }).fg ~= vim.api.nvim_get_hl(0, { name = small }).fg, "told apart")
    t.eq({ store.show(image, 20, 10), count(sent, "a=t") }, { big, 2 }, "each sent once")
    t.eq({ store.sent(image, 20, 10), store.sent(image, 3, 3) }, { true, false })
    -- The one shown longest ago goes when there are too many.
    local limit = store.LIMIT
    store.LIMIT = image.bytes * 2
    store.show(image, 5, 5)
    store.LIMIT = limit
    t.eq({ store.sent(image, 1, 1), store.sent(image, 20, 10), store.sent(image, 5, 5) }, { false, true, true })
    -- A video's frames go to one number, whatever its size.
    local video = { state = "ready", id = 77, ids = {}, file = PICTURE, bytes = 4 }
    t.eq({ store.show(video, 20, 10), store.show(video, 5, 5) }, { "NotedownImage_77", "NotedownImage_77" })
    t.eq({ store.sent(video, 20, 10), store.sent(video, 5, 5), count(sent, "a=t.*i=77%f[%D]"), count(sent, "a=p.*i=77%f[%D]") },
      { false, true, 1, 2 })
  end)
end)

t.test("a picture goes when its text does, or rendering is off", function()
  with_terminal(function()
    local buf = t.open({ ">> image", PICTURE, "<<", "" })
    t.ok(#image_marks(buf) > 0)
    vim.cmd("Notedown")
    t.settle()
    t.eq(#image_marks(buf), 0, "off")
    vim.cmd("Notedown")
    t.settle()
    t.ok(#image_marks(buf) > 0, "on")
    vim.api.nvim_buf_set_lines(buf, 0, 3, false, { "text" })
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })
    t.settle()
    t.eq(#image_marks(buf), 0, "deleted")
  end)
end)

t.test("a picture far from the window isn't drawn until it's near", function()
  with_terminal(function(sent)
    local lines = {}
    for i = 1, 300 do lines[i] = "text" end
    lines[1], lines[2], lines[3] = ">> image", PICTURE, "<<"
    local buf = t.open(lines)
    t.eq({ count(sent, "a=t"), #image_marks(buf) }, { 0, 0 })
    vim.cmd("normal! gg")
    t.cursor(4)
    t.eq(count(sent, "a=t"), 1)
  end)
end)

t.test("a title is an image of its lines, larger than a heading, whole cells and centered", function()
  t.eq(found({ ">> title", "Ma 5a *Notes*", "", "on $G$", "<<", ">> title", "", "<<" }), { "math 0-4 Ma 5a Notes\non $G$" })
  if vim.fn.executable("magick") == 0 then return end
  local convert, cache = require("notedown.images.convert"), require("notedown.images.cache")
  local cell, dir = terminal.cell(), cache.DIR
  cache.DIR = vim.fn.tempname()
  local function height(lines)
    local source = find.items(t.open(lines))[1].source
    local path, _, make = convert.png(source, 80)
    local done
    make(function(ok) done = ok and "made" or "failed" end)
    for _ = 1, 100 do
      if done then break end
      t.wait(50)
    end
    t.eq(done, "made")
    local file = assert(io.open(path, "rb"))
    local data = file:read(24)
    file:close()
    return data:byte(23) * 256 + data:byte(24)
  end
  local one, two = height({ ">> title", "Notes", "<<" }), height({ ">> title", "Notes", "on $G$", "<<" })
  local boxed = height({ ">> title boxed", "Notes", "<<" })
  t.ok(boxed > one, "taller in a box")
  local subtitle = height({ ">> subtitle", "Fall", "<<" })
  local both = height({ ">> title", "Notes", ">> subtitle", "Fall", "<<", "<<" })
  t.ok(subtitle < one and both > one and both < height({ ">> title", "Notes", "Fall", "<<" }), "a subtitle is smaller")
  local heading = height({ "# Notes" })
  cache.DIR = dir
  t.ok(one > heading and two > one, vim.inspect({ heading, one, two }))
  t.eq(one, math.floor(math.floor(one / cell.height + 0.5) * cell.height))
end)

-- Run fn(size, finish, swaps) with a pretend convert.lua and terminal: size(n) makes the terminal's
-- text n pixels wide, and finish(name) ends making that image at the size it is.
local function zooming(fn)
  local convert = require("notedown.images.convert")
  local width, waiting, swaps = 10, {}, 0
  local run = tostring(vim.uv.hrtime())
  local function png(source)
    local key = run .. source.text .. width
    return PICTURE, key, function(done) waiting[source.text .. width] = done end, run .. source.text
  end
  t.with({
    { convert, "png", png },
    { terminal, "cell", function() return { width = width, height = 2 * width, scale = 1 } end },
    { terminal, "resized", function() end },
    { terminal, "write", function() end },
    { store, "swapped", function() swaps = swaps + 1 end },
  }, fn, function(n)
    local before = width
    terminal.resized = function() width = n end
    t.eq(store.resized(), before ~= n)
  end, function(name) waiting[name](true) end, function() return swaps end)
end

t.test("zooming, images of the size before stand in until all of the new ones are made", function()
  zooming(function(size, finish, swaps)
    local function get(name) return store.get({ kind = "latex", text = name }, 80) end
    get("a")
    get("b")
    finish("a10")
    finish("b10")
    local a, b = get("a"), get("b")
    local columns = { store.size(a, 500, 500) }
    size(20)
    t.eq({ get("a") }, { a, true })
    t.eq({ get("b") }, { b, true })
    t.eq({ store.size(a, 500, 500) }, columns, "as many cells as before")
    finish("a20")
    t.eq({ get("a") }, { a, true }, "b isn't made yet")
    t.eq(swaps(), 0)
    finish("b20")
    t.eq(swaps(), 1, "swapped once")
    t.ok(get("a") ~= a and get("b") ~= b and not select(2, get("a")))
    size(10)
    t.ok(get("a") == a and not select(2, get("a")), "back at once")
  end)
end)

t.test("headings use the terminal's font if it's installed", function()
  local font = require("notedown.images.font")
  local dir, installed = vim.fn.tempname(), { ["Fira Code"] = true, monospace = true }
  vim.fn.mkdir(dir, "p")
  local function system(command)
    local name, style = command[#command]:match("^(.-):(%w+):")
    local family = installed[name] and name or "Sans"
    return { wait = function() return { code = 0, stdout = family .. "\n/" .. family .. "-" .. style } end }
  end
  local env = {}
  for name, value in pairs({ TERM = "xterm-kitty", TERM_PROGRAM = "", GHOSTTY_BIN_DIR = "", KITTY_CONFIG_DIRECTORY = dir }) do
    env[name] = vim.env[name] or false
    vim.env[name] = value ~= "" and value or nil
  end
  local ok, problem = pcall(t.with, { { vim, "system", system } }, function()
    for line, family in pairs({
      ["font_family Fira Code"] = "Fira Code",
      ['font_family family="Fira Code" wght=400'] = "Fira Code",
      ["font_family Not Installed"] = "monospace",
      ["font_family auto"] = "monospace",
    }) do
      vim.fn.writefile({ line }, dir .. "/kitty.conf")
      package.loaded["notedown.images.font"] = nil
      t.eq(require("notedown.images.font").get().family, family, line)
    end
  end)
  package.loaded["notedown.images.font"] = font
  for name, value in pairs(env) do vim.env[name] = value or nil end
  assert(ok, problem)
end)

t.test("a formula is typeset once for any size, and one that's wrong tried once", function()
  if vim.fn.executable("pdflatex") == 0 then return end
  local convert, cache = require("notedown.images.convert"), require("notedown.images.cache")
  local run, width, ran = vim.system, 10, 0
  local function system(command, ...)
    if command[1] == "pdflatex" then ran = ran + 1 end
    return run(command, ...)
  end
  local function made(text, most)
    local path, _, make = convert.png({ kind = "latex", text = text }, 80, most)
    local done
    make(function(ok, problem) done = { ok, problem } end)
    for _ = 1, 100 do
      if done then break end
      t.wait(50)
    end
    local data = done[1] and vim.fn.readblob(path, 0, 24)
    return done[1], data and { data:byte(19) * 256 + data:byte(20), data:byte(23) * 256 + data:byte(24) } or done[2]
  end
  t.with({
    { cache, "DIR", vim.fn.tempname() },
    { terminal, "cell", function() return { width = width, height = 2 * width, scale = 1 } end },
    { vim, "system", system },
  }, function()
    local _, small = made("\\[x^2 + y^2\\]")
    width = 13
    local _, large = made("\\[x^2 + y^2\\]")
    t.eq({ small[1] % 10, small[2] % 20, large[1] % 13, large[2] % 26 }, { 0, 0, 0, 0 }, "whole cells")
    local _, narrow = made("\\[x^2 + y^2\\]", { 2, 5 })
    t.eq(narrow[1], 26, "within the room there is")
    t.eq(ran, 1)
    local _, why = made("\\[\\nope\\]")
    width = 10
    t.eq({ made("\\[\\nope\\]") }, { false, why })
    t.eq(ran, 2)
  end)
end)

-- What find.lua finds in lines, as "kind text".
local function sources(lines)
  return vim.tbl_map(function(item) return item.source.kind .. " " .. (item.source.text or vim.fs.basename(item.source.path)) end,
    require("notedown.images.find").items(t.scratch(lines)))
end

t.test("prices aren't math, and don't stop the math after them", function()
  t.eq(sources({ "It costs $5-$10 for US$ 5." }), {})
  t.eq(sources({ "It's $5 and $x^2$ here, 5$ or `$a$`." }), { "inline x^2" })
  t.eq(sources({ "a $x", "= y$ b" }), { "latex \\[x\n= y\\]" })
end)

t.test("latex: comments, line breaks and displays among formulas", function()
  local function tex(lines) return sources(vim.iter({ ">> latex", lines, "<<" }):flatten():totable())[1] end
  local plain = "latex \\begin{gather*}\na = 5\\% \\\\\nc = d\n\\end{gather*}"
  t.eq(tex({ "a = 5\\% % half", "% only this", "c = d" }), plain)
  t.eq(tex({ "a = 5\\% \\\\", "c = d \\\\" }), plain)
  t.eq(tex({ "x", "\\begin{align*}", "a &= b", "\\end{align*}", "y" }), "latex \\begin{gather*}\nx\n\\end{gather*}\n"
    .. "\\begin{align*}\na &= b\n\\end{align*}\n\\begin{gather*}\ny\n\\end{gather*}")
end)

t.test("a video's caption starts with its icon, and is its file's name without one", function()
  if vim.fn.executable("ffmpeg") == 0 then return end
  with_terminal(function()
    local function shown(title)
      local buf = t.open({ "", ">> video " .. title, t.root .. "/tests/manual/clip.mp4", "<<" })
      vim.wait(5000, function() return #image_marks(buf) > 0 end)
      for _, mark in ipairs(image_marks(buf)) do
        local lines = mark[4].virt_lines
        if lines then
          return vim.trim(table.concat(vim.tbl_map(function(chunk) return chunk[1] end, lines[#lines])))
        end
      end
    end
    t.eq(shown(""), "\u{f04b} clip.mp4")
    t.eq(shown('"A *bold* turn"'), "\u{f04b} A bold turn")
  end)
end)
