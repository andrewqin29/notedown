-- Neovim's functions for file:// addresses, which got other names in 0.13.

local uri = vim.uri

return {
  from_fname = uri and uri.from_fname or vim.uri_from_fname,
  to_fname = uri and uri.to_fname or vim.uri_to_fname,
  decode = uri and uri.decode or vim.uri_decode,
}
