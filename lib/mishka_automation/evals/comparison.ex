# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Comparison do
  @moduledoc """
  What happened to one example between two runs (#328). Two results are compared only when the
  measure is the same on both sides, so a stricter check never reads as a worse prompt:

    * the example is the same (`example_key/1`, a fingerprint of its input);
    * its checks are the same: which ones, their versions, their options and which must pass
      (`checks_key/1`);
    * both runs tried it the same number of times;
    * both gave a result.

  `change/3` answers `:broke` (it passed and does not now), `:fixed`, `:same`, or why it is left
  out: `:new` (the other run does not have it), `:edited`, `:checks`, `:tries`, `:no_result`. One
  example can be unsteady and have got worse: its state says how it is, its change what became of
  it.
  """

  @typedoc "What a comparison reads of a result."
  @type side :: %{
          required(:state) => :pass | :fail | :unsteady | :no_result,
          required(:example_key) => String.t(),
          required(:checks_key) => String.t(),
          optional(atom()) => term()
        }

  @typedoc "What became of an example, or why it was left out."
  @type change ::
          :broke | :fixed | :same | :new | :edited | :checks | :tries | :no_result

  @changes [:broke, :fixed, :same, :new, :edited, :checks, :tries, :no_result]
  @compared [:broke, :fixed, :same]

  @doc "Every change a result keeps."
  @spec changes() :: [change()]
  def changes, do: @changes

  @doc "The changes that count as compared."
  @spec compared() :: [change()]
  def compared, do: @compared

  @doc """
  What became of an example: its result `now`, its result in the other run (`before`, nil when
  that run does not have it), and whether both runs tried it as often.

      iex> side = %{state: :pass, example_key: "e", checks_key: "c"}
      iex> MishkaAutomation.Evals.Comparison.change(%{side | state: :unsteady}, side, true)
      :broke
      iex> MishkaAutomation.Evals.Comparison.change(%{side | checks_key: "stricter"}, side, true)
      :checks
  """
  @spec change(side(), side() | nil, boolean()) :: change()
  def change(_now, nil, _same_tries?), do: :new
  def change(%{example_key: now}, %{example_key: other}, _tries?) when now != other, do: :edited
  def change(%{checks_key: now}, %{checks_key: other}, _tries?) when now != other, do: :checks
  def change(_now, _before, false), do: :tries

  def change(%{state: now}, %{state: before}, _tries?) when :no_result in [now, before],
    do: :no_result

  def change(%{state: :pass}, %{state: :pass}, _tries?), do: :same
  def change(_now, %{state: :pass}, _tries?), do: :broke
  def change(%{state: :pass}, _before, _tries?), do: :fixed
  def change(_now, _before, _tries?), do: :same

  @doc "The fingerprint of what an example hands the subject."
  @spec example_key(map()) :: String.t()
  def example_key(input), do: key(input)

  @doc """
  The fingerprint of how an example is judged, from its checks: each one's `key`, `version`, the
  `given` options and whether it `must` pass, in any order. One that may fail beside one that must pass
  did count once, so it has another fingerprint than then: a result of that time is left out of a
  comparison as one that was checked in another way.
  """
  @spec checks_key([map()]) :: String.t()
  def checks_key(checks) do
    may = if Enum.any?(checks, & &1.must), do: :told, else: false

    checks
    |> Enum.map(&{&1.key, &1.version, &1.given, &1.must || may})
    |> Enum.sort()
    |> key()
  end

  @doc "A short fingerprint of any term."
  @spec key(term()) :: String.t()
  def key(term) do
    term
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
    |> binary_part(0, 32)
  end
end
