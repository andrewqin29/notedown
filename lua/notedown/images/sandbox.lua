-- Runs LaTeX without access to your files. A formula can read any file with \input, and TeX has no
-- setting against that (openin_any does nothing since TeX Live 2026). So on Linux it runs in
-- bubblewrap (bwrap), if that's installed, and on macOS in sandbox-exec, which comes with it. There
-- it can't see the home folder and others where people keep files, except for TeX's own folders, and
-- it has no network.
--
-- If neither works, LaTeX runs without it. :checkhealth says so.

local M = {}

-- Other places with people's files, apart from the home folder.
local HIDDEN = { linux = { "/home", "/root", "/mnt", "/media", "/srv", "/run", "/tmp", "/var/tmp" },
  mac = { "/Users", "/Volumes", "/private/tmp", "/private/var/tmp", "/private/var/folders" } }

local function is_folder(path) return vim.fn.isdirectory(path) == 1 end

local function output(command)
  local ok, done = pcall(function() return vim.system(command, { text = true }):wait(5000) end)
  return ok and done.code == 0 and vim.trim(done.stdout) or nil
end

-- TeX's folders, some of which can be in the home folder: where it's installed, the user's own
-- packages, and where it keeps the fonts it makes.
local function tex_folders()
  local found = {}
  local function add(path)
    path = path and vim.fs.normalize(path)
    if path and path ~= "" and path ~= "/" and path ~= vim.fs.normalize("~") and is_folder(path) then found[#found + 1] = path end
  end
  local program = vim.fn.exepath("pdflatex")
  add(vim.fs.dirname(program))
  add(vim.fs.dirname(vim.uv.fs_realpath(program) or program))
  add(output({ "kpsewhich", "-var-value=SELFAUTOPARENT" }))
  local trees = output({ "kpsewhich", "-expand-path=$TEXMFHOME:$TEXMFVAR:$TEXMFCONFIG:$TEXMFLOCAL:$TEXMFDIST" })
  for _, path in ipairs(vim.split(trees or "", ":", { trimempty = true })) do add(path) end
  return found
end

-- The command that runs another with access to only `folder` and `shown` of the hidden folders.
local wrap = {}

function wrap.linux(folder, shown)
  local out = { "bwrap", "--ro-bind", "/", "/", "--dev", "/dev", "--proc", "/proc", "--unshare-net", "--unshare-pid",
    "--unshare-ipc", "--die-with-parent" }
  local hidden = vim.list_extend({ vim.uv.fs_realpath(vim.fs.normalize("~")) }, HIDDEN.linux)
  -- The outer ones first, or they would cover the others.
  table.sort(hidden, function(a, b) return #a < #b end)
  for _, path in ipairs(hidden) do
    if is_folder(path) and vim.uv.fs_realpath(path) == path then vim.list_extend(out, { "--tmpfs", path }) end
  end
  for _, path in ipairs(shown) do
    if vim.iter(hidden):any(function(top) return vim.startswith(path, top .. "/") end) then
      vim.list_extend(out, { "--ro-bind-try", path, path })
    end
  end
  return vim.list_extend(out, { "--bind", folder, folder, "--chdir", folder, "--" })
end

function wrap.mac(folder, shown)
  local function paths(list)
    return table.concat(vim.tbl_map(function(path) return ("(subpath %s)"):format(vim.json.encode(vim.uv.fs_realpath(path) or path):gsub("\\/", "/")) end, list), " ")
  end
  local hidden = vim.list_extend({ vim.fs.normalize("~") }, HIDDEN.mac)
  local allowed = vim.list_extend({ folder }, shown)
  return { "sandbox-exec", "-p", table.concat({ "(version 1)", "(allow default)", "(deny network*)",
    "(deny file-read-data " .. paths(hidden) .. ")", "(deny file-write* " .. paths(hidden) .. ")",
    "(allow file-read-data " .. paths(allowed) .. ")", "(allow file-write* " .. paths({ folder }) .. ")" }, "\n") }
end

-- The command to put before another so that of the user's files, it only sees `folder` and `shown`.
-- nil if there's none for this system.
function M.prefix(folder, shown)
  if vim.fn.has("mac") == 1 then return vim.fn.executable("sandbox-exec") == 1 and wrap.mac(folder, shown) or nil end
  return vim.fn.executable("bwrap") == 1 and wrap.linux(vim.uv.fs_realpath(folder) or folder, shown) or nil
end

local folders, works -- worked out once, for the first formula

-- Whether LaTeX can be run in it. Some systems have the program, but don't allow it, and TeX can be
-- installed in a way that we don't know of. So look for its format from in there.
function M.works()
  if works == nil then
    folders = tex_folders()
    local folder = vim.fn.tempname()
    vim.fn.mkdir(folder, "p")
    local prefix = M.prefix(folder, folders)
    works = prefix ~= nil and output(vim.list_extend(prefix, { "kpsewhich", "-engine=pdftex", "pdflatex.fmt" })) ~= nil
    vim.fn.delete(folder, "rf")
  end
  return works
end

-- A LaTeX command that works in `folder`, in the sandbox if there's one.
function M.latex(command, folder)
  return M.works() and vim.list_extend(M.prefix(folder, folders), command) or command
end

return M
