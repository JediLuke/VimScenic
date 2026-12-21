defmodule VimScenic do
  @moduledoc """
  A keyboard-first, modal editor built on Scenic.

  The pieces, from the inside out:

    * `VimScenic.Core` — pure editing logic. No processes, no Scenic.
    * `VimScenic.Runtime` — the workspace process, one process per open
      document, and the commands.
    * `VimScenic.Providers` — the rows behind list buffers: tree, search
      results, changed files.
    * `VimScenic.Adapters` — files, Git, the clipboard, syntax colouring.
    * `VimScenic.GUI` — the window. It draws what is published and forwards
      input; it holds no editor state.

  Two modules are the public surface: `VimScenic.API` drives the editor and
  `VimScenic.Semantic` describes what is on screen. Black-box tests (spex)
  compile into a boundary that can reach only those two.
  """

  use Boundary, deps: [], exports: [API, Semantic]
end
