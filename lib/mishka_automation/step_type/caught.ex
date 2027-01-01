# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Caught do
  @moduledoc """
  A step `MishkaAutomation.Workflow.Draft.compile/1` makes for a group with a retry or a
  fallback (ADR 0006): every failure of the group leads to it, and from it a capped loop goes back
  to the group's entry (`retry.times`) and, once the cap is used up, the fallback takes over. It
  does nothing itself; with `fail` it fails the run with the group's sentence.

  ## Telemetry

  `[:mishka_cms, :automation_group, :retried | :fell_back]` each time a run reaches it, with
  `:run_id`, `:group` and `:round` (its visit): `:retried` while a try is left,
  `:fell_back` after.
  """

  use MishkaAutomation.StepType,
    key: "caught",
    label: "Group failed",
    summary: "Where a failed group's retries and fallback start.",
    kind: :branch,
    effect: :none,
    repeat: :harmless,
    outcomes: ["ok"],
    settings: MishkaAutomation.StepType.Caught.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  defmodule Settings do
    @moduledoc "The group a made catch step belongs to, its retries, and whether it fails the run."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :group, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, max_len=80)"

      field :times, integer(), default: 0, derives: "validate(integer, min_len=0, max_len=100)"
      field :fail, boolean(), default: false, derives: "validate(boolean)"
    end
  end

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: %{fail: true} = settings}, context) do
    report(:fell_back, settings, context)
    {:error, plain("default", gettext_noop("Group {$group} failed."), group: settings.group)}
  end

  def run(%{settings: settings}, context) do
    report(round(settings, context), settings, context)
    {:ok, %{outcome: "ok", output: %{"group" => settings.group}}}
  end

  defp round(%{times: times}, context)
       when is_map_key(context, :visit) and context.visit <= times,
       do: :retried

  defp round(_settings, _context), do: :fell_back

  defp report(event, settings, context) do
    :telemetry.execute([:mishka_cms, :automation_group, event], %{}, %{
      run_id: context[:run_id],
      group: settings.group,
      round: context[:visit]
    })
  end
end
