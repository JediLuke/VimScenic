-- Print, as JSON, every name the pinned Neovim takes between < and > for a
-- key, with how it spells that key itself (`<Return>` is `<CR>`). The names
-- to try come one to a line from the file named in the first argument: Vim
-- looks names up whatever their case, so they are tried in lower case. Run
-- by key_names_table.py.
local out = {}
for name in io.lines(arg[1]) do
  local typed = "<" .. name .. ">"
  local ok, raw = pcall(vim.api.nvim_replace_termcodes, typed, true, true, true)
  if ok and raw ~= typed then
    local spelled = vim.fn.keytrans(raw)
    -- <Leader> and <LocalLeader> stand for a key of the user's choosing,
    -- and <CSI> for bytes of a terminal: neither is a key of its own
    if spelled:match("^<.+>$") and name ~= "leader" and name ~= "localleader" then
      out[#out + 1] = { name = name, key = spelled:sub(2, -2) }
    end
  end
end
table.sort(out, function(a, b) return a.name < b.name end)
io.write(vim.json.encode({ names = out }))
