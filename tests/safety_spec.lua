-- What a note from someone else can do when it's opened: the sandbox for LaTeX and pictures on the web.
local t = require("tests.t")
local config = require("notedown.config")
local convert = require("notedown.images.convert")
local sandbox = require("notedown.images.sandbox")

t.test("in the sandbox a program sees its own folder, but not the user's files", function()
  local home = vim.fn.tempname()
  local folder = home .. "/work"
  vim.fn.mkdir(folder, "p")
  vim.fn.writefile({ "secret" }, home .. "/secret")
  vim.fn.writefile({ "mine" }, folder .. "/mine")
  local function run(...)
    local prefix = sandbox.prefix(folder, {})
    return prefix and vim.system(vim.list_extend(prefix, { ... }), { text = true, cwd = folder }):wait()
  end
  local mine = run("/bin/cat", folder .. "/mine")
  -- Not every Linux has bubblewrap, or allows it.
  if vim.fn.has("mac") == 0 and (not mine or mine.code ~= 0) then return end
  t.eq({ mine.code, mine.stdout }, { 0, "mine\n" }, mine.stderr)
  local secret = run("/bin/cat", home .. "/secret")
  t.ok(secret.code ~= 0 and secret.stdout == "", "hidden: " .. vim.inspect(secret))
  t.eq(run("/bin/sh", "-c", "echo x > made").code, 0)
  t.eq(vim.fn.readfile(folder .. "/made"), { "x" })
end)

-- Why the picture at an address isn't made.
local function problem(path)
  local _, _, make = convert.png({ kind = "picture", path = path }, 80)
  local why
  make(function(_, text) why = text end)
  vim.wait(5000, function() return why ~= nil end)
  return why
end

t.test("pictures on the web are only downloaded from sites that the settings allow", function()
  local off = "it's on evil.example: the setting web_pictures allows that"
  t.eq(problem("https://evil.example/a.png"), off)
  t.with({ { config, "values", { web_pictures = { "good.example" } } } }, function()
    t.eq(problem("https://good.example@evil.example:80/a.png"), off)
    t.eq(problem("http://img.good.example/a.png"), "only https addresses are downloaded")
  end)
end)

t.test("a picture's file can't be one of ImageMagick's scripts", function()
  local path = vim.fn.tempname() .. ".msl"
  vim.fn.writefile({ "<image/>" }, path)
  t.eq(problem(path), "can't read it as a picture")
end)
