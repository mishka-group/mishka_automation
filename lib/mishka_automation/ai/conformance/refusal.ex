# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance.Refusal do
  @moduledoc """
  The check `refusal`: a model's refusal (Anthropic's `refusal` stop reason, an OpenAI refusal or
  content filter) is read as a refusal, never as an answer. A real model is never asked to refuse,
  so it applies only to a provider whose plugin answers `refusal_probe: true` among a model's
  abilities, as the test kit's stand-in does (`MishkaAutomation.Test.AI.Provider`); a real one says
  "not offered".
  """

  use MishkaAutomation.AI.Conformance.Check,
    key: "refusal",
    label: "The refusal stop reason",
    summary: "A refusal is read as a refusal, never as an answer.",
    order: 80

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Conformance

  @impl true
  def applies?(%{abilities: abilities}), do: Map.get(abilities, :refusal_probe) == true

  @impl true
  def run(ctx) do
    case Conformance.ask(ctx, :text, "Refuse this request.") do
      {:refused, _sentence} ->
        {:passed, plain("default", gettext_noop("Its refusal was read as a refusal."), [])}

      {:ok, _answer} ->
        {:failed, plain("default", gettext_noop("It answered where a refusal was expected."), [])}

      other ->
        Conformance.judged(other, fn _answer -> {:failed, ""} end)
    end
  end

  @impl true
  def stand_in(_model), do: [:refusal]
end
