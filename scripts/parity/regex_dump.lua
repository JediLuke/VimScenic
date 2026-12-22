-- Print, as JSON, the characters each of the pinned Neovim's character
-- classes takes, over all of Unicode, as ranges: the classes that depend
-- on an option at its default (\i \k \f \p), the named classes of a
-- collection ([[:lower:]] …) and the equivalence classes of the letters
-- ([[=a=]]). Run by regex_table.py.
local function ranges(pat, last)
  local re = vim.regex(pat)
  local out, start = {}, nil
  for c = 1, last do
    local ok = false
    if not (c >= 0xD800 and c <= 0xDFFF) then ok = re:match_str(vim.fn.nr2char(c)) ~= nil end
    if ok and not start then start = c end
    if not ok and start then
      out[#out + 1] = { start, c - 1 }
      start = nil
    end
  end
  if start then out[#out + 1] = { start, last } end
  return out
end

local out = { classes = {}, named = {}, equivalents = {} }
for _, letter in ipairs({ "i", "k", "f", "p" }) do
  out.classes[letter] = ranges("\\" .. letter, 0x10FFFF)
end
for _, name in ipairs({
  "alnum", "alpha", "blank", "cntrl", "digit", "graph", "lower", "print", "punct", "space", "upper", "xdigit",
  "tab", "return", "backspace", "escape", "ident", "keyword", "fname",
}) do
  out.named[name] = ranges("[[:" .. name .. ":]]", 0x10FFFF)
end
for c = 65, 122 do
  if c <= 90 or c >= 97 then
    local letter = string.char(c)
    out.equivalents[letter] = ranges("\\C[[=" .. letter .. "=]]", 0xFFFF)
  end
end
io.write(vim.json.encode(out))
