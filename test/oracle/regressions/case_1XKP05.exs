%{
  keys: "cgg<Esc>u<C-r>",
  opts: [],
  expected: %{
    mode: "n",
    lines: ["", "", "", ""],
    cursor: {0, 0},
    registers: %{"\"" => {["", "", ""], :line}, "1" => {["", "", ""], :line}},
    top: 0
  },
  fixture: {["", "", "", "", "", ""], {2, 0}},
  neovim: "v0.13.0"
}
