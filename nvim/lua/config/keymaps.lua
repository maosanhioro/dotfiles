-- LazyVim 標準キーへの追加分のみ記述する
-- 標準一覧: https://www.lazyvim.org/keymaps
-- （j/k→gj/gk、<Esc>でハイライト解除などは LazyVim が標準装備）
-- nvim/lite.lua（Claude Code の Ctrl+G 用）からも読むため、LazyVim やプラグインに依存するキーはここに書かない

local map = vim.keymap.set

-- 旧 vimrc からの引き継ぎ
map("i", "jj", "<Esc>", { silent = true })
map("i", "kk", "<Esc>", { silent = true })
map("n", "<leader>w", "<cmd>w<cr>", { desc = "Save" })

-- 行選択（V）からの I / A で、選んだ全行の行頭 / 行末に一括で入力する
-- （矩形選択の Ctrl+V は Windows Terminal に貼り付けとして取られるため、行選択から入れるようにする）
map("x", "I", function()
  return vim.fn.mode() == "V" and "<C-v>0I" or "I"
end, { expr = true, desc = "Insert at start of each line" })
map("x", "A", function()
  return vim.fn.mode() == "V" and "<C-v>$A" or "A"
end, { expr = true, desc = "Append at end of each line" })
