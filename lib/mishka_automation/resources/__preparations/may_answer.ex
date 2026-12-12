# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.MayAnswer do
  @moduledoc """
  The rule of `MishkaAutomation.Resources.Validations.MayAnswer` as a read filter, so the deck of
  the Decisions page (#30) lists only the cards the person may answer, in the database: a card
  whose `asked` names them (`user:<id>`), a role they hold at least in the run's project
  (`role:<role>`, while their membership lets the project's cards reach them, `may_answer`), or a
  permission they hold (`permission:<name>`). A level card is read only by a person who may raise
  that far: besides those who read every card, a publisher of the workflow's project whose role
  lets them raise up to the level it asks (`raise_to`, `MishkaAutomation.ProjectMember`). Nobody
  signed in reads none.

  Some people read more than the cards that name them (`reads_all?/1`):

    * a master reads every card of every site, and every card of a site they picked
      (`MishkaCmsCore.Accounts.AdminSite.master?/1`);
    * a site user holding all of Automation (`admin:dashboard:automation:*` or
      `admin:api:automation:*`) reads every card of their own site. The CMS's own full admins hold
      it through a wildcard that covers it (`*`, `admin:*`, `admin:dashboard:*`, the names
      `MishkaCmsCore.Accounts.Helper.full_admin?/2` asks for), so a site's full admin needs no
      separate Automation grant.

  A card a sandbox try opened for the person who started it (`sandbox_for`) is read by that person
  alone: a reader of every card does not see it.

  With the read's `only_mine` argument they read only the cards that name them, by the same rule
  as everyone else; for a master that is `user:<id>` and `permission:<name>` (a master holds no
  role in a site's project). A site user reads only their own site's cards, whatever tenant the
  read is given.

  A held permission is matched as the core matches it (`AccessPermissions.covers?/2`), with one
  difference: a `*` in the middle of a held name covers more than one segment here. The answer is
  checked again, exactly, by the validation, so such a card is shown and its answer refused.
  """

  use Ash.Resource.Preparation

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @impl true
  def prepare(query, _opts, %{actor: %{site_id: nil} = actor}) do
    case Ash.Query.get_argument(query, :only_mine) do
      true -> Ash.Query.filter(query, purpose != :level and ^mine(actor, nil))
      _everything -> not_tried_by_others(query, actor)
    end
  end

  def prepare(query, _opts, %{actor: %{id: _id, site_id: site_id} = actor}) do
    own_site = Ash.Query.filter(query, site_id == ^site_id)

    case reads_all?(actor) and Ash.Query.get_argument(query, :only_mine) != true do
      true ->
        not_tried_by_others(own_site, actor)

      false ->
        Ash.Query.filter(
          own_site,
          (purpose != :level and ^mine(actor, site_id)) or
            (purpose == :level and ^raises(actor))
        )
    end
  end

  def prepare(query, _opts, _context), do: Ash.Query.filter(query, false)

  # A card a sandbox try opened for its starter (`sandbox_for`) is theirs alone: someone who reads
  # every card does not read it. Anyone else reads only cards that name them, which it never does.
  defp not_tried_by_others(query, %{id: id}) do
    Ash.Query.filter(
      query,
      fragment("coalesce(? ->> 'sandbox_for', ?) = ?", decision, ^id, ^id)
    )
  end

  @doc """
  Whether `actor` reads more cards than those that name them: a master, or a site user holding all
  of Automation (or a CMS wildcard covering it). The Decisions page offers such a person its
  "Assigned to me" switch (`only_mine`).
  """
  @spec reads_all?(map() | nil) :: boolean()
  def reads_all?(%{site_id: nil}), do: true

  def reads_all?(%{id: _id} = actor),
    do: AdminSite.master?(actor) or AccessPermissions.match?(actor, %{}, permissions: @all)

  def reads_all?(_nobody), do: false

  # A level card of a workflow whose project lets the actor raise up to the level it asks.
  defp raises(%{id: id}) do
    Ash.Expr.expr(
      exists(
        workflow.project.members,
        user_id == ^id and not is_nil(raise_to) and
          raise_to >= fragment("coalesce((? ->> 'to')::int, 4)", parent(decision))
      )
    )
  end

  defp mine(%{id: id} = actor, site_id) do
    named = "user:" <> id
    {exact, patterns} = held(actor)

    permission =
      Ash.Expr.expr(
        fragment(
          "EXISTS (SELECT 1 FROM unnest(?) AS n WHERE n LIKE 'permission:%' AND (substr(n, 12) = ANY(?) OR substr(n, 12) LIKE ANY(?)))",
          asked,
          ^exact,
          ^patterns
        )
      )

    Enum.reduce(
      roles(id, site_id) ++ [permission],
      Ash.Expr.expr(fragment("? = ANY(?)", ^named, asked)),
      fn
        clause, all -> Ash.Expr.expr(^all or ^clause)
      end
    )
  end

  defp mine(_nobody, _site_id), do: Ash.Expr.expr(false)

  defp roles(_id, nil), do: []

  defp roles(id, site_id) do
    for level <- ProjectRole.roles() do
      roles = ProjectRole.answering(level, site_id)
      name = "role:#{level}"

      Ash.Expr.expr(
        fragment("? = ANY(?)", ^name, asked) and
          exists(
            run.workflow.project.members,
            user_id == ^id and role in ^roles and may_answer == true
          )
      )
    end
  end

  # The names the actor holds, and the LIKE pattern of each one ending in a wildcard.
  defp held(actor) do
    names =
      actor
      |> AccessPermissions.with_permissions()
      |> Map.get(:permissions)
      |> List.wrap()
      |> Enum.flat_map(fn
        %{name: name} when is_binary(name) -> [name]
        _other -> []
      end)

    patterns =
      for name <- names, String.contains?(name, "*") do
        name
        |> String.replace("%", "\\%")
        |> String.replace("_", "\\_")
        |> String.replace("*", "%")
      end

    {names, patterns}
  end
end
