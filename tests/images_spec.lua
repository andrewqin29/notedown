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
    "![a](" .. PICTURE .. ") and $z^2$" }), {
    "heading 0-0 A title",
    "math 2-5 \\begin{gather*}\nx \\\\\ny\n\\end{gather*}",
    "chart 6-8 graph LR",
    "picture 9-9 " .. PICTURE,
    "math 9-9 z^2",
  })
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

t.test("a tikz block is a tikzpicture's commands, or its own environment", function()
  t.eq(found({ ">> tikz", "\\draw (0,0) -- (1,1);", "", "", "\\node {a};", "<<" }),
    { "chart 0-5 \\begin{tikzpicture}\n\\draw (0,0) -- (1,1);\n%\n\\node {a};\n\\end{tikzpicture}" })
  t.eq(found({ ">> tikz", "\\begin{tikzcd}", "A \\rar & B", "\\end{tikzcd}", "<<", ">> tikz", "", "<<" }),
    { "chart 0-4 \\begin{tikzcd}\nA \\rar & B\n\\end{tikzcd}" })
end)

t.test("a video block is a file, and how it plays", function()
  local buf = t.open({ ">> video loop auto mute", "", "/tmp/a b.mp4", "<<", ">> video", "/tmp/c.mp4", "<<", ">> video", "<<",
    ">> video", "https://example.com/d.mp4", "<<" })
  t.eq(vim.tbl_map(function(item)
    return { item.type, item.first, item.last, item.source.path, item.source.auto, item.source.loop,
      item.source.sound }
  end, find.items(buf)), {
    { "video", 0, 3, "/tmp/a b.mp4", true, true, false },
    { "video", 4, 6, "/tmp/c.mp4", false, false, true },
  })
end)

t.test("finds nothing in code, or in $$math$$", function()
  t.eq(found({ ">> python", "# no", "a = '$x$'", "<<", "`$x$`", "", "$$y$$", "", "```", "# no", "$x$", "```" }), {})
end)

t.test("the same image twice has two keys, and keeps them as the note changes", function()
  local buf = t.open({ "$x$", "", "$x$" })
  local before = vim.tbl_map(function(item) return item.key end, find.items(buf))
  t.ok(before[1] ~= before[2])
  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "new", "" })
  t.eq(vim.tbl_map(function(item) return item.key end, find.items(buf)), before)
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

t.test("an image shorter than its text hides the rest", function()
  t.eq(marks({ block = true }, { lines = { "a", "b", "c" }, width = 4, height = 1 }),
    { "0:0 hide at 8 <4>", "1:0 hide lines to 2", "0:0 overlay 2" })
end)

t.test("an image in a line of text: in it when one row tall, else below", function()
  local item = { type = "picture", col = 2, end_col = 3, caption = "cap" }
  t.eq(marks(item, { lines = { "a b c" }, width = 4, height = 1 }), { "0:2 hide inline <4>" })
  t.eq(marks(item, { lines = { "a b c" }, width = 4, height = 2 }),
    { "0:2 hide inline \u{f03e}  / 0 <4> / 0 <4> / 8 cap" })
end)

t.test("a heading isn't centered, and goes below lines that wrap", function()
  local item = { type = "heading" }
  t.eq(marks(item, { lines = { "# a" }, width = 4, height = 2 }), { "0:0 hide at 0 <4>", "0:0 / 0 <4>" })
  t.eq(marks(item, { lines = { "# a" }, width = 4, height = 2, wraps = true }), { "0:0 hide / 0 <4> / 0 <4>" })
end)

t.test("with the cursor on it: a picture below its line, others blank", function()
  t.eq(marks({ type = "picture", caption = "cap" }, { lines = { "a" }, width = 4, height = 2, hidden = true }),
    { "0:0 / 8 <4> / 8 <4> / 8 cap" })
  t.eq(marks({}, { lines = { "a" }, width = 4, height = 2, hidden = true }), { "0:0 / 0" })
  t.eq(marks({}, { lines = { "a", "b", "c" }, width = 4, height = 1, hidden = true }), {})
end)

t.test("a video is below its lines, in the same place with the cursor on it", function()
  local item = { type = "video", caption = "cap", block = true }
  local at = { lines = { "a", "b", "c" }, width = 4, height = 2 }
  t.eq(marks(item, at), { "2:0 / 8 <4> / 8 <4> / 8 cap", "0:0 hide", "0:0 overlay 2" })
  at.hidden = true
  t.eq(marks(item, at), { "2:0 / 8 <4> / 8 <4> / 8 cap" })
end)

t.test("in a callout, lines below have its bar", function()
  local note = { at = 0, kind = require("notedown.blocks").kinds.note }
  t.eq(marks({}, { lines = { "a" }, width = 4, height = 2, callouts = { note }, tinted = true }),
    { "0:0 hide at 8 <4>", "0:0 / ▋  6 <4> " .. vim.o.columns })
end)

