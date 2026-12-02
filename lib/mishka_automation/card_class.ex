# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClass do
  @moduledoc """
  A kind of decision card (#30): what the Decisions page calls it, the colour of its pill, whether
  Approve asks first, and which cards it claims. The core's are `ask`, `risk`, `out` and `pub`
  (`MishkaAutomation.CardClasses`); an extension adds its own on `"automation:card_classes"`
  (`MishkaAutomation.Plugins`), and its classes are asked before the core's.

      defmodule MyExtension.CardClasses.Payment do
        @behaviour MishkaAutomation.CardClass
        use Gettext, backend: MishkaCmsCore.Gettext

        def key, do: "my_extension.payment"
        def label, do: gettext("Payment")
        def summary, do: gettext("Money leaves the site.")
        def settings, do: nil
        def tone, do: :rose
        def confirm, do: %{title: gettext("Send this payment?"), ok: gettext("Yes, pay")}
        def claims?(%{step: %{type: "my_extension.pay"}}), do: true
        def claims?(_facts), do: false
      end

  `claims?/1` is given the facts of the step that asks (`facts/0`) and never reads the database:
  the card is classed once, when its wait opens (`MishkaAutomation.Resources.Changes.PutCard`). A
  step type may also name its card's class itself, as `"card_class"` in the decision it returns;
  that wins when the class is known.
  """

  @typedoc """
  What a class is told: the step that asks (`step`, its type's info as `type`) and the types of the
  steps that follow it up to the next step that asks a person (`after`), each a
  `MishkaAutomation.StepType.info/1`.
  """
  @type facts :: %{step: map(), type: map() | nil, after: [map()]}

  @typedoc "The pill's colour: one of the design's tones."
  @type tone :: :amber | :indigo | :rose | :grey

  @doc "Its key, unique among card classes."
  @callback key() :: String.t()
  @doc "The pill's word."
  @callback label() :: String.t()
  @doc "One sentence on what such a card asks."
  @callback summary() :: String.t()
  @doc "The guarded_struct module of its own options, or nil."
  @callback settings() :: module() | nil
  @doc "The pill's colour."
  @callback tone() :: tone()
  @doc "The question Approve asks first (`title`, `ok`), or nil when it does not ask."
  @callback confirm() :: %{title: String.t(), ok: String.t()} | nil
  @doc "Whether a card of these facts is of this class."
  @callback claims?(facts()) :: boolean()
end
