defmodule VimScenic.DemoJourneySpex do
  @moduledoc """
  One sitting, start to finish.

  The other spex each take one feature and press on it. This one uses the
  editor the way it is meant to be used: a small project under git, a
  change that touches three files, and every part of the editor on the way.
  Browse the tree, open a file, edit it with Vim's grammar, save, search
  the project, walk the hits, rename across files, review the result in the
  differ, run a command from the bar, evaluate some Elixir, and quit.

  It is one scenario on purpose. Each step starts from whatever the one
  before it left on screen, so it catches what the others cannot: state
  that leaks from one feature into the next.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Window}

  @moduletag timeout: 120_000

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  @cart """
  defmodule Cart do
    def total(items) do
      Enum.sum(items)
    end
  end
  """

  @order """
  defmodule Order do
    def place(items) do
      total = Cart.total(items)
      {:ok, total}
    end
  end
  """

  @test_file "assert Cart.total([1, 2]) == 3\n"

  defp lines(text), do: text |> String.trim_trailing("\n") |> String.split("\n")
  defp list_panes, do: Enum.filter(Window.pane_ids(), &(Window.pane(&1).type == :list))
  defp pane_named(label), do: Enum.find(Window.pane_ids(), &(Window.pane(&1).label == label))
  defp pane_like(part), do: Enum.find(Window.pane_ids(), &(Window.pane(&1).label =~ part))

  spex "A change across a project",
    description: "Tree, edit, find, replace, diff, bar, eval, quit" do
    scenario "rename a function everywhere it is used, and review the change" do
      given_ "a small project under git, opened in the editor", context do
        dir =
          Project.create(%{
            "lib/cart.ex" => @cart,
            "lib/order.ex" => @order,
            "test/cart_test.exs" => @test_file,
            "README.md" => "# Shop\n"
          })

        Project.git_init(dir)
        Window.start(dir)
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "the tree is opened and lib/ unfolded", context do
        Window.keys(":Tree<CR>")
        tree = Window.await(fn -> List.first(list_panes()) end)
        Window.await_text(tree, "+ lib/")
        Window.keys("/lib<CR>l")
        Window.await_text(tree, "- lib/")
        Window.await_text(tree, "cart.ex")
        {:ok, Map.put(context, :tree, tree)}
      end

      then_ "Enter on cart.ex opens it beside the tree, with the keyboard", context do
        Window.keys("/cart.ex<CR><CR>")
        Window.await_all_rows(1, lines(@cart))
        Window.await(fn -> Window.focused_pane() == 1 end)
        assert Window.status(1) =~ "lib/cart.ex"
        assert Window.bounds(1).left > Window.bounds(context.tree).left
        {:ok, context}
      end

      and_ "a function is added with o, and the buffer is marked modified", context do
        Window.keys("4Godef count(items), do: length(items)<Esc>")

        Window.await(fn ->
          Enum.at(Window.rows(1), 4) == "  def count(items), do: length(items)"
        end)

        Window.await_status(1, "[+]")
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end

      and_ ":w writes it, and the mark goes", context do
        Window.keys(":w<CR>")
        Window.await_message("written")
        refute Window.status(1) =~ "[+]"

        assert Project.read(context.dir, "lib/cart.ex") ==
                 String.replace(
                   @cart,
                   "  end\nend",
                   "  end\n  def count(items), do: length(items)\nend"
                 )

        {:ok, context}
      end

      and_ ":grep lists every use of the function across the project", context do
        Window.keys(":grep Cart.total<CR>")
        results = Window.await(fn -> pane_named("find: Cart.total") end)
        Window.await_text(results, ~s|Find "Cart.total"   2 lines in 2 files|)
        Window.await_text(results, "lib/order.ex (1)")
        Window.await_text(results, "test/cart_test.exs (1)")
        # the tree is still there, and so is the file
        assert context.tree in Window.pane_ids()
        assert Window.status(1) =~ "lib/cart.ex"
        {:ok, Map.put(context, :results, results)}
      end

      and_ "]q walks the hits, opening each file in the file's pane", context do
        Window.keys("]q")
        Window.await_message("(1 of 2) lib/order.ex")
        Window.await_status(1, "lib/order.ex")
        Window.await_status(1, "3:13")
        Window.keys("]q")
        Window.await_message("(2 of 2) test/cart_test.exs")
        Window.await_status(1, "test/cart_test.exs")
        assert Window.focused_pane() == 1
        {:ok, context}
      end

      and_ ":Replace previews the rename, and A applies it to both files", context do
        Window.keys(":Replace Cart.total Cart.sum<CR>")
        preview = Window.await(fn -> pane_named("replace: Cart.total") end)
        Window.await_text(preview, ~s|Replace "Cart.total" with "Cart.sum"   2 lines in 2 files|)
        Window.await_text(preview, "+     total = Cart.sum(items)")
        # nothing has changed yet
        assert Project.read(context.dir, "lib/order.ex") == @order
        Window.keys("A")
        Window.await_message("Replaced 2 lines in 2 files")
        Window.await_all_rows(1, ["assert Cart.sum([1, 2]) == 3"])
        Window.await_status(1, "[+]")
        {:ok, Map.put(context, :preview, preview)}
      end

      and_ "the definition is renamed by hand, with cw", context do
        Window.keys(":e lib/cart.ex<CR>")
        Window.await_status(1, "lib/cart.ex")
        Window.await(fn -> Window.focused_pane() == 1 end)
        # `2G` keeps the cursor's column, as in Neovim; `^` is the first word
        Window.keys("2G^wcwsum<Esc>")
        Window.await(fn -> Enum.at(Window.rows(1), 1) == "  def sum(items) do" end)
        {:ok, context}
      end

      and_ ":wa writes all three files", context do
        Window.keys(":wa<CR>")
        Window.await_message("3 buffers written")
        assert Project.read(context.dir, "lib/cart.ex") =~ "def sum(items) do"

        assert Project.read(context.dir, "lib/order.ex") ==
                 String.replace(@order, "Cart.total", "Cart.sum")

        assert Project.read(context.dir, "test/cart_test.exs") == "assert Cart.sum([1, 2]) == 3\n"
        assert Project.read(context.dir, "README.md") == "# Shop\n"
        {:ok, context}
      end

      and_ "git sees exactly those three files as changed", context do
        changed =
          context.dir |> Project.git(["status", "--short"]) |> String.split("\n", trim: true)

        assert Enum.sort(changed) == [" M lib/cart.ex", " M lib/order.ex", " M test/cart_test.exs"]
        {:ok, context}
      end

      and_ ":Changes lists them in the dock, where the tree was", context do
        Window.keys(":Changes<CR>")
        Window.await_message("Comparing with HEAD")
        changes = Window.await(fn -> pane_named("changes vs HEAD") end)
        Window.await_text(changes, "3 changed")

        for name <- ["M cart.ex", "M order.ex", "M cart_test.exs"],
            do: Window.await_text(changes, name)

        refute Window.text(changes) =~ "README"
        assert Window.bounds(changes).left == 0
        {:ok, Map.put(context, :changes, changes)}
      end

      and_ "Enter on order.ex shows the committed text beside the working text", context do
        Window.keys("/order.ex<CR><CR>")
        base = Window.await(fn -> pane_like("lib/order.ex @ HEAD") end)
        work = Window.await(fn -> pane_named("lib/order.ex") end)
        Window.await_all_rows(base, lines(@order))
        Window.await_all_rows(work, lines(String.replace(@order, "Cart.total", "Cart.sum")))
        assert Window.status(base) =~ "[RO]"
        assert Window.status(work) =~ "1 change"
        {:ok, Map.merge(context, %{base: base, work: work})}
      end

      and_ "the changed line, and only it, is marked on both sides", context do
        for pane <- [context.base, context.work] do
          Window.await(fn ->
            Enum.map(Window.row_info(pane), & &1.kind) == [nil, nil, :changed, nil, nil, nil]
          end)
        end

        {:ok, context}
      end

      and_ ":diffoff puts the working file back on its own", context do
        Window.keys(":diffoff<CR>")
        Window.await(fn -> pane_like("@ HEAD") == nil and pane_named("changes vs HEAD") == nil end)
        work = Window.await(fn -> pane_named("lib/order.ex") end)
        refute Window.status(work) =~ "1 change"
        Window.await(fn -> Window.focused_pane() == work end)
        {:ok, Map.put(context, :work, work)}
      end

      and_ "the command bar runs a command by name: a vertical split", context do
        panes = length(Window.pane_ids())
        Window.keys("<M-x>pane.split_vertical")

        Window.await(fn ->
          (picker = Window.picker()) && hd(picker.items) == "pane.split_vertical"
        end)

        Window.keys("<CR>")
        Window.await(fn -> Window.picker() == nil and length(Window.pane_ids()) == panes + 1 end)
        assert Window.status(Window.focused_pane()) =~ "lib/order.ex"
        {:ok, context}
      end

      and_ "Elixir evaluated in the editor sees the buffer", context do
        Window.keys(~s|:eval text() =~ "Cart.sum"<CR>|)
        Window.await_message("=> true")
        Window.keys(~s[:eval text() |> String.split("\\n") |> length()<CR>])
        Window.await_message("=> 6")
        {:ok, context}
      end

      and_ ":ls lists the three files that were opened, none of them modified", context do
        Window.keys(":ls<CR>")
        Window.await(fn -> Enum.join(Window.messages(), "\n") =~ "lib/order.ex" end)
        listing = Enum.join(Window.messages(), "\n")

        for name <- ["lib/cart.ex", "lib/order.ex", "test/cart_test.exs"],
            do: assert(listing =~ name)

        refute listing =~ "+"
        {:ok, context}
      end

      and_ "with a new unsaved change, :qa refuses; :qa! quits and leaves the disk alone",
           context do
        Window.keys("<Esc>x")
        Window.await_status(Window.focused_pane(), "[+]")
        Window.keys(":qa<CR>")
        Window.await_message("No write since last change")
        refute VimScenic.API.quit?()
        Window.keys(":qa!<CR>")
        Window.await(fn -> VimScenic.API.quit?() end)

        assert Project.read(context.dir, "lib/order.ex") ==
                 String.replace(@order, "Cart.total", "Cart.sum")

        {:ok, context}
      end
    end
  end
end
