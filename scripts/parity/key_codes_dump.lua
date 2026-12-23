-- Print, as JSON, the bytes the pinned Neovim keeps each named key as (in
-- the typeahead, and so in a register that keys were recorded into), and
-- the keys that have bytes of their own when Shift or Ctrl is held. The
-- names come one to a line from the file named in the first argument, as
-- Neovim prints them. Run by key_codes_table.py.
local function bytes(raw)
  local out = {}
  for i = 1, #raw do out[i] = raw:byte(i) end
  return out
end

local function code(written)
  local ok, raw = pcall(vim.api.nvim_replace_termcodes, written, true, true, true)
  if ok and raw ~= written then return raw end
end

local keys, modified = {}, {}
-- K_SPECIAL KS_MODIFIER and the bit of each modifier
local bits = { S = 2, C = 4 }

for name in io.lines(arg[1]) do
  local raw = code("<" .. name .. ">")
  if raw then
    keys[#keys + 1] = { key = name, bytes = bytes(raw) }
    for _, mod in ipairs({ "S", "C" }) do
      local with = code("<" .. mod .. "-" .. name .. ">")
      local plain = string.char(128, 252, bits[mod]) .. raw
      if with and with ~= plain then
        modified[#modified + 1] = { mod = mod, key = name, bytes = bytes(with) }
      end
    end
  end
end

io.write(vim.json.encode({ keys = keys, modified = modified }))
