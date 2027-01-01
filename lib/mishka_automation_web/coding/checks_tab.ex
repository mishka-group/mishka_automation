# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.ChecksTab do
  @moduledoc """
  The Checks tab of a coding task's page (#70, design board Task): what the server's checks say of the work
  that was handed in last, the evidence, the fix rounds with what they taught, and `drawer/1`, one check in full.

  A task with no repository says so instead (`job-no-repository`).

  ## Test ids

  `job-checks`, `job-checks-note`, `job-check` (with `data-state`), `job-check-result`,
  `job-checks-again`, `job-checks-output`, `job-checks-no-place`, `job-checks-pair`, `job-evidence`,
  `job-rounds`, `job-round`, `job-check-drawer`, `job-check-refused`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Checks
  alias MishkaAutomationWeb.Checks.Taught
  alias MishkaAutomationWeb.Coding.{ChecksWords, Parts}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @drawer "job-check-drawer"

  @doc "The id of the drawer of one check."
  @spec drawer_id() :: String.t()
  def drawer_id, do: @drawer

  # The run of a workflow's step went on with what its checks said.
  defp went_on?(%{kind: kind, state: state}), do: kind == :step and state in [:done, :failed]

  defp run_text(true, _round), do: gettext("Running…")
  defp run_text(false, nil), do: gettext("Run the checks")
  defp run_text(false, _round), do: gettext("Run the checks again")

  @doc "The tab."
  def tab(%{record: %{repository: nil}} = assigns), do: Parts.no_repository(assigns)

  def tab(assigns) do
    %{round: round, may_run?: may_run?, place?: place?} = assigns.context
    rows = ChecksWords.rows(assigns.record, round)

    assigns =
      assign(assigns,
        round: round,
        rows: rows,
        shown: ChecksWords.shown(rows),
        running?: ChecksWords.running?(round),
        may_run?: may_run?,
        place?: place?
      )

    ~H"""
    <div class="flex flex-col gap-4">
      <Components.banner :if={!@place?} tone={:warn} icon="server" testid="job-checks-no-place">
        {Checks.no_place()} {gettext("Until one is paired, no work of an agent can pass.")}
        <:actions>
          <Components.action_button navigate={Routes.agents_path()} data-testid="job-checks-pair">
            {gettext("Pair one")}
          </Components.action_button>
        </:actions>
      </Components.banner>
      <div class="grid grid-cols-[minmax(0,1.2fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1">
        <div class="min-w-0">
          <Components.block
            title={gettext("Server checks")}
            sub={gettext("Only these can pass the task. The agent cannot pass its own work.")}
            testid="job-checks"
          >
            <:actions>
              <Components.action_button
                :if={@may_run? and not went_on?(@record)}
                icon="refresh"
                class={@running? && "opacity-60"}
                phx-click="job_checks_again"
                data-testid="job-checks-again"
              >
                {run_text(@running?, @round)}
              </Components.action_button>
            </:actions>
            <p
              :if={note = ChecksWords.note(@round)}
              class="m-0 border-t border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54] [overflow-wrap:anywhere]"
              data-testid="job-checks-note"
            >
              {note}
            </p>
            <button
              :for={row <- @rows}
              type="button"
              class="mk-row flex w-full cursor-pointer items-center gap-[11px] border-0 border-t border-solid border-[#f0efea] bg-white px-5 py-[11px] text-left"
              phx-click="job_check_open"
              phx-value-key={row.key}
              data-testid="job-check"
              data-state={row.state}
            >
              <span
                class={[
                  "flex size-[22px] flex-none items-center justify-center rounded-full text-[11px] font-extrabold text-white",
                  circle(row.state)
                ]}
                aria-hidden="true"
              >
                {mark(row.state)}
              </span>
              <span class="min-w-0 flex-auto">
                <span class="block text-[13px] font-bold text-[#17161a]">{row.name}</span>
                <span class="block text-[11.5px] font-medium text-[#6f6d68] [overflow-wrap:anywhere]">
                  {row.run}
                </span>
              </span>
              <span
                class={[Components.mono_font(), "flex-none text-[11px]", ink(row.state)]}
                data-testid="job-check-result"
              >
                {ChecksWords.result(row)}
              </span>
            </button>
            <Components.dark_block
              :if={@shown}
              class="border-t border-[#f0efea] px-4 py-3"
              data-testid="job-checks-output"
            >
              <div class={["text-[10.5px] font-bold", over(@shown.state)]}>
                {ChecksWords.shown_title(@shown)}
              </div>
              <div
                class={[
                  Components.mono_font(),
                  "mt-1.5 max-h-[420px] overflow-y-auto text-[11.5px] leading-[1.6] whitespace-pre-wrap text-[#e8e6f0] [overflow-wrap:anywhere]"
                ]}
                phx-no-format
              >{Enum.join(@shown.lines, "\n")}</div>
            </Components.dark_block>
          </Components.block>
        </div>

        <div class="flex min-w-0 flex-col gap-4">
          <Components.block
            title={gettext("Evidence")}
            sub={gettext("Before and after, recorded by the server.")}
            testid="job-evidence"
          >
            <Components.drawer_list items={ChecksWords.evidence(@round)} roomy />
          </Components.block>
          <Components.block
            title={gettext("Fix rounds")}
            sub={rounds_line(@record.rounds)}
            testid="job-rounds"
          >
            <div class="grid grid-cols-2 gap-2 px-5 pb-5">
              <div
                :for={round <- ChecksWords.rounds(@record)}
                class={["rounded-xl border px-3 py-2.5", box(round.tone)]}
                data-testid="job-round"
              >
                <div class="text-[10.5px] font-bold">{round.name}</div>
                <div class="mt-[3px] text-[12.5px] font-bold text-[#17161a]">{round.text}</div>
              </div>
            </div>
            <Taught.lines lines={@context[:taught] || []} class="px-5 pb-5" />
          </Components.block>
        </div>
      </div>
    </div>
    """
  end

  defp rounds_line(0),
    do: gettext("After a failed check a person takes over at once.")

  defp rounds_line(rounds) do
    gettext(
      "After a failed check the agent may try again, {$count} times at most. Then a person takes over.",
      count: rounds
    )
  end

  defp mark(:passed), do: "✓"
  defp mark(:failed), do: "×"
  defp mark(state) when state in [:fixing, :no_result], do: "!"
  defp mark(:running), do: "…"
  defp mark(:none), do: ""

  defp circle(:passed), do: "bg-[#1f9d6b]"
  defp circle(:failed), do: "bg-[#c8546d]"
  defp circle(:fixing), do: "mk-pulse-a bg-[#8a5a00]"
  defp circle(:no_result), do: "bg-[#8a5a00]"
  defp circle(:running), do: "mk-pulse-i bg-[#5b57d6]"
  defp circle(:none), do: "bg-[#d6d3cb]"

  defp ink(:passed), do: "text-[#177a53]"
  defp ink(:failed), do: "text-[#a23a52]"
  defp ink(state) when state in [:fixing, :no_result], do: "text-[#8a5a00]"
  defp ink(:running), do: "text-[#4f4bcc]"
  defp ink(:none), do: "text-[#6f6d68]"

  defp over(state) when state in [:failed, :fixing], do: "text-[#f08aa0]"
  defp over(:no_result), do: "text-[#f0b453]"
  defp over(_state), do: "text-[#4fd39f]"

  defp box(:mute), do: "border-[#ecebe6] bg-[#faf9f6] text-[#6f6d68]"
  defp box(:warn), do: "border-[#f0e1b8] bg-[#fffdf6] text-[#8a5a00]"
  defp box(:bad), do: "border-[#f0d5dc] bg-[#fdf4f6] text-[#a23a52]"

  attr(:row, :any, required: true, doc: "one of `ChecksWords.rows/2`, or nil")
  attr(:task, :map, required: true)
  attr(:round, :any, required: true)

  @doc "One check in full: what ran, its result and what it printed."
  def drawer(assigns) do
    ~H"""
    <Windows.drawer
      id="job-check-drawer"
      title={(@row && @row.name) || gettext("A server check")}
      sub={gettext("A server check of \"{$title}\"", title: @task.title)}
      icon="shield"
      ui={UIAdapter}
    >
      <div :if={@row} class="flex flex-col gap-4" data-testid="job-check-drawer">
        <Components.drawer_section title={gettext("What ran")}>
          <Components.drawer_code code={@row.run} />
          <p class="mt-1.5 mb-0 text-[11.5px] font-medium text-[#6f6d68]">
            {gettext("On the server, in a clean copy of the branch")}
          </p>
        </Components.drawer_section>
        <Components.drawer_section title={gettext("Result")}>
          <Components.drawer_rows rows={facts(@row)} />
        </Components.drawer_section>
        <Components.drawer_section :if={@row.lines != []} title={gettext("What it printed")}>
          <Components.drawer_code code={Enum.join(@row.lines, "\n")} />
        </Components.drawer_section>
        <Components.drawer_section
          :if={@round && @round.refused != []}
          title={gettext("Where it was not let out to")}
          testid="job-check-refused"
        >
          <Components.drawer_rows rows={
            for one <- @round.refused,
                do: {one["host"], gettext("{$count} times", count: one["times"])}
          } />
        </Components.drawer_section>
        <Components.drawer_note tone={note_tone(@row.state)}>
          {note(@row)}
        </Components.drawer_note>
      </div>
      <:actions>
        <Components.action_button phx-click={Windows.ask_close("job-check-drawer")}>
          {gettext("Close")}
        </Components.action_button>
        <Components.action_button
          :if={@task.run_id}
          variant={:primary}
          navigate={Routes.run_path(@task.run_id)}
        >
          {gettext("Open the run")}
        </Components.action_button>
      </:actions>
    </Windows.drawer>
    """
  end

  defp facts(row) do
    [
      {gettext("State"), ChecksWords.result(row)},
      {gettext("Took"),
       if(row.seconds, do: gettext("{$seconds} s", seconds: row.seconds), else: gettext("n/a"))},
      {gettext("Ran on"), gettext("The server, not the machine of the agent")}
    ]
  end

  defp note_tone(state) when state in [:failed, :fixing], do: :danger
  defp note_tone(:no_result), do: :warn
  defp note_tone(_state), do: :mute

  defp note(%{state: state}) when state in [:failed, :fixing], do: gettext("This check failed.")

  defp note(%{state: :no_result, why: why}) when is_binary(why),
    do:
      gettext(
        "{$why} No result never counts as passed. Where the repository has no use for this check, take its tick out in the step or in the next task.",
        why: why
      )

  defp note(%{state: :no_result}),
    do: gettext("It could not say anything, and no result never counts as passed.")

  defp note(_row) do
    gettext(
      "A check runs on the server after every submit. The agent sees the result and nothing else."
    )
  end
end
