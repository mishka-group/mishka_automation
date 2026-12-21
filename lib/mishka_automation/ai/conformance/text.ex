# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance.Text do
  @moduledoc """
  The check `text`: the model answers a short question in plain text. Its call is the first of
  every test, so a key the provider refuses or a model it does not know fails here first, and
  `usage` and `session_header` read its answer.
  """

  use MishkaAutomation.AI.Conformance.Check,
    key: "text",
    label: "Plain text",
    summary: "It answers a short question in plain text.",
    order: 10

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Conformance

  @impl true
  def applies?(_model), do: true

  @impl true
  def run(ctx),
    do:
      ctx
      |> Conformance.ask(:text, "Reply with the single word: ready")
      |> Conformance.judged(&judge/1)

  defp judge(%{text: text} = answer) when text != "",
    do: {:passed, plain("default", gettext_noop("It answered in plain text."), []), answer}

  defp judge(_answer), do: {:failed, plain("default", gettext_noop("It answered no text."), [])}

  @impl true
  def stand_in(_model), do: [{:text, "ready"}]
end
