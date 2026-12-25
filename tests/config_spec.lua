-- Settings (config.lua): the file, its checks, and changing it from commands.
local t = require("tests.t")
local config = require("notedown.config")

local function write(text)
  vim.fn.mkdir(vim.fs.dirname(config.file()), "p")
  vim.cmd("silent edit! " .. vim.fn.fnameescape(config.file()))
  vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(text, "\n"))
  vim.cmd("silent write")
end

-- Runs fn, and then removes the file and goes back to the defaults. Returns the messages.
local function clean(fn)
  local said = {}
  t.with({ { vim, "notify", function(text) said[#said + 1] = text end } }, fn, said)
  write("return {}")
  vim.cmd("bwipeout!")
  os.remove(config.file())
  config.values = {}
end

t.test("mistakes are told, and leave the others", function()
  local values, problems = config.read('return { mode = "raed", width = 20, justify = false, colour = 1 }')
  t.eq(values, { justify = false })
  t.eq(problems, { "there's no setting colour",
    'mode has to be "normal" or "raw" or "read" or "live", and is "raed"', "width has to be 0, or a number from 96, and is 20" })
  for _, bad in ipairs({ "return {", "return 1", "error('no')" }) do
    values, problems = config.read(bad)
    t.eq({ values, #problems }, { nil, 1 }, bad)
  end
  for _, section in ipairs(config.SETTINGS) do
    for _, setting in ipairs(section) do
      t.ok(setting[2] == nil or setting[3](setting[2]) == nil, setting[1] .. "'s default is fine")
    end
  end
end)

t.test("the guide and the list have every setting", function()
  local guide = table.concat(vim.fn.readfile(t.root .. "/doc/guide.md"), "\n")
  local list = config.read("return {" .. table.concat(config.list(), "\n") .. "\n}")
  for _, section in ipairs(config.SETTINGS) do
    for _, setting in ipairs(section) do
      local default = "`" .. vim.inspect(setting[2]) .. "`"
      t.ok(guide:find("| `" .. setting[1] .. "`%s+| " .. vim.pesc(default)), setting[1] .. " in the guide")
      t.eq(list[setting[1]], setting[2])
    end
  end
end)

t.test("a command changes only its line", function()
  t.eq(config.edit('-- mine\nreturn {\n  theme = "nord", -- dark\n  width = 100,\n}\n', "theme", "sepia"),
    '-- mine\nreturn {\n  theme = "sepia", -- dark\n  width = 100,\n}\n')
  t.eq(config.edit('return { ["autoindent"] = false }', "autoindent", true), 'return { ["autoindent"] = true }')
  t.eq(config.edit("return {\n  width = 100 -- wide\n}", "theme", "nord"), 'return {\n  width = 100, -- wide\n  theme = "nord",\n}')
  t.eq(config.edit("return {}", "theme", "nord"), 'return {\n  theme = "nord",\n}')
  t.eq(config.edit("return { run = { theme = 1 } }", "theme", "nord"), 'return { run = { theme = 1 },\n  theme = "nord",\n}')
  t.eq(config.edit("return { theme = pick() }", "theme", "nord"), nil)
  t.eq(config.edit("local all = {}\nreturn all", "theme", "nord"), nil)
end)

t.test("saving the file applies it, and a command that can't change it says so", function()
  clean(function(said)
    t.open({ "# A", "text" })
    local note = vim.api.nvim_get_current_win()
    t.ok(vim.wo[note].winbar ~= "")
    vim.cmd("split")
    write("return { breadcrumb = false, theme = 'nord' }")
    t.settle()
    t.eq({ vim.wo[note].winbar, require("notedown.themes").current }, { "", "nord" })
    write("return { breadcrumb = ")
    t.settle()
    t.eq({ #said, vim.wo[note].winbar }, { 1, "" }, "nothing changes")
    write('return { theme = ("nord"):lower() }')
    t.settle()
    require("notedown.themes").set("sepia")
    t.eq({ #said, config.get("theme") }, { 2, "sepia" })
    t.ok(said[2]:find("only for now"), said[2])
    t.eq(vim.fn.readfile(config.file()), { 'return { theme = ("nord"):lower() }' })
    write("return {}")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "return { width = 100 }" })
    require("notedown.themes").set("nord")
    t.eq({ #said, vim.fn.readfile(config.file()) }, { 3, { "return {}" } }, "not over unsaved changes")
  end)
end)

t.test("what was remembered before counts until it's in the file", function()
  clean(function()
    local old = vim.fn.stdpath("state") .. "/notedown/autoindent"
    vim.fn.mkdir(vim.fs.dirname(old), "p")
    vim.fn.writefile({ "on" }, old)
    config.setup()
    t.eq(config.get("autoindent"), true)
    config.set("autoindent", false)
    t.eq({ config.get("autoindent"), vim.fn.filereadable(old) }, { false, 0 })
    config.values = {}
    config.setup()
    t.eq(config.get("autoindent"), false)
  end)
end)

t.test("notes open in the mode that's set, once", function()
  local reading = require("notedown.reading")
  clean(function()
    for mode, command in pairs({ raw = "Raw", read = "Read", live = "Live" }) do
      config.values.mode = mode
      local buf = t.open({ "# A", "text" })
      t.eq((reading.command()), command)
      vim.cmd(command)
      t.eq(reading.command(), nil)
      vim.cmd("enew")
      vim.cmd.buffer(buf)
      t.settle()
      t.eq(reading.command(), nil, "it was left")
    end
    config.values.mode = nil
    t.open({ "text" })
    for _, command in ipairs({ "Live", "Live", "Raw", "Read" }) do
      reading.show(command)
      t.eq((reading.command()), command)
    end
    reading.show(nil)
    t.eq(reading.command(), nil)
    config.values.mode = "read"
    vim.cmd.edit(vim.fn.tempname() .. ".nd")
    t.settle()
    t.eq(reading.command(), nil, "a new note")
  end)
end)

t.test(":config opens the file alone, also from the live preview, and F1 lists the settings", function()
  t.open({ "text" })
  vim.cmd("Live")
  t.keys(":config<CR>")
  local path = vim.uv.fs_realpath(config.file())
  t.eq({ vim.fn.tabpagenr("$"), vim.fn.winnr("$"), vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)) }, { 2, 1, path })
  t.eq(vim.bo.modified, false)
  t.ok(config.read(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")), "what's in a new one")
  t.keys("<F1>")
  t.eq(vim.api.nvim_buf_get_lines(0, 0, -1, false), config.list())
  t.keys("q")
  t.eq(vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)), path)
  vim.cmd("quit")
  t.settle()
  t.eq({ vim.fn.tabpagenr("$"), vim.fn.winnr("$") }, { 1, 2 })
  vim.cmd("Live")
  os.remove(config.file())
  config.values = {}
end)

t.test("the file has every setting as it is, and those are the ones used", function()
  local function file() return config.read(table.concat(vim.fn.readfile(config.file()), "\n")) end
  local function every(what)
    for _, section in ipairs(config.SETTINGS) do
      for _, setting in ipairs(section) do t.eq(file()[setting[1]], config.get(setting[1]), what .. ": " .. setting[1]) end
    end
  end
  clean(function()
    vim.g.notedown_run = { python = { "uv", "run", "$FILE" } }
    require("notedown.themes").set("nord")
    vim.g.notedown_run = nil
    every("made by a command")
    t.eq({ file().theme, config.get("run").python }, { "nord", { "uv", "run", "$FILE" } })
    -- One that lacks some, as after an update. A mistake stays, to be put right.
    write('return {\n  -- mine\n  width = 100, mode = "raed"\n}')
    vim.cmd("Config")
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    t.eq(vim.list_slice(lines, 1, 3), { "return {", "  -- mine", '  width = 100, mode = "raed",' })
    local all, problems = config.read(table.concat(lines, "\n"))
    t.eq({ all.width, all.fold_output, #problems, vim.bo.modified }, { 100, 15, 1, false })
    write((table.concat(lines, "\n"):gsub("raed", "raw"):gsub("fold_output = 15", "fold_output = 3")))
    every("saved")
    t.eq(config.get("fold_output"), 3)
    -- Those of a section go together, with or without a comma or comment before them.
    t.eq(config.complete((config.new():gsub("  %-%- [^\n]*\n  colors[^\n]*\n", ""))):gsub("%s+", " "),
      (config.new():gsub("%s+", " ")))
    local added = config.complete('return {\n  theme = "nord", -- mine\n  export_folder = "a"\n}')
    t.ok(added:find('^return {\n  theme = "nord", %-%- mine\n  %-%- ') and added:find("title_size.*export_folder"), added)
    t.ok(config.read(added), added)
  end)
end)
