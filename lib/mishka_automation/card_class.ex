# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClass do
  @moduledoc """
  A kind of decision card (#30): what the Decisions page calls it, the colour of its pill, whether
  Approve asks first, and which cards it claims. The core's are `ask`, `risk`, `pub`, `out`,
  `approval` (a card no other class claims), `level` (a workflow asking to go up), `alert` (an
  alert of the Control room), `hub` (an agent's call through the MCP hub that asks first),
  `share` (a note of Knowledge that asks to be shared wider) and `cap` (a budget or a model
  provider that asks for a higher cap); an extension adds its own on
  `"automation:card_classes"` (`MishkaAutomation.Plugins`), and its classes are asked before the
  core's.

      defmodule MyExtension.CardClass.Payment do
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
  after it, up to the next step that asks a person (#30, plan 2.4), asked in this order: `:permanent`
  or a risk class (`MishkaAutomation.RiskClass`) is a Risky action; a step that publishes
  (`publishes: true` on `use MishkaAutomation.StepType`) a Public change, even when a step that
  reaches outside follows it too (the design's card publishes, then tells the outside world);
  `:outside` an Outside action. A card no class claims, such as an approval with only the site's
  own steps after it, is an Approval (`MishkaAutomation.CardClass.Approval`). Each step is read
  with `MishkaAutomation.Trust.Gate.facts/2`, so a step stricter than its type counts as it says.
  `claims?/1` is given the facts of the step that asks (`facts/0`) and never reads the database:
  the card is classed once, when its wait opens (`MishkaAutomation.Resources.Changes.PutCard`). A
  step type may also name its card's class itself, as `"card_class"` in the decision it returns;
  that wins when the class is known.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  alias MishkaAutomation.Plugins

  @typedoc """
  What a class is told: the step that asks (`step`, its type's info as `type`) and the types of the
  steps that follow it up to the next step that asks a person (`after`), each a
  `MishkaAutomation.StepType` values.
  """
  @type facts :: %{step: map(), type: map() | nil, after: [map()]}

  guardedstruct do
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

  @fallback "approval"

  @doc "The key of the class of a card no class claims: `approval`."
  @spec fallback() :: String.t()
  def fallback, do: @fallback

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

  @doc "The class module of `key`, or the Approval's when no class has it."
  @spec fetch(String.t() | nil) :: module()
  def fetch(key) do
    case Plugins.fetch(:card_classes, key) do
      {:ok, module} -> module
      :error -> MishkaAutomation.CardClass.Approval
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
