# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Profile do
  @moduledoc """
  How much of its packs a step uses (#336, #337): `:light`, `:standard` or `:strict`, each what the
  last one has and more. A check says itself from which on it is on (`profiles` of its
  `MishkaAutomation.Evals.Grader`), so one an extension brings joins them with no line here.

  Picking one for a step that has no pack gives it the packs a step starts from (`starts` of
  `MishkaAutomation.Evals.Pack`); for a step that has some it changes how much of each is on. The
  step's own checks stay as they are.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Plugins

  @names [:light, :standard, :strict]

  @doc "The profiles, the lightest first."
  @spec names() :: [atom()]
  def names, do: @names

  @doc "A profile's name as a person reads it."
  @spec label(atom()) :: String.t()
  def label(:light), do: gettext("Light")
  def label(:standard), do: gettext("Standard")
  def label(:strict), do: gettext("Strict")

  @doc "The profile a line of a step names, as `names/0` has it."
  @spec named(String.t()) :: atom() | nil
  def named(name), do: Enum.find(@names, &(to_string(&1) == name))

  @doc "The profile of every pack `checks` name, or nil: no pack, or not the same for each."
  @spec of([map()]) :: atom() | nil
  def of(checks) do
    case for(check <- checks, {_key, name} <- List.wrap(Packs.named(check)), uniq: true, do: name) do
      [one] -> named(one)
      _none_or_more -> nil
    end
  end

  @doc "`checks` with its packs on the profile `name`, those a step starts from when it has none."
  @spec put([map()], atom()) :: [map()]
  def put(checks, name) when name in @names do
    case Packs.keys(checks) do
      [] -> Enum.map(starts(), &Packs.ref(&1, to_string(name))) ++ checks
      _some -> Enum.map(checks, &on(&1, to_string(name)))
    end
  end

  defp starts do
    for module <- Plugins.all(:check_packs),
        %{key: key, starts: true} <- [Plugins.values(module)],
        do: key
  end

  defp on(check, name) do
    case Packs.named(check) do
      nil -> check
      {_key, _was} -> Map.put(check, "options", %{"profile" => name})
    end
  end
end
