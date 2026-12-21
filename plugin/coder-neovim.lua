if vim.g.loaded_coder_neovim then
  return
end
vim.g.loaded_coder_neovim = true

require('coder-neovim').setup()
