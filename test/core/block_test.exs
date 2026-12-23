defmodule VimScenic.Core.BlockTest do
  @moduledoc """
  The part of a line that lies in a block (`VimScenic.Core.Block`, Vim's
  `block_prep`): which characters are in it, and what becomes of a tab
  that an edge cuts. (That the editor's block commands do with it what
  Neovim does is `test/oracle/visual_block_test.exs`.)
  """
  use ExUnit.Case, async: true

  alias VimScenic.Core.Block

  describe "prep/5" do
    test "the characters between two screen columns" do
      bd = Block.prep("one two three", 4, 6, 8)
      assert {bd.textcol, bd.textlen, bd.startspaces, bd.endspaces} == {4, 3, 0, 0}
      assert {bd.start_vcol, bd.end_vcol} == {4, 7}
      refute bd.short?
    end

    test "a line that ends inside the block is short, and keeps what it has" do
      bd = Block.prep("one", 1, 5, 8)
      assert {bd.textcol, bd.textlen, bd.short?} == {1, 2, true}
      # (spaces up to the right edge only where they are asked for: an append)
      assert bd.endspaces == 0
      assert Block.prep("one", 1, 5, 8, op: :append).endspaces == 3
    end

    test "a line that ends before the block has nothing in it" do
      bd = Block.prep("ab", 4, 6, 8)
      assert {bd.textlen, bd.short?, bd.textcol} == {0, true, 2}
      # (for a yank, the cells of the block: `p` puts them back as spaces)
      assert bd.endspaces == 3
      assert Block.prep("ab", 4, 6, 8, is_del: true).endspaces == 0
    end

    test "a tab that the left edge cuts is made up with spaces" do
      # a\tb: the tab is cells 1 to 7, `b` is cell 8
      bd = Block.prep("a\tb", 3, 8, 8)
      assert {bd.textcol, bd.textlen, bd.startspaces} == {2, 1, 5}
      # for a delete the tab is taken whole, and what was outside is put back
      bd = Block.prep("a\tb", 3, 8, 8, is_del: true)
      assert {bd.textcol, bd.textlen, bd.startspaces} == {1, 2, 2}
    end

    test "a tab that the right edge cuts" do
      bd = Block.prep("a\tb", 0, 3, 8)
      # for a yank: the character before it, and the cells of the tab inside
      assert {bd.textcol, bd.textlen, bd.endspaces} == {0, 1, 3}
      # for a delete: the tab too, and the cells of it that were outside
      bd = Block.prep("a\tb", 0, 3, 8, is_del: true)
      assert {bd.textcol, bd.textlen, bd.endspaces} == {0, 2, 4}
    end

    test "a block that lies inside one tab" do
      bd = Block.prep("\tx", 2, 4, 8)
      assert bd.one_char?
      assert {bd.textlen, bd.startspaces, bd.endspaces} == {0, 3, 0}
      bd = Block.prep("\tx", 2, 4, 8, is_del: true)
      assert {bd.textcol, bd.textlen, bd.startspaces, bd.endspaces} == {0, 1, 2, 3}
      # where text is to go in, before the block or after it: the cells of
      # the tab on either side of that place
      bd = Block.prep("\tx", 2, 4, 8, is_del: true, op: :insert)
      assert {bd.startspaces, bd.endspaces} == {2, 6}
      bd = Block.prep("\tx", 2, 4, 8, is_del: true, op: :append)
      assert {bd.startspaces, bd.endspaces} == {5, 3}
    end

    test "the white space that ends just before the block is counted" do
      bd = Block.prep("a  \tb", 8, 8, 8)
      assert {bd.pre_whitesp, bd.pre_whitesp_c} == {7, 3}
      assert Block.prep("ab  c", 2, 3, 8).pre_whitesp == 0
    end
  end

  describe "the helpers" do
    test "cells/2 is how wide a line is, tabs and all" do
      assert Block.cells("", 8) == 0
      assert Block.cells("abc", 8) == 3
      assert Block.cells("a\tb", 8) == 9
      assert Block.cells("\t\t", 4) == 8
    end

    test "column/4 is the character a screen column falls in" do
      assert Block.column("abc", 1, 8) == 1
      assert Block.column("a\tb", 5, 8) == 1
      assert Block.column("a\tb", 8, 8) == 2
      # past the end: after the last character, or on it
      assert Block.column("abc", 9, 8) == 3
      assert Block.column("abc", 9, 8, false) == 2
      assert Block.column("", 0, 8) == 0
    end

    test "yanked/5 is a line of the block as a register keeps it" do
      assert Block.yanked("one two", 1, 4, 8) == "ne t"
      assert Block.yanked("on", 1, 4, 8) == "n"
      assert Block.yanked("a\tb", 3, 8, 8) == "     b"
      assert Block.yanked("a\tb", 0, 3, 8) == "a   "
      # without the white space at its end (`zy`)
      assert Block.yanked("a\tb", 0, 3, 8, true) == "a"
      assert Block.yanked("ab  cd", 0, 3, 8, true) == "ab"
    end
  end
end
