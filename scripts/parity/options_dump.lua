-- Print the pinned Neovim's own table of options as JSON: one object per
-- option with its names, type, scope and default. Run by options_table.py.
local out = {}
for name, o in pairs(vim.api.nvim_get_all_options_info()) do
  out[#out + 1] = {
    name = name,
    short = o.shortname,
    type = o.type,
    scope = o.scope,
    global_local = o.global_local,
    commalist = o.commalist,
    flaglist = o.flaglist,
    default = o.default,
  }
end
table.sort(out, function(a, b) return a.name < b.name end)
io.write(vim.json.encode({ options = out, runtime = vim.env.VIMRUNTIME, vim = vim.env.VIM }))
