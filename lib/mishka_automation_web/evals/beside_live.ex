# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.BesideLive do
  @moduledoc """
  "Before and after" in the drawer of a run that tried a draft, another model or a skill's draft (#332,
  design board Suite): how many of the same examples passed before and now, and each example with its
  two answers, the ones that got worse first, ten at a time. The held-back ones count with the others and
  are told as one line, never by name (`MishkaAutomation.Evals.Sealed`).

  It is handed the `run` (a `MishkaAutomation.EvalRun` with its `results`, their tries left out) and its
  `suite`. The answers of the ten shown are read off the paint, in three queries: the run's own, and the
  newest of what ran before (`MishkaAutomation.Evals.Beside`).

  ## Test ids

  `eval-beside`, `eval-beside-counts`, `eval-beside-held`, `eval-beside-case` (`data-change`), `eval-beside-before`,
  `eval-beside-now`, `eval-beside-more`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.EvalResult
  alias MishkaAutomation.Evals.{Beside, Comparison, Sealed}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Evals.{Answers, CaseDrawer}
  alias MishkaCmsCore.Localized

  @page 10

  @impl true
  def update(%{run: run} = assigns, socket) do
    case socket.assigns[:run] do
      %{id: id} when id == run.id ->
        {:ok, socket}

      _another ->
        {:ok, socket |> assign(assigns) |> assign(shown: @page, answers: %{}) |> read()}
    end
  end

  @impl true
  def handle_event("more", _params, socket),
    do: {:noreply, socket |> update(:shown, &(&1 + @page)) |> read()}

  @impl true
  def handle_async(:answers, {:ok, answers}, socket),
    do: {:noreply, update(socket, :answers, &Map.merge(&1, answers))}

  def handle_async(:answers, {:exit, _why}, socket), do: {:noreply, socket}

  defp read(%{assigns: %{run: run, suite: suite, shown: shown, answers: known}} = socket) do
    {open, sealed} = Sealed.split(run.results)
    rows = Enum.sort_by(open, &{rank(&1), &1.name})
    ids = for %{case_id: id} <- Enum.take(rows, shown), id && !known[id], do: id

    socket
    |> assign(rows: rows, sealed: sealed, counts: counts(run.results))
    |> MishkaGervaz.Messages.start_async(:answers, fn -> answers(run, suite, ids) end)
  end

  defp rank(%{change: :broke}), do: 0
  defp rank(%{state: :unsteady}), do: 1
  defp rank(%{change: :fixed}), do: 2
  defp rank(%{state: :fail}), do: 3
  defp rank(%{state: :no_result}), do: 4
  defp rank(_same), do: 5

  # Of the examples both versions answered: how many passed before and now.
  defp counts(rows) do
    compared = Enum.filter(rows, &(&1.change in Comparison.compared()))
    now = Enum.count(compared, &(&1.state == :pass))
    by = Enum.frequencies_by(compared, & &1.change)

    %{
      of: length(compared),
      now: now,
      before: now - Map.get(by, :fixed, 0) + Map.get(by, :broke, 0)
    }
  end

  defp answers(run, suite, ids) do
    changed = run.asked_for["changed"]

    now =
      EvalResult
      |> Ash.Query.filter(run_id == ^run.id and case_id in ^ids)
      |> Ash.Query.select([:id, :case_id, :tries])
      |> Ash.read!(tenant: run.site_id, authorize?: false)
      |> Map.new(&{&1.case_id, Answers.line(&1, changed)})

    {_run, before} = Beside.answers(suite, run.asked_for["live"], whole: true, only: ids)

    Map.new(ids, fn id ->
      {id,
       %{
         now: now[id],
         before: Answers.line(before[id], changed),
         state: before[id] && to_string(before[id].state)
       }}
    end)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section id={@id} class="flex flex-col gap-2" data-testid="eval-beside">
      <h3 class="m-0 text-[11px] font-bold text-[#6f6d68]">{gettext("Before and after")}</h3>
      <dl
        :if={@counts.of > 0}
        class="m-0 grid grid-cols-[1fr_auto_auto] gap-x-4 gap-y-1"
        data-testid="eval-beside-counts"
      >
        <dt></dt>
        <dd class="m-0 text-[11px] font-bold text-[#6f6d68]">{gettext("Before")}</dd>
        <dd class="m-0 text-[11px] font-bold text-[#6f6d68]">{gettext("Now")}</dd>
        <dt class="font-medium text-[#6f6d68]">{gettext("The same examples that pass")}</dt>
        <dd class="m-0">{Localized.number(@counts.before)} / {Localized.number(@counts.of)}</dd>
        <dd class="m-0 font-bold">
          {Localized.number(@counts.now)} / {Localized.number(@counts.of)}
        </dd>
      </dl>
      <ul class="m-0 flex list-none flex-col gap-2 p-0">
        <li
          :for={row <- Enum.take(@rows, @shown)}
          class="rounded-xl border border-[#ecebe6] bg-white px-3 py-2.5"
          data-testid="eval-beside-case"
          data-change={row.change}
        >
          <p class="m-0 flex items-baseline gap-2">
            <b class="min-w-0 flex-auto font-bold text-[#17161a] [overflow-wrap:anywhere]">
              {row.name}
            </b>
            <span class="flex-none text-[11px] font-semibold text-[#6f6d68]">{change(row)}</span>
          </p>
          <p :if={said(row)} class="m-0 mt-0.5 text-[#3a382f] [overflow-wrap:anywhere]">
            {said(row)}
          </p>
          <dl class="m-0 mt-1.5 grid grid-cols-[auto_auto_1fr] items-start gap-x-2 gap-y-1 text-[11.5px] text-[#3a382f]">
            <.side
              word={gettext("Before")}
              state={@answers[row.case_id][:state]}
              text={@answers[row.case_id][:before]}
              testid="eval-beside-before"
            />
            <.side
              word={gettext("Now")}
              state={to_string(row.state)}
              text={@answers[row.case_id][:now]}
              testid="eval-beside-now"
            />
          </dl>
        </li>
      </ul>
      <p :if={@sealed != []} class="m-0 text-[#6f6d68]" data-testid="eval-beside-held">
        {held(@sealed)}
      </p>
      <Components.action_button
        :if={length(@rows) > @shown}
        phx-click="more"
        phx-target={@myself}
        data-testid="eval-beside-more"
      >
        {gettext("Show {$n} more", n: min(length(@rows) - @shown, 10))}
      </Components.action_button>
    </section>
    """
  end

  attr(:word, :string, required: true)
  attr(:state, :string, default: nil)
  attr(:text, :string, default: nil)
  attr(:testid, :string, required: true)

  defp side(assigns) do
    ~H"""
    <dt class="font-bold text-[#6f6d68]">{@word}</dt>
    <dd class="m-0"><CaseDrawer.mark status={@state} /></dd>
    <dd class="m-0 min-w-0 [overflow-wrap:anywhere]" data-testid={@testid}>
      {@text || gettext("no answer")}
    </dd>
    """
  end

  defp change(%{reused_id: id}) when not is_nil(id), do: gettext("not asked again")
  defp change(%{change: :broke}), do: gettext("got worse")
  defp change(%{state: :unsteady}), do: gettext("unsteady")
  defp change(%{change: :fixed}), do: gettext("better")
  defp change(%{change: :same}), do: gettext("as good")
  defp change(%{state: :no_result}), do: gettext("no result")
  defp change(%{change: :no_result}), do: gettext("no result before")
  defp change(_new), do: gettext("new")

  defp held(results),
    do:
      gettext(
        "Held back, so not shown one by one: {$passing} of {$of} pass, {$worse} got worse.",
        passing: Enum.count(results, &(&1.state == :pass)),
        of: length(results),
        worse: Enum.count(results, &(&1.change == :broke))
      )

  # Why it does not pass, or why there is nothing to say.
  defp said(%{state: :pass}), do: nil

  defp said(%{verdicts: verdicts}),
    do: Enum.find_value(verdicts, &(&1["status"] in ["fail", "no_result"] && &1["reason"]))
end
