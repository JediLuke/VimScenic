defmodule VimScenic.Runtime.Editing do
  @moduledoc """
  The editing commands every editor has, by name.

  Vim's grammar reaches these through keys (`u`, `"+y`, `/`). A menu, a key
  bound in `init.exs` and the command bar reach them by name, and from any
  mode: over a selection Cut and Copy take the selection, otherwise the
  line; anything else ends an insert or a selection first.

  Each one types the keys the grammar gives it, read without any keymap, so
  a `u` that has been mapped to something else leaves `edit.undo` meaning
  undo.
  """

  alias VimScenic.Runtime.{Session, Workspace}

  def commands do
    [
      %{name: "edit.undo", doc: "Undo the last change", run: &typed(&1, &2, normal: "u")},
      %{
        name: "edit.redo",
        doc: "Do again the change last undone",
        run: &typed(&1, &2, normal: "<C-r>")
      },
      %{
        name: "edit.cut",
        doc: "Cut the selection, or the line, to the system clipboard",
        run: &typed(&1, &2, visual: ~s("+d), normal: ~s("+dd))
      },
      %{
        name: "edit.copy",
        doc: "Copy the selection, or the line, to the system clipboard",
        run: &typed(&1, &2, visual: ~s("+y), normal: ~s("+yy))
      },
      %{
        name: "edit.paste",
        doc: "Paste the system clipboard: at the cursor, or over the selection",
        run: &paste/2
      },
      %{
        name: "edit.select_all",
        doc: "Select the whole buffer",
        run: &typed(&1, &2, normal: "ggVG")
      },
      %{name: "find.open", doc: "Find in this buffer", run: &typed(&1, &2, normal: "/")},
      %{name: "find.next", doc: "Go to the next match", run: &typed(&1, &2, normal: "n")},
      %{
        name: "find.previous",
        doc: "Go to the previous match",
        run: &typed(&1, &2, normal: "N")
      },
      %{
        name: "go.line",
        doc: "Go to a line by its number",
        arg: "line number",
        run: &go_line/2
      },
      %{name: "help.about", doc: "Say which editor this is", ex: ~w(version), run: &about/2}
    ]
  end

  # Type the keys for the mode the editor is in. Only a selection has keys
  # of its own; from anywhere else the keys are typed in normal mode.
  defp typed(s, _args, keys) do
    s =
      if s.vim.mode in [:visual, :visual_line, :visual_block] and keys[:visual],
        do: Workspace.type(s, keys[:visual]),
        else: s |> Session.leave_mode() |> Workspace.type(keys[:normal])

    failed(s)
  end

  # While inserting, the clipboard goes in where the cursor is and the
  # insert carries on.
  defp paste(%{vim: %{mode: :insert}} = s, _args) do
    case Workspace.command(s, "edit.paste_clipboard", %{}) do
      {:ok, s} -> s
      {:error, s} -> failed(s)
    end
  end

  defp paste(s, args), do: typed(s, args, visual: ~s("+p), normal: ~s("+P))

  defp go_line(s, %{arg: arg}) do
    case Integer.parse(String.trim(arg)) do
      {n, ""} when n > 0 ->
        # what `:N` does, past the last line included
        {_, s} = Workspace.ex(Session.leave_mode(s), Integer.to_string(n))
        failed(s)

      _ ->
        {:error, "A line number is needed"}
    end
  end

  defp about(s, _args) do
    version = Application.spec(:vim_scenic, :vsn) || "?"

    Session.info(
      s,
      "VimScenic #{version}, a modal editor built on Scenic. :help lists every command."
    )
  end

  # Typed keys report a failure as a message; pass it on as the command's own.
  defp failed(%{message: %{kind: :error, text: text}} = s), do: {:error, text, s}
  defp failed(s), do: s
end
