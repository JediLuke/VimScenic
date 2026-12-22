defmodule VimScenic.Oracle.Msgpack do
  @moduledoc """
  MessagePack, as much of it as talking to Neovim takes.

  Test support only: the editor itself never speaks msgpack. Strings and
  binaries both decode to Elixir binaries; an extension value (Neovim's
  buffer, window and tab page handles) decodes to `{:ext, type, data}`.
  """

  import Bitwise

  @spec encode(term) :: iodata
  def encode(nil), do: <<0xC0>>
  def encode(false), do: <<0xC2>>
  def encode(true), do: <<0xC3>>
  def encode(n) when is_integer(n) and n >= 0 and n < 0x80, do: <<n>>
  def encode(n) when is_integer(n) and n >= -32 and n < 0, do: <<n::signed-8>>
  def encode(n) when is_integer(n) and n >= 0 and n < 0x100, do: <<0xCC, n>>
  def encode(n) when is_integer(n) and n >= 0 and n < 0x10000, do: <<0xCD, n::16>>
  def encode(n) when is_integer(n) and n >= 0 and n < 0x100000000, do: <<0xCE, n::32>>
  def encode(n) when is_integer(n) and n >= 0, do: <<0xCF, n::64>>
  def encode(n) when is_integer(n) and n >= -0x80, do: <<0xD0, n::signed-8>>
  def encode(n) when is_integer(n) and n >= -0x8000, do: <<0xD1, n::signed-16>>
  def encode(n) when is_integer(n) and n >= -0x80000000, do: <<0xD2, n::signed-32>>
  def encode(n) when is_integer(n), do: <<0xD3, n::signed-64>>
  def encode(f) when is_float(f), do: <<0xCB, f::float-64>>
  def encode(a) when is_atom(a), do: encode(Atom.to_string(a))

  def encode(s) when is_binary(s) do
    case byte_size(s) do
      n when n < 32 -> [<<0xA0 ||| n>>, s]
      n when n < 0x100 -> [<<0xD9, n>>, s]
      n when n < 0x10000 -> [<<0xDA, n::16>>, s]
      n -> [<<0xDB, n::32>>, s]
    end
  end

  def encode(list) when is_list(list) do
    head =
      case length(list) do
        n when n < 16 -> <<0x90 ||| n>>
        n when n < 0x10000 -> <<0xDC, n::16>>
        n -> <<0xDD, n::32>>
      end

    [head | Enum.map(list, &encode/1)]
  end

  def encode(map) when is_map(map) do
    head =
      case map_size(map) do
        n when n < 16 -> <<0x80 ||| n>>
        n when n < 0x10000 -> <<0xDE, n::16>>
        n -> <<0xDF, n::32>>
      end

    [head | Enum.map(map, fn {k, v} -> [encode(k), encode(v)] end)]
  end

  @doc "Decode one value from the front of `binary`, or say that more bytes are needed."
  @spec decode(binary) :: {:ok, term, binary} | :more
  def decode(binary) do
    {value, rest} = value(binary)
    {:ok, value, rest}
  catch
    :more -> :more
  end

  defp value(<<0xC0, r::binary>>), do: {nil, r}
  defp value(<<0xC2, r::binary>>), do: {false, r}
  defp value(<<0xC3, r::binary>>), do: {true, r}
  defp value(<<n, r::binary>>) when n < 0x80, do: {n, r}
  defp value(<<n, r::binary>>) when n >= 0xE0, do: {n - 0x100, r}
  defp value(<<0xCC, n, r::binary>>), do: {n, r}
  defp value(<<0xCD, n::16, r::binary>>), do: {n, r}
  defp value(<<0xCE, n::32, r::binary>>), do: {n, r}
  defp value(<<0xCF, n::64, r::binary>>), do: {n, r}
  defp value(<<0xD0, n::signed-8, r::binary>>), do: {n, r}
  defp value(<<0xD1, n::signed-16, r::binary>>), do: {n, r}
  defp value(<<0xD2, n::signed-32, r::binary>>), do: {n, r}
  defp value(<<0xD3, n::signed-64, r::binary>>), do: {n, r}
  defp value(<<0xCA, f::float-32, r::binary>>), do: {f, r}
  defp value(<<0xCB, f::float-64, r::binary>>), do: {f, r}

  defp value(<<h, r::binary>>) when h >= 0xA0 and h < 0xC0, do: bytes(h &&& 0x1F, r)
  defp value(<<0xD9, n, r::binary>>), do: bytes(n, r)
  defp value(<<0xDA, n::16, r::binary>>), do: bytes(n, r)
  defp value(<<0xDB, n::32, r::binary>>), do: bytes(n, r)
  defp value(<<0xC4, n, r::binary>>), do: bytes(n, r)
  defp value(<<0xC5, n::16, r::binary>>), do: bytes(n, r)
  defp value(<<0xC6, n::32, r::binary>>), do: bytes(n, r)

  defp value(<<h, r::binary>>) when h >= 0x90 and h < 0xA0, do: array(h &&& 0x0F, r, [])
  defp value(<<0xDC, n::16, r::binary>>), do: array(n, r, [])
  defp value(<<0xDD, n::32, r::binary>>), do: array(n, r, [])

  defp value(<<h, r::binary>>) when h >= 0x80 and h < 0x90, do: map(h &&& 0x0F, r, [])
  defp value(<<0xDE, n::16, r::binary>>), do: map(n, r, [])
  defp value(<<0xDF, n::32, r::binary>>), do: map(n, r, [])

  defp value(<<0xD4, t::signed-8, r::binary>>), do: ext(t, 1, r)
  defp value(<<0xD5, t::signed-8, r::binary>>), do: ext(t, 2, r)
  defp value(<<0xD6, t::signed-8, r::binary>>), do: ext(t, 4, r)
  defp value(<<0xD7, t::signed-8, r::binary>>), do: ext(t, 8, r)
  defp value(<<0xD8, t::signed-8, r::binary>>), do: ext(t, 16, r)
  defp value(<<0xC7, n, t::signed-8, r::binary>>), do: ext(t, n, r)
  defp value(<<0xC8, n::16, t::signed-8, r::binary>>), do: ext(t, n, r)
  defp value(<<0xC9, n::32, t::signed-8, r::binary>>), do: ext(t, n, r)

  # Anything else is the front of a value whose bytes have not all arrived.
  defp value(_), do: throw(:more)

  defp bytes(n, r) do
    case r do
      <<s::binary-size(^n), rest::binary>> -> {s, rest}
      _ -> throw(:more)
    end
  end

  defp ext(type, n, r) do
    {data, rest} = bytes(n, r)
    {{:ext, type, data}, rest}
  end

  defp array(0, r, acc), do: {Enum.reverse(acc), r}

  defp array(n, r, acc) do
    {v, r} = value(r)
    array(n - 1, r, [v | acc])
  end

  defp map(0, r, acc), do: {Map.new(acc), r}

  defp map(n, r, acc) do
    {k, r} = value(r)
    {v, r} = value(r)
    map(n - 1, r, [{k, v} | acc])
  end
end
