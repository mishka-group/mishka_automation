# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.StepType.Tabs.UsedBy do
  @moduledoc """
  The Used by tab of One step type (#63): the workflows of the site that hold a step of the type,
  newest change first, each opening One workflow, with its trigger, project, level and state, or
  "Cannot publish" for a missing step type. One read (`Workflow :holding_step_type`, the person's
  own policies, with its count) in a `MishkaCmsCoreWeb.Live.Admin.Panel` block; past the first
  12 the foot says how many there are.

  The rows are drawn by this tab: `MishkaAutomation.Workflow`'s one gervaz table is the Workflows
  page's.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.{Components, Design, Routes}
  alias MishkaCmsCoreWeb.Live.Admin.Panel

  @shown 12
  @cols "grid-cols-[minmax(0,1.6fr)_minmax(0,130px)_60px_minmax(0,150px)]"

  @impl true
  def update(%{retry: "used"}, socket), do: {:ok, read(socket)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(record: assigns.record, context: assigns.context)
      |> read_once()

    {:ok, new_socket}
  end

  defp read_once(%{assigns: %{used: _read}} = socket), do: socket
  defp read_once(socket), do: read(socket)

  defp read(socket) do
    %{key: key, site_id: site_id} = socket.assigns.record
    actor = socket.assigns.context.actor

    MishkaGervaz.Messages.assign_async(socket, :used, fn ->
      case used(key, site_id, actor) do
        {:ok, found} -> {:ok, %{used: found}}
        {:error, reason} -> {:error, reason}
      end
    end)
  end

  @doc """
  The first workflows of `site_id` holding the step type `key` that `actor` may read, and how many
  there are: `%{workflows: [...], count: n}`. No site (a master on All sites) reads none.
  """
  @spec used(String.t(), String.t() | nil, map()) :: {:ok, map()} | {:error, term()}
  def used(_key, nil, _actor), do: {:ok, %{workflows: [], count: 0}}

  def used(key, site_id, actor) do
    Workflow
    |> Ash.Query.for_read(:holding_step_type, %{key: key}, actor: actor, tenant: site_id)
    |> Ash.Query.load([:shown_state, :trigger, project: [:name]])
    |> Ash.read(actor: actor, tenant: site_id, page: [limit: @shown, count: true])
    |> case do
      {:ok, page} -> {:ok, %{workflows: page.results, count: page.count || 0}}
      {:error, error} -> {:error, error}
    end
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :cols, @cols)

    ~H"""
    <section
      class="overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid="step-type-used"
    >
      <div class="px-5 pt-4 pb-3">
        <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Workflows that use it")}
        </h2>
        <div class="mt-[3px] text-xs font-medium text-[#6f6d68]">
          {if @record.missing?,
            do: gettext("These cannot publish a new version until the plugin is installed."),
            else: gettext("Press one to open it.")}
        </div>
      </div>
      <Panel.panel :let={found} async={@used} key={:used}>
        <Components.list_state
          :if={found.workflows == []}
          status={:empty}
          title={gettext("No workflow uses it")}
          text={gettext("Add it to a workflow in the builder to use it.")}
          testid="step-type-used-empty"
        />
        <div :if={found.workflows != []} class="overflow-x-auto">
          <div class="min-w-[560px]" role="table">
            <Components.list_head cols={@cols}>
              <span>{gettext("Workflow")}</span>
              <span>{gettext("Project")}</span>
              <span>{gettext("Level")}</span>
              <span>{gettext("State")}</span>
            </Components.list_head>
            <Components.list_row
              :for={workflow <- found.workflows}
              cols={@cols}
              navigate={Routes.workflow_path(workflow.id)}
              data-testid="step-type-used-row"
            >
              <span class="min-w-0">
                <span class="block truncate text-[12.5px] font-semibold text-[#17161a]">
                  {workflow.name}
                </span>
                <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">
                  {Design.trigger_text(workflow.trigger)}
                </span>
              </span>
              <span class="truncate text-xs font-medium text-[#6f6d68]">
                {workflow.project && workflow.project.name}
              </span>
              <span class={["text-xs font-semibold text-[#3a382f]", Components.mono_font()]}>
                L{workflow.level}
              </span>
              <span>
                <Components.pill
                  :if={@record.missing?}
                  entry={
                    %{
                      bg: "bg-[#fbeef1]",
                      fg: "text-[#a23a52]",
                      dot: "bg-[#d0566f]",
                      label: gettext("Cannot publish")
                    }
                  }
                />
                <Components.state_pill :if={!@record.missing?} state={workflow.shown_state} />
              </span>
            </Components.list_row>
          </div>
        </div>
        <p
          :if={found.count > length(found.workflows)}
          class="m-0 px-5 py-3 text-xs font-medium text-[#6f6d68]"
          data-testid="step-type-used-foot"
        >
          {gettext("Showing %{n} of %{total}. Filter Workflows by step type to see them all.",
            n: length(found.workflows),
            total: found.count
          )}
        </p>
      </Panel.panel>
    </section>
    """
  end
end
