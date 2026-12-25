# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Decisions.AnswerFixPanel do
  @moduledoc """
  "Ask the assistant to fix it" (#358) on the card of a changed answer, a `:panel` part of the Decisions
  page (`MishkaAutomationWeb.Decisions.Parts`). It draws nothing for any other card, for a person who may
  not change the workflow, and on a site where no assistant can answer
  (`MishkaAutomation.Builder.AnswerFix.offer/2`, read off the page when a card is chosen).

  The press keeps the message and opens the workflow in the builder, whose Assistant tab sends it. The
  card stays as it is: a person still answers it.

  ## Test ids

  `answer-fix`, `answer-fix-ask`.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.AnswerFix
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaGervaz.{Messages, Toast}

  @impl true
  def mount(socket), do: {:ok, assign(socket, offered: nil, read: nil)}

  @impl true
  def update(%{id: id, record: card, context: context}, socket) do
    {:ok, socket |> assign(id: id, card: card, context: context) |> read(card, context.actor)}
  end

  # Read once for each card, and again when its state changed.
  defp read(%{assigns: %{read: key}} = socket, card, person) do
    case {card.id, card.state} do
      ^key ->
        socket

      next ->
        socket
        |> assign(read: next, offered: nil)
        |> Messages.start_async(:offer, fn -> {next, AnswerFix.offer(card, person)} end)
    end
  end

  @impl true
  def handle_async(:offer, {:ok, {key, offer}}, %{assigns: %{read: key}} = socket),
    do: {:noreply, assign(socket, :offered, offer)}

  def handle_async(:offer, _of_another_card_or_failed, socket), do: {:noreply, socket}

  @impl true
  def handle_event("ask", _params, %{assigns: %{card: card, context: context}} = socket) do
    case AnswerFix.ask(card, context.actor) do
      {:ok, workflow_id} ->
        {:noreply, push_navigate(socket, to: Routes.builder_path(workflow_id))}

      {:error, sentence} ->
        Toast.send_toast(:error, sentence)
        {:noreply, socket}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} class="empty:hidden">
      <div
        :if={@offered == :ok}
        class="rounded-xl border border-[#dcdbf5] bg-[#faf9ff] px-[13px] py-[11px] [animation:mk-in_.25s]"
        data-testid="answer-fix"
      >
        <p class="m-0 text-[12.5px] font-medium text-[#3a382f]">
          {gettext(
            "The assistant can change the draft so that its steps read the new answer, and try it with that answer. Nothing goes live until you publish."
          )}
        </p>
        <Components.action_button
          class="mt-2.5 h-10 leading-[normal]"
          phx-click="ask"
          phx-target={@myself}
          phx-disable-with={gettext("Opening the draft…")}
          data-testid="answer-fix-ask"
        >
          {gettext("Ask the assistant to fix it")}
        </Components.action_button>
      </div>
    </div>
    """
  end
end