t.test("sizes keep an image's shape", function()
  local cell = terminal.cell()
  local image = { width = 40 * cell.width, height = 10 * cell.height }
  t.eq({ store.size(image, 80, 20) }, { 40, 10 })
  t.eq({ store.size(image, 20, 20) }, { 20, 5 })
  t.eq({ store.size(image, 80, 5) }, { 20, 5 })
  image.height = 2 * cell.height
  t.eq({ store.size(image, 80, 20, true) }, { 22, 1 })
end)

t.test("inline math is one row tall, as wide as its canvas", function()
  local cell = terminal.cell()
  local image = { kind = "inline", width = 7 * cell.width, height = cell.height }
  t.eq({ store.size(image, 80, 20, true) }, { 7, 1 })
end)

t.test("math on a line that fits goes over its text, so the line wraps as typed", function()
  local item = { type = "math", first = 0, last = 0, col = 2, end_col = 9 }
  local at = { lines = { "a $x + y$ b" }, width = 4, height = 1, group = "G", columns = 80, callouts = {}, fits = true }
  local marks = layout.marks(item, at)
  t.eq({ #marks, marks[1][2], marks[1][3].virt_text_pos }, { 2, 2, "overlay" })
  t.eq({ marks[2][2], marks[2][3].end_col, marks[2][3].conceal }, { 6, 9, "" })
  at.fits = false
  marks = layout.marks(item, at)
  t.eq({ #marks, marks[1][3].virt_text_pos, marks[1][3].conceal }, { 1, "inline", "" })
end)

-- Run fn with a terminal that shows images; what's sent to it is in sent.
local function with_terminal(fn)
  local supported, write, sent = terminal.supported, terminal.write, {}
  terminal.supported = function() return true end
  terminal.write = function(data) sent[#sent + 1] = data end
  store.resend()
  local ok, err = pcall(fn, sent)
  terminal.supported, terminal.write = supported, write
  if not ok then error(err, 0) end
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
    local line = "![one](" .. PICTURE .. ")"
    local buf = t.open({ line, "", line, "" })
    t.eq({ count(sent, "a=t"), count(sent, "a=p") }, { 1, 1 })
    t.ok(#image_marks(buf) >= 4)
    t.cursor(1)
    t.cursor(4)
    t.eq({ count(sent, "a=t"), count(sent, "a=p") }, { 1, 1 }, "after moving over it")
    store.resend()
    t.cursor(5)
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
    t.eq({ store.sent(video, 20, 10), store.sent(video, 5, 5), count(sent, "a=t.*i=77"), count(sent, "a=p.*i=77") },
      { false, true, 1, 2 })
  end)
end)

t.test("a picture goes when its text does, or rendering is off", function()
  with_terminal(function()
    local buf = t.open({ "![one](" .. PICTURE .. ")", "" })
    t.ok(#image_marks(buf) > 0)
    vim.cmd("Notedown")
    t.settle()
    t.eq(#image_marks(buf), 0, "off")
    vim.cmd("Notedown")
    t.settle()
    t.ok(#image_marks(buf) > 0, "on")
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "text" })
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })
    t.settle()
    t.eq(#image_marks(buf), 0, "deleted")
  end)
end)

t.test("a picture far from the window isn't drawn until it's near", function()
  with_terminal(function(sent)
    local lines = {}
    for i = 1, 300 do lines[i] = "text" end
    lines[1] = "![one](" .. PICTURE .. ")"
    local buf = t.open(lines)
    t.eq({ count(sent, "a=t"), #image_marks(buf) }, { 0, 0 })
    vim.cmd("normal! gg")
    t.cursor(3)
    t.eq(count(sent, "a=t"), 1)
  end)
end)

t.test("images are left to notedown by snacks.nvim", function()
  t.open({ "text" })
  t.eq(vim.b.snacks_image_attached, true)
end)

t.test("a boxed title, its tags in either order", function()
  local function sources(first)
    local buf = t.open({ first, "Notes", "<<" })
    return vim.tbl_map(function(item) return { item.source.kind, item.source.text, item.source.boxed or false } end, find.items(buf))
  end
  t.eq(sources(">> title boxed"), { { "banner", "Notes", true } })
  t.eq(sources(">> boxed title"), { { "banner", "Notes", true } })
  t.eq(sources(">> Boxed  TITLE"), { { "banner", "Notes", true } })
  t.eq(sources(">> title"), { { "banner", "Notes", false } })
  t.eq(sources(">> boxed"), {})
  t.eq(sources(">> note boxed title"), {}, "a callout's own title")
end)

t.test("a subtitle is part of the title it's in, or on its own", function()
  local function source(lines)
    local items = find.items(t.open(lines))
    t.eq(#items, 1, "one image")
    return items[1].source, items[1].first, items[1].last
  end
  local title, first, last = source({ ">> title boxed", "Groups", ">> subtitle ", "Fall", "<<", "End", "<<" })
  t.eq({ first, last, title.boxed, title.text }, { 0, 6, true, "Groups\nFall\nEnd" })
  t.eq({ title.parts[1], title.parts[2].parts, title.parts[3] }, { "Groups", { "Fall" }, "End" })
  t.ok(title.scale > title.parts[2].scale and not title.parts[2].boxed, "smaller")
  t.ok(source({ ">> title", "A", "B", "<<" }).id ~= source({ ">> title", "A", ">> subtitle", "B", "<<", "<<" }).id, "told apart")
  t.eq(source({ ">> boxed subtitle", "Fall", "<<" }), source({ ">> subtitle boxed", "Fall", "<<" }))
  t.eq(source({ ">> note", ">> title", "A", ">> subtitle", "B", "<<", "<<", "<<" }).text, "A\nB", "in a callout")
  t.eq(source({ ">> title", "A", ">> python", "<<" }).text, "A\n>> python", "holds nothing else")
end)

t.test("a title is an image of its lines, larger than a heading, whole cells and centered", function()
  t.eq(found({ ">> title", "Ma 5a *Notes*", "", "on $G$", "<<", ">> title", "", "<<" }), { "math 0-4 Ma 5a Notes\non $G$" })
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

-- Run fn(size, finish) with a pretend convert.lua and terminal: size(n) makes the terminal's
-- text n pixels wide, and finish(name) ends making that image at the size it is.
local function zooming(fn)
  local convert = require("notedown.images.convert")
  local png, cell, resized, write, swapped = convert.png, terminal.cell, terminal.resized, terminal.write, store.swapped
  local width, waiting = 10, {}
  terminal.cell = function() return { width = width, height = 2 * width, scale = 1 } end
  terminal.resized, terminal.write = function() end, function() end
  local run = tostring(vim.uv.hrtime())
  convert.png = function(source)
    local key = run .. source.text .. width
    return PICTURE, key, function(done) waiting[source.text .. width] = done end, run .. source.text
  end
  local swaps = 0
  store.swapped = function() swaps = swaps + 1 end
  local ok, err = pcall(fn, function(n)
    local before = terminal.cell()
    terminal.resized = function() width = n end
    t.eq(store.resized(), before.width ~= n)
  end, function(name) waiting[name](true) end, function() return swaps, vim.tbl_count(waiting) end)
  convert.png, terminal.cell, terminal.resized, terminal.write, store.swapped = png, cell, resized, write, swapped
  store.hold(false)
  if not ok then error(err, 0) end
end

t.test("zooming, images of the size before stand in until all of the new ones are made", function()
  zooming(function(size, finish, counts)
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
    t.eq((counts()), 0)
    finish("b20")
    t.eq((counts()), 1, "swapped once")
    t.ok(get("a") ~= a and get("b") ~= b and not select(2, get("a")))
    size(10)
    t.ok(get("a") == a and not select(2, get("a")), "back at once")
  end)
end)

t.test("while the size is changing none are made, but for what has no other", function()
  zooming(function(size, finish, counts)
    local function get(name) return store.get({ kind = "latex", text = name }, 80) end
    get("a")
    finish("a10")
    local a = get("a")
    store.hold(true)
    size(12)
    t.eq({ get("a") }, { a, true })
    size(14)
    t.eq({ get("a") }, { a, true })
    t.eq(select(2, counts()), 1)
    t.eq(get("new").state, "making")
    store.hold(false)
    get("a")
    finish("a14")
    t.ok(get("a") ~= a)
  end)
end)

t.test("a formula is typeset once for any size, and one that's wrong tried once", function()
  if vim.fn.executable("pdflatex") == 0 then return end
  local convert, cache = require("notedown.images.convert"), require("notedown.images.cache")
  local dir, cell, system = cache.DIR, terminal.cell, vim.system
  cache.DIR = vim.fn.tempname()
  local width, ran = 10, 0
  terminal.cell = function() return { width = width, height = 2 * width, scale = 1 } end
  vim.system = function(command, ...)
    if command[1] == "pdflatex" then ran = ran + 1 end
    return system(command, ...)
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
  local ok, err = pcall(function()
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
  cache.DIR, terminal.cell, vim.system = dir, cell, system
  if not ok then error(err, 0) end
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

t.test("pictures: names with + and spaces, and no math from their captions", function()
  t.eq(sources({ "![a](c++.png)", "", "![b $x$](my pic.png)", "", "`![c](a b.png)`" }), { "picture c++.png", "picture my pic.png" })
end)

t.test("a picture that couldn't be downloaded is tried again, after a while", function()
  local store = require("notedown.images.store")
  local source = { kind = "picture", path = "http://127.0.0.1:9/none.png" }
  local image = store.get(source, 80, function() end)
  while image.state == "making" do t.wait(20) end
  t.eq({ image.state, store.retry(), store.get(source, 80) == image }, { "failed", false, true })
  local after = store.RETRY
  store.RETRY = 0
  t.eq({ store.retry(), image.dropped, store.get(source, 80) == image }, { true, true, false })
  store.RETRY = after
end)
