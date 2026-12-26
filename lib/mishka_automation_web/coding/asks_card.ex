# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.AsksCard do
  @moduledoc """
  "The agents ask" (#40): the open requests of the agents (`MishkaAutomation.Coding.Floor`). Whoever
  may answer one does it here (`MishkaAutomation.Coding.Tasks.Ask.decide/3`); it is the same card as
  in Decisions, so an answer there ends it here. One that wants their words leads to that card.

  ## Test ids

  `coding-asks`, `coding-ask` (with `data-request`), `coding-ask-approve`, `coding-ask-refuse`,
  `coding-ask-words`, `coding-ask-open`, `coding-asks-none`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Tasks.Ask, as: Request
  alias MishkaAutomationWeb.Coding.TaskWords
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaCmsCoreWeb.Live.Admin.Ask
  alias MishkaGervaz.Toast

  attr(:asks, :list, required: true)

  @doc "The card."
  def card(assigns) do
    ~H"""
    <section
      class="rounded-2xl border border-[#f0dfb8] bg-[#fffaf0] px-5 py-[18px]"
      data-testid="coding-asks"
    >
      <div class="flex items-center gap-2.5">
        <span class="flex h-[34px] w-[34px] flex-none items-center justify-center rounded-[10px] bg-[#fdf3dc] text-[#8a5a00]">
          <Components.glyph name="user" size={16} />
        </span>
        <div class="min-w-0 flex-1">
          <h2 class="m-0 text-[10.5px] font-bold uppercase tracking-[0.1em] text-[#8a5a00]">
            {gettext("The agents ask")}
          </h2>
          <div class="text-[13.5px] font-bold text-[#17161a]">{title(length(@asks))}</div>
        </div>
      </div>
      <div class="mt-2.5 flex flex-col gap-[9px]">
        <div
          :for={%{request: request, task: task, mine?: mine?} = ask <- @asks}
          class="mk-in rounded-xl border border-[#f0e1b8] bg-white px-3 py-[11px]"
          data-testid="coding-ask"
          data-request={request.id}
        >
          <div class="text-[13px] font-bold text-[#17161a] [overflow-wrap:anywhere]">
            {request.text}
          </div>
          <div class="mt-[3px] text-[11.5px] font-medium leading-[1.5] text-[#5c5a54] [overflow-wrap:anywhere]">
            {"#{task.title} · #{TaskWords.short(task.repository)} · #{asked(mine?)}"} {request.why}
          </div>
          <div class="mt-2.5 flex flex-wrap gap-2">
            <Components.action_button
              :if={mine? and request.wants == :words}
              variant={:primary}
              class="flex-1"
              navigate={Routes.decisions_path(ask.card_id)}
              data-testid="coding-ask-words"
            >
              {gettext("Answer in Decisions")}
            </Components.action_button>
            <Components.action_button
              :if={mine? and request.wants == :yes}
              variant={:primary}
              class="flex-1"
              phx-click="ask_approve"
              phx-value-id={request.id}
              phx-disable-with={gettext("Approving…")}
              data-testid="coding-ask-approve"
            >
              {gettext("Approve once")}
            </Components.action_button>
            <Components.action_button
              :if={mine? and request.wants == :yes}
              class="flex-1"
              phx-click="ask_refuse"
              phx-value-id={request.id}
              data-testid="coding-ask-refuse"
            >
              {gettext("Refuse")}
            </Components.action_button>
            <Components.action_button
              class="flex-1"
              navigate={Routes.coding_job_path(task.id)}
              data-testid="coding-ask-open"
            >
              {gettext("Open the task")}
            </Components.action_button>
          </div>
        </div>
        <p
          :if={@asks == []}
          class="m-0 text-[12px] font-medium leading-[1.55] text-[#5c5a54]"
          data-testid="coding-asks-none"
        >
          {gettext(
            "No agent asks for anything. A permission request from an agent becomes a decision: it shows here and in Decisions, and it covers one call on one branch."
          )}
        </p>
      </div>
    </section>
    """
  end

  defp title(0), do: gettext("Nothing to answer")

  defp title(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{One request waits for a person}}\n* {{{$count} requests wait for a person}}",
        count: count
      )

  defp asked(true), do: gettext("asks you.")
  defp asked(false), do: gettext("asks another person.")

  @doc "The presses of the card; any other answers nil."
  @spec press(String.t(), map(), Phoenix.LiveView.Socket.t()) ::
          Phoenix.LiveView.Socket.t() | nil
  def press("ask_approve", %{"id" => id}, socket) do
    decide(
      socket,
      id,
      :approved,
      gettext("Approved once. The agent goes on."),
      follow(socket, id)
    )
  end

  def press("ask_refuse", %{"id" => id}, socket) do
    confirm = [
      title: gettext("Refuse this request?"),
      body:
        gettext(
          "The agent hears it, with your reason. Its branch is kept. This cannot be taken back."
        ),
      tone: :danger,
      confirm_label: gettext("Refuse"),
      reason: [
        label: gettext("Why (the agent and the others see it)"),
        placeholder: gettext("The fix should also cover the Atom feed"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, nil, "ask_refused", %{"id" => id})
  end

  def press("ask_refused", %{"id" => id, "reason" => why}, socket),
    do: decide(socket, id, {:rejected, why}, gettext("Refused. The agent hears why."))

  def press(_event, _params, _socket), do: nil

  # The way to the task, which goes on now.
  defp follow(%{assigns: %{floor: %{asks: asks}}}, id) do
    case Enum.find(asks, &(&1.request.id == id)) do
      %{task: task} ->
        [navigate: Routes.coding_job_path(task.id), link_label: gettext("Follow it")]

      nil ->
        []
    end
  end

  defp follow(_socket, _id), do: []

  defp decide(socket, id, answer, said, more \\ []) do
    case Request.decide(id, answer, socket.assigns.current_user) do
      :ok ->
        Toast.push(socket, :ok, said, more)

      :none ->
        Toast.push(socket, :warn, gettext("This request does not wait for you any more."))
    end
  end
end
