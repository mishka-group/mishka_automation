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
      with its memory, a personal one by its owner alone, and a note of a project, a
      repository, a workflow, a run or a step by the people of its project.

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

  **In a run nothing personal is read** (`MishkaAutomation.Engine.Origin.in_run?/2`, ADR 0037, point
  11): a run acts for a person and other people read what it hands on. So for every read and write
  that comes from a run, whoever it acts for, a personal memory and a personal note are nobody's,
  and so are the versions, items, pieces, vectors, days and reads of one. A run also reads none of these:

    * a share request of a personal note (`of: :request`), which names the note, nor its card in
      Decisions (`of: :card`);
    * a search its person made themselves, on a page or over their agent key (`of: :search`): only
      those that runs made.

  Outside a run these answer everyone their own policies let in.

  **A source that fills a personal memory** (`of: :source`) and what it remembers of its pages
  (`of: :entry`) are read by that memory's owner alone, and by no run: its name and address say
  what the person follows, and its pages carry the notes' titles.

  `:write` (`of: :note, write: true`) asks whether the actor may add to the note's memory: a
  shared memory takes notes from everyone who may write Knowledge, a project's from the roles it
  lists (`writer_roles`), a personal one from its owner, by hand or over their agent key and not in
  a run. It is checked against the new row inside the action's transaction.
  """

  use Ash.Policy.FilterCheck

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.KnowledgeShareRequest
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @impl true
  def describe(opts),
    do: "actor may #{if opts[:write], do: "write", else: "read"} the #{opts[:of]}"

  @impl true
  def filter(actor, authorizer, opts),
    do: rule(opts[:of], opts[:write] == true, by(actor, Origin.in_run?(actor, authorizer)))

  # Who asks: whether they read every memory of the site (`wide?`), and whether what is theirs
  # alone is read (`own?`), never in a run.
  defp by(actor, in_run?), do: %{wide?: wide?(actor), own?: not in_run?}

  @doc """
  Whether `actor` reads every memory of a site but other people's own: a master, or a person
  holding all of Automation.
  """
  @spec wide?(map() | nil) :: boolean()
  def wide?(nil), do: false

  def wide?(actor),
    do: AdminSite.master?(actor) or AccessPermissions.match?(actor, %{}, permissions: @all)

  @doc """
  The memories `actor` may add notes to, none of their own for one a run acts for, as a filter on
  `MishkaAutomation.KnowledgeMemory`: the same rule `of: :note, write: true` asks of a note's
  memory, for a move to another memory to ask before it moves
  (`MishkaAutomation.Knowledge.NoteMove`) and the note form to offer. The actor is filled in, so
  the filter is used as it is in a query.
  """
  @spec writable(map() | nil) :: Ash.Expr.t()
  def writable(actor),
    do:
      actor
      |> by(Origin.in_run?(actor))
      |> memory_write()
      |> Ash.Expr.fill_template(actor: actor)

  defp rule(:memory, _write?, by), do: memory_read(by)

  defp rule(of, false, by) when of in [:note, :item, :piece],
    do: expr(exists(memory, ^memory_read(by)) and ^scope_read(by))

  defp rule(:note, true, by), do: expr(exists(memory, ^memory_write(by)))

  defp rule(:vector, _write?, by), do: expr(exists(piece, ^rule(:piece, false, by)))

  defp rule(:version, _write?, by),
    do: expr(exists(note, exists(memory, ^memory_read(by)) and ^scope_read(by)))

  defp rule(:source, _write?, by), do: expr(exists(memory, ^own_kind(by)))
  defp rule(:entry, _write?, by), do: expr(exists(source.memory, ^own_kind(by)))

  defp rule(of, _write?, %{own?: true}) when of in [:request, :card], do: expr(true)
  defp rule(:request, _write?, _in_run), do: expr(exists(note, scope != :personal))

  defp rule(:card, _write?, _in_run) do
    expr(
      purpose != :share or
        exists(KnowledgeShareRequest, card_id == parent(id) and note.scope != :personal)
    )
  end

  defp rule(:log, _write?, %{own?: true, wide?: true}), do: expr(scope != :personal)
  defp rule(:search, _write?, %{own?: true, wide?: true}), do: expr(true)
  defp rule(of, _write?, %{own?: true}) when of in [:log, :search], do: expr(false)
  defp rule(:log, _write?, by), do: expr(scope != :personal and ^by_them(by))
  defp rule(:search, _write?, by), do: expr(not is_nil(run_id) and ^by_them(by))

  # In a run: the log rows of its person, or of everyone for one who reads all of Automation.
  defp by_them(%{wide?: true}), do: expr(true)
  defp by_them(_by), do: expr(by_id == ^actor(:id))

  # A memory that is nobody's own, or the actor's.
  defp own_kind(%{own?: true}), do: expr(kind != :personal or owner_id == ^actor(:id))
  defp own_kind(_in_run), do: expr(kind != :personal)

  # A memory's own readers, as an expression on the memory.
  defp memory_read(%{wide?: true} = by), do: own_kind(by)

  defp memory_read(by) do
    expr(
      kind == :shared or
        (kind == :project and exists(project.members, user_id == ^actor(:id))) or
        ^own_memory(by)
    )
  end

  # Who adds to a memory, as an expression on the memory.
  defp memory_write(%{wide?: true} = by), do: memory_read(by)

  defp memory_write(by) do
    expr(
      kind == :shared or ^own_memory(by) or
        (kind == :project and
           exists(project.members, user_id == ^actor(:id) and role in parent(writer_roles)))
    )
  end

  defp own_memory(%{own?: true}), do: expr(kind == :personal and owner_id == ^actor(:id))
  defp own_memory(_in_run), do: expr(false)

  # A note's scope inside its memory, as an expression on the note.
  defp scope_read(%{wide?: true, own?: true}),
    do: expr(scope != :personal or owner_id == ^actor(:id))

  defp scope_read(%{wide?: true}), do: expr(scope != :personal)

  defp scope_read(by) do
    expr(
      scope == :site or ^own_scope(by) or
        (scope in [:project, :repository, :workflow, :run, :step] and
           exists(project.members, user_id == ^actor(:id)))
    )
  end

  defp own_scope(%{own?: true}), do: expr(scope == :personal and owner_id == ^actor(:id))
  defp own_scope(_in_run), do: expr(false)
end
