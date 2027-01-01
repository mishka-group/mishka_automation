# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.RaiseLevel do
  @moduledoc """
  Raises a live workflow's level one step, to `:level`, until `:until`: any moment after now, at
  most three months and a day ahead (`MishkaAutomation.Workflow.Trust.latest_end/1`: the day lets a
  request keep its date while it waits); a raise without
  an end cannot open. The draft's own level follows, so the next publish keeps it, and the reason
  is kept as the level's why. A draft, a paused or an archived workflow, or a jump of more than
  one level, is refused, and so is a workflow that is failing now (`shown_state`), whoever raises it
  and with whatever reason (`MishkaAutomation.Workflow.Trust.failing_text/0`).

  The move needs its lines on record (`MishkaAutomation.Workflow.Trust.required_lines/2`): the
  measured ones from the workflow's evidence, and the person lines from the request it answers
  (`:request_id`, a level card of this workflow, any other refused; none for a raise made
  straight from the workflow). With a line missing it is refused, unless a master or the site's owner gives why
  (`:anyway`, `MishkaAutomation.Workflow.Trust.raise_check/3`): then it goes ahead, and the
  ledger keeps that reason (`anyway`) and the lines that were missing (`evidence["missing"]`).
  The ledger's `evidence["until_before"]` is the end of the raise that runs now
  (`MishkaAutomation.Workflow.RaiseBack`), whatever the caller gives there.
  One read of the evidence and the state shown, and one of the request when it is named.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.{Draft, Helpers}
  alias MishkaAutomation.Workflow.{RaiseBack, Trust}

  @impl true
  def change(changeset, _opts, context) do
    level = Changeset.get_argument(changeset, :level)
    until = Changeset.get_argument(changeset, :until)

    case refusal(changeset.data, level, until) do
      nil ->
        changeset
        |> keep_until()
        |> evidence(level, context.actor)
        |> raise_to(level, until)

      message ->
        Changeset.add_error(changeset, field: :level, message: message)
    end
  end

  defp refusal(%{state: :paused}, _level, _until),
    do: gettext("It is paused. Turn it on again first.")

  defp refusal(%{state: state}, _level, _until) when state != :active,
    do: gettext("Only a live workflow can go up a level.")

  defp refusal(%{level: current}, level, _until) when level <= current,
    do:
      plain(
        "default",
        gettext_noop("It is at level {$n} already: somebody changed its level meanwhile."),
        n: current
      )

  defp refusal(%{level: current}, level, _until) when level != current + 1,
    do:
      plain("default", gettext_noop("A level goes up one step at a time, from {$from} to {$to}."),
        from: current,
        to: current + 1
      )

  defp refusal(_workflow, _level, until) do
    now = DateTime.utc_now()
    longest = Trust.latest_end(now)

    cond do
      DateTime.compare(until, now) != :gt ->
        gettext("The raise must end on a day still to come.")

      DateTime.compare(until, longest) == :gt ->
        gettext("Three months is the longest a raise may last.")

      true ->
        nil
    end
  end

  defp keep_until(%{data: workflow} = changeset) do
    given = Changeset.get_argument(changeset, :evidence) || %{}
    kept = RaiseBack.keep_until(given, workflow.level_until)
    Changeset.set_argument(changeset, :evidence, kept)
  end

  defp evidence(%{data: workflow} = changeset, level, actor) do
    %{evidence: measured, shown_state: shown} =
      Ash.load!(workflow, [:evidence, :shown_state],
        authorize?: false,
        tenant: workflow.site_id
      )

    case {shown, recorded(workflow, Changeset.get_argument(changeset, :request_id))} do
      {:failing, _recorded} ->
        refuse_after_policies(changeset, Trust.failing_text())

      {_well, {:ok, recorded}} ->
        measured
        |> Trust.missing(recorded, Trust.rule(workflow.site_id), level)
        |> check(changeset, actor)

      {_well, {:error, message}} ->
        Changeset.add_error(changeset, field: :request_id, message: message)
    end
  end

  defp check(missing, changeset, actor) do
    case Trust.raise_check(missing, Changeset.get_argument(changeset, :anyway), actor) do
      :ok ->
        Changeset.set_argument(changeset, :anyway, nil)

      {:anyway, reason} ->
        kept = Changeset.get_argument(changeset, :evidence)

        changeset
        |> Changeset.set_argument(:anyway, reason)
        |> Changeset.set_argument(:evidence, Map.put(kept, "missing", missing))

      {:error, message} ->
        refuse_after_policies(changeset, message)
    end
  end

  # A raise that lacks its evidence, or whose workflow is failing, is refused once the policies let
  # the person raise at all, so a person who may not raise hears that first.
  defp refuse_after_policies(changeset, message) do
    refuse = &Changeset.add_error(&1, field: :level, message: message)

    changeset
    |> Helpers.foreseen(refuse)
    |> Changeset.before_action(refuse)
  end

  defp recorded(_workflow, nil), do: {:ok, %{}}

  defp recorded(workflow, request_id) do
    case Ash.get(MishkaAutomation.Wait, request_id, authorize?: false, tenant: workflow.site_id) do
      {:ok, %{purpose: :level, workflow_id: id, decision: decision}} when id == workflow.id ->
        {:ok, (decision || %{})["evidence"] || %{}}

      _other ->
        {:error, gettext("That request to go up is not one of this workflow's.")}
    end
  end

  # Asked again of the newest workflow: one that was lowered or paused meanwhile does not go up.
  defp raise_to(changeset, level, until) do
    changeset
    |> Draft.put_newest(fn workflow ->
      case refusal(workflow, level, until) do
        nil -> Draft.in_block(workflow.draft, "limits", "level", level)
        message -> {:error, :level, message}
      end
    end)
    |> Changeset.force_change_attributes(%{
      level: level,
      level_reason: Changeset.get_argument(changeset, :reason),
      level_until: until
    })
  end
end
