# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.StepType.UsageCells do
  @moduledoc """
  The cells of the two gervaz tables of One step type (#63) that read the database: Used by
  (`MishkaAutomation.StepTypeWorkflow`, one workflow a row) and Recent runs
  (`MishkaAutomation.StepRun`'s `:of_step_type`, one step run a row). Each takes the row and
  draws one column of it; the row opens its workflow or its run (the table's row `path`). On All sites a
  row names its site under its workflow.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.{Components, Design, Helpers}
  alias MishkaAutomationWeb.Run.Page, as: RunPage
  alias MishkaAutomationWeb.Templates.WorkflowParts

  @doc "A workflow's name over what starts it."
  def workflow_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="flex min-w-0 flex-col" data-testid="step-type-used-row">
      <span class="truncate text-[12.5px] font-semibold text-[#17161a]">{@record.name}</span>
      <span class="truncate text-[11.5px] font-medium text-[#6f6d68]">
        {Design.trigger_text(@record.trigger)}
      </span>
      <Components.site_label
        :if={@record.site_name}
        name={@record.site_name}
        testid="step-type-used-site"
      />
    </span>
    """
  end

  @doc "The name of the project a workflow belongs to."
  def project_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="truncate text-xs font-medium text-[#6f6d68]">{@record.project_name}</span>
    """
  end

  @doc "A workflow's level, as `L2`."
  def level_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class={["text-xs font-semibold text-[#3a382f]", Components.mono_font()]}>
      L{@record.level}
    </span>
    """
  end

  @doc "A workflow's state, or \"Cannot publish\" when its step type is missing."
  def workflow_state_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span data-testid="step-type-used-state">
      <Components.pill
        :if={@record.missing}
        entry={
          %{
            bg: "bg-[#fbeef1]",
            fg: "text-[#a23a52]",
            dot: "bg-[#d0566f]",
            label: gettext("Cannot publish")
          }
        }
      />
      <Components.state_pill :if={!@record.missing} state={@record.state} />
    </span>
    """
  end

  @doc "A step run's run, by its number."
  def run_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span
      class={["text-xs font-semibold text-[#17161a]", Components.mono_font()]}
      data-testid="step-type-run"
    >
      #{@record.run_number}
    </span>
    """
  end

  @doc "The workflow whose run made a step run, over the step's own name."
  def step_workflow_cell(record) do
    assigns = %{record: record, site: Helpers.site_name(record)}

    ~H"""
    <span class="flex min-w-0 flex-col">
      <span class="truncate text-[12.5px] font-semibold text-[#17161a]">
        {@record.workflow_name}
      </span>
      <span class={["truncate text-[11px] text-[#6f6d68]", Components.mono_font()]}>
        {@record.step_id}
      </span>
      <Components.site_label :if={@site} name={@site} testid="step-type-run-site" />
    </span>
    """
  end

  @doc "How a step run ended, with a Sandbox tag when its run was a sandbox try."
  def ended_cell(record) do
    assigns = %{record: record, entry: state(record)}

    ~H"""
    <span class="inline-flex flex-wrap items-center gap-1">
      <Components.pill entry={@entry} testid="step-type-run-state" />
      <Components.sandbox_tag :if={@record.run_sandbox} />
    </span>
    """
  end

  @doc "How long a step run took, or a dash."
  def took_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span
      class={["text-xs text-[#5c5a54]", Components.mono_font()]}
      data-testid="step-type-run-took"
    >
      {RunPage.took(@record) || "—"}
    </span>
    """
  end

  @doc "How long ago a step run was recorded."
  def when_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="text-xs font-medium text-[#6f6d68]">{WorkflowParts.ago(@record.inserted_at)}</span>
    """
  end

  defp state(%{state: :succeeded}), do: Design.run_state(:ok)
  defp state(%{state: :failed}), do: Design.run_state(:fail)
  defp state(%{state: :waiting}), do: Design.run_state(:wait)
  defp state(%{state: :running}), do: Design.run_state(:run)
  defp state(_step), do: Design.run_state(:stopped)
end
