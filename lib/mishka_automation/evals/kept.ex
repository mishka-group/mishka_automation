# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Kept do
  @moduledoc """
  What a suite's rows keep of an outcome or of a verdict's evidence (#328): data a page can draw
  and a grader can read again, by the rules of a run's records.

    * It is plain data: its keys are text, and what JSON cannot hold is refused.
    * A value under a name that reads like a secret is hidden
      (`MishkaAutomation.Engine.Lines.received/1`, the rule of every run record).
    * It is at most `limit/0` bytes. Over it, its largest values are cut first, each to its first
      1,000 letters and "[cut]", so the rest stays whole and a reader sees that something is gone.
  """

  alias MishkaAutomation.Engine.Lines

  @limit 32_768
  @start 1_000
  @cut "[cut]"

  @doc "The most bytes kept of one outcome, as JSON."
  @spec limit() :: pos_integer()
  def limit, do: @limit

  @doc """
  `data` as a row keeps it, and whether something was cut.

      iex> MishkaAutomation.Evals.Kept.data(%{title: "Refunds", api_key: "sk-1"})
      {%{"title" => "Refunds", "api_key" => "[hidden]"}, false}
  """
  @spec data(map()) :: {map(), boolean()}
  def data(data) when is_map(data) do
    plain = data |> plain() |> Lines.received()

    case size(plain) > @limit do
      true -> {cut(plain), true}
      false -> {plain, false}
    end
  end

  @doc "`data` as plain data with text keys: what a check reads, whole."
  @spec plain(map()) :: map()
  def plain(data) when is_map(data), do: data |> JSON.encode!() |> JSON.decode!()

  defp cut(plain) do
    plain
    |> Enum.sort_by(fn {_name, value} -> -size(value) end)
    |> Enum.reduce_while(plain, fn {name, value}, kept ->
      case size(kept) > @limit do
        true -> {:cont, Map.put(kept, name, shorter(value))}
        false -> {:halt, kept}
      end
    end)
    |> within()
  end

  # A map of thousands of small values is over the limit however short each one is.
  defp within(kept),
    do: if(size(kept) > @limit, do: %{@cut => shorter(kept)}, else: kept)

  defp shorter(value) when is_binary(value), do: String.slice(value, 0, @start) <> " " <> @cut
  defp shorter(value), do: value |> JSON.encode!() |> shorter()

  defp size(value), do: value |> JSON.encode_to_iodata!() |> IO.iodata_length()
end
