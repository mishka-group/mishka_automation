# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Tabs.Runs do
  @moduledoc """
  The Runs tab of One workflow (#56): its latest 12 runs, and each run that starts while the tab
  is open at the top, in the Runs page's table
  (`MishkaAutomationWeb.Run.Table`, with the columns and actions other extensions add on
  `automation.workflow.runs`) kept to this workflow and drawn in the tab's own columns
  (`MishkaAutomationWeb.Templates.RunRows`), one result at a time from a segmented control, and
  the way to all its runs on the Runs page (its `workflow` filter). Each choice carries the count
  of the table's State filter (`MishkaAutomation.Run.List.state_counts/2`), which the table reads
  itself after each load and each burst of changes, so a choice says how many rows it shows; the
  tab's head is drawn in the table's filter slot, the place that is handed the table. Its foot
  says how many rows the table shows, as the table counts them, never the 12 it read first.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Run
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Run.Table
  alias MishkaCmsCoreWeb.Live.Admin.{Panel, UrlNames}

  @latest 12

  # Each choice and the word of the table's state filter it is (`MishkaAutomation.Run.List`).
  @results %{
    "all" => nil,
    "run" => "running",
    "wait" => "waiting",
    "ok" => "finished",
    "asked" => "asked",
    "warned" => "warned",
    "fail" => "failed",
    "sandbox" => "sandbox"
  }

  @impl true
  def update(%{changed: true}, socket), do: {:ok, socket}

  def update(%{heard: _message}, socket), do: {:ok, socket}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(workflow: assigns.record, context: assigns.context)
      |> assign_new(:result, fn -> "all" end)
      |> assign_new(:parts, fn ->
        Table.parts(MishkaAutomation.Events.workflow_runs_page(), assigns.context)
      end)
      |> url_state()

    {:ok, new_socket}
  end

  defp url_state(socket) do
    id = socket.assigns.workflow.id

    params = %{
      "workflow" => id,
      "state" => @results[socket.assigns.result],
      "per" => to_string(@latest)
    }

    uri = MishkaAutomationWeb.Routes.workflow_path(id, "runs")
    assign(socket, :url_state, UrlNames.decode(params, uri, Run, Table.names()))
  end

  @impl true
  def handle_event("result", %{"result" => result}, socket) when is_map_key(@results, result),
    do: {:noreply, socket |> assign(:result, result) |> url_state()}

  def handle_event("result", _params, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <section
      class="overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid="workflow-runs"
    >
      <Table.table
        id={"workflow-runs-#{@result}"}
        current_user={@context.actor}
        url_state={@url_state}
        parts={@parts}
      >
        <:filters :let={table}>
          <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-4 pb-3">
            <div>
              <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
                {gettext("Runs of this workflow")}
              </h2>
              <div
                class="mt-[3px] text-xs font-medium text-[#6f6d68]"
                data-testid="workflow-runs-sub"
              >
                {if (@workflow.run_count || 0) == 0,
                  do: gettext("It has not run yet."),
                  else:
                    gettext(
                      ".input {$count :number}\n.match $count\none {{1 run in all.}}\n* {{{$count} runs in all. Runs that failed in the last day, wait for a person or are running come first, then the newest.}}",
                      count: @workflow.run_count
                    )}
              </div>
            </div>
            <Panel.panel
              :let={counts}
              async={Table.counts_async(table)}
              key={:counts}
              rows={1}
              class="max-w-full"
            >
              <Components.segmented
                options={options(counts)}
                value={@result}
                event="result"
                param="result"
                target={@myself}
                label={gettext("Which runs")}
                testid="runs-result"
              />
            </Panel.panel>
          </div>
        </:filters>
        <:foot :let={counts}>
          <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 py-3">
            <span class="text-xs font-medium text-[#6f6d68]" data-testid="workflow-runs-foot">
              {foot(counts.shown, @workflow.keep_days)}
            </span>
            <.link
              :if={(@workflow.run_count || 0) > 0}
              navigate={MishkaAutomationWeb.Routes.workflow_runs_path(@workflow.id)}
              class="whitespace-nowrap text-xs font-extrabold text-[#4f4bcc] no-underline"
              data-testid="runs-all"
            >
              {gettext("All runs of this workflow")}
            </.link>
          </div>
        </:foot>
      </Table.table>
    </section>
    """
  end

  # The rows the table shows, counted by the table: the latest it read, and every run that came in
  # at the top while the tab was open.
  defp foot(0, days), do: gettext("Older runs are kept for {$days} days.", days: days)

  defp foot(shown, days),
    do:
      gettext("Showing the latest {$n}. Older runs are kept for {$days} days.",
        n: shown,
        days: days
      )

  defp options(counts) do
    [
      {"all", gettext("All")},
      {"run", gettext("Running")},
      {"wait", gettext("Waits for a person")},
      {"ok", gettext("Finished well")},
      {"asked", gettext("Asked a person")},
      {"warned", gettext("With a warning")},
      {"fail", gettext("Failed")},
      {"sandbox", gettext("Sandbox")}
    ]
    |> Enum.map(fn {value, label} ->
      %{value: value, label: label, count: counts[@results[value] || ""] || 0}
    end)
  end
end
