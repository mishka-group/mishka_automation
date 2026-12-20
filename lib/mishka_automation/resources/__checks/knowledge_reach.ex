# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Checks.KnowledgeReach do
  @moduledoc """
  The one rule of who may read Knowledge, as a filter: the policy of each Knowledge resource, so
  a list, a count and a search (#232) show only what the actor may read, filtered before anything
  is ranked.

    * **A memory** (`of: :memory`): a shared one is read by everyone who may read Knowledge on
      the site, a project's by the people of that project, a personal one by its owner alone.
    * **A note** (`of: :note`): its memory as above, and its scope: a note of the site is read
      with its memory, a personal one by its owner alone, and a note of a project, a workflow, a
      run or a step by the people of its project.

  A master and a person holding all of Automation (`admin:dashboard:automation:*` or its API
  twin) read every memory and note of the site but another person's own: a notebook and a
  personal note are never read by anyone but their owner.

      authorize_if {KnowledgeReach, of: :note}

  **A version** (`of: :version`) is read by whoever reads its note. **An item** and **a piece**
  (`of: :item`, `of: :piece`) carry a copy of their note's memory and scope, so the same rule reads
  their own columns: search (#232) filters the pieces with it before it ranks, with no join to
  the note. **A vector** (`of: :vector`) is read by whoever reads its piece, so the `meaning` arm
  (#236) filters before it ranks too. **A log row** is read by a master and a holder of all of Automation: a search
  (`of: :search`) always, a read (`of: :log`) unless it is of a personal note; each one's own
  policy adds the person it was made for.

  `:write` (`of: :note, write: true`) asks whether the actor may add to the note's memory: a
  shared memory takes notes from everyone who may write Knowledge, a project's from the roles it
  lists (`writer_roles`), a personal one from its owner. It is checked against the new row inside
  the action's transaction.
  """

  use Ash.Policy.FilterCheck

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @impl true
  def describe(opts),
    do: "actor may #{if opts[:write], do: "write", else: "read"} the #{opts[:of]}"

  @impl true
  def filter(actor, _authorizer, opts), do: rule(opts[:of], opts[:write] == true, wide?(actor))

  @doc """
  Whether `actor` reads every memory of a site but other people's own: a master, or a person
  holding all of Automation.
  """
  @spec wide?(map() | nil) :: boolean()
  def wide?(nil), do: false

  def wide?(actor),
    do: AdminSite.master?(actor) or AccessPermissions.match?(actor, %{}, permissions: @all)

  @doc """
  The memories `actor` may add notes to, as a filter on `MishkaAutomation.KnowledgeMemory`: the
  same rule `of: :note, write: true` asks of a note's memory, for a move to another memory to
  ask before it moves (`MishkaAutomation.Knowledge.NoteMove`) and the note form to offer. The
  actor is filled in, so the filter is used as it is in a query.
  """
  @spec writable(map() | nil) :: Ash.Expr.t()
  def writable(actor),
    do: actor |> wide?() |> memory_write() |> Ash.Expr.fill_template(actor: actor)

  defp rule(:memory, _write?, wide?), do: memory_read(wide?)

  defp rule(of, false, wide?) when of in [:note, :item, :piece],
    do: expr(exists(memory, ^memory_read(wide?)) and ^scope_read(wide?))

  defp rule(:note, true, wide?), do: expr(exists(memory, ^memory_write(wide?)))

  defp rule(:vector, _write?, wide?), do: expr(exists(piece, ^rule(:piece, false, wide?)))

  defp rule(:log, _write?, true), do: expr(scope != :personal)
  defp rule(:search, _write?, true), do: expr(true)
  defp rule(of, _write?, false) when of in [:log, :search], do: expr(false)

  defp rule(:version, _write?, wide?),
    do: expr(exists(note, exists(memory, ^memory_read(wide?)) and ^scope_read(wide?)))

  # A memory's own readers, as an expression on the memory.
  defp memory_read(true), do: expr(kind != :personal or owner_id == ^actor(:id))

  defp memory_read(false) do
    expr(
      kind == :shared or
        (kind == :project and exists(project.members, user_id == ^actor(:id))) or
        (kind == :personal and owner_id == ^actor(:id))
    )
  end

  # Who adds to a memory, as an expression on the memory.
  defp memory_write(true), do: memory_read(true)

  defp memory_write(false) do
    expr(
      kind == :shared or (kind == :personal and owner_id == ^actor(:id)) or
        (kind == :project and
           exists(project.members, user_id == ^actor(:id) and role in parent(writer_roles)))
    )
  end

  # A note's scope inside its memory, as an expression on the note.
  defp scope_read(true), do: expr(scope != :personal or owner_id == ^actor(:id))

  defp scope_read(false) do
    expr(
      scope == :site or (scope == :personal and owner_id == ^actor(:id)) or
        (scope in [:project, :workflow, :run, :step] and
           exists(project.members, user_id == ^actor(:id)))
    )
  end
end
