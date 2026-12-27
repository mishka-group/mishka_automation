# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance.Text do
  @moduledoc """
  The check `text`: the model answers a short question in plain text. Its call is the first of
  every test, so a key the provider refuses or a model it does not know fails here first, and
  `usage` and `session_header` read its answer.

  A server that has no chat at all, as one that only writes out speech, answers `:no_chat`: its
  models are for another job, and nothing is wrong with the server.
  """

  use MishkaAutomation.AI.Conformance.Check,
    key: "text",
    label: "Plain text",
    summary: "It answers a short question in plain text.",
    order: 10

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.{Conformance, Said}

  @impl true
  def applies?(_model), do: true

  @impl true
  def run(ctx),
    do:
      ctx
      |> Conformance.ask(:text, "Reply with the single word: ready")
      |> Conformance.judged(&judge/1)
      |> chatless()

  defp chatless({:failed, sentence}) do
    case Said.nothing_there(sentence) do
      nil -> {:failed, sentence}
      answered -> {:no_chat, no_chat(answered)}
    end
  end

  defp chatless(result), do: result

  defp no_chat(answered),
    do:
      plain(
        "default",
        gettext_noop(
          "It answers no chat at this address ({$answered}). A model that writes out speech or finds by meaning needs none: pick it in Settings, Knowledge. For a chat model, check its id and the address."
        ),
        answered: answered
      )

  defp judge(%{text: text} = answer) when text != "",
    do: {:passed, plain("default", gettext_noop("It answered in plain text."), []), answer}

  defp judge(_answer), do: {:failed, plain("default", gettext_noop("It answered no text."), [])}

  @impl true
  def stand_in(_model), do: [{:text, "ready"}]
end
