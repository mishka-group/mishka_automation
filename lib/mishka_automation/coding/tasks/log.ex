# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Log do
  @moduledoc """
  Writes the next line of a coding task's log with the action that made it: `tag` is the line's, and
  `say` names its words (or `:text`, the action's own argument). The task's `line_count` is raised by
  the same update, so two writers never share a number, and a line that cannot be written takes the
  change back. No line names a person: a page says who, as its reader may know them.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr

  alias Ash.Changeset
  alias MishkaAutomation.{CodingLine, CodingTask}

  @impl true
  def change(changeset, opts, _context) do
    changeset
    |> Changeset.atomic_update(:line_count, expr(line_count + 1))
    |> Changeset.after_action(fn changeset, task ->
      line = %{
        task_id: task.id,
        number: task.line_count,
        turn: task.turn,
        tag: opts[:tag],
        text: said(opts[:say], changeset)
      }

      with {:ok, _line} <-
             CodingLine
             |> Changeset.for_create(:write, line, tenant: task.site_id, authorize?: false)
             |> Ash.create(),
           do: {:ok, task}
    end)
  end

  defp said(:text, changeset), do: Changeset.get_argument(changeset, :text)

  defp said(:asked, changeset),
    do: gettext("It asks a person: {$what}", what: Changeset.get_argument(changeset, :text))

  defp said(:claimed, changeset),
    do: gettext("The machine {$name} took it", name: Changeset.get_argument(changeset, :machine))

  defp said(:stopped, changeset),
    do: gettext("A person stopped it: {$why}", why: Changeset.get_argument(changeset, :why))

  defp said(:answered, changeset) do
    case Changeset.get_argument(changeset, :answer) do
      :approved -> gettext("A person approved it, once")
      :answered -> gettext("A person answered it")
      _refused -> gettext("A person refused it")
    end
  end

  defp said(:given, changeset) do
    case Changeset.get_attribute(changeset, :vouched_machine_id) do
      nil ->
        gettext("A person gave it to one agent, and it waits for that agent")

      _machine ->
        gettext(
          "A person gave this work from outside to one machine without a strict sandbox, and it waits for that machine"
        )
    end
  end

  defp said(:freed, _changeset), do: gettext("A person freed it: any agent may take it")
  defp said(:taken_over, _changeset), do: gettext("A person goes on with it by hand")
  defp said(:next_round, _changeset), do: gettext("Its workflow asks for the next round")

  defp said(:open, _changeset),
    do: gettext("A person said yes to its pull request: its branch may be pushed")

  defp said(:opened, changeset),
    do:
      gettext("The pull request is open: {$url}",
        url: Changeset.get_attribute(changeset, :pull_request)
      )

  defp said(:not_opened, changeset),
    do:
      gettext("No pull request was opened: {$why}",
        why: Changeset.get_attribute(changeset, :stopped_why)
      )

  defp said(:refused, _changeset),
    do: gettext("A person refused its pull request. Nothing was pushed")

  defp said(:dropped, changeset),
    do: gettext("It was stopped: {$why}", why: Changeset.get_argument(changeset, :why))

  defp said(:run_stopped, _changeset),
    do: gettext("Its run was stopped, so nothing goes on with it")

  defp said(:undone, _changeset), do: gettext("The stop was undone")
  defp said(:again, _changeset), do: gettext("It starts again on the same branch")

  defp said(:unpaired, %{data: %{only_machine_id: nil}}),
    do: gettext("Its machine was unpaired: any agent may take it")

  defp said(:unpaired, _named),
    do:
      gettext(
        "The key of its machine stopped. Its step named that machine, so no other one takes it"
      )

  defp said(:given_back, changeset),
    do: gettext("Its agent gave it back: {$why}", why: Changeset.get_argument(changeset, :why))

  defp said(:check_again, _changeset), do: gettext("A person runs the checks again")

  defp said(:quiet, %{data: %{only_machine_id: "" <> _id}}) do
    gettext("Its agent said nothing for {$minutes} minutes: it waits for the same machine again",
      minutes: CodingTask.quiet_minutes()
    )
  end

  defp said(:quiet, _changeset) do
    gettext("Its agent said nothing for {$minutes} minutes: any agent may take it",
      minutes: CodingTask.quiet_minutes()
    )
  end
end
