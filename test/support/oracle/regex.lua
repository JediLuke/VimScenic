-- What Neovim makes of a list of patterns, each over its own lines:
-- test/support/oracle/regex.ex reads this back. For each case:
--   search  where the cursor goes for a forward search repeated from the
--           top (the first may be at the very start; never going round)
--   lines   the lines after :s with the g flag has put <match:group 1:group 2>
--           in place of every match (the pattern is given as the last
--           search, so that no character of it means anything to :s)
--   error   the message, when the pattern is refused
local cases = ...
local out = {}
local function message(err)
  return (tostring(err):gsub("^.-(E%d+:)", "%1"))
end
for i, case in ipairs(cases) do
  vim.cmd("enew!")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, case.lines)
  vim.o.ignorecase = case.ic
  vim.o.smartcase = case.scs
  local res = { search = {} }
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local flags = "cW"
  for _ = 1, 60 do
    local ok, pos = pcall(vim.fn.searchpos, case.pat, flags)
    if not ok then
      res.error = message(pos)
      break
    end
    if pos[1] == 0 then break end
    res.search[#res.search + 1] = { pos[1] - 1, pos[2] - 1 }
    flags = "W"
  end
  if not res.error then
    vim.o.smartcase = false
    vim.fn.setreg("/", case.pat)
    local ok, err = pcall(vim.cmd, [[silent %s//<&:\1:\2>/ge]])
    if not ok then res.error = message(err) end
    res.lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  end
  out[i] = res
end
return out
