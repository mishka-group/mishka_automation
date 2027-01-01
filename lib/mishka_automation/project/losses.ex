# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Project.Losses do
  @moduledoc """
  What goes for good with a project that is deleted, beside its people's roles: the rows whose
  reference to it is `on_delete: :delete`, and its budgets, counted by the project's own aggregates in one query, on
  its site alone. Whoever asks for the delete reads them first ("With it go for good: 1 coding task
  and 3 notes.").

  | Counted | What it is |
  |---|---|
  | `coding_task_count` | its coding tasks, with their lines, messages and files |
  | `note_count` | the notes of its memories and those about it in another memory, with their versions |
  | `archived_note_count` | the same that are archived, which could still be brought back |
  | `open_share_count` | the open requests to share one of these notes, or to share another note with its people |
  | `made_memory_count` | the memories an admin made for it; its own one is made and goes with it |
  | `source_count` | the sources that capture into its memories |
  | `saved_template_count` | the templates saved for it |
  | `budget_count` | the budget set for it (`MishkaAutomation.Resources.Changes.DropBudgets`) |
  | `log_line_count` | the lines the site's log keeps about it |

  Everything is counted, what the person may not read too, as a number alone: it goes all the same.
  The records a linked memory finds are not its own and stay. The lesson writer's reviews go too and are not
  counted: the lessons that came of them are, as notes.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Project
  alias MishkaCmsCore.Localized

  @counts [
    :coding_task_count,
    :note_count,
    :archived_note_count,
    :open_share_count,
    :made_memory_count,
    :source_count,
    :saved_template_count,
    :budget_count,
    :log_line_count
  ]

  @doc "What goes with `project`, only what there is, in the order it is said. One query."
  @spec of(Project.t()) :: {:ok, [{atom(), pos_integer()}]} | {:error, term()}
  def of(%Project{site_id: site_id} = project) do
    with {:ok, counted} <- Ash.load(project, @counts, tenant: site_id, authorize?: false),
         do:
           {:ok,
            for(name <- @counts, count = Map.fetch!(counted, name), count > 0, do: {name, count})}
  end

  @doc "The `losses` of `of/1` in words, in the language of who reads them; nothing when there are none."
  @spec said([{atom(), pos_integer()}]) :: String.t() | nil
  def said([]), do: nil

  def said(losses),
    do:
      gettext("With it go for good: {$things}.",
        things: losses |> Enum.map(&one/1) |> Localized.list()
      )

  defp one({:coding_task_count, count}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 coding task}}\n* {{{$count} coding tasks}}",
        count: count
      )

  defp one({:note_count, count}),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 note}}\n* {{{$count} notes}}",
        count: count
      )

  defp one({:archived_note_count, count}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 archived note}}\n* {{{$count} archived notes}}",
        count: count
      )

  defp one({:open_share_count, count}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 open request to share a note}}\n* {{{$count} open requests to share a note}}",
        count: count
      )

  defp one({:made_memory_count, count}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 memory made for it}}\n* {{{$count} memories made for it}}",
        count: count
      )

  defp one({:source_count, count}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 source that captures by itself}}\n* {{{$count} sources that capture by themselves}}",
        count: count
      )

  defp one({:saved_template_count, count}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 saved template}}\n* {{{$count} saved templates}}",
        count: count
      )

  defp one({:budget_count, count}),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 budget}}\n* {{{$count} budgets}}",
        count: count
      )

  defp one({:log_line_count, count}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 line of the log}}\n* {{{$count} lines of the log}}",
        count: count
      )
end
