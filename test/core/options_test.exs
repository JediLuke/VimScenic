defmodule VimScenic.Core.OptionsTest do
  @moduledoc "The option registry, and how a buffer reads an option through its stores."
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias VimScenic.Core.{Buffer, Options}

  doctest VimScenic.Core.Options

  describe "the registry" do
    test "has every option once, by its name and by its short name" do
      names = Enum.map(Options.all(), & &1.name)
      assert names == Enum.uniq(names)
      assert length(names) > 350

      for option <- Options.all() do
        assert Options.fetch(option.name) == {:ok, option}
        if option.short, do: assert(Options.fetch(option.short) == {:ok, option})
      end
    end

    test "a default is a value the option can hold" do
      for option <- Options.all(), option.default != nil do
        assert Options.check(option, option.default) == :ok, option.name

        case option.type do
          :boolean -> assert is_boolean(option.default)
          :number -> assert is_integer(option.default)
          :string -> assert is_binary(option.default)
        end
      end
    end

    test "the options VimScenic has built each say what they do" do
      assert Enum.map(Options.built(), & &1.name) |> Enum.sort() ==
               ~w(autoindent clipboard expandtab ignorecase imcmdline imdisable iminsert imsearch
                  jumpoptions keymodel langmap langnoremap langremap maxmapdepth maxmempattern
                  redrawtime regexpengine
                  scrolloff selection selectmode shiftwidth smartcase startofline tabstop timeout
                  timeoutlen ttimeout ttimeoutlen updatetime)

      for option <- Options.built(), do: assert(String.length(option.doc) > 10)
    end

    test "says nothing of the machine it was written on" do
      for option <- Options.all(), is_binary(option.default) do
        refute option.default =~ ~r{/home/|/Users/|nonexistent}, option.name
      end
    end
  end

  describe "a value from text" do
    test "is cast to the option's type, and refused with the start of Vim's message" do
      {:ok, ts} = Options.fetch("ts")
      assert Options.cast(ts, "4") == {:ok, 4}
      assert Options.cast(ts, "0") == {:error, "E487: Argument must be positive"}
      assert Options.cast(ts, "x") == {:error, "E521: Number required after ="}
      assert Options.cast(ts, "") == {:error, "E521: Number required after ="}
      {:ok, et} = Options.fetch("et")
      assert Options.cast(et, "1") == {:error, "E474: Invalid argument"}
      {:ok, fo} = Options.fetch("fo")
      assert Options.cast(fo, "tcq") == {:ok, "tcq"}
    end
  end

  # An option and some of the three stores it can have a value in.
  defp scenario do
    gen all(
          option <- member_of(Enum.filter(Options.all(), &(&1.type == :number))),
          window <- one_of([constant(nil), integer(1..100)]),
          buffer <- one_of([constant(nil), integer(101..200)]),
          global <- one_of([constant(nil), integer(201..300)])
        ) do
      {option, window, buffer, global}
    end
  end

  property "an option is read from the window, then the buffer, then the global value, then its default" do
    check all({option, window, buffer, global} <- scenario()) do
      buf =
        "text"
        |> Buffer.from_string()
        |> Buffer.attach(:w)
        |> Buffer.put_option({:window, :w}, option.name, window)
        |> Buffer.put_option(:local, option.name, buffer)
        |> Buffer.put_option(:global, option.name, global)

      assert Buffer.option(buf, :w, option.name) == (window || buffer || global || option.default)
      # read for the buffer alone, the window's value is not seen
      assert Buffer.option(buf, option.name) == (buffer || global || option.default)
      # a view that is not there reads as the buffer does
      assert Buffer.option(buf, :other, option.name) == (buffer || global || option.default)
    end
  end

  property "taking a value away lets the one behind it show through" do
    check all({option, window, buffer, global} <- scenario()) do
      buf =
        "text"
        |> Buffer.from_string()
        |> Buffer.attach(:w)
        |> Buffer.put_option({:window, :w}, option.name, window)
        |> Buffer.put_option(:local, option.name, buffer)
        |> Buffer.put_option(:global, option.name, global)

      buf = Buffer.put_option(buf, {:window, :w}, option.name, nil)
      assert Buffer.option(buf, :w, option.name) == (buffer || global || option.default)
      buf = Buffer.put_option(buf, :local, option.name, nil)
      assert Buffer.option(buf, :w, option.name) == (global || option.default)
      buf = Buffer.put_option(buf, :global, option.name, nil)
      assert Buffer.option(buf, :w, option.name) == option.default
    end
  end

  test "a view made from another starts with that view's options, and they are then its own" do
    buf =
      "text"
      |> Buffer.from_string()
      |> Buffer.attach(:a)
      |> Buffer.put_option({:window, :a}, "scrolloff", 5)
      |> Buffer.attach(:b, from: :a)

    assert Buffer.option(buf, :b, "scrolloff") == 5
    buf = Buffer.put_option(buf, {:window, :b}, "scrolloff", 1)
    assert Buffer.option(buf, :a, "scrolloff") == 5
    assert Buffer.option(buf, :b, "scrolloff") == 1
  end

  test "'shiftwidth' of 0 stands for 'tabstop'" do
    buf =
      "x"
      |> Buffer.from_string(options: %{"shiftwidth" => 0, "tabstop" => 3, "expandtab" => true})
      |> Buffer.attach(:v)

    {buf, _} = Buffer.apply(buf, :v, {:operate, :indent, :line, nil})
    assert VimScenic.Core.Text.lines(buf.text) == ["   x"]
  end
end
