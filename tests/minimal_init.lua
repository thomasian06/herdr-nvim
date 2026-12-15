local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)
vim.cmd("runtime plugin/herdr.lua")
vim.o.termguicolors = true
require("herdr").setup({ hc_bin = vim.env.HC_BIN or "hc" })
