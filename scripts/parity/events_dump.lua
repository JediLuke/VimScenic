-- Print the pinned Neovim's autocommand events as JSON: every name it
-- accepts after :autocmd, with the event the name stands for (`BufRead` is
-- another name for `BufReadPost`). Run by events_table.py.
local out = {}
local group = vim.api.nvim_create_augroup("events_dump", { clear = true })
for _, name in ipairs(vim.fn.getcompletion("", "event")) do
  local ok = pcall(vim.api.nvim_create_autocmd, name, { group = group, pattern = "*", command = "" })
  local event = name
  if ok then
    local made = vim.api.nvim_get_autocmds({ group = group })
    if made[1] then event = made[1].event end
    vim.api.nvim_clear_autocmds({ group = group })
  end
  out[#out + 1] = { name = name, event = event }
end
table.sort(out, function(a, b) return a.name < b.name end)
io.write(vim.json.encode({ events = out }))
