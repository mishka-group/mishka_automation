# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.Audience do
  @moduledoc """
  The one rule of who may answer a decision card (#30, #32), as Ash expressions the database
  evaluates on a `MishkaAutomation.Wait` row. The deck of Decisions, the check of every answer,
  "Give it to someone else", the bell's audience of a role and the People page's counts all ask
  it, so they never disagree.

  A card waits for a person when the person is of the card's site (or a master), and:

    * a card a sandbox try opened (`sandbox_for`) only for the person who tried;
    * otherwise for a master and for a holder of all of Automation on the dashboard
      (`admin:dashboard:automation:*`, or a wildcard covering it such as `*`, `admin:*`,
      `admin:dashboard:*`): they read every card of their site (`reads_all/1`);
    * a level card (`purpose: :level`) for a member of its workflow's project whose ceiling
      (`raise_to`) reaches the level it asks for (`to`, 4 when unset);
    * any other card when it names them (`asked`): `user:<id>`; `permission:<name>` they hold as
      the CMS's checks match it (`covers/2`, on the dashboard: a required `admin:api:…` name never
      counts); `role:<role>` a role at least that high in the project of the card's run, with
      "May answer" on and the role holding `answer` on the site
      (`MishkaAutomation.Resources.Checks.ProjectRole.answering/2`; a role name it does not know
      counts as `publisher`). A master holds no role.

  "Only the cards that name me" (`only_named`) keeps the named cards and drops the rest: no level
  card, nothing read only because the person reads every card.

  An MCP hub card (`purpose: :hub`) is also locked (`hub_lock/1`) for anyone but the person it acts
  as (`acts_as`) who does not reach that person (a master; or a user of the card's site when the
  card acts as one of them) or lacks one of their permissions: `:master_only` when only a master
  may answer it, `:rights` when someone with at least that person's rights may, `:none` when
  nothing locks it.

  ## The person

  Every block takes the person as `person/2` (a known id and site, nil for a master, as
  `MishkaCmsCore.Accounts.AdminSite.master?/1` sees them) or `parent_person/0` (the user row a read
  of accounts stands on, one level above the card). The calculations `waits_for` and `hub_lock` of
  the Wait take the first; a read of people builds its filter with the second.

  ## Roles on many sites

  Which roles hold `answer` is a setting of each site (`MishkaAutomation.Settings.Roles`), read
  from memory. A read of one site asks that site's (`{:site, site_id}`); a read of every site
  asks each override at once (`:all`, `MishkaAutomation.Settings.Roles.answer_sets/0`): the sites
  that keep the same table share one clause.
  """

  import Ash.Expr

  require Ash.Query

  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.UserPermission

  @reads_all "admin:dashboard:automation:*"

  @typedoc "A person as the blocks read them, see the moduledoc."
  @type person :: %{
          at: Ash.Expr.t(),
          in: Ash.Expr.t(),
          deep: Ash.Expr.t(),
          master: Ash.Expr.t(),
          same_site: Ash.Expr.t()
        }

  @typedoc "Whose role tables a read asks: one site's, or every site's."
  @type sites :: {:site, String.t() | nil} | :all

  @doc "The permission that holds all of Automation on the dashboard: who holds it reads every card."
  @spec reads_all_name() :: String.t()
  def reads_all_name, do: @reads_all

  @doc """
  The person `id` of `site_id` (nil for a master, a master acting in a picked site included), as
  the calculations of the Wait take them.
  """
  @spec person(String.t(), String.t() | nil) :: person()
  def person(id, site_id) do
    %{
      at: expr(^id),
      in: expr(^id),
      deep: expr(^id),
      master: expr(^is_nil(site_id)),
      same_site: same_site(site_id)
    }
  end

  defp same_site(nil), do: expr(true)
  defp same_site(site_id), do: expr(site_id == ^site_id)

  @doc """
  The user row a read of accounts stands on, seen from a card one level below it
  (`exists(Wait, ...)` in a filter of `MishkaCmsCore.Accounts.User`).
  """
  @spec parent_person() :: person()
  def parent_person do
    %{
      at: expr(parent(id)),
      in: expr(parent(parent(id))),
      deep: expr(parent(parent(parent(id)))),
      master: expr(is_nil(parent(site_id))),
      same_site: expr(is_nil(parent(site_id)) or parent(site_id) == site_id)
    }
  end

  @doc """
  The user row a read of accounts stands on, seen from that row itself: for `reads_all/1` and
  `holds/2` in a filter or a calculation of `MishkaCmsCore.Accounts.User`.
  """
  @spec row_person() :: person()
  def row_person do
    %{
      at: expr(id),
      in: expr(parent(id)),
      deep: expr(parent(parent(id))),
      master: expr(is_nil(site_id)),
      same_site: expr(true)
    }
  end

  @doc """
  The calculation arguments of the person `user` (`%{person_id:, person_site_id:}`): a master,
  one acting in a picked site too, has no site.
  """
  @spec args(map()) :: %{person_id: String.t(), person_site_id: String.t() | nil}
  def args(%{id: id} = user) do
    case MishkaCmsCore.Accounts.AdminSite.master?(user) do
      true -> %{person_id: id, person_site_id: nil}
      false -> %{person_id: id, person_site_id: user.site_id}
    end
  end

  @doc """
  Whether the held permission name `held` covers the required name `required`, both expressions
  of text, as `MishkaCmsCore.Accounts.Checks.AccessPermissions.covers?/2` decides it: a whole
  segment `*` matches one segment, or everything left when it is the last one; anything else
  matches only itself.
  """
  @spec covers(Ash.Expr.t() | String.t(), Ash.Expr.t() | String.t()) :: Ash.Expr.t()
  def covers(held, required) do
    expr(
      fragment(
        "(? = ? OR ? = '*' OR (strpos(?, '*') > 0 AND ? ~ ('^' || regexp_replace(regexp_replace(regexp_replace(?, '([.^$|()\\[\\]{}*+\\?\\\\])', '\\\\\\1', 'g'), '(^|:)\\\\\\*(\\?=:)', '\\1[^:]*', 'g'), '(^|:)\\\\\\*$', '\\1.*') || '$')))",
        ^held,
        ^required,
        ^held,
        ^held,
        ^required,
        ^held
      )
    )
  end

  @doc "Whether `person` holds a permission covering `name`."
  @spec holds(person(), String.t()) :: Ash.Expr.t()
  def holds(person, name),
    do:
      expr(exists(UserPermission, user_id == ^person.in and ^covers(expr(permission.name), name)))

  @doc "Whether `person` reads every card of their site: a master, or a holder of all of Automation."
  @spec reads_all(person()) :: Ash.Expr.t()
  def reads_all(person), do: expr(^person.master or ^holds(person, @reads_all))

  @doc "The person a sandbox try opened the card for, as text; nil for any other card."
  @spec sandbox() :: Ash.Expr.t()
  def sandbox, do: expr(fragment("(? ->> 'sandbox_for')", decision))

  @doc "Whether `person` may raise the level card's workflow to the level it asks for."
  @spec raises(person()) :: Ash.Expr.t()
  def raises(person) do
    expr(
      exists(
        workflow.project.members,
        user_id == ^person.in and not is_nil(raise_to) and
          raise_to >= fragment("coalesce((? ->> 'to')::int, 4)", parent(decision))
      )
    )
  end

  @doc "Whether the card names `person` (`user:<id>`)."
  @spec named_user(person()) :: Ash.Expr.t()
  def named_user(person), do: expr(fragment("('user:' || ?::text) = ANY(?)", ^person.at, asked))

  @doc """
  Whether the card names a permission `person` holds (`permission:<name>`), on the dashboard: a
  required `admin:api:…` name never counts.
  """
  @spec named_permission(person()) :: Ash.Expr.t()
  def named_permission(person) do
    expr(
      fragment("EXISTS (SELECT 1 FROM unnest(?) AS n WHERE n LIKE 'permission:%')", asked) and
        exists(
          UserPermission,
          user_id == ^person.in and
            fragment(
              "EXISTS (SELECT 1 FROM unnest(?) AS n WHERE n LIKE 'permission:%' AND substr(n, 12) NOT LIKE 'admin:api:%' AND (? = substr(n, 12) OR ? = '*' OR (strpos(?, '*') > 0 AND substr(n, 12) ~ ('^' || regexp_replace(regexp_replace(regexp_replace(?, '([.^$|()\\[\\]{}*+\\?\\\\])', '\\\\\\1', 'g'), '(^|:)\\\\\\*(\\?=:)', '\\1[^:]*', 'g'), '(^|:)\\\\\\*$', '\\1.*') || '$'))))",
              parent(asked),
              permission.name,
              permission.name,
              permission.name,
              permission.name
            )
        )
    )
  end

  @doc """
  Whether the card names a role `person` holds at least in the project of its run (`role:<role>`),
  with "May answer" on and the role answering on the card's site (`sites`).
  """
  @spec named_role(person(), sites()) :: Ash.Expr.t()
  def named_role(person, sites) do
    ProjectRole.roles()
    |> Enum.map(&role_clause(person, &1, sites))
    |> Enum.reduce(&expr(^&2 or ^&1))
    |> then(&expr(not (^person.master) and ^&1))
  end

  defp role_clause(person, level, sites) do
    expr(
      ^asks_role(level) and
        exists(
          run.workflow.project.members,
          user_id == ^person.in and may_answer == true and
            ^ProjectRole.answering_expr(level, sites)
        )
    )
  end

  defp asks_role(:publisher),
    do:
      expr(
        fragment(
          "EXISTS (SELECT 1 FROM unnest(?) AS n WHERE n LIKE 'role:%' AND n NOT IN ('role:viewer', 'role:runner', 'role:editor'))",
          asked
        )
      )

  defp asks_role(level), do: expr(fragment("? = ANY(?)", ^"role:#{level}", asked))

  @doc "Whether the card names `person` in any way."
  @spec named(person(), sites()) :: Ash.Expr.t()
  def named(person, sites),
    do: expr(^named_user(person) or ^named_permission(person) or ^named_role(person, sites))

  @doc """
  Whether the card waits for `person`: see the moduledoc. With `only_named`, only a card that
  names them.
  """
  @spec waits_for(person(), boolean(), sites()) :: Ash.Expr.t()
  def waits_for(person, only_named, sites) do
    expr(
      ^person.same_site and
        if is_nil(^sandbox()) do
          ^choose(person, only_named, sites)
        else
          ^sandbox() == fragment("?::text", ^person.at)
        end
    )
  end

  defp choose(person, true, sites), do: expr(purpose != :level and ^named(person, sites))

  defp choose(person, false, sites),
    do:
      expr(
        ^reads_all(person) or
          (purpose == :level and ^raises(person)) or
          (purpose != :level and ^named(person, sites))
      )

  @doc """
  Whether `person` may answer the card: it waits for them and nothing locks it (`hub_lock/1`).
  """
  @spec answers(person(), sites()) :: Ash.Expr.t()
  def answers(person, sites),
    do: expr(^waits_for(person, false, sites) and ^hub_lock(person) == :none)

  @doc """
  A filter of `MishkaCmsCore.Accounts.User`: the user row may answer the card `wait_id` of
  `site_id` (`answers/2` with `parent_person/0`), so a read of accounts finds who may answer a
  card in one query.
  """
  @spec answering(String.t(), String.t()) :: Ash.Expr.t()
  def answering(wait_id, site_id),
    do:
      expr(
        exists(
          MishkaAutomation.Wait,
          id == ^wait_id and ^answers(parent_person(), {:site, site_id})
        )
      )

  @doc """
  Whether the person `person_id` may answer the card `wait`, as the answer is checked: one query
  of the person's account with the card in it (`answering/2`), so a master and a person of the
  card's site are read alike.
  """
  @spec may?(map(), String.t() | nil) :: boolean()
  def may?(%{id: wait_id, site_id: site_id}, person_id) when is_binary(person_id) do
    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(id == ^person_id and ^answering(wait_id, site_id))
    |> Ash.exists?(authorize?: false, tenant: nil)
  end

  def may?(_wait, _nobody), do: false

  @doc """
  What locks the MCP hub card for `person` (`:none`, `:rights`, `:master_only`), see the moduledoc.
  `:none` for any other card.
  """
  @spec hub_lock(person()) :: Ash.Expr.t()
  def hub_lock(person) do
    expr(
      cond do
        purpose != :hub -> :none
        ^free(person) -> :none
        ^person.master or ^acting_here() -> :rights
        true -> :master_only
      end
    )
  end

  # The person the card acts as answers it; anyone else who reaches them and holds their rights.
  defp free(person) do
    expr(
      fragment("(? ->> 'acts_as')", decision) == fragment("?::text", ^person.at) or
        ((^person.master or (^person.same_site and ^acting_here())) and
           not (^uncovered(person)))
    )
  end

  # The person the hub card acts as is a user of the card's site.
  defp acting_here do
    expr(
      exists(
        MishkaCmsCore.Accounts.User,
        id == ^acting_id(expr(parent(decision))) and site_id == parent(site_id)
      )
    )
  end

  # A permission of the person the hub card acts as that nothing `person` holds covers.
  defp uncovered(person) do
    expr(
      exists(
        UserPermission,
        user_id == ^acting_id(expr(parent(decision))) and
          not exists(
            UserPermission,
            user_id == ^person.deep and
              ^covers(expr(permission.name), expr(parent(permission.name)))
          )
      )
    )
  end

  defp acting_id(decision) do
    expr(
      type(
        fragment(
          "CASE WHEN (? ->> 'acts_as') ~ '^[0-9a-fA-F-]{36}$' THEN (? ->> 'acts_as') END",
          ^decision,
          ^decision
        ),
        :uuid
      )
    )
  end
end
