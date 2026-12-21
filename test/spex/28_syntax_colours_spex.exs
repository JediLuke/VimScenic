defmodule VimScenic.SyntaxColoursSpex do
  @moduledoc """
  Code is coloured by what it is.

  This reads pixels. Whether a keyword is coloured is not something the
  editor can vouch for by saying so; it is whether the glyphs of `def` on
  the screen are painted in a different colour from the glyphs of a name
  beside them. The checks compare colours with each other and never with a
  theme, so they hold whatever the palette is.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Screen, Window}

  @moduletag timeout: 120_000

  unless Screen.available?() do
    @moduletag skip: "the screen cannot be read here: this needs an X display and python-xlib"
  end

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  @elixir """
  defmodule Shop do
    # a comment about it
    def total(items), do: "a string"
    @limit 100
  end
  """

  # The colour the glyph in a cell is painted in.
  defp ink(shot, pane \\ 1, row, col), do: Screen.cell(shot, pane, row, col).ink

  defp differ?(a, b), do: a != nil and b != nil and Screen.distance(a, b) > 45
  defp alike?(a, b), do: a != nil and b != nil and Screen.distance(a, b) < 30

  # Colouring is computed off to the side and arrives a moment after the
  # text: wait until two cells that should differ do.
  defp coloured(pane \\ 1, a, b) do
    Screen.await(fn shot ->
      {ra, ca} = a
      {rb, cb} = b
      differ?(ink(shot, pane, ra, ca), ink(shot, pane, rb, cb))
    end)
  end

  spex "Elixir is coloured", description: "Keywords, names, strings and comments look different" do
    scenario "each kind of token has its own colour" do
      given_ "an Elixir file", context do
        Window.start_with(%{"shop.ex" => @elixir}, open: "shop.ex")
        Window.keys("G")
        {:ok, context}
      end

      when_ "it has been on screen for a moment", context do
        #   def total(items), do: "a string"
        #   2^^      t at 6            string from 24
        {:ok, Map.put(context, :shot, coloured({2, 2}, {2, 6}))}
      end

      then_ "the keyword def and the name after it are different colours", context do
        assert differ?(ink(context.shot, 2, 2), ink(context.shot, 2, 6))
        {:ok, context}
      end

      and_ "the three letters of def are one colour", context do
        assert alike?(ink(context.shot, 2, 2), ink(context.shot, 2, 3))
        assert alike?(ink(context.shot, 2, 3), ink(context.shot, 2, 4))
        {:ok, context}
      end

      and_ "defmodule on the first line is the same colour as def: both are keywords", context do
        assert alike?(ink(context.shot, 0, 0), ink(context.shot, 2, 2))
        {:ok, context}
      end

      and_ "the comment, the string and the module name each differ from the keyword and from each other",
           context do
        keyword = ink(context.shot, 2, 2)
        comment = ink(context.shot, 1, 4)
        string = ink(context.shot, 2, 27)
        module = ink(context.shot, 0, 10)

        for {name, colour} <- [comment: comment, string: string, module: module] do
          assert differ?(keyword, colour), "#{name} is drawn like a keyword"
        end

        assert differ?(comment, string)
        assert differ?(comment, module)
        assert differ?(string, module)
        {:ok, context}
      end

      and_ "every letter of the comment is the comment's colour", context do
        comment = ink(context.shot, 1, 4)
        for col <- [6, 8, 10, 14, 16], do: assert(alike?(comment, ink(context.shot, 1, col)))
        {:ok, context}
      end
    end

    scenario "colouring does not change the text" do
      given_ "an Elixir file, coloured", context do
        Window.start_with(%{"shop.ex" => @elixir}, open: "shop.ex")
        Window.keys("G")
        coloured({2, 2}, {2, 6})
        {:ok, context}
      end

      then_ "the rows are the file's lines and the buffer is unmodified", context do
        assert Window.rows(1) == String.split(String.trim_trailing(@elixir, "\n"), "\n")
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "colours follow the text as it is edited" do
      given_ "an empty Elixir file", context do
        Window.start_with(%{"new.ex" => ""}, open: "new.ex")
        {:ok, context}
      end

      when_ "code is typed", context do
        Window.keys("idef hello(name), do: name<Esc>o<Esc>")
        {:ok, context}
      end

      then_ "the keyword just typed is coloured as a keyword", context do
        shot = coloured({0, 0}, {0, 4})
        assert alike?(ink(shot, 0, 0), ink(shot, 0, 2))
        {:ok, Map.put(context, :keyword, ink(shot, 0, 0))}
      end

      and_ "when the word stops being a keyword, it stops being coloured as one", context do
        # def -> deff: an ordinary name
        Window.keys("ggeaf<Esc>G")
        shot = Screen.await(fn shot -> differ?(context.keyword, ink(shot, 0, 0)) end)
        assert differ?(context.keyword, ink(shot, 0, 0))
        {:ok, context}
      end
    end

    scenario "two panes on one file are both coloured" do
      given_ "an Elixir file in two panes", context do
        Window.start_with(%{"shop.ex" => @elixir}, open: "shop.ex")
        Window.keys(":vs<CR>G")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        {:ok, Map.put(context, :panes, Window.pane_ids())}
      end

      then_ "the keyword differs from the name in each of them", context do
        for pane <- context.panes do
          shot = coloured(pane, {2, 2}, {2, 6})
          assert differ?(ink(shot, pane, 2, 2), ink(shot, pane, 2, 6))
        end

        {:ok, context}
      end
    end
  end

  spex "What is and is not coloured", description: "Other languages, plain text, files too large" do
    scenario "a plain text file is one colour" do
      given_ "a text file whose words would be keywords in code", context do
        Window.start_with(%{"notes.txt" => "\ndef end if \"quoted\" # hash 100\n"},
          open: "notes.txt"
        )

        Process.sleep(400)
        {:ok, Map.put(context, :shot, Screen.grab())}
      end

      then_ "every word is drawn in the same colour", context do
        # def(0) end(4) if(8) "quoted"(11) #(20) hash(22) 100(27)
        inks = for col <- [0, 4, 8, 12, 22, 27], do: ink(context.shot, 1, col)
        assert Enum.all?(inks, &(&1 != nil))
        for a <- inks, b <- inks, do: assert(alike?(a, b))
        {:ok, context}
      end
    end

    scenario "a file with an unknown extension is plain, and nothing complains" do
      given_ "a file ending in .zzz with Elixir in it", context do
        Window.start_with(%{"odd.zzz" => "\ndef total(items), do: 1\n"}, open: "odd.zzz")
        Process.sleep(400)
        {:ok, Map.put(context, :shot, Screen.grab())}
      end

      then_ "def is the colour of the name beside it", context do
        assert alike?(ink(context.shot, 1, 0), ink(context.shot, 1, 4))
        refute Window.error?()
        {:ok, context}
      end
    end

    scenario "JSON, JavaScript, C and Erlang are coloured too" do
      given_ "a file in each language", context do
        Window.start_with(%{
          "data.json" => "\n{\"name\": \"value\", \"count\": 12}\n",
          # one-letter names and one-digit numbers, which the lexers hand
          # over in a different shape from longer tokens
          "app.js" => "\nfunction f(x) { var i = 1; return \"hi\"; }\n",
          "main.c" => "\nint main(void) { return \"s\"[0]; }\n",
          "mod.erl" => "\nstart(X) -> 1, \"text\".\n"
        })

        {:ok, context}
      end

      then_ "in each, a keyword or name is a different colour from a string", context do
        # {file, a column in a keyword or name, a column inside a string}
        for {file, word, string} <- [
              {"data.json", 22, 12},
              {"app.js", 0, 35},
              {"main.c", 0, 26},
              {"mod.erl", 0, 17}
            ] do
          Window.keys(":e #{file}<CR>")
          Window.await_status(1, file)
          shot = coloured({1, word}, {1, string})
          assert differ?(ink(shot, 1, word), ink(shot, 1, string)), "#{file} is not coloured"
        end

        {:ok, context}
      end
    end

    scenario "a very large file is still coloured, a line at a time" do
      given_ "an Elixir file of 25,000 lines", context do
        text = "\ndef total(items), do: 1\n" <> String.duplicate("x = 1\n", 25_000)
        Window.start_with(%{"huge.ex" => text}, open: "huge.ex")
        {:ok, context}
      end

      then_ "the keyword on screen is coloured", context do
        shot = coloured({1, 0}, {1, 4})
        assert differ?(ink(shot, 1, 0), ink(shot, 1, 4))
        {:ok, context}
      end

      and_ "so is a line at the far end, as soon as it is shown", context do
        Window.keys("Godef last(x), do: x<Esc>zb")
        row = Window.await(fn -> Enum.find_index(Window.rows(1), &(&1 == "def last(x), do: x")) end)
        shot = coloured({row, 0}, {row, 4})
        assert differ?(ink(shot, row, 0), ink(shot, row, 4))
        {:ok, context}
      end
    end

    scenario "a line of a thousand bytes or more is left plain" do
      given_ "an Elixir file whose second line is very long", context do
        long = "def total(items), do: [" <> String.duplicate("1, ", 400) <> "1]"

        Window.start_with(%{"wide.ex" => "\n" <> long <> "\ndef short(x), do: x\n"},
          open: "wide.ex"
        )

        {:ok, context}
      end

      then_ "the short line is coloured and the long one is not", context do
        shot = coloured({2, 0}, {2, 4})
        assert differ?(ink(shot, 2, 0), ink(shot, 2, 4))
        assert alike?(ink(shot, 1, 0), ink(shot, 1, 4))
        {:ok, context}
      end
    end
  end
end
