# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.UndoRaise do
  @moduledoc """
  Takes back a raise (`MishkaAutomation.Workflow :undo_raise`): the workflow goes back one level,
  to `:level`, with the end of the raise that ran before it (`:until`, nil when none ran), and
  the draft's own level follows, so the next publish keeps it. Anything but one step down, or an
  end further than a raise may last (`MishkaAutomation.Workflow.Trust.latest_end/1`), is refused:
  taking a raise back never gives a workflow more than it had.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaAutomation.Workflow.Trust

  @impl true
  def change(changeset, _opts, _context) do
    level = Changeset.get_argument(changeset, :level)
    until = Changeset.get_argument(changeset, :until)

    case refusal(changeset.data, level, until) do
      nil -> back_to(changeset, level, until)
      message -> Changeset.add_error(changeset, field: :level, message: message)
    end
  end

  defp refusal(%{level: current}, level, _until) when level != current - 1,
    do:
      plain("default", gettext_noop("A raise is taken back one level, from {$from} to {$to}."),
        from: current,
        to: current - 1
      )

  defp refusal(_workflow, _level, nil), do: nil

  defp refusal(_workflow, _level, until) do
    case DateTime.compare(until, Trust.latest_end(DateTime.utc_now())) do
      :gt -> gettext("Three months is the longest a raise may last.")
      _within -> nil
    end
  end

  # The level is asked again of the newest workflow: one that moved meanwhile is not taken back.
  defp back_to(changeset, level, until) do
    changeset
    |> Draft.put_newest(fn workflow ->
      case refusal(workflow, level, until) do
        nil -> Draft.in_block(workflow.draft, "limits", "level", level)
        message -> {:error, :level, message}
      end
    end)
    |> Changeset.force_change_attributes(%{
      level: level,
      level_reason: gettext("The raise was taken back."),
      level_until: until
    })
  end
end
