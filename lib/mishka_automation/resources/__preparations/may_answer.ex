# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.MayAnswer do
  @moduledoc """
  The rule of `MishkaAutomation.Resources.Validations.MayAnswer` as a read filter, so the deck of
  the Decisions page (#30) lists only the cards the person may answer, in the database: a card
  whose `asked` names them (`user:<id>`), a role they hold at least in the run's project
  (`role:<role>`, while their membership lets the project's cards reach them, `may_answer`), or a
  permission they hold (`permission:<name>`), but never a level card, which only a person who may
  raise levels answers. A master and a person holding all of Automation read
  every card of the site; nobody signed in reads none. A site user reads only
  their own site's cards, whatever tenant the read is given.

  A held permission is matched as the core matches it (`AccessPermissions.covers?/2`), with one
  difference: a `*` in the middle of a held name covers more than one segment here. The answer is
  checked again, exactly, by the validation, so such a card is shown and its answer refused.
  """

  use Ash.Resource.Preparation

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @impl true
  def prepare(query, _opts, %{actor: %{site_id: nil}}), do: query

  def prepare(query, _opts, %{actor: %{id: id, site_id: site_id} = actor}) do
    own_site = Ash.Query.filter(query, site_id == ^site_id)

    case AccessPermissions.match?(actor, %{}, permissions: @all) do
      true ->
        own_site

      false ->
        Ash.Query.filter(own_site, purpose != :level and ^may_answer(id, site_id, held(actor)))
    end
  end

  def prepare(query, _opts, _context), do: Ash.Query.filter(query, false)

  defp may_answer(id, site_id, {exact, patterns}) do
    named = "user:" <> id

    roles =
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

    permission =
      Ash.Expr.expr(
        fragment(
          "EXISTS (SELECT 1 FROM unnest(?) AS n WHERE n LIKE 'permission:%' AND (substr(n, 12) = ANY(?) OR substr(n, 12) LIKE ANY(?)))",
          asked,
          ^exact,
          ^patterns
        )
      )

    Enum.reduce(roles ++ [permission], Ash.Expr.expr(fragment("? = ANY(?)", ^named, asked)), fn
      clause, all -> Ash.Expr.expr(^all or ^clause)
    end)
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
