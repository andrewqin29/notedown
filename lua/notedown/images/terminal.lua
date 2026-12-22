-- The terminal's side of images: kitty's graphics protocol
-- (https://sw.kovidgoyal.net/kitty/graphics-protocol), as Ghostty and kitty
-- have it. An image is sent once, under a number; a placement gives it a size
-- in cells; and text made of placeholder characters, colored with the image's
-- number, shows it (layout.lua). As text, it scrolls and
-- is cut off at a window's edge like any other.
--
-- Works through tmux, and over ssh, where the image is sent rather than the
-- path of its file.

local M = {}

local CHUNK = 4096 -- the most data in one message

local supported -- once known
local waiting -- to call once it is, while asking
local passthrough = false -- in tmux

function M.write(data)
  if passthrough then data = "\27Ptmux;" .. data:gsub("\27", "\27\27") .. "\27\\" end
  if vim.api.nvim_ui_send then
    vim.api.nvim_ui_send(data)
  else
    io.stdout:write(data)
  end
end

local function has_images(name)
  name = name:lower()
  return name:find("ghostty", 1, true) ~= nil or name:find("kitty", 1, true) ~= nil
end

-- The terminal's name, asked of it: for one $TERM doesn't name.
local function ask()
  waiting = {}
  local function answer(known)
    if supported ~= nil then return end
    supported = known
    for _, fn in ipairs(waiting) do vim.schedule(fn) end
    waiting = nil
  end
  local id = vim.api.nvim_create_autocmd("TermResponse", {
    group = vim.api.nvim_create_augroup("notedown.images.terminal", { clear = true }),
    callback = function(ev)
      local name = (type(ev.data) == "table" and ev.data.sequence or ""):match("P>|(.*)")
      if name then
        answer(has_images(name))
        return true
      end
    end,
  })
  vim.defer_fn(function()
    pcall(vim.api.nvim_del_autocmd, id)
    answer(false)
  end, 1000)
  M.write("\27[>q")
end

-- Whether the terminal shows images. While that isn't known yet, false, and
-- known is called once it is.
function M.supported(known)
  if supported == nil and not waiting then
    if not vim.iter(vim.api.nvim_list_uis()):any(function(ui) return ui.stdout_tty end) then return false end
    if vim.env.TMUX then
      vim.fn.system({ "tmux", "set", "-p", "allow-passthrough", "all" })
      passthrough = true
      supported = has_images(vim.fn.system({ "tmux", "display-message", "-p", "#{client_termname}" }))
    elseif vim.env.ZELLIJ then
      supported = false
    elseif has_images(vim.env.TERM or "") then
      supported = true
    else
      ask()
    end
  end
  if waiting and known then waiting[#waiting + 1] = known end
  return supported == true
end

local cell
local heights = {} -- by cell width: the height last found for it

-- Cells are whole pixels, but the size the terminal gives is the window's, with what's left
-- over from the last row or column. In a window of few rows that can be a pixel a row: a
-- height known for this width is taken if it fits.
local function whole(total, count, known)
  if known and known <= total / count and known > total / (count + 1) then return known end
  return math.floor(total / count)
end

-- A cell's width and height in pixels, and how many pixels one of a page's (96
-- to the inch) takes, guessed from them.
function M.cell()
  if cell then return cell end
  local width, height = 9, 18
  pcall(function()
    local ffi = require("ffi")
    pcall(ffi.cdef, [[
      typedef struct { unsigned short rows, cols, width, height; } notedown_winsize;
      int ioctl(int, int, ...);
    ]])
    local size = ffi.new("notedown_winsize")
    local TIOCGWINSZ = vim.fn.has("linux") == 1 and 0x5413 or 0x40087468
    if ffi.C.ioctl(1, TIOCGWINSZ, size) == 0 and size.width > 0 and size.cols > 0 and size.rows > 0 then
      width = whole(size.width, size.cols)
      height = whole(size.height, size.rows, heights[width])
      heights[width] = height
    end
  end)
  cell = { width = width, height = height, scale = math.max(1, width / 8) }
  return cell
end

-- The window changed size, and its cells may have.
function M.resized() cell = nil end

local function message(control, data)
  M.write("\27_Gq=2," .. control .. (data and ";" .. data or "") .. "\27\\")
end

-- Whether the terminal is on another computer, and can't read files here.
function M.remote() return (vim.env.SSH_CONNECTION or vim.env.SSH_CLIENT) ~= nil end

-- Send a PNG file's image, as number id.
function M.send(id, file)
  if not M.remote() then
    message(("a=t,t=f,f=100,i=%d"):format(id), vim.base64.encode(file))
    return
  end
  local data = vim.base64.encode(vim.fn.readblob(file))
  for from = 1, #data, CHUNK do
    local more = from + CHUNK <= #data and 1 or 0
    local control = from == 1 and ("a=t,t=d,f=100,i=%d,m=%d"):format(id, more) or ("m=%d"):format(more)
    message(control, data:sub(from, from + CHUNK - 1))
  end
end

-- Place image id, as placement number, over width by height cells of
-- placeholders.
function M.place(id, number, width, height)
  message(("a=p,U=1,C=1,i=%d,p=%d,c=%d,r=%d"):format(id, number, width, height))
end

-- Put a frame of width by height pixels, 3 bytes each, in image id: over its
-- frame number (from 1, the image as sent), or without one, after its last. The
-- terminal deletes the file.
function M.frame(id, file, width, height, number)
  local over = number and (",r=%d,X=1"):format(number) or ""
  message(("a=f,t=t,f=24,i=%d,s=%d,v=%d%s"):format(id, width, height, over), vim.base64.encode(file))
end

-- Show that frame of the image, and stay on it.
function M.show_frame(id, number) message(("a=a,i=%d,s=1,c=%d"):format(id, number)) end

-- Take away the image's placements, but keep it.
function M.unplace(id) message(("a=d,d=i,i=%d"):format(id)) end

-- Forget the image and its placements.
function M.delete(id) message(("a=d,d=I,i=%d"):format(id)) end

return M
