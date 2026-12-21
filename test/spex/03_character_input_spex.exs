defmodule VimScenic.CharacterInputSpex do
  @moduledoc """
  Every character a keyboard can produce lands in the buffer, once.

  A keyboard does not send characters. It sends a key going down, the
  character that key produces with the modifiers held, and the key coming
  up. The editor must take the character from the middle event and ignore
  the other two for printable keys, while still acting on keys that produce
  no character. A test that only ever sends bare characters would pass
  against an editor that typed every capital twice or not at all, so the
  events here are the ones a real keyboard sends: Shift held for capitals
  and shifted symbols, key events around every character.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Window}

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  @lower "abcdefghijklmnopqrstuvwxyz"
  @upper "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
  @digits "0123456789"
  @plain_symbols "-=[];',./`\\"
  @shifted_symbols "!@#$%^&*()_+{}:\"?~|"

  defp typed(text) do
    Window.start_with(%{})
    Window.keys("i" <> text)

    Window.await(fn -> Window.marked(1) == text <> "|" end, 3_000, fn ->
      "typed #{inspect(text)}, got #{inspect(Window.marked(1))}"
    end)

    assert Window.rows(1) == [text]
  end

  spex "Printable keys", description: "Each printable key types its character exactly once" do
    scenario "letters, digits and symbols" do
      given_ "an empty buffer in insert mode", context do
        {:ok, context}
      end

      then_ "every lowercase letter is typed once", context do
        typed(@lower)
        {:ok, context}
      end

      and_ "every capital, which arrives with Shift held", context do
        typed(@upper)
        {:ok, context}
      end

      and_ "every digit", context do
        typed(@digits)
        {:ok, context}
      end

      and_ "every unshifted symbol", context do
        typed(@plain_symbols)
        {:ok, context}
      end

      and_ "every shifted symbol", context do
        typed(@shifted_symbols)
        {:ok, context}
      end

      and_ "angle brackets, which the key notation has to escape", context do
        Window.start_with(%{})
        Window.keys("ia<lt>b>c")
        Window.await_all_rows(1, ["a<b>c"])
        {:ok, context}
      end

      and_ "spaces, including several in a row and at the ends", context do
        Window.start_with(%{})
        Window.keys("i  a  b  ")
        Window.await(fn -> Window.marked(1) == "  a  b  |" end)
        {:ok, context}
      end
    end

    scenario "a mixed sentence" do
      given_ "an empty buffer", context do
        Window.start_with(%{})
        {:ok, context}
      end

      when_ "a sentence with capitals, punctuation and digits is typed", context do
        Window.keys("iThe Quick (brown) fox: 42 jumps_over \"lazy\" dogs & cats!")
        {:ok, context}
      end

      then_ "it is on screen exactly as typed", context do
        Window.await_all_rows(1, ["The Quick (brown) fox: 42 jumps_over \"lazy\" dogs & cats!"])
        {:ok, context}
      end
    end
  end

  spex "Characters from outside the keymap", description: "Composed and non-ASCII input" do
    scenario "characters that arrive as a codepoint alone" do
      given_ "an empty buffer in insert mode", context do
        Window.start_with(%{})
        Window.keys("i")
        {:ok, context}
      end

      when_ "an input method delivers accented, Greek and Cyrillic letters", context do
        for char <- ~w(é ü ß ñ λ Ж ø) do
          Window.raw({:codepoint, {char, []}})
        end

        {:ok, context}
      end

      then_ "each is in the buffer, one column wide", context do
        Window.await(fn -> Window.marked(1) == "éüßñλЖø|" end, 3_000, fn -> Window.marked(1) end)
        assert Window.rows(1) == ["éüßñλЖø"]
        assert Window.cursor(1) == %{row: 0, col: 7, shape: :bar}
        {:ok, context}
      end

      and_ "Backspace removes one whole character", context do
        Window.keys("<BS>")
        Window.await(fn -> Window.marked(1) == "éüßñλЖ|" end)
        {:ok, context}
      end
    end

    scenario "a character with a combining mark is one character" do
      given_ "insert mode", context do
        Window.start_with(%{})
        Window.keys("i")
        {:ok, context}
      end

      when_ "e followed by a combining acute accent arrives as one cluster", context do
        Window.raw({:codepoint, {"é", []}})
        Window.keys("x")
        {:ok, context}
      end

      then_ "the caret is two columns in, not three", context do
        Window.await(fn -> Window.cursor(1) == %{row: 0, col: 2, shape: :bar} end)
        Window.keys("<BS><BS>")
        Window.await_all_rows(1, [""])
        {:ok, context}
      end
    end
  end

  spex "Keys that are not characters", description: "Key events alone type nothing" do
    scenario "a key event without its character types nothing" do
      given_ "insert mode", context do
        Window.start_with(%{})
        Window.keys("i")
        {:ok, context}
      end

      when_ "only the press and release of the A key arrive", context do
        Window.raw({:key, {:key_a, 1, []}})
        Window.raw({:key, {:key_a, 0, []}})
        {:ok, context}
      end

      then_ "nothing was typed and the mode did not change", context do
        Window.await_all_rows(1, [""])
        assert Window.mode(1) == "INSERT"
        {:ok, context}
      end
    end

    scenario "modifier keys on their own do nothing" do
      given_ "insert mode with some text", context do
        Window.start_with(%{})
        Window.keys("iab")
        {:ok, context}
      end

      when_ "Shift, Ctrl, Alt and Meta are pressed and released alone", context do
        for key <- [
              :key_leftshift,
              :key_rightshift,
              :key_leftctrl,
              :key_rightctrl,
              :key_leftalt,
              :key_rightalt,
              :key_leftmeta
            ] do
          Window.raw({:key, {key, 1, []}})
          Window.raw({:key, {key, 0, []}})
        end

        {:ok, context}
      end

      then_ "the text and the mode are as they were", context do
        Window.await_all_rows(1, ["ab"])
        assert Window.mode(1) == "INSERT"
        refute Window.error?()
        {:ok, context}
      end
    end

    scenario "a held key repeats" do
      given_ "ten characters", context do
        Window.start_with(%{})
        Window.keys("i0123456789")
        Window.await_all_rows(1, ["0123456789"])
        {:ok, context}
      end

      when_ "Backspace is held: one press, three repeats, one release", context do
        Window.raw({:key, {:key_backspace, 1, []}})
        for _ <- 1..3, do: Window.raw({:key, {:key_backspace, 2, []}})
        Window.raw({:key, {:key_backspace, 0, []}})
        {:ok, context}
      end

      then_ "four characters are gone: the release deleted nothing", context do
        Window.await_all_rows(1, ["012345"])
        {:ok, context}
      end

      and_ "a held arrow key moves once per repeat", context do
        Window.raw({:key, {:key_left, 1, []}})
        for _ <- 1..2, do: Window.raw({:key, {:key_left, 2, []}})
        Window.raw({:key, {:key_left, 0, []}})
        Window.await_cursor(1, {0, 3})
        {:ok, context}
      end

      and_ "a held letter types once per character sent", context do
        Window.raw({:key, {:key_z, 1, []}})
        Window.raw({:codepoint, {"z", []}})

        for _ <- 1..3 do
          Window.raw({:key, {:key_z, 2, []}})
          Window.raw({:codepoint, {"z", []}})
        end

        Window.raw({:key, {:key_z, 0, []}})
        Window.await_all_rows(1, ["012zzzz345"])
        {:ok, context}
      end
    end

    scenario "the keypad Enter and the main Enter both break the line" do
      given_ "insert mode", context do
        Window.start_with(%{})
        Window.keys("ia")
        {:ok, context}
      end

      when_ "the keypad Enter is pressed", context do
        Window.raw({:key, {:key_kpenter, 1, []}})
        Window.raw({:key, {:key_kpenter, 0, []}})
        Window.keys("b")
        {:ok, context}
      end

      then_ "there are two lines", context do
        Window.await_all_rows(1, ["a", "b"])
        {:ok, context}
      end
    end
  end

  spex "Characters in normal mode", description: "A shifted key is a different command" do
    scenario "capitals are their own commands" do
      given_ "three lines with the cursor on the first", context do
        Window.start_marked("|one\ntwo\nthree")
        {:ok, context}
      end

      when_ "G is pressed, with Shift held as a keyboard does", context do
        Window.keys("G")
        {:ok, context}
      end

      then_ "the cursor is on the last line: G was not taken for g", context do
        Window.await_marked("one\ntwo\n|three")
        {:ok, context}
      end

      and_ "x deletes a character while X deletes the one before", context do
        Window.keys("lX")
        Window.await_marked("one\ntwo\n|hree")
        {:ok, context}
      end
    end
  end
end
