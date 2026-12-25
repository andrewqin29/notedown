-- For luacheck, which CI runs over the code: `luacheck .` in the repository's root.
std = "luajit"
globals = { "vim" }
self = false -- unused self
max_line_length = false
ignore = { "542" } -- an empty if branch: we use those with a comment, for cases to skip
