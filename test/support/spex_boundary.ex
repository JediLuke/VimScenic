defmodule VimScenic.Spex do
  @moduledoc """
  The boundary every spex compiles into.

  A spex exercises the editor as a person does: keys and clicks go in
  through the window, and what Scenic was given to draw comes out. It would
  prove nothing if a scenario could set itself up, or make an assertion
  pass, by calling a reducer or a process directly, so this boundary can
  reach only `VimScenic`'s exports (the public API and the semantic layer)
  and the test helpers.
  """

  use Boundary, deps: [VimScenic, VimScenic.TestHelpers], exports: []
end
