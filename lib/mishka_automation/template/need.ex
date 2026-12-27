# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Need do
  @moduledoc """
  A thing a template needs that is set up in one of Automation's pages, neither a connection nor an
  extension, such as a model key (`MishkaAutomation.Template`, a need of the kind `:setup`). The
  module in `check` says whether a site has it, and where a person sets it up.

  A template seldom lists one: a step type whose every step needs it says so
  (`c:MishkaAutomation.StepType.need/0`), and each template with such a step has it, one a person saved
  too (`MishkaAutomation.Template.Page.Entry`). Such a need holds those steps (`:steps`, each a map
  with its `"id"`, `"type"` and `"settings"`), and a `check` whose answer depends on what they are
  set to, such as which model each asks, answers for them with `c:missing/2`: what is missing in a
  sentence, and the questions that let a person use something else the site does have. The set-up
  asks them (`keys/1`), and the answers are put in the draft's steps with `c:instead/2`
  (`MishkaAutomation.Template.instead/3`).
  """

  @typedoc """
  What a site lacks of what the steps use: `why`, a sentence, and `instead`, one `:key_map` select
  for each thing another one can stand in for. Its last choice is `later/0`, which leaves it as it
  is, and its `:default` the one picked until a person picks another. None when the site has nothing
  to offer.
  """
  @type missing :: %{why: String.t(), instead: [keyword()]}

  @doc "Whether the site `site_id` has it."
  @callback connected?(site_id :: String.t()) :: boolean()

  @doc "What the site `site_id` lacks of what `steps`, the template's own that need it, are set to use; nil for nothing."
  @callback missing(site_id :: String.t(), steps :: [map()]) :: missing() | nil

  @doc "The draft step `step` with what a person `picked` in place of what is missing, by the name of its key."
  @callback instead(step :: map(), picked :: %{String.t() => String.t()}) :: map()

  @optional_callbacks missing: 2, instead: 2

  @doc "The admin page a person sets it up on."
  @callback path() :: String.t()

  @doc "The questions of `needs` (`MishkaAutomation.Template.needs/4`) that ask what to use in place of what is missing."
  @spec keys([map()]) :: [keyword()]
  def keys(needs), do: Enum.flat_map(needs, &(&1[:instead] || []))

  @doc "The value of the choice that leaves what is missing as it is."
  @spec later() :: String.t()
  def later, do: "later"

  @doc """
  What stands in for what `needs` lack, by the name of its key: what a person `typed` while that is
  still offered, else the key's `:default`.
  """
  @spec picked([map()], map() | nil) :: %{String.t() => String.t()}
  def picked(needs, typed) do
    for key <- keys(needs),
        name = to_string(key[:name]),
        value = offered(key, (typed || %{})[name]) || key[:default],
        into: %{},
        do: {name, value}
  end

  defp offered(key, value),
    do: Enum.find_value(key[:options], fn {_label, offered} -> offered == value && value end)

  @doc """
  The words of what `picked` puts in place of what `need` lacks: the choices' labels, joined with a
  comma.
  """
  @spec stand_ins(map(), map() | nil) :: String.t()
  def stand_ins(need, picked) do
    for key <- keys([need]),
        {label, value} <- key[:options],
        value == (picked || %{})[to_string(key[:name])],
        uniq: true do
      label
    end
    |> Enum.join(", ")
  end

  @doc "The needs of `needs` the site lacks and nothing `picked` stands in for."
  @spec open([map()], map() | nil) :: [map()]
  def open(needs, picked) do
    Enum.reject(needs, fn need -> need.connected? or settled?(need[:instead], picked || %{}) end)
  end

  defp settled?([_one | _more] = keys, picked),
    do: Enum.all?(keys, &(picked[to_string(&1[:name])] not in [nil, "", later()]))

  defp settled?(_none, _picked), do: false
end
