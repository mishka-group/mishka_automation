# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Tabs.Runs do
  @moduledoc """
  The Runs tab of One workflow (#56): its latest eleven runs of one result, chosen in a segmented
  control whose every choice carries its count from one grouped read (`run_counts`), each row
  opening One run, and the way to all its runs on the Runs page, its name in the search.

  The rows are this tab's own until the Runs page's table (#29) lands; that table, given the
  workflow's filter, then draws them.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Run.Words
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Workflow.Page
  alias MishkaCmsCoreWeb.Live.Admin.Panel

  @shown 11
  @results ~w(all run ok asked fail sandbox)
  @cols "grid-cols-[70px_minmax(140px,190px)_minmax(0,1.3fr)_minmax(0,1fr)_90px_70px]"

  @impl true
  def update(%{changed: true}, socket), do: {:ok, read(socket)}
  def update(%{retry: "runs"}, socket), do: {:ok, read(socket)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(workflow: assigns.record, context: assigns.context)
      |> assign_new(:result, fn -> "all" end)
      |> read_once()

    {:ok, new_socket}
  end

  defp read_once(%{assigns: %{runs: _read}} = socket), do: socket
  defp read_once(socket), do: read(socket)

  defp read(socket) do
    %{id: id, site_id: site} = socket.assigns.workflow
    actor = socket.assigns.context.actor
    result = socket.assigns.result

    assign_async(socket, :runs, fn ->
      case Page.runs(id, site, actor, result, @shown) do
        {:ok, found} -> {:ok, %{runs: found}}
        {:error, reason} -> {:error, reason}
      end
    end)
  end

  @impl true
  def handle_event("result", %{"result" => result}, socket) when result in @results,
    do: {:noreply, socket |> assign(:result, result) |> read()}

  def handle_event("result", _params, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :cols, @cols)

    ~H"""
    <section
      class="overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid="workflow-runs"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-4 pb-3">
        <div>
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Runs of this workflow")}
          </h2>
          <div class="mt-[3px] text-xs font-medium text-[#6f6d68]" data-testid="runs-sub">
            {if (@workflow.run_count || 0) == 0,
              do: gettext("It has not run yet."),
              else: gettext("%{n} runs in all. The newest are first.", n: @workflow.run_count)}
          </div>
        </div>
        <Panel.panel :let={found} async={@runs} key={:runs} rows={1}>
          <Components.segmented
            options={options(found.counts)}
            value={@result}
            event="result"
            param="result"
            target={@myself}
            label={gettext("Which runs")}
            testid="runs-result"
          />
        </Panel.panel>
      </div>
      <Panel.panel :let={found} async={@runs} key={:runs}>
        <div class="overflow-x-auto">
          <div class="min-w-[720px]">
            <Components.list_head cols={@cols}>
              <span>{gettext("Run")}</span>
              <span>{gettext("Result")}</span>
              <span>{gettext("Stopped or stands at")}</span>
              <span>{gettext("Started by")}</span>
              <span>{gettext("When")}</span>
              <span class="text-right">{gettext("Time")}</span>
            </Components.list_head>
            <Components.list_row
              :for={run <- found.runs}
              cols={@cols}
              navigate={Routes.run_path(run.id)}
              data-testid="runs-row"
            >
              <span class={["text-[11px] font-semibold text-[#17161a]", Components.mono_font()]}>
                {Words.number(run)}
              </span>
              <span><Components.run_pill state={run.shown_state} /></span>
              <span class="truncate text-xs font-medium text-[#6f6d68]">{Words.progress(run)}</span>
              <span class="truncate text-xs font-medium text-[#6f6d68]">{Words.started_by(run)}</span>
              <span class="text-xs font-medium text-[#6f6d68]">
                {WorkflowParts.ago(run.inserted_at)}
              </span>
              <span class={["text-right text-[11px] text-[#5c5a54]", Components.mono_font()]}>
                {Words.duration(run)}
              </span>
            </Components.list_row>
          </div>
        </div>
        <div
          :if={found.runs == []}
          class="flex flex-col items-center gap-1.5 px-5 py-[38px] text-center"
          data-testid="runs-empty"
        >
          <div class="text-[14px] font-bold text-[#17161a]">{empty_title(@workflow)}</div>
          <div class="text-xs font-medium text-[#6f6d68]">{empty_text(@workflow)}</div>
        </div>
        <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 py-3">
          <span class="text-xs font-medium text-[#6f6d68]" data-testid="runs-foot">
            {gettext("Showing the latest %{n}. Older runs are kept for %{days} days.",
              n: length(found.runs),
              days: @workflow.keep_days
            )}
          </span>
          <.link
            :if={(@workflow.run_count || 0) > 0}
            navigate={"/admin/dashboard/automation/runs?" <> URI.encode_query(%{"q" => @workflow.name})}
            class="whitespace-nowrap text-xs font-extrabold text-[#4f4bcc] no-underline"
            data-testid="runs-all"
          >
            {gettext("All runs of this workflow")}
          </.link>
        </div>
      </Panel.panel>
    </section>
    """
  end

  defp options(counts) do
    [
      {"all", gettext("All")},
      {"run", gettext("Running")},
      {"ok", gettext("Finished well")},
      {"asked", gettext("Asked a person")},
      {"fail", gettext("Failed")},
      {"sandbox", gettext("Sandbox")}
    ]
    |> Enum.map(fn {value, label} -> %{value: value, label: label, count: counts[value] || 0} end)
  end

  defp empty_title(%{run_count: count}) when is_integer(count) and count > 0,
    do: gettext("No run of this kind")

  defp empty_title(_workflow), do: gettext("No run yet")

  defp empty_text(%{run_count: count}) when is_integer(count) and count > 0,
    do: gettext("None of its latest runs has this result.")

  defp empty_text(_workflow),
    do: gettext("It has never started. Publish it, or try it in the sandbox.")
end
