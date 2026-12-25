-- The theorems and numbered formulas of all notes in a project, so that @lagrange works from
-- any of them (links.lua). A project is the Git repository around a note, or else the note's
-- folder, with the folders in it.
--
-- Notes are only read once one has an @ that's nothing in the note itself. That's done in
-- small steps while Neovim is idle, and what was read is kept until the file changes.

local M = {}

-- Limits for folders that aren't what we expect, such as a whole disk.
local FILES, ENTRIES, DEPTH, SIZE = 2000, 50000, 8, 2 * 1024 * 1024
local SKIP = { node_modules = true, target = true, build = true, dist = true, venv = true, __pycache__ = true }

local STEP = 8 -- ms of work at a time
M.FRESH = 2000 -- ms until files are checked again for changes

-- By root: { files (by path: { version, list }), paths, ready, checked, working, waiting }.
local projects = {}

-- Changes whenever what's in an index does.
M.version = 0

local roots = {} -- by folder

local function root_of(buf)
  local folder = require("notedown.window").folder(buf)
  if vim.api.nvim_buf_get_name(vim.b[buf].notedown_live or buf) == "" or not folder:find("^/") then return nil end
  if roots[folder] then return roots[folder] end
  if vim.fn.isdirectory(folder) == 0 then return nil end
  local git = vim.fs.find(".git", { path = folder, upward = true, limit = 1 })[1]
  local root = git and vim.fs.dirname(git)
  -- Not a home folder that's a repository, for settings.
  roots[folder] = root and root ~= vim.uv.os_homedir() and root or folder
  return roots[folder]
end

-- A note's text: from its buffer if it's open, since it may not be saved. Returns its lines, or
-- nil, and something that changes when they do.
local function version_of(path)
  local buf = vim.fn.bufnr("^" .. vim.fn.escape(path, "\\*?[]{},~") .. "$")
  if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then return "buffer " .. vim.api.nvim_buf_get_changedtick(buf), buf end
  local stat = vim.uv.fs_stat(path)
  return stat and stat.size <= SIZE and ("%d.%d %d"):format(stat.mtime.sec, stat.mtime.nsec, stat.size) or nil
end

local scratch

-- A buffer with a note's text, to read it with the rest of notedown. It's the same one each time, unless the
-- note is open. nil if it can't be read.
function M.buffer(path)
  local version, buf = version_of(path)
  if buf or not version then return buf end
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then return nil end
  if not scratch or not vim.api.nvim_buf_is_loaded(scratch) then scratch = vim.api.nvim_create_buf(false, true) end
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, vim.tbl_map(function(line) return (line:gsub("[\n\r]", "")) end, lines))
  return scratch
end

