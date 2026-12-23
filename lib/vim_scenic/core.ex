defmodule VimScenic.Core do
  @moduledoc """
  The editor with nothing attached: text, edits, motions, the Vim grammar,
  layout, frames, fuzzy matching, diff alignment.

  Everything in here is a pure function of its arguments. There is no
  process, no file, no clock and no Scenic. The boundary is strict, so a
  reference from this namespace to any other application fails the build;
  that is what keeps the whole grammar testable in milliseconds.
  """

  use Boundary,
    type: :strict,
    deps: [],
    exports: [
      Buffer,
      Buffer.View,
      Diff,
      Edit,
      Ex,
      Ex.Table,
      Frame,
      Fuzzy,
      Glob,
      Jumps,
      Keymap,
      Keys,
      Langmap,
      Marks,
      Layout,
      Maps,
      Menu,
      Motion,
      Events,
      Options,
      Pattern,
      Provider,
      Registers,
      Text,
      TextObject,
      Typeahead,
      VimRegex,
      Vim,
      Vim.Help,
      Vim.Table
    ]
end
