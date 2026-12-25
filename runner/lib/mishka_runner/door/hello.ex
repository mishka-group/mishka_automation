# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Door.Hello do
  @moduledoc """
  What a program says in clear at the start of TLS (RFC 8446, sections 4.1.2 and 5.1): its hello, with the name
  of the host it wants. `MishkaRunner.Door` lets a tunnel through only for the name it was asked for.

  A hello that hides another name (Encrypted Client Hello), or that sends data before the host answered, is
  not read as one: what follows could not be told from a second hello.

  Everything here is pure.
  """

  @longest 65_536
  @record 16_384

  @server_name 0
  @early_data 42
  @hidden_name 0xFE0D

  @typedoc """
  What `said` begins with: a hello for a name, or the word TLS keeps for old boxes on the way, each with its
  bytes and what comes after them; `:over`, something else; `:more`, not enough to say; `:error`, a hello
  nobody can read.
  """
  @type next ::
          {:hello, String.t(), binary(), binary()}
          | {:change, binary(), binary()}
          | :over
          | :more
          | :error

  @doc "Reads the next of the first words in `said`."
  @spec next(binary()) :: next()
  def next(""), do: :more
  def next(<<20, 3, _, 1::16, 1, rest::binary>> = said), do: {:change, first(said, 6), rest}
  def next(<<20, _::binary>> = said) when byte_size(said) < 6, do: :more
  def next(<<22, _::binary>> = said), do: records(said, said, "")
  def next(_other), do: :over

  # A hello may lie in several records.
  defp records(<<22, 3, _, size::16, part::binary-size(size), rest::binary>>, said, text)
       when size in 1..@record do
    case text <> part do
      <<1, size::24, _::binary>> when size > @longest -> :error
      <<1, size::24, hello::binary-size(size)>> -> hello(hello, said, rest)
      <<1, size::24, _::binary-size(size), _more::binary>> -> :error
      <<1, _::binary>> = text -> records(rest, said, text)
      _no_hello -> :over
    end
  end

  defp records(<<22, 3, _, size::16, _::binary>>, _said, _text) when size not in 1..@record,
    do: :error

  defp records(<<22, 3, _::binary>>, _said, _text), do: :more
  defp records(short, _said, _text) when short in ["", <<22>>], do: :more
  defp records(_other, _said, _text), do: :error

  defp hello(hello, said, rest) do
    with <<_version::16, _random::256, a, _session::binary-size(a), b::16,
           _ciphers::binary-size(b), c, _packing::binary-size(c), d::16,
           extensions::binary-size(d)>> <- hello,
         {:ok, extensions} <- extensions(extensions, %{}),
         false <- is_map_key(extensions, @hidden_name) or is_map_key(extensions, @early_data),
         <<list::16, 0, size::16, name::binary-size(size)>> when list == size + 3 <-
           extensions[@server_name] do
      {:hello, String.downcase(name), first(said, byte_size(said) - byte_size(rest)), rest}
    else
      _unreadable -> :error
    end
  end

  # One that comes twice could be read in two ways.
  defp extensions("", read), do: {:ok, read}

  defp extensions(<<kind::16, size::16, data::binary-size(size), rest::binary>>, read)
       when not is_map_key(read, kind),
       do: extensions(rest, Map.put(read, kind, data))

  defp extensions(_other, _read), do: :error

  defp first(said, bytes), do: binary_part(said, 0, bytes)
end
