-- Keep, in order, every autocommand event Neovim announces: what the
-- oracle's event tests read back (test/support/oracle/events.ex).
-- `_G.only` is the list of events to listen to. An event whose name ends in
-- Cmd is never listened to: it stands in for the reading or writing it is
-- named after, so a listener would stop the file being read or written.
_G.evlog = {}
local want = {}
for _, name in ipairs(_G.only or {}) do want[name] = true end
for _, name in ipairs(vim.fn.getcompletion("", "event")) do
  if want[name] and not name:match("Cmd$") then
    vim.api.nvim_create_autocmd(name, {
      callback = function(a)
        local ok, data = pcall(vim.deepcopy, vim.v.event)
        _G.evlog[#_G.evlog + 1] = {
          event = a.event,
          buf = a.buf,
          cur = vim.api.nvim_get_current_buf(),
          match = a.match or "",
          data = (ok and type(data) == "table") and data or {},
        }
      end,
    })
  end
end
