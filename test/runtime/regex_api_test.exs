defmodule VimScenic.Runtime.RegexApiTest do
  @moduledoc "Vim's patterns for scripts: what `vim.regex()` is in Neovim."
  use VimScenic.EditorCase

  import VimScenic.API

  test "regex/1 makes a pattern ready, or says what is wrong with it" do
    assert {:ok, _} = regex("\\<foo\\>")
    assert regex("\\(") == {:error, "E54: Unmatched \\("}
  end

  test "regex_match/2 says where a pattern first matches in a string, in bytes" do
    {:ok, word} = regex("\\<\\k\\+\\>")
    assert regex_match(word, "  über x") == {2, 7}
    assert regex_match("b", "abc") == {1, 2}
    assert regex_match("^abc$", "abc") == {0, 3}
    assert regex_match("z", "abc") == nil
    assert regex_match("\\(", "abc") == {:error, "E54: Unmatched \\("}
  end

  test "it matches case, whatever 'ignorecase' says" do
    set_option("ignorecase", true)
    assert regex_match("foo", "Foo foo") == {4, 7}
    assert regex_match("\\cfoo", "Foo foo") == {0, 3}
  end

  test "regex_match_line/4 looks at a line of a buffer, or at a part of it" do
    keys("ione two one<CR>three<Esc>")
    assert regex_match_line("one", 1) == {0, 3}
    assert regex_match_line("one", nil, 1, {1, 11}) == {7, 10}
    assert regex_match_line("t\\w\\+", 2) == {0, 5}
    assert regex_match_line("one", 2) == nil
    assert {:error, "E966" <> _} = regex_match_line("one", 9)
    assert {:error, "E86" <> _} = regex_match_line("one", 99, 1)
  end
end
