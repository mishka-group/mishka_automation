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

  alias MishkaAutomation.AI.Conformance

  @impl true
  def applies?(_model), do: true

  @impl true
  def run(ctx) do
    ref = make_ref()
    me = self()

    ctx
    |> Conformance.ask(:text, "Reply with the single word: ready", %{},
      on_failed: &send(me, {ref, &1})
    )
    |> Conformance.judged(&judge/1)
    |> chatless(status(ref, nil))
  end

  # The status of the last answer that failed, nil for none. Each is here once the call ended.
  defp status(ref, last) do
    receive do
      {^ref, status} -> status(ref, status)
    after
      0 -> last
    end
  end

  # Nothing answers a chat there: no such path, or no such call.
  defp chatless({:failed, why}, status) when status in [404, 405, 501],
    do: {:no_chat, no_chat(why)}

  defp chatless(result, _status), do: result

  defp no_chat(why),
    do:
      plain(
        "default",
        gettext_noop(
          "It answers no chat at this address ({$why}). A model that writes out speech or finds by meaning needs none: pick it in Settings, Knowledge. For a chat model, check its id and the address."
        ),
        why: String.trim_trailing(why, ".")
      )

  defp judge(%{text: text} = answer) when text != "",
    do: {:passed, plain("default", gettext_noop("It answered in plain text."), []), answer}

  defp judge(_answer), do: {:failed, plain("default", gettext_noop("It answered no text."), [])}

  @impl true
  def stand_in(_model), do: [{:text, "ready"}]
end
