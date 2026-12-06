# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClass do
  @moduledoc """
  A kind of decision card (#30): what the Decisions page calls it, the colour of its pill, whether
  Approve asks first, and which cards it claims. The core's are `ask`, `risk`, `out` and `pub`; an
  extension adds its own on `"automation:card_classes"` (`MishkaAutomation.Plugins`), and its
  classes are asked before the core's.

      defmodule MyExtension.CardClasses.Payment do
        use MishkaAutomation.CardClass,
          key: "my_extension.payment",
          label: "Payment",
          summary: "Money leaves the site.",
          tone: :rose,
          confirm: %{title: "Send this payment?", ok: "Yes, pay"}

        @impl true
        def claims?(%{step: %{type: "my_extension.pay"}}), do: true
        def claims?(_facts), do: false
      end

  The values are checked when the class compiles, and its text is translated by `info/0`
  (`GuardedStruct.Contract`).

  A question step's card is a Question; an approval is classed by the highest effect of the steps
  after it, up to the next step that asks a person (#30, plan 2.4): `:permanent` is a Risky
  action, `:outside` an Outside action, and a step whose type says it publishes (`publishes: true`
  on `use MishkaAutomation.StepType`) a Public change; anything else is an Outside action.
  `claims?/1` is given the facts of the step that asks (`facts/0`) and never reads the database:
  the card is classed once, when its wait opens (`MishkaAutomation.Resources.Changes.PutCard`). A
  step type may also name its card's class itself, as `"card_class"` in the decision it returns;
  that wins when the class is known.
  """

  use GuardedStruct

  alias MishkaAutomation.Plugins

  @typedoc """
  What a class is told: the step that asks (`step`, its type's info as `type`) and the types of the
  steps that follow it up to the next step that asks a person (`after`), each a
  `MishkaAutomation.StepType.info/1`.
  """
  @type facts :: %{step: map(), type: map() | nil, after: [map()]}

  guardedstruct gettext: MishkaCmsCore.Gettext do
    field :key, String.t(),
      enforce: true,
      derives: "validate(string, regex=^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)?$)",
      doc: "Unique among card classes; an extension's starts with its name and a dot."

    field :label, String.t(), enforce: true, translate: true, doc: "The pill's word."

    field :summary, String.t(),
      enforce: true,
      translate: true,
      doc: "One sentence on what such a card asks."

    field :settings, module(), doc: "The guarded_struct module of its own options."

    field :tone, atom(),
      enforce: true,
      derives: "validate(enum=Atom[amber::indigo::rose::grey])",
      doc: "The pill's colour, one of the design's tones."

    sub_field :confirm, struct(),
      doc: "The question Approve asks first; nil when it does not ask." do
      field :title, String.t(), enforce: true, translate: true
      field :ok, String.t(), enforce: true, translate: true
    end

    callback :claims?, [facts :: facts()], boolean(),
      doc: "Whether a card of these facts is of this class."
  end

  @fallback "out"

  @doc "The class of a card with these facts, or the one its step type named when it is known."
  @spec classify(facts(), String.t() | nil) :: String.t()
  def classify(facts, named \\ nil) do
    modules = ordered()

    case Enum.find(modules, &(Plugins.key(&1) == named)) ||
           Enum.find(modules, & &1.claims?(facts)) do
      nil -> @fallback
      module -> Plugins.key(module)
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
  use MishkaAutomation.CardClass,
    key: "ask",
    label: "Question",
    summary: "Asks a person to pick an answer.",
    tone: :grey

  @impl true
  def claims?(%{step: %{type: "question"}}), do: true
  def claims?(_facts), do: false
end

defmodule MishkaAutomation.CardClasses.Risk do
  @moduledoc "The core card class `risk`: what follows cannot be taken back."
  use MishkaAutomation.CardClass,
    key: "risk",
    label: "Risky action",
    summary: "A payment or another action that asks at every level.",
    tone: :rose,
    confirm: %{title: "Approve this risky action?", ok: "Yes, do it"}

  @impl true
  def claims?(%{after: after_steps}),
    do: MishkaAutomation.CardClass.effect_in?(after_steps, [:permanent])

  def claims?(_facts), do: false
end

defmodule MishkaAutomation.CardClasses.Out do
  @moduledoc "The core card class `out`: what follows reaches another system."
  use MishkaAutomation.CardClass,
    key: "out",
    label: "Outside action",
    summary: "Does something outside the site.",
    tone: :indigo

  @impl true
  def claims?(%{after: after_steps}),
    do: MishkaAutomation.CardClass.effect_in?(after_steps, [:outside])

  def claims?(_facts), do: false
end

defmodule MishkaAutomation.CardClasses.Pub do
  @moduledoc "The core card class `pub`: what follows makes something public."
  use MishkaAutomation.CardClass,
    key: "pub",
    label: "Public change",
    summary: "Makes something public.",
    tone: :amber,
    confirm: %{title: "Approve and make it public?", ok: "Yes, publish"}

  @impl true
  def claims?(%{after: after_steps}), do: Enum.any?(after_steps, &Map.get(&1, :publishes, false))
  def claims?(_facts), do: false
end
