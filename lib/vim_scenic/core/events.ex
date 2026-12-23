defmodule VimScenic.Core.Events do
  @moduledoc """
  The names of Vim's autocommand events, and the rules each event has.

  The names are those of the Neovim release the parity plan is pinned to,
  the old ones it still accepts among them (`BufRead` stands for
  `BufReadPost`): `priv/events.exs`, written by
  `scripts/parity/events_table.py` from Neovim's own list. The rules are the
  ones its manual gives event by event (`autocmd.txt`): which events are
  announced even while a handler that did not ask for nesting is running,
  which never give rise to themselves, and what the handlers of an event are
  not allowed to do.

  Which of them VimScenic fires so far is `fired/0`; the bus that fires
  them is `VimScenic.Runtime.Events`.
  """

  @table Path.join(:code.priv_dir(:vim_scenic), "events.exs")
  @external_resource @table
  @rows @table |> Code.eval_file() |> elem(0)

  @names Map.new(@rows)
  @folded Map.new(@rows, fn {name, event} -> {String.downcase(name), event} end)

  # "This is triggered even when inside an autocommand defined without
  # autocmd-nested": what comes from outside the editor is not to be lost.
  @always ~w(ChanClose ChanInfo ChanOpen CmdUndefined FuncUndefined Signal TermRequest TermResponse)

  # "Non-recursive (event cannot trigger itself)."
  @single ~w(CompleteChanged DirChanged DirChangedPre FileChangedShell OptionSet TextPutPost
             TextPutPre TextYankPost WinClosed WinResized WinScrolled)

  # What the handlers of an event may not do:
  #   :text     change any text, show another buffer, go to another window
  #   :layout   open, close or resize a window
  #   :buffer   show another buffer or go to another window
  #   :buffers  show, leave or delete a buffer
  @locks %{
    "CompleteChanged" => :text,
    "InsertCharPre" => :text,
    "TextPutPost" => :text,
    "TextPutPre" => :text,
    "TextYankPost" => :text,
    "DiffUpdated" => :layout,
    "TabClosedPre" => :layout,
    "WinNewPre" => :layout,
    "FileChangedRO" => :buffer,
    "FileType" => :buffer,
    "FileChangedShell" => :buffers
  }

  @messages %{
    text: "E565: Not allowed to change text or change window",
    layout: "E1312: Not allowed to change the window layout in this autocmd",
    buffer: "E788: Not allowed to edit another buffer now",
    buffers: "E811: Not allowed to change buffer information now"
  }

  # The events VimScenic fires, each with what it tells of: the line `:help`
  # shows for it. A name that is not here is still one a handler can be
  # given to: it fires from the step that builds what it is about.
  @docs %{
    "BufAdd" => "A buffer was added to the list :ls shows",
    "BufDelete" => "A buffer is about to be deleted from the list :ls shows",
    "BufEnter" => "A buffer was entered: it is the current buffer now",
    "BufHidden" => "No window shows a buffer any more, and the buffer is still there",
    "BufLeave" => "The current buffer is about to be left for another",
    "BufNew" => "A buffer was made",
    "BufNewFile" => "A file that does not exist yet was started",
    "BufReadPost" => "A file was read into a buffer",
    "BufReadPre" => "A file is about to be read into a buffer",
    "BufUnload" => "A buffer's text is about to be given up",
    "BufWinEnter" => "A buffer was shown in a window",
    "BufWinLeave" => "A buffer is about to leave the last window that shows it",
    "BufWipeout" => "A buffer is about to go for good",
    "BufWriteCmd" => "The buffer is to be written, and the handler writes it in the editor's place",
    "BufWritePost" => "The buffer was written to its file",
    "BufWritePre" => "The buffer is about to be written; an error in a handler calls the write off",
    "CmdlineChanged" => "The text of the command line changed",
    "CmdlineEnter" => "The command line was opened",
    "CmdlineLeave" =>
      "The command line is about to close; a handler may call the command off (abort)",
    "CmdlineLeavePre" => "The command line is about to close, before CmdlineLeave",
    "CursorHold" => "No key was typed for 'updatetime' milliseconds in Normal mode",
    "CursorMoved" => "The cursor moved in Normal or Visual mode, or the line it is on was changed",
    "CursorMovedI" => "The cursor moved in Insert mode",
    "DirChanged" => "The working directory was changed",
    "DirChangedPre" => "The working directory is about to be changed",
    "ExitPre" => "The editor is about to stop",
    "FileChangedShell" =>
      "A file changed outside the editor under unsaved changes; v:fcs_choice decides what happens",
    "FileChangedShellPost" => "A file that changed outside the editor was read again",
    "InsertCharPre" =>
      "A character typed in Insert mode is about to go in; a handler may change v:char",
    "InsertEnter" => "Insert mode is being entered",
    "InsertLeave" => "Insert mode was left",
    "InsertLeavePre" => "Insert mode is about to be left",
    "MarkSet" =>
      "A mark a-z or A-Z was set or deleted; the pattern is its name, and v:event says where",
    "ModeChanged" => "The mode changed; the pattern is old:new, as n:i",
    "RecordingEnter" => "Keys begin to be recorded into a register (q)",
    "RecordingLeave" =>
      "Recording is ending; v:event has the register's name and the keys that were recorded",
    "OptionSet" =>
      "An option was set; the pattern is its name, and v:option_new and v:option_old its values",
    "SafeState" => "Nothing is half typed and the editor is about to wait for a key",
    "TextChanged" => "The text was changed in Normal mode",
    "TextChangedI" => "The text was changed in Insert mode",
    "TextYankPost" =>
      "Text was yanked or deleted into a register; v:event says which text and register",
    "VimEnter" => "The editor has started and init.exs has been read",
    "VimLeave" => "The editor is stopping, after VimLeavePre",
    "VimLeavePre" => "The editor is stopping",
    "VimResized" => "The editor's window changed size",
    "WinClosed" => "A window is about to close; the pattern is its id",
    "WinEnter" => "A window was entered: it is the current window now",
    "WinLeave" => "The current window is about to be left",
    "WinNew" => "A window was made",
    "WinResized" => "Windows changed size; v:event.windows lists their ids",
    "WinScrolled" =>
      "A window shows another part of its buffer, or changed size; v:event says by how much"
  }

  for name <- Map.keys(@docs), not is_map_key(@names, name) or @names[name] != name do
    raise "VimScenic.Core.Events describes #{name}, which is not one of Vim's events"
  end

  @fired @docs |> Map.keys() |> Enum.sort()

  @doc "Every name an event can be called by."
  @spec names() :: [String.t()]
  def names, do: @names |> Map.keys() |> Enum.sort()

  @doc "Every event, under its own name."
  @spec all() :: [String.t()]
  def all, do: @names |> Map.values() |> Enum.uniq() |> Enum.sort()

  @doc """
  The event a name stands for, or `nil` when it is no event's name. Case is
  ignored, as Vim ignores it, and an old name gives the event it now is.

      canonical("bufenter")  #=> "BufEnter"
      canonical("BufRead")   #=> "BufReadPost"
  """
  @spec canonical(String.t() | atom) :: String.t() | nil
  def canonical(name) when is_atom(name), do: canonical(Atom.to_string(name))
  def canonical(name) when is_binary(name), do: @names[name] || @folded[String.downcase(name)]

  @doc "The events VimScenic fires so far."
  @spec fired() :: [String.t()]
  def fired, do: @fired

  @doc "What an event VimScenic fires tells of, in a line, or `nil` for one it does not fire."
  @spec doc(String.t()) :: String.t() | nil
  def doc(event), do: @docs[event]

  @doc "Whether the event is announced even inside a handler that did not ask for nesting."
  @spec always?(String.t()) :: boolean
  def always?(event), do: event in @always

  @doc "Whether the event never gives rise to itself."
  @spec single?(String.t()) :: boolean
  def single?(event), do: event in @single

  @doc "What the event's handlers may not do: `:text`, `:layout`, `:buffer`, `:buffers`, or `nil`."
  @spec lock(String.t()) :: :text | :layout | :buffer | :buffers | nil
  def lock(event), do: @locks[event]

  @doc "Vim's error for doing what a lock forbids."
  @spec refusal(:text | :layout | :buffer | :buffers) :: String.t()
  def refusal(lock), do: Map.fetch!(@messages, lock)

  @doc """
  Whether a lock forbids an action: `:text` (changing text), `:switch`
  (showing another buffer or going to another window), `:layout` (opening,
  closing or resizing a window) or `:delete` (deleting a buffer).
  """
  @spec forbids?(atom, :text | :switch | :layout | :delete) :: boolean
  def forbids?(:text, action), do: action in [:text, :switch, :layout, :delete]
  def forbids?(:layout, action), do: action == :layout
  def forbids?(:buffer, action), do: action in [:switch, :delete]
  def forbids?(:buffers, action), do: action in [:switch, :delete]
  def forbids?(_lock, _action), do: false
end
