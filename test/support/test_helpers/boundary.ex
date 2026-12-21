defmodule VimScenic.TestHelpers do
  @moduledoc """
  Helpers the spex may use: a driver that types into the real window and
  reads back what Scenic was told to draw, a reader of the pixels that
  reached the screen, an independent model of the editor to compare it
  with, and throwaway project directories. They go through Scenic, the X
  server and the public API only.
  """

  use Boundary, deps: [VimScenic], exports: [Window, Project, Screen, Model, Grammar]
end
