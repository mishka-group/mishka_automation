# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClasses do
  @moduledoc """
  Which kind a decision card is (#30, plan 2.4). A `question` step's card is a Question; an
  approval is classed by the highest effect of the steps after it, up to the next step that asks a
  person: `:permanent` is a Risky action, `:outside` an Outside action, and a step whose type says
  it publishes (`publishes: true` on `use MishkaAutomation.StepType`) a Public change; anything
  else is an Outside action.

  `classify/2` asks an extension's classes first (`MishkaAutomation.Plugins`, kind
  `:card_classes`), then the core's in that order. A step type that names its card's class in its
  decision (`"card_class"`) wins when that class is known.
  """

  alias MishkaAutomation.Plugins

  @fallback "out"

  @doc "The class of a card with these facts, or the one its step type named when it is known."
  @spec classify(MishkaAutomation.CardClass.facts(), String.t() | nil) :: String.t()
  def classify(facts, named \\ nil) do
    modules = ordered()

    case Enum.find(modules, &(&1.key() == named)) || Enum.find(modules, & &1.claims?(facts)) do
      nil -> @fallback
      module -> module.key()
    end
  end

  @doc "The class module of `key`, or the Outside action's when no class has it."
  @spec fetch(String.t() | nil) :: module()
  def fetch(key) do
    case Plugins.fetch(:card_classes, key) do
      {:ok, module} -> module
      :error -> MishkaAutomation.CardClasses.Out
    end
  end

  defp ordered do
    core = Plugins.core(:card_classes)
    {_core, added} = :card_classes |> Plugins.all() |> Enum.split_with(&(&1 in core))
    added ++ core
  end

  @doc false
  @spec effect_in?([map()], [atom()]) :: boolean()
  def effect_in?(after_steps, effects), do: Enum.any?(after_steps, &(&1.effect in effects))
end

defmodule MishkaAutomation.CardClasses.Ask do
  @moduledoc "The core card class `ask`: a question to a person, with options to pick from."
  @behaviour MishkaAutomation.CardClass
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "ask"
  @impl true
  def label, do: gettext("Question")
  @impl true
  def summary, do: gettext("Asks a person to pick an answer.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: :grey
  @impl true
  def confirm, do: nil
  @impl true
  def claims?(%{step: %{type: "question"}}), do: true
  def claims?(_facts), do: false
end

defmodule MishkaAutomation.CardClasses.Risk do
  @moduledoc "The core card class `risk`: what follows cannot be taken back."
  @behaviour MishkaAutomation.CardClass
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "risk"
  @impl true
  def label, do: gettext("Risky action")
  @impl true
  def summary, do: gettext("A payment or another action that asks at every level.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: :rose
  @impl true
  def confirm, do: %{title: gettext("Approve this risky action?"), ok: gettext("Yes, do it")}
  @impl true
  def claims?(%{after: after_steps}),
    do: MishkaAutomation.CardClasses.effect_in?(after_steps, [:permanent])

  def claims?(_facts), do: false
end

defmodule MishkaAutomation.CardClasses.Out do
  @moduledoc "The core card class `out`: what follows reaches another system."
  @behaviour MishkaAutomation.CardClass
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "out"
  @impl true
  def label, do: gettext("Outside action")
  @impl true
  def summary, do: gettext("Does something outside the site.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: :indigo
  @impl true
  def confirm, do: nil
  @impl true
  def claims?(%{after: after_steps}),
    do: MishkaAutomation.CardClasses.effect_in?(after_steps, [:outside])

  def claims?(_facts), do: false
end

defmodule MishkaAutomation.CardClasses.Pub do
  @moduledoc "The core card class `pub`: what follows makes something public."
  @behaviour MishkaAutomation.CardClass
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "pub"
  @impl true
  def label, do: gettext("Public change")
  @impl true
  def summary, do: gettext("Makes something public.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: :amber
  @impl true
  def confirm, do: %{title: gettext("Approve and make it public?"), ok: gettext("Yes, publish")}
  @impl true
  def claims?(%{after: after_steps}), do: Enum.any?(after_steps, &Map.get(&1, :publishes, false))
  def claims?(_facts), do: false
end
