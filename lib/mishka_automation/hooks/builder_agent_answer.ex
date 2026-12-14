# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BuilderAgentAnswer do
  @moduledoc """
  A person answers, in an editor's Assistant tab, a card an agent's call raised on the open
  document (ADR 0031, amendment "The builder connects an agent in a dialog"): on the builder's
  `"builder:agent:answer"` event, the card is read again as the person
  (`MishkaAutomation.Hooks.BuilderAgentCards.card/4`, so only a waiting card of this document they
  may answer is found), then answered through the wait's own `:answer` (`:master_answer` for a
  master, `MishkaAutomation.Scope.update/4`) with the answer the Decisions page sends: `"approved"`,
  or `"rejected"` with the person's words (`note`, which a refusal needs) and the kind of its
  reason (`reason_kind`). So `MishkaAutomation.Resources.Validations.MayAnswer`,
  `MishkaAutomation.Resources.Validations.AnswerShape` and the wait's policies decide, and an agent
  never answers: the wait's agent rule keeps `:answer` for a person, and a call that carries an
  MCP hub context is refused here before anything is read.

  The payload is `%{section:, resource_id:, site_id:, actor:, context:, card_id:, answer:,
  reason_kind:, note:, result: nil}`, `answer` `:approve` or `:reject`. The answer sets `result`
  to `{:ok, sentence}` or `{:error, sentence}`.

  Like the Decisions page it sends `[:mishka_cms, :automation_card, :answered]` with the metadata
  `:wait_id`, `:kind` (`"approved"` or `"rejected"`), `:user_id` and `:where` (`:builder`).
  """
  use MishkaInstaller.Event.Hook, event: "builder:agent:answer", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hooks.BuilderAgentCards
  alias MishkaAutomation.Scope

  @answered_event [:mishka_cms, :automation_card, :answered]

  @impl true
  def call(%{result: nil, actor: actor, card_id: card_id} = payload)
      when is_map(actor) and is_binary(card_id) do
    new_payload = %{payload | result: answer(payload)}
    {:reply, new_payload}
  end

  def call(payload), do: {:reply, payload}

  @doc "Answers the payload's card as its person (see the moduledoc)."
  @spec answer(map()) :: {:ok, String.t()} | {:error, String.t()}
  def answer(%{context: %{shared: %{hub: _agent}}}), do: {:error, agents_never()}

  def answer(%{actor: actor, card_id: card_id, resource_id: id, site_id: site_id} = payload)
      when is_binary(id) and is_binary(site_id) do
    with {:ok, answer} <- answer_of(payload),
         {:ok, card} <- found(BuilderAgentCards.card(card_id, id, site_id, actor)),
         {:ok, done} <- Scope.update(card, :answer, %{answer: answer}, actor) do
      :telemetry.execute(@answered_event, %{count: 1}, %{
        wait_id: done.id,
        kind: answer["answer"],
        user_id: actor.id,
        where: :builder
      })

      {:ok, said(answer)}
    else
      {:error, error} -> {:error, sentence(error)}
    end
  end

  def answer(_payload), do: {:error, gone()}

  defp answer_of(%{answer: :approve}), do: {:ok, %{"answer" => "approved"}}

  defp answer_of(%{answer: :reject} = payload) do
    {:ok,
     %{
       "answer" => "rejected",
       "note" =>
         payload |> Map.get(:note) |> to_string() |> String.trim() |> String.slice(0, 2000),
       "reason_kind" => reason(Map.get(payload, :reason_kind)),
       "lesson" => true
     }}
  end

  defp answer_of(_payload), do: {:error, gettext("Approve or reject it.")}

  defp reason(kind) when kind in ["wrong", "not_now", "should_not", "other"], do: kind
  defp reason(_unknown), do: "other"

  defp found({:ok, card}), do: {:ok, card}
  defp found(:error), do: {:error, gone()}

  defp said(%{"answer" => "approved"}),
    do: gettext("Approved. It runs once, the next time the agent asks.")

  defp said(_rejected), do: gettext("Rejected. The agent is told why.")

  defp sentence(sentence) when is_binary(sentence), do: sentence
  defp sentence(%{errors: [first | _rest]}), do: sentence(first)
  defp sentence(%{message: message}) when is_binary(message) and message != "", do: message
  defp sentence(_error), do: gettext("This card could not be answered.")

  defp gone, do: gettext("This card is answered or gone.")

  defp agents_never, do: gettext("Only a person answers a decision card.")
end
