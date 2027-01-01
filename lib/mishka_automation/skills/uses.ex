# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Skills.Uses do
  @moduledoc """
  Keeps the uses of skills by the steps of runs (`MishkaAutomation.SkillUse`), the same for an AI step that
  sends them with its call and for a coding agent that gets them with its task.

  ## Telemetry

    * `[:mishka_cms, :automation_skill, :loaded]` for each skill a step sent, with the
      measurement `:tokens` and the metadata `:site_id`, `:run_id`, `:step_id`, `:skill` (its
      name), `:version` and `:files_read` (how many);
    * `[:mishka_cms, :automation_skill, :read]` for each file a model or an agent read, with the
      metadata `:site_id`, `:run_id`, `:step_id`, `:skill` and `:path`.

  Never a skill's text.
  """

  require Logger

  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.{Skills, SkillUse}

  @engine %{private: %{ash_oban?: true}}
  @loaded [:mishka_cms, :automation_skill, :loaded]
  @read [:mishka_cms, :automation_skill, :read]

  @doc "The telemetry event of a skill a step sent."
  @spec loaded_event() :: [atom()]
  def loaded_event, do: @loaded

  @doc "The telemetry event of a skill's file that was read."
  @spec read_event() :: [atom()]
  def read_event, do: @read

  @doc "Says that the file `path` of `skill` was read by the step `about` names (`:site_id`, `:run_id`, `:step_id`)."
  @spec read(map(), String.t(), String.t()) :: :ok
  def read(about, skill, path),
    do:
      :telemetry.execute(@read, %{}, %{
        site_id: about.site_id,
        run_id: about[:run_id],
        step_id: about[:step_id],
        skill: skill,
        path: path
      })

  @doc """
  Keeps the use of each of `skills` by the step's visit `request` names (its `:site_id`,
  `:run_id`, `:step_id`, `:visit`, `:step_run_id` and `:workflow_id`), with the files it was sent
  (`reads`): one `MishkaAutomation.SkillUse` row a skill, written again by the same key when the
  step read more, and `:off` for one that was turned off. Nothing is kept for a call outside a run.
  """
  @spec record([Skills.live()], map(), [%{skill: String.t(), path: String.t()}]) :: :ok
  def record(skills, %{run_id: run_id} = request, reads) when is_binary(run_id),
    do:
      Enum.each(
        skills,
        &use!(&1, request, for(read <- reads, read.skill == &1.slug, do: read.path))
      )

  def record(_skills, _request, _reads), do: :ok

  defp use!(skill, request, reads) do
    paths = Enum.uniq(reads)

    tokens =
      skill.files
      |> Enum.filter(&(&1.path in ["SKILL.md" | paths]))
      |> Enum.sum_by(&(&1.tokens || 0))

    SkillUse
    |> Ash.Changeset.for_create(
      :record,
      %{
        skill_id: skill.skill_id,
        skill_slug: skill.slug,
        version: skill.version,
        run_id: request.run_id,
        step_id: request.step_id,
        step_run_id: request[:step_run_id],
        visit: request[:visit] || 1,
        workflow_id: request[:workflow_id],
        step_key: Enum.join([request[:workflow_id], request.step_id], ":"),
        state: if(skill.off?, do: :off, else: :loaded),
        files_read: paths,
        tokens: tokens
      },
      tenant: request.site_id,
      context: @engine
    )
    |> Ash.create(return_skipped_upsert?: true)
    |> case do
      {:ok, %{state: :off}} ->
        :ok

      {:ok, _use} ->
        :telemetry.execute(@loaded, %{tokens: tokens}, %{
          site_id: request.site_id,
          run_id: request.run_id,
          step_id: request.step_id,
          skill: skill.slug,
          version: skill.version,
          files_read: length(paths)
        })

      {:error, error} ->
        Logger.warning(
          "A skill's use was not kept: site #{request.site_id}, run #{request.run_id}, skill #{skill.slug}: #{Raised.kinds(error)}"
        )
    end
  end
end
