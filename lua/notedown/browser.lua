-- Finds a browser based on Chromium, which prints PDFs (export.lua) and draws mermaid diagrams
-- (images/convert.lua).

local M = {}

local NAMES = { "google-chrome-stable", "google-chrome", "chromium", "chromium-browser", "brave", "brave-browser",
  "microsoft-edge", "microsoft-edge-stable" }
-- On macOS, in /Applications or the one in the home folder.
local APPS = { "Google Chrome", "Chromium", "Brave Browser", "Microsoft Edge" }

-- Its full path, or nil if there's none.
function M.find()
  for _, name in ipairs(NAMES) do
    local path = vim.fn.exepath(name)
    if path ~= "" then return path end
  end
  for _, folder in ipairs({ "/Applications", vim.fs.normalize("~/Applications") }) do
    for _, app in ipairs(APPS) do
      local path = ("%s/%s.app/Contents/MacOS/%s"):format(folder, app, app)
      if vim.fn.executable(path) == 1 then return path end
    end
  end
end

return M
