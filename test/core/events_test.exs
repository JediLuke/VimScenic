defmodule VimScenic.Core.EventsTest do
  @moduledoc "The table of Vim's events and the rules each has."
  use ExUnit.Case, async: true

  alias VimScenic.Core.Events

  describe "names" do
    test "an event is found by its name in any case, and an old name gives the event it now is" do
      assert Events.canonical("BufEnter") == "BufEnter"
      assert Events.canonical("bufenter") == "BufEnter"
      assert Events.canonical("BUFENTER") == "BufEnter"
      assert Events.canonical(:BufEnter) == "BufEnter"
      assert Events.canonical("BufRead") == "BufReadPost"
      assert Events.canonical("bufcreate") == "BufAdd"
      assert Events.canonical("BufWrite") == "BufWritePre"
      assert Events.canonical("FileEncoding") == "EncodingChanged"
      assert Events.canonical("NoSuchEvent") == nil
      assert Events.canonical("") == nil
    end

    test "there are more names than events, and every event is one of the names" do
      assert length(Events.names()) > length(Events.all())
      assert Events.all() -- Events.names() == []
      assert "BufRead" in Events.names()
      refute "BufRead" in Events.all()
      assert Events.names() == Enum.sort(Events.names())
    end
  end

  describe "the events that fire" do
    test "are events, each with a line that says what it tells of" do
      assert Events.fired() -- Events.all() == []

      for event <- Events.fired() do
        doc = Events.doc(event)
        assert is_binary(doc) and String.length(doc) > 10, event
        refute String.ends_with?(doc, "."), event
      end

      # one that does not fire yet has no line
      refute "FileType" in Events.fired()
      assert Events.doc("FileType") == nil
    end
  end

  describe "the rules" do
    test "what comes from outside is announced whatever handler is running" do
      for event <-
            ~w(ChanClose ChanInfo ChanOpen CmdUndefined FuncUndefined Signal TermRequest TermResponse) do
        assert Events.always?(event), event
      end

      refute Events.always?("BufEnter")
    end

    test "some events never give rise to themselves" do
      for event <-
            ~w(OptionSet DirChanged TextYankPost WinScrolled WinResized WinClosed FileChangedShell) do
        assert Events.single?(event), event
      end

      refute Events.single?("BufEnter")
    end

    test "each lock forbids what Vim forbids, with Vim's error" do
      assert Events.lock("InsertCharPre") == :text
      assert Events.lock("TextYankPost") == :text
      assert Events.lock("WinNewPre") == :layout
      assert Events.lock("FileType") == :buffer
      assert Events.lock("FileChangedShell") == :buffers
      assert Events.lock("BufEnter") == nil

      # the text lock: no change of text, of buffer, of window or of layout
      for action <- [:text, :switch, :layout, :delete], do: assert(Events.forbids?(:text, action))
      # the layout lock: windows stay as they are, text may change
      assert Events.forbids?(:layout, :layout)
      refute Events.forbids?(:layout, :text)
      refute Events.forbids?(:layout, :switch)
      # the buffer locks: no other buffer, and none deleted
      for lock <- [:buffer, :buffers] do
        assert Events.forbids?(lock, :switch)
        assert Events.forbids?(lock, :delete)
        refute Events.forbids?(lock, :text)
        refute Events.forbids?(lock, :layout)
      end

      refute Events.forbids?(nil, :text)

      assert Events.refusal(:text) == "E565: Not allowed to change text or change window"

      assert Events.refusal(:layout) ==
               "E1312: Not allowed to change the window layout in this autocmd"

      assert Events.refusal(:buffer) == "E788: Not allowed to edit another buffer now"
      assert Events.refusal(:buffers) == "E811: Not allowed to change buffer information now"
    end
  end
end
