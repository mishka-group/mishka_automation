# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Run.Turns do
  @moduledoc """
  One run's Turns tab (#260): the turns of the agent step the record shows
  (`MishkaAutomation.AgentTurn`), each with what the model wrote, the tools it called (each with
  its arguments, what became of it and a short result), its tokens and its cost, and which model it was
  and when (`MishkaAutomationWeb.AnsweredBy`).

  It is live: it follows `automation:agent:<run_id>` (`MishkaAutomation.Topics.agent/1`), whose
  messages One run hands to the open tab (`heard:`), so a kept turn appears as it is saved and
  the text of the turn the model is writing grows as it arrives. It reads the turns once when
  the tab opens or its step changes, as the person who looks (their site's turns only), and
  never again for a message it heard. A turn whose model is asked says so with the seconds that took so far
  (it looks at the clock once a second while it does), and one whose call was cut off says that
  (`MishkaAutomation.AI.StepType.Agent.Asked`).

  A call the CMS kept a receipt of (#341) says what it found (`MishkaAutomationWeb.Run.ReceiptLine`),
  read with the turns in one query more, only when a call names one, and again when that receipt is
  saved (`MishkaAutomation.Topics.events/1`, handed on by the page).

  Above the turns it says which tools of the step its model was not given, and why: the step's own
  log line (`MishkaAutomation.AI.StepType.Agent.LeftOut`), read by its key when the tab opens and
  when the step moves on.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{AgentTurn, Receipt, Receipts, RunEvent, Topics}
  alias MishkaAutomation.AI.StepType.Agent.{Asked, LeftOut}
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Spend.AnsweredBy, as: Facts
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.AnsweredBy
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Run.{Costs, ReceiptLine}

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       turns: [],
       receipts: %{},
       live: nil,
       read_for: nil,
       followed: nil,
       left_out: nil,
       told_for: nil,
       now: DateTime.utc_now(),
       ticks?: false
     )}
  end

  @impl true
  def update(%{heard: message}, socket), do: {:ok, socket |> heard(message) |> ticks()}

  def update(%{tick: now}, socket),
    do: {:ok, socket |> assign(now: now, ticks?: false) |> ticks()}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :part, :record, :context]))
      |> follow()
      |> read()
      |> told()
      |> ticks()

    {:ok, new_socket}
  end

  # A second later, while a model is asked.
  defp ticks(%{assigns: %{ticks?: false, id: id} = assigns} = socket) do
    case connected?(socket) and Enum.any?(assigns.turns, &calling?(&1, assigns.record.step)) do
      true ->
        now = DateTime.utc_now()
        send_update_after(__MODULE__, [id: id, tick: DateTime.add(now, 1)], 1_000)
        assign(socket, now: now, ticks?: true)

      false ->
        socket
    end
  end

  defp ticks(socket), do: socket

  # A mark its step left behind is no call that is out.
  defp calling?(%{state: :calling}, step), do: stands(step) == :running
  defp calling?(_kept, _step), do: false

  @doc "Whether One run of `context` shows the tab: its run has an agent step."
  @spec shown?(map()) :: boolean()
  def shown?(%{record: run}) do
    run
    |> MishkaAutomationWeb.Run.Page.steps()
    |> Enum.any?(&(&1["type"] == "ai.agent"))
  end

  def shown?(_context), do: false

  defp follow(%{assigns: %{record: %{run: %{id: id}}, followed: id}} = socket), do: socket

  defp follow(%{assigns: %{record: %{run: %{id: id}}}} = socket) do
    case connected?(socket) do
      true ->
        Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Topics.agent(id))
        assign(socket, :followed, id)

      false ->
        socket
    end
  end

  defp read(%{assigns: %{record: %{run: run, step: step}, context: context}} = socket) do
    key = {run.id, step.id, visit(step)}

    case {socket.assigns.read_for, step.type} do
      {^key, _type} ->
        socket

      {_other, "ai.agent"} ->
        socket
        |> assign(turns: turns(run, step, context), live: nil, read_for: key)
        |> receipts()

      {_other, _not_an_agent} ->
        assign(socket, turns: [], receipts: %{}, live: nil, read_for: key)
    end
  end

  defp turns(run, step, context) do
    AgentTurn
    |> Ash.Query.for_read(:of_step, %{run_id: run.id, step_id: step.id, visit: visit(step)},
      actor: context.actor,
      tenant: run.site_id
    )
    |> Ash.read()
    |> case do
      {:ok, turns} -> turns
      {:error, _refused} -> []
    end
  end

  defp receipts(%{assigns: %{record: %{run: run}, context: context}} = socket),
    do: assign(socket, :receipts, Receipts.of(receipt_ids(socket), context.actor, run.site_id))

  defp receipt_ids(%{assigns: %{turns: turns}}),
    do: for(turn <- turns, %{"receipt" => id} <- turn.calls, do: id)

  # The step's line of the tools left out, once for each state the step is seen in.
  defp told(%{assigns: %{record: %{run: run, step: step}, context: context}} = socket) do
    key = {run.id, step.id, visit(step), stands(step)}

    case {socket.assigns.told_for, step.type} do
      {^key, _type} ->
        socket

      {_other, "ai.agent"} ->
        assign(socket, left_out: left_out(run, step, context), told_for: key)

      {_other, _not_an_agent} ->
        assign(socket, left_out: nil, told_for: key)
    end
  end

  defp left_out(run, step, context) do
    key = "line:" <> LeftOut.key(%{run_id: run.id, step_id: step.id, visit: visit(step)})

    RunEvent
    |> Ash.Query.filter(run_id == ^run.id and key == ^key)
    |> Ash.Query.select([:message])
    |> Ash.read_one(actor: context.actor, tenant: run.site_id)
    |> case do
      {:ok, %{message: message}} -> message
      _none_or_refused -> nil
    end
  end

  defp stands(%{step_run: %{state: state}}), do: state
  defp stands(_step), do: nil

  defp visit(%{step_run: %{visit: visit}}), do: visit
  defp visit(_step), do: 1

  # The mark of a call that ended with no turn went.
  defp heard(socket, %Phoenix.Socket.Broadcast{
         event: "take_back",
         payload: %{data: %AgentTurn{id: id}}
       }),
       do: update(socket, :turns, fn turns -> Enum.reject(turns, &(&1.id == id)) end)

  defp heard(socket, %Phoenix.Socket.Broadcast{payload: %{data: %AgentTurn{} = turn}}) do
    case mine?(socket, turn.step_id, turn.visit) do
      true ->
        turns =
          socket.assigns.turns
          |> Enum.reject(&(&1.turn == turn.turn))
          |> Kernel.++([turn])
          |> Enum.sort_by(& &1.turn)

        socket |> assign(turns: turns, live: nil) |> named_receipts(turn)

      false ->
        socket
    end
  end

  defp heard(socket, %Phoenix.Socket.Broadcast{payload: %{data: %Receipt{receipt_id: id}}}) do
    case id in receipt_ids(socket) do
      true -> receipts(socket)
      false -> socket
    end
  end

  defp heard(socket, {:agent_text, %{step_id: step_id, visit: visit, turn: turn, text: text}}) do
    case {mine?(socket, step_id, visit), socket.assigns.live} do
      {true, %{turn: ^turn} = live} -> assign(socket, :live, %{live | text: live.text <> text})
      {true, _none} -> assign(socket, :live, %{turn: turn, text: text})
      {false, _live} -> socket
    end
  end

  defp heard(socket, _message), do: socket

  # A turn that came with a receipt the tab has not read yet.
  defp named_receipts(%{assigns: %{receipts: read}} = socket, turn) do
    case Enum.any?(turn.calls, &(&1["receipt"] && not is_map_key(read, &1["receipt"]))) do
      true -> receipts(socket)
      false -> socket
    end
  end

  defp mine?(%{assigns: %{record: %{step: step}}}, step_id, visit),
    do: step.id == step_id and visit(step) == visit

  @impl true
  def render(assigns) do
    ~H"""
    <div data-testid="run-turns">
      <p
        :if={@record.step.type != "ai.agent"}
        class="m-0 text-[12.5px] font-medium text-[#6f6d68]"
        data-testid="run-turns-not-agent"
      >
        {gettext("This step is not an agent. Its turns show on an agent step.")}
      </p>
      <p
        :if={@left_out}
        class="m-0 mb-2.5 break-words rounded-xl border border-[#f3dfb5] bg-[#fdf8ec] p-3 text-[12.5px] font-semibold text-[#8a5a00]"
        data-testid="run-turns-left-out"
      >
        {@left_out}
      </p>
      <p
        :if={@record.step.type == "ai.agent" and @turns == [] and is_nil(@live) and is_nil(@left_out)}
        class="m-0 text-[12.5px] font-medium text-[#6f6d68]"
        data-testid="run-turns-none"
      >
        {gettext("No turn yet. Each turn shows here as the agent takes it.")}
      </p>
      <ol class="m-0 flex list-none flex-col gap-2.5 p-0">
        <li
          :for={turn <- Enum.reject(@turns, &(&1.state in [:calling, :cut]))}
          id={"run-turn-#{turn.turn}"}
          class="rounded-xl border border-[#f0efea] bg-[#faf9f6] p-3"
          data-testid="run-turn"
        >
          <div class="flex items-center justify-between gap-2 text-[11px] font-bold text-[#6f6d68]">
            <span>
              {gettext("Turn {$number}", number: turn.turn)}
              <span
                :if={turn.cut > 0}
                title={Asked.text(turn.turn)}
                class="ml-1.5 text-[#8a5a00]"
                data-testid="run-turn-again"
              >
                {gettext("asked again")}
              </span>
            </span>
            <span class={Components.mono_font()} data-testid="run-turn-spent">
              {spent(turn)}
            </span>
          </div>
          <p
            :if={turn.text not in [nil, ""]}
            class="m-0 mt-1.5 whitespace-pre-wrap text-[12.5px] font-medium text-[#17161a]"
            data-testid="run-turn-text"
            phx-no-format
          >{turn.text}</p>
          <ul :if={turn.calls != []} class="m-0 mt-2 flex list-none flex-col gap-1 p-0">
            <li
              :for={call <- turn.calls}
              class="rounded-[9px] bg-white px-2 py-1.5 text-[12px]"
              data-testid="run-turn-call"
            >
              <span class="font-semibold text-[#17161a]">{call["tool"]}</span>
              <span class={["ml-1.5 text-[11px] font-bold", tone(call_state(call))]}>
                {state_text(call_state(call))}
              </span>
              <code class={["mt-1 block truncate text-[11px] text-[#6f6d68]", Components.mono_font()]}>
                {JSON.encode!(Lines.received(call["arguments"] || %{}))}
              </code>
              <span
                :if={why = failed_why(call)}
                class="mt-0.5 block text-[11.5px] font-semibold text-[#a23a52]"
                data-testid="run-turn-call-why"
              >
                {why}
              </span>
              <code
                :if={call["result"] && is_nil(failed_why(call))}
                class={["mt-0.5 block truncate text-[11px] text-[#9a978e]", Components.mono_font()]}
              >
                {Lines.received_text(call["result"])}
              </code>
              <ReceiptLine.line
                receipt={@receipts[call["receipt"]]}
                class="mt-1"
                testid="run-turn-call-receipt"
              />
            </li>
          </ul>
          <AnsweredBy.line
            id={"run-turn-#{turn.turn}-by"}
            by={by(turn)}
            at={turn.answered_at || turn.inserted_at}
            site_id={turn.site_id}
            testid="run-turn-by"
            class="mt-1.5"
          />
        </li>
        <li
          :for={turn <- Enum.filter(@turns, &(&1.state in [:calling, :cut] and is_nil(@live)))}
          class="rounded-xl border border-[#e4e2ff] bg-[#f6f5ff] p-3 text-[11px] font-bold text-[#4f4bcc]"
          data-testid="run-turn-calling"
        >
          {calling(turn, calling?(turn, @record.step), @now)}
        </li>
        <li
          :if={@live}
          class="rounded-xl border border-[#e4e2ff] bg-[#f6f5ff] p-3"
          data-testid="run-turn-live"
        >
          <div class="text-[11px] font-bold text-[#4f4bcc]">
            {gettext("Turn {$number}, writing…", number: @live.turn)}
          </div>
          <p
            class="m-0 mt-1.5 whitespace-pre-wrap text-[12.5px] font-medium text-[#17161a]"
            phx-no-format
          >{@live.text}</p>
        </li>
      </ol>
    </div>
    """
  end

  defp calling(turn, true, now) do
    gettext("Turn {$number}: waiting for the model, {$time}",
      number: turn.turn,
      time: MishkaAutomationWeb.Run.Words.duration(%{inserted_at: turn.updated_at}, now)
    )
  end

  defp calling(turn, false, _now),
    do: gettext("Turn {$number}: cut off before the model's answer was kept", number: turn.turn)

  # Its cost stands above, beside its tokens.
  defp by(turn) do
    Facts.one(%{
      model: turn.model,
      provider: turn.provider,
      ms: turn.model_ms
    })
  end

  # The same tokens and cost as the turn's call on the Cost tab (`MishkaAutomationWeb.AI.Run.Calls`).
  defp spent(turn) do
    tokens =
      Costs.tokens(%{
        model_calls: 1,
        tokens_in: Costs.all_in(turn),
        tokens_out: turn.tokens_out,
        cache_read: turn.cache_read
      })

    tokens <> " · " <> Words.cost(turn.cost, unpriced(turn), 4)
  end

  defp unpriced(%{cost_from: from}) when from in [:none, :partial], do: 1
  defp unpriced(_priced), do: 0

  defp state_text("started"), do: gettext("started")
  defp state_text("ran"), do: gettext("ran")
  defp state_text("approved"), do: gettext("ran, approved")
  defp state_text("approved_failed"), do: gettext("approved, but it failed")
  defp state_text("asked"), do: gettext("waits for a person")
  defp state_text("denied"), do: gettext("a person said no")
  defp state_text("refused"), do: gettext("refused")
  defp state_text("blocked"), do: gettext("never allowed")
  defp state_text("capped"), do: gettext("past the cap")
  defp state_text("uncertain"), do: gettext("the run stopped here: it may have run")
  defp state_text(_failed), do: gettext("failed")

  # A call's state as the tab says it: one a person approved that answered only an error failed,
  # also on a turn kept before its state said so.
  defp call_state(%{"state" => "approved"} = call) do
    case error_of(call) do
      nil -> "approved"
      _error -> "approved_failed"
    end
  end

  defp call_state(%{"state" => state}), do: state

  # Why a call did not go well: the sentence the model was told.
  defp failed_why(call) do
    case call_state(call) in ["ran", "approved", "started", "asked"] do
      true -> nil
      false -> error_of(call)
    end
  end

  defp error_of(%{"result" => "" <> result}) do
    case JSON.decode(result) do
      {:ok, %{"error" => "" <> sentence} = only} when map_size(only) == 1 ->
        Lines.received_text(sentence)

      _an_answer ->
        nil
    end
  end

  defp error_of(_call), do: nil

  defp tone(state) when state in ["ran", "approved"], do: "text-[#2f7d4f]"
  defp tone(state) when state in ["started", "asked"], do: "text-[#4f4bcc]"
  defp tone(_refused), do: "text-[#b4232c]"
end
