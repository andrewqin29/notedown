-- The image cache's size (images/cache.lua), in a folder of its own.
local t = require("tests.t")
local cache = require("notedown.images.cache")
local store = require("notedown.images.store")
local terminal = require("notedown.images.terminal")

local KB = 1024

-- Run fn with an empty cache of that many KB; add(name, KB, seconds ago) puts a
-- file in it, and names lists what's there.
local function with_cache(limit, fn)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local function add(name, size, ago)
    local path = dir .. "/" .. name
    local file = assert(io.open(path, "wb"))
    file:write(("x"):rep(size * KB))
    file:close()
    vim.uv.fs_utime(path, os.time() - ago, os.time() - ago)
    return path
  end
  local function names()
    local list = {}
    for name in vim.fs.dir(dir) do list[#list + 1] = name end
    table.sort(list)
    return list
  end
  t.with({ { cache, "DIR", dir }, { cache, "LIMIT", limit * KB } }, fn, add, names)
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

t.test("an image whose file is gone is made again once the terminal lost it", function()
  local path = vim.fn.tempname() .. ".png"
  vim.uv.fs_copyfile(t.root .. "/tests/manual/picture.png", path)
  local source = { kind = "picture", path = path }
  t.with({ { terminal, "write", function() end } }, function()
    local image = store.get(source, 80)
    store.show(image, 4, 2)
    vim.uv.fs_unlink(path)
    t.eq(store.gone(image), false, "the terminal has it")
    store.resend()
    t.eq(store.gone(image), true)
  end)
end)