local function read(path)
  local buf, list = M.buffer(path), {}
  if not buf then return list end
  local scan, theorems = require("notedown.blocks").scan(buf), require("notedown.theorems")
  for _, blocks in ipairs({ theorems.list(buf, scan), theorems.equations(buf, scan) }) do
    for _, block in ipairs(blocks) do
      if block.label then
        list[#list + 1] = { path = path, label = block.label, row = block.first, reference = theorems.reference(block), name = block.name }
      end
    end
  end
  return list
end

-- The notes in a folder, in a coroutine that pause() lets others work in.
local function notes_in(root, pause)
  local paths, entries, folders = {}, 0, { { root, 0 } }
  while #folders > 0 and entries < ENTRIES and #paths < FILES do
    local folder, depth = unpack(table.remove(folders, 1))
    for name, kind in vim.fs.dir(folder) do
      entries = entries + 1
      if kind == "file" and name:find("%.nd$") then
        paths[#paths + 1] = folder .. "/" .. name
      elseif kind == "directory" and depth < DEPTH and not name:find("^%.") and not SKIP[name] then
        folders[#folders + 1] = { folder .. "/" .. name, depth + 1 }
      end
      pause()
    end
  end
  -- Those that are open but were never saved.
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local path = vim.api.nvim_buf_get_name(buf)
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" and path:find("%.nd$")
      and vim.startswith(path, root .. "/") and not vim.uv.fs_stat(path) then
      paths[#paths + 1] = path
    end
  end
  return paths
end

-- Reads what's new. Calls those waiting if something is, or if it's the first time.
local function update(root, project)
  project.working = true
  local started = vim.uv.hrtime()
  local thread
  local function pause()
    if vim.uv.hrtime() - started > STEP * 1e6 then coroutine.yield() end
  end
  thread = coroutine.create(function()
    local paths = notes_in(root, pause)
    local files, changed = {}, not project.ready or #paths ~= #project.paths
    for _, path in ipairs(paths) do
      local version, before = version_of(path), project.files[path]
      if before and before.version == version then
        files[path] = before
      else
        files[path] = { version = version, list = read(path) }
        changed = changed or not before or not vim.deep_equal(before.list, files[path].list)
      end
      pause()
    end
    project.files, project.paths = files, paths
    project.ready, project.checked, project.working = true, vim.uv.now(), nil
    if changed then
      M.version = M.version + 1
      local waiting = project.waiting
      project.waiting = {}
      for buf in pairs(waiting) do
        if vim.api.nvim_buf_is_loaded(buf) then require("notedown.render").again(buf) end
      end
    end
  end)
  local function step()
    started = vim.uv.hrtime()
    local ok, problem = coroutine.resume(thread)
    if not ok then
      project.ready, project.checked, project.working = true, vim.uv.now(), nil
      vim.notify_once("notedown: couldn't read the project's notes: " .. tostring(problem), vim.log.levels.ERROR)
    elseif coroutine.status(thread) ~= "dead" then
      vim.defer_fn(step, 1)
    end
  end
  vim.schedule(step)
end

local function project_of(buf)
  local root = root_of(buf)
  if not root then return nil end
  projects[root] = projects[root] or { files = {}, paths = {}, waiting = {} }
  local project = projects[root]
  if not project.working and not project.checked then update(root, project) end
  return project, root
end

-- Looks for changes in the notes. The buffer is drawn again if there are any.
function M.check(buf)
  local project, root = project_of(buf)
  if project and not project.working and vim.uv.now() - project.checked > M.FRESH then update(root, project) end
end

-- Whether all notes were read, so that what find() doesn't find isn't there.
function M.ready(buf)
  local project = project_of(buf)
  return not project or project.ready == true
end

-- What a label is in the note at `own`: that of the note in the nearest folder. A popup only has
-- a part of its note, so with `part` it can be in that note too.
local function nearest(project, own, label, part)
  local best, most
  for _, path in ipairs(project.paths) do
    for _, entry in ipairs((part or path ~= own) and project.files[path].list or {}) do
      if entry.label == label then
        local common = 0
        while common < #own and own:byte(common + 1) == path:byte(common + 1) do common = common + 1 end
        common = #own:sub(1, common):match("^.*/")
        if not best or common > most then best, most = entry, common end
      end
    end
  end
  return best
end

-- The theorem or formula of another note that has this label, or nil: { path, label, row,
-- reference, name }. The one in the nearest folder if there are several. If the notes haven't
-- been read, the buffer is drawn again once they are.
function M.find(buf, label)
  local project = project_of(buf)
  if not project then return nil end
  project.waiting[buf] = true
  local own = vim.api.nvim_buf_get_name(vim.b[buf].notedown_live or buf)
  return nearest(project, own, vim.fn.tolower(label), vim.b[buf].notedown_numbers ~= nil)
end

-- Those of the other notes, for completion.
function M.all(buf)
  local project, out = project_of(buf), {}
  local own = vim.api.nvim_buf_get_name(buf)
  for _, path in ipairs(project and project.paths or {}) do
    if path ~= own then vim.list_extend(out, project.files[path].list) end
  end
  return out
end

-- Where a theorem or formula is referred to in all notes: a list of { path, row, text }. It
-- reads files, so it's only for when the user asks.
function M.citing(buf, target)
  local project, root = project_of(buf)
  if not project then return {} end
  local paths = project.ready and project.paths or notes_in(root, function() end)
  local theorems, out = require("notedown.theorems"), {}
  for _, path in ipairs(paths) do
    local note = M.buffer(path)
    local lines = note and vim.api.nvim_buf_get_lines(note, 0, -1, false) or {}
    if note and vim.fn.tolower(table.concat(lines, "\n")):find("@" .. target.label, 1, true) then
      local scan = require("notedown.blocks").scan(note)
      local own = theorems.find(note, scan, target.label)
      -- Another note can have its own theorem with this label, or a nearer one.
      local other = not own and nearest(project, path, target.label)
      if own and path == target.path or not own and (not other or other.path == target.path) then
        for i, line in ipairs(scan.lines) do
          local shown = line:gsub("(`+).-%1", function(all) return (" "):rep(#all) end)
          if not scan.verbatim[i - 1] and not scan.fenced[i - 1] then
            local found, unknown = theorems.references(note, scan, shown)
            local cites = vim.iter(found):any(function(ref) return own ~= nil and ref[3] == own end)
              or vim.iter(unknown):any(function(ref) return vim.fn.tolower(ref[3]) == target.label end)
            if cites then out[#out + 1] = { path = path, row = i - 1, text = vim.trim(line) } end
          end
        end
      end
    end
  end
  return out
end

return M
