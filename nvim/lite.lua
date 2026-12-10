-- Claude Code の Ctrl+G など、文章を書くためだけに開く軽い nvim の設定（nvim/lite.sh から -u で読む）
-- LazyVim を読まないので、LSP・lint・補完・スペルチェックは動かない（日本語の文章に警告が並ぶのを避けるため）
vim.g.mapleader = " "

vim.opt.swapfile = false
vim.opt.number = false
vim.opt.wrap = true
vim.opt.linebreak = true
vim.opt.breakindent = true
vim.opt.spell = false
vim.opt.clipboard = "unnamedplus"
vim.opt.termguicolors = true

-- 配色は LazyVim が入れた onedark を借りる（無ければ同梱の habamax）
local onedark = vim.fn.stdpath("data") .. "/lazy/onedark.nvim"
if vim.uv.fs_stat(onedark) then
  vim.opt.rtp:prepend(onedark)
end
-- 更新の途中などで onedark が読めなくても、Ctrl+G のたびにエラーを出さない
local function load_onedark()
  local theme = require("onedark")
  theme.setup({ style = "dark" })
  theme.load()
end
if not pcall(load_onedark) then
  vim.cmd.colorscheme("habamax")
end

-- jj / kk、行選択からの一括挿入など、keymaps.lua で足したキーは普段の nvim と同じ
require("config.keymaps")

-- 長い段落は折り返して見えるので、上下は見た目の 1 行ずつ動かす（LazyVim の j/k と同じ）
vim.keymap.set({ "n", "x" }, "j", "v:count == 0 ? 'gj' : 'j'", { expr = true, desc = "Down (display line)" })
vim.keymap.set({ "n", "x" }, "k", "v:count == 0 ? 'gk' : 'k'", { expr = true, desc = "Up (display line)" })
