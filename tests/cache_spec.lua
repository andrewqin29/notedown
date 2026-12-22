-- The image cache's size (images/cache.lua), in a folder of its own.
local t = require("tests.t")
local cache = require("notedown.images.cache")
local store = require("notedown.images.store")
local terminal = require("notedown.images.terminal")

local KB = 1024

-- Run fn with an empty cache of that many KB; add(name, KB, seconds ago) puts a
-- file in it, and names lists what's there.
local function with_cache(limit, fn)
  local dir, max = cache.DIR, cache.LIMIT
  cache.DIR, cache.LIMIT = vim.fn.tempname(), limit * KB
  vim.fn.mkdir(cache.DIR, "p")
  local function add(name, size, ago)
    local path = cache.DIR .. "/" .. name
    local file = assert(io.open(path, "wb"))
    file:write(("x"):rep(size * KB))
    file:close()
    vim.uv.fs_utime(path, os.time() - ago, os.time() - ago)
    return path
  end
  local function names()
    local list = {}
    for name in vim.fs.dir(cache.DIR) do list[#list + 1] = name end
    table.sort(list)
    return list
  end
  local ok, err = pcall(fn, add, names)
  cache.DIR, cache.LIMIT = dir, max
  if not ok then error(err, 0) end
end

t.test("the images shown longest ago go, until the rest fit", function()
  with_cache(100, function(add, names)
    add("latex-a1.png", 40, 30)
    add("latex-b2.png", 40, 400)
    add("heading-c3.png", 40, 20)
    add("tikz-d4.png", 40, 300)
    cache.clean()
    t.eq(names(), { "heading-c3.png", "latex-a1.png" })
    cache.clean()
    t.eq(#names(), 2)
  end)
end)

t.test("one shown again is kept over one shown since", function()
  with_cache(100, function(add, names)
    local old = add("latex-a1.png", 60, 900)
    add("latex-b2.png", 60, 300)
    cache.used(old)
    cache.clean()
    t.eq(names(), { "latex-a1.png" })
  end)
end)

t.test("within the limit nothing goes, however old", function()
  with_cache(100, function(add, names)
    add("latex-a1.png", 40, 1e7)
    cache.clean()
    t.eq(names(), { "latex-a1.png" })
  end)
end)

t.test("only its own files are deleted, and leftovers of a day ago", function()
  with_cache(1, function(add, names)
    add("mine.png", 40, 1e6)
    add("notes.txt", 40, 1e6)
    add("latex-a1-123.tex", 1, 1e6)
    add("heading-a1-123-1.part.png", 1, 1e6)
    add("latex-b2-456.tex", 1, 10)
    cache.clean()
    t.eq(names(), { "latex-b2-456.tex", "mine.png", "notes.txt" })
  end)
end)

t.test("a picture of your own isn't marked", function()
  with_cache(100, function(add)
    local path = vim.fn.tempname() .. ".png"
    vim.fn.writefile({ "x" }, path)
    vim.uv.fs_utime(path, 1000, 1000)
    cache.used(path)
    t.eq(vim.uv.fs_stat(path).mtime.sec, 1000)
  end)
end)

t.test("an image whose file is gone is made again once the terminal lost it", function()
  local write = terminal.write
  terminal.write = function() end
  local path = vim.fn.tempname() .. ".png"
  vim.uv.fs_copyfile(t.root .. "/tests/manual/picture.png", path)
  local source = { kind = "picture", path = path }
  local image = store.get(source, 80)
  store.show(image, 4, 2)
  vim.uv.fs_unlink(path)
  t.eq(store.gone(image), false, "the terminal has it")
  store.resend()
  t.eq(store.gone(image), true)
  terminal.write = write
end)
