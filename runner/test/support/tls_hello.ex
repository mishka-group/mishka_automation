# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Test.TlsHello do
  @moduledoc "The first words of a TLS connection, made by hand."

  @doc """
  A hello for `name`, or for nobody with nil. `:more` are extensions beside the name, each `{kind, data}`, and
  `:pieces` in how many records it lies.
  """
  def hello(name, opts \\ []) do
    named = if name, do: [{0, <<byte_size(name) + 3::16, 0, byte_size(name)::16, name::binary>>}]

    extensions =
      for {kind, data} <- (named || []) ++ Keyword.get(opts, :more, []),
          into: "",
          do: <<kind::16, byte_size(data)::16, data::binary>>

    text =
      <<3, 3, 0::256, 0, 2::16, 0x1301::16, 1, 0, byte_size(extensions)::16, extensions::binary>>

    text = <<1, byte_size(text)::24, text::binary>>
    records(text, div(byte_size(text), Keyword.get(opts, :pieces, 1)) + 1)
  end

  defp records(text, most) when byte_size(text) <= most, do: record(22, text)

  defp records(text, most) do
    <<part::binary-size(^most), rest::binary>> = text
    record(22, part) <> records(rest, most)
  end

  @doc "One record of the `kind` with `data`."
  def record(kind, data), do: <<kind, 3, 3, byte_size(data)::16, data::binary>>

  @doc "The word TLS 1.3 keeps for old boxes on the way."
  def change, do: record(20, <<1>>)
end
