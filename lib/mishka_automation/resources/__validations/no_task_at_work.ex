# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.NoTaskAtWork do
  @moduledoc """
  Refuses to delete a project while one of its coding tasks is at work or waits for a person
  (`MishkaAutomation.CodingTask.held/0`), or is one a workflow's run or a suite waits for: the task
  would go with the project, under its agent's hands. A person ends it first. A task of its own that
  no agent took, or one that is over, does not hold the project.

  Every task of the project counts, also when the person deleting it may not read coding tasks; its
  title is named only to who may. `sentence/2` is the same question for a page, before it asks.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.CodingTask
  alias MishkaAutomation.Tools.Handed
  alias MishkaCmsCore.Localized

  @named 3

  @impl true
  def validate(changeset, _opts, context) do
    case sentence(changeset.data, context.actor) do
      nil -> :ok
      sentence -> {:error, field: :id, message: sentence}
    end
  end

  @doc "Why `project` cannot be deleted now, naming its tasks at work to `actor`, or nothing. One query, two when it is refused."
  @spec sentence(MishkaAutomation.Project.t(), map() | nil) :: String.t() | nil
  def sentence(%{id: id, site_id: site_id}, actor) do
    at_work =
      CodingTask
      |> Ash.Query.filter(project_id == ^id)
      |> Ash.Query.filter(state in ^CodingTask.held() or (state == :ready and kind != :factory))

    case Ash.count!(at_work, tenant: site_id, authorize?: false) do
      0 -> nil
      count -> at_work |> titles(actor, site_id) |> refused(count)
    end
  end

  # As their own policies let the person read them.
  defp titles(at_work, actor, site_id) do
    at_work
    |> Ash.Query.select([:title])
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.limit(@named)
    |> Ash.read(actor: actor, tenant: site_id, authorize?: true)
    |> case do
      {:ok, tasks} -> Enum.map(tasks, &~s("#{Handed.clean(&1.title)}"))
      {:error, _may_not} -> []
    end
  end

  defp refused(titles, count) do
    said = if titles == [], do: counted(count), else: named(titles, count)
    said <> " " <> gettext("Stop it on Coding agents first, or wait until it is done.")
  end

  defp named(titles, count) do
    gettext(
      ".input {$count :number}\n.match $count\none {{A coding task of it is still at work or waits for a person: {$titles}.}}\n* {{{$count} coding tasks of it are still at work or wait for a person: {$titles}.}}",
      count: count,
      titles: Localized.list(titles ++ more(count - length(titles)))
    )
  end

  defp more(0), do: []
  defp more(count), do: [gettext("{$count} more", count: count)]

  defp counted(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{A coding task of it is still at work or waits for a person.}}\n* {{{$count} coding tasks of it are still at work or wait for a person.}}",
        count: count
      )
end
