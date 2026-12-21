defmodule VimScenic.Core.Provider do
  @moduledoc """
  A source of rows for a read-only list buffer: the file tree, search
  results, the changed-files list.

  A list buffer is an ordinary buffer in an ordinary pane, so `j`, `k`, `gg`,
  `/` and counts work in it for free. What the provider adds is the rows
  themselves, a keymap local to the buffer (Enter opens, `dd` dismisses), and
  what those keys do.

  Each row has an `id` that survives a refresh, so the cursor stays on the
  same thing when the rows around it change.

  Callbacks return effects for the runtime to carry out:

    * `{:job, tag, fun}` — run `fun` off the document process; its result
      comes back to `handle/3` as `{:job, tag, result}`
    * `{:after, ms, message}` — deliver `message` to `handle/3` later
    * `{:select, row_id}` — put the cursor on a row
    * anything else is passed to the workspace (`{:open, path, opts}`,
      `{:message, text}`, `{:error, text}`)
  """

  alias VimScenic.Core.Keymap

  @type row :: %{
          required(:id) => term,
          required(:text) => String.t(),
          optional(:spans) => [{non_neg_integer, pos_integer, atom}],
          optional(:bg) => atom | nil,
          optional(:data) => term
        }

  @type effect :: term

  @callback init(args :: term) :: {state :: term, [effect]}
  @callback rows(state :: term) :: [row]
  @callback title(state :: term) :: String.t()
  @callback keymap() :: Keymap.t()
  @callback handle(message :: term, row :: row | nil, state :: term) :: {state :: term, [effect]}

  @doc "The effects a provider's document handles itself."
  def local_effect?({:job, _, _}), do: true
  def local_effect?({:after, _, _}), do: true
  def local_effect?({:select, _}), do: true
  def local_effect?(_), do: false
end
