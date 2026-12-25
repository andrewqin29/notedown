-- Shows images in the terminal, using kitty's graphics protocol, which Ghostty has too:
-- https://sw.kovidgoyal.net/kitty/graphics-protocol
--
-- An image is sent once, with an id. A placement gives it a size in cells. Special
-- placeholder characters, colored with the image's id, then show it (layout.lua).
-- Because these are text, the image scrolls and is cut off at window edges like any
-- text.
--
-- Works in tmux, and over ssh, where we send the image itself instead of its path.

local M = {}

local CHUNK = 4096 -- the most data in one message

local supported -- nil until known
local waiting -- functions to call with the answer, while we're asking
local passthrough = false -- true in tmux
local why -- why images aren't shown, if it's not only the terminal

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

-- Asks the terminal for its name, when $TERM doesn't tell.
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

-- Whether tmux lets images through. That's off by default, and is the user's to turn on, or the
-- setting `tmux_passthrough` does it for this pane. (Before 3.3 there was no option for it.)
local function tmux_allows()
  local value = vim.trim(vim.fn.system({ "tmux", "show", "-Apv", "allow-passthrough" }))
  if vim.v.shell_error ~= 0 or value == "on" or value == "all" then return true end
  if not require("notedown.config").get("tmux_passthrough") then return false end
  vim.fn.system({ "tmux", "set", "-p", "allow-passthrough", "on" })
  return vim.v.shell_error == 0
end

-- Why images aren't shown, for :checkhealth: { what, advice }, or nil if we don't know more.
function M.why() return why end

-- Whether the terminal can show images. If that isn't known yet, returns false and
-- calls `known` later.
function M.supported(known)
  if supported == nil and not waiting then
    if not vim.iter(vim.api.nvim_list_uis()):any(function(ui) return ui.stdout_tty end) then return false end
    if vim.env.TMUX then
      supported = has_images(vim.fn.system({ "tmux", "display-message", "-p", "#{client_termname}" }))
      if supported and not tmux_allows() then
        supported = false
        why = { "tmux doesn't let images through", "Add `set -g allow-passthrough on` to tmux.conf, or set tmux_passthrough = true" }
        vim.schedule(function()
          vim.notify_once("notedown: " .. why[1] .. ", so formulas and pictures show as typed. " .. why[2], vim.log.levels.WARN)
        end)
      end
      passthrough = supported
    elseif vim.env.ZELLIJ then
      supported = false
      why = { "Zellij can't show images", "Use the terminal without it, or tmux" }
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
local heights = {} -- the last height found for each cell width

-- Finds a cell's size from the window's. The window can have a few pixels left over,
-- which in a window with few rows can add a whole pixel per row. So if we already know
-- a height for this cell width, and it fits, use that.
local function whole(total, count, known)
  if known and known <= total / count and known > total / (count + 1) then return known end
  return math.floor(total / count)
end

-- A cell's width and height in pixels, and a guess of how many screen pixels make up
-- one CSS pixel (1/96 inch).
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

-- Called when the window changes size, since the cells may have too.
function M.resized() cell = nil end

local function message(control, data)
  M.write("\27_Gq=2," .. control .. (data and ";" .. data or "") .. "\27\\")
end

-- Whether the terminal is on another computer, so that it can't read our files.
function M.remote() return (vim.env.SSH_CONNECTION or vim.env.SSH_CLIENT) ~= nil end

-- Sends a PNG file as the image with this id.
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

-- Creates a placement of an image: `width` by `height` cells of placeholders.
function M.place(id, number, width, height)
  message(("a=p,U=1,C=1,i=%d,p=%d,c=%d,r=%d"):format(id, number, width, height))
end

-- Adds a video frame to an image: width by height pixels, 3 bytes each. It replaces
-- frame `number` (from 1, the original image), or is added at the end if that's nil.
-- The terminal deletes the file.
function M.frame(id, file, width, height, number)
  local over = number and (",r=%d,X=1"):format(number) or ""
  message(("a=f,t=t,f=24,i=%d,s=%d,v=%d%s"):format(id, width, height, over), vim.base64.encode(file))
end

-- Shows one frame of the image.
function M.show_frame(id, number) message(("a=a,i=%d,s=1,c=%d"):format(id, number)) end

-- Removes the image's placements, but keeps the image.
function M.unplace(id) message(("a=d,d=i,i=%d"):format(id)) end

-- Deletes the image and its placements.
function M.delete(id) message(("a=d,d=I,i=%d"):format(id)) end

return M
