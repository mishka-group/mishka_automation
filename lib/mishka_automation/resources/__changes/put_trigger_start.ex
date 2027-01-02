# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutTriggerStart do
  @moduledoc """
  A run a trigger starts (`MishkaAutomation.Resources.Actions.Fire`) says what started it: the trigger's
  type's `started_by`, the trigger's title and the key of the start it fires (`start_key`, the
  row's own; none for a row added on the Triggers tab, which starts the main line), which
  `MishkaAutomation.start_run` is handed in its `automation_trigger` context. It runs after the action's own changes, so it wins over `:start`'s
  "a person", and before the checks before a start, which then treat it as a trigger's start. A
  fire over the workflow's `max_parallel_runs`, the site's runs at once or the workflow's starts a
  minute, or whose steps need something missing (`hold: {:workflow, _}`, `{:site, _}`,
  `{:per_minute, _}` or `{:needs, _}`,
  `MishkaAutomation.Resources.Actions.Fire`) makes the run `held`,
  keeping which limit held it in `held_for`, and puts its place in the workflow's held spell
  (`:first` or `:behind`) in the changeset's `held_spell` context for
  `MishkaAutomation.Resources.Notifiers.TellOwner`. A run a "Send a signal" step, or a CMS event
  another run caused, started keeps its place in that chain of workflows (`signal_depth`,
  `MishkaAutomation.StepType.Signal`, `MishkaAutomation.Engine.Origin`). A run a "Run another
  workflow" step started (`started_by: :workflow`) keeps the run that waits for it
  (`parent_run_id`, `MishkaAutomation.StepType.Subflow`).

  The marks of the words its input holds from outside (`touched:`, `MishkaAutomation.Guard.Words`) are kept in
  the run's data, with those of the run that started it, whichever way it did.

  It keeps the trigger itself (`trigger_id`), and why and how long a limit on words from outside holds it (`guard:`,
  `MishkaAutomation.Resources.Fragments.RunGuard`).

  A start of a workflow that skips its runs while a connection is refused (`skipped:` with the
  sentence, ADR 0020) makes the run `skipped`, already ended, with the sentence as its `error`.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Guard.Words

  @impl true
  def change(changeset, _opts, _context) do
    case changeset.context[:automation_trigger] do
      %{started_by: kind, label: label} = given when is_atom(kind) ->
        {held_for, spell} = given[:hold] || {nil, nil}

        changeset
        |> Changeset.force_change_attributes(%{
          started_by_kind: kind,
          started_by_label: label && String.slice(label, 0, 120),
          start_key: given[:start_key] || MishkaAutomation.Workflow.Trigger.main_key(),
          state: state(held_for),
          held_for: held_for,
          started_at: started_at(held_for),
          signal_depth: given[:signal_depth] || 0,
          parent_run_id: given[:parent_run_id],
          gathered: given[:gathered],
          trigger_id: given[:trigger_id]
        })
        |> guarded(given[:guard])
        |> touched(given[:touched])
        |> skipped(given[:skipped])
        |> Changeset.set_context(%{held_spell: spell})

      _by_hand ->
        touched(changeset, changeset.context[:automation_touched])
    end
  end

  defp guarded(changeset, %{said: said, until: until, writer: writer}),
    do:
      Changeset.force_change_attributes(changeset, %{
        held_why: said,
        held_until: until,
        held_writer: writer
      })

  defp guarded(changeset, nil), do: changeset

  # The marks of its input: those it was handed, and those of the run that started it.
  defp touched(changeset, given) do
    given
    |> Words.from()
    |> Words.union(changeset.context |> Origin.of_context() |> Origin.touched())
    |> case do
      [] ->
        changeset

      marks ->
        data = changeset |> Changeset.get_attribute(:data) |> Words.begun(marks)
        Changeset.force_change_attribute(changeset, :data, data)
    end
  end

  defp skipped(changeset, nil), do: changeset

  defp skipped(changeset, note),
    do:
      Changeset.force_change_attributes(changeset, %{
        state: :skipped,
        error: note,
        finished_at: DateTime.utc_now()
      })

  defp started_at(nil), do: DateTime.utc_now()
  defp started_at(_held_for), do: nil

  defp state(nil), do: :queued
  defp state(_held_for), do: :held
end
