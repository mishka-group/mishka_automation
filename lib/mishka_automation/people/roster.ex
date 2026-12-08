# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.People.Roster do
  @moduledoc """
  Who takes part in a site's Automation (People, #32, and one person, #62), read from what the
  site records, and who each decision card waits for.

  A person of a site is a user of it who holds a part of Automation (a permission under
  `admin:dashboard:automation` or `admin:api:automation`, or one that covers it, such as
  `admin:dashboard:*`), holds a role in one of its projects (`MishkaAutomation.ProjectMember`), or
  shows in its records: owns a workflow, started a run, answered a card, changed a level, or was
  removed from Automation (`MishkaAutomation.Removal`). A master (a user of no site) is a person of
  the site only through its records. `site_id` nil is every site at once, for a master on All
  sites.

  ## One read for the people

  `query/3` is one read of the core's accounts, with no tenant and no policy check (a page's
  reader may not read accounts; the page itself is gated), whose filter and numbers are unrelated
  `exists` and aggregates over Automation's own tables, each held to the site: workflows owned
  (`made`), runs started this month (`runs`), cards answered in the last 7 days (`answered`), the
  average wait before their answer over the last 30 days (`answer_seconds`), the last thing they
  did (`last_run`, `last_answer`, `last_version`, `last_level`) and whether they are removed now
  (`removed`). The database answers it in one query; their permissions are one more.

  ## Who a card waits for

  `waits_for?/3` is the rule of `MishkaAutomation.Resources.Preparations.MayAnswer` (the deck of
  Decisions) on rows already read, so a page counts the cards of many people with no query each: a
  master and a holder of all of Automation answer every card of their site; a level card nobody
  else; a card that names the person (`user:<id>`), a role they hold at least in the run's project
  while that project's cards reach them (`role:<role>`, `may_answer`), or a permission they hold
  (`permission:<name>`) is theirs.
  """

  require Ash.Query
  import Ash.Expr

  alias MishkaAutomation.{LevelChange, ProjectMember, Removal, Run, Version, Wait, Workflow}
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @covering ["*", "admin:*", "admin:dashboard:*", "admin:api:*"]
  @owners @covering ++ @all
  @fields [:id, :email, :name, :site_id]
  @numbers [
    :made,
    :runs,
    :answered,
    :answer_seconds,
    :last_run,
    :last_answer,
    :last_version,
    :last_level,
    :removed
  ]
  @counted [:made, :runs, :removed]

  @doc "The four roles of a project, lowest first."
  @spec roles() :: [atom()]
  def roles, do: ProjectRole.roles()

  ## The people

  @doc """
  The people of `site_id` (nil: every site) as one query of the accounts, each with the
  `numbers` asked for (all of those the moduledoc lists unless named), sorted by
  address (a sort on an aggregate is not offered). `now` dates "this month", "the last 7 days"
  and "the last 30 days".
  """
  @spec query(String.t() | nil, DateTime.t(), [atom()]) :: Ash.Query.t()
  def query(site_id, now \\ DateTime.utc_now(), numbers \\ @numbers) do
    month = DateTime.new!(Date.beginning_of_month(DateTime.to_date(now)), ~T[00:00:00])

    times = %{
      week: DateTime.add(now, -7, :day),
      days30: DateTime.add(now, -30, :day),
      month: month
    }

    User
    |> Ash.Query.select(@fields)
    |> Ash.Query.filter(^scope(site_id))
    |> then(&Enum.reduce(numbers, &1, fn name, query -> number(query, name, times, site_id) end))
    |> Ash.Query.load(permissions: [:name])
    |> Ash.Query.sort(email: :asc, id: :asc)
  end

  defp number(query, :made, _times, site_id),
    do: count(query, :made, Workflow, expr(owner_id == parent(id)), site_id)

  defp number(query, :runs, %{month: month}, site_id),
    do:
      count(
        query,
        :runs,
        Run,
        expr(started_by_id == parent(id) and inserted_at >= ^month),
        site_id
      )

  defp number(query, :answered, %{week: week}, site_id),
    do:
      count(
        query,
        :answered,
        Wait,
        expr(answered_by_id == parent(id) and answered_at >= ^week),
        site_id
      )

  defp number(query, :answer_seconds, %{days30: days30}, site_id),
    do:
      aggregate(query, :answer_seconds, :avg, Wait, :waited_seconds,
        filter: expr(answered_by_id == parent(id) and answered_at >= ^days30),
        site_id: site_id
      )

  defp number(query, :last_run, _times, site_id),
    do:
      aggregate(query, :last_run, :max, Run, :inserted_at,
        filter: expr(started_by_id == parent(id)),
        site_id: site_id
      )

  defp number(query, :last_answer, _times, site_id),
    do:
      aggregate(query, :last_answer, :max, Wait, :answered_at,
        filter: expr(answered_by_id == parent(id)),
        site_id: site_id
      )

  defp number(query, :last_version, _times, site_id),
    do:
      aggregate(query, :last_version, :max, Version, :published_at,
        filter: expr(published_by_id == parent(id)),
        site_id: site_id
      )

  defp number(query, :last_level, _times, site_id),
    do:
      aggregate(query, :last_level, :max, LevelChange, :inserted_at,
        filter: expr(by_id == parent(id)),
        site_id: site_id
      )

  defp number(query, :removed, _times, site_id),
    do:
      exists_in(
        query,
        :removed,
        Removal,
        expr(user_id == parent(id) and is_nil(given_back_at)),
        site_id
      )

  @doc """
  Keeps the people of `query/3` that `args` asks for: `q` (words of their name, or of a role they
  hold), `project` (a role in that project) and `kind` (`"makers"`, who own a workflow;
  `"approvers"`, who may answer a card, `approver/2`).
  """
  @spec narrow(Ash.Query.t(), String.t() | nil, map()) :: Ash.Query.t()
  def narrow(query, site_id, args) do
    query
    |> words(site_id, args[:q])
    |> project(args[:project])
    |> kind(site_id, args[:kind])
  end

  defp words(query, _site_id, q) when q in [nil, ""], do: query

  defp words(query, site_id, q) do
    text = String.downcase(q)
    like = "%" <> String.replace(text, ~r/[\\%_]/, "\\\\\\0") <> "%"
    roles = for role <- roles(), String.contains?(to_string(role), text), do: role

    holds =
      in_site(expr(exists(ProjectMember, user_id == parent(id) and role in ^roles)), site_id)

    Ash.Query.filter(
      query,
      ilike(type(email, :string), ^like) or
        ilike(type(name, :string), ^like) or
        ilike(fragment("replace(split_part(?, '@', 1), '.', ' ')", type(email, :string)), ^like) or
        ^holds
    )
  end

  defp project(query, nil), do: query

  defp project(query, project_id),
    do:
      Ash.Query.filter(
        query,
        exists(ProjectMember, user_id == parent(id) and project_id == ^project_id)
      )

  defp kind(query, site_id, "makers"),
    do: Ash.Query.filter(query, ^in_site(expr(exists(Workflow, owner_id == parent(id))), site_id))

  defp kind(query, site_id, "approvers"), do: Ash.Query.filter(query, ^approver_expr(site_id))
  defp kind(query, _site_id, _all), do: query

  @doc """
  Reads one page of the people of `site_id` that `args` keeps (`narrow/3`): `limit` from
  `offset`, `%{people: [...], more?: boolean()}`. One query, and one for their permissions.
  """
  @spec page(String.t() | nil, map(), non_neg_integer(), pos_integer(), DateTime.t()) ::
          %{people: [map()], more?: boolean()}
  def page(site_id, args, offset, limit, now \\ DateTime.utc_now()) do
    people =
      site_id
      |> query(now)
      |> narrow(site_id, args)
      |> Ash.Query.offset(offset)
      |> Ash.Query.limit(limit + 1)
      |> Ash.read!(authorize?: false, tenant: nil)

    %{people: people |> Enum.take(limit) |> Enum.map(&person/1), more?: length(people) > limit}
  end

  @doc """
  Every person of `site_id`, each with the numbers the blocks of People count and name them by:
  what they made, their runs this month and whether they are removed (`query/3`), the others
  left out. One query, and one for their permissions.
  """
  @spec everyone(String.t() | nil, DateTime.t()) :: [map()]
  def everyone(site_id, now \\ DateTime.utc_now()) do
    site_id
    |> query(now, @counted)
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.map(&person/1)
  end

  @doc """
  The person `id` of `site_id` with their numbers, nil when they are not a person of it (another
  site's, or nobody). One query, and one for their permissions.
  """
  @spec one(String.t() | nil, String.t(), DateTime.t()) :: map() | nil
  def one(site_id, id, now \\ DateTime.utc_now()) do
    case Ecto.UUID.cast(id) do
      {:ok, id} ->
        site_id
        |> query(now)
        |> Ash.Query.filter(id == ^id)
        |> Ash.read_one!(authorize?: false, tenant: nil)
        |> then(&(&1 && person(&1)))

      :error ->
        nil
    end
  end

  defp person(user) do
    numbers = user.aggregates

    %{
      id: user.id,
      email: to_string(user.email),
      name: user.name,
      site_id: user.site_id,
      user: user,
      made: numbers[:made] || 0,
      runs: numbers[:runs] || 0,
      answered: numbers[:answered] || 0,
      answer_seconds: seconds(numbers[:answer_seconds]),
      removed?: numbers[:removed] == true,
      owner?: owner?(user),
      last_seen:
        [:last_run, :last_answer, :last_version, :last_level]
        |> Enum.map(&numbers[&1])
        |> Enum.reject(&is_nil/1)
        |> Enum.max(DateTime, fn -> nil end)
    }
  end

  defp seconds(nil), do: nil
  defp seconds(%Decimal{} = value), do: value |> Decimal.round() |> Decimal.to_integer()
  defp seconds(value) when is_float(value), do: round(value)
  defp seconds(value), do: value

  @doc "Whether `user` holds all of Automation, as a site's owner does, or is a master."
  @spec owner?(map()) :: boolean()
  def owner?(%{site_id: nil}), do: true
  def owner?(user), do: AccessPermissions.match?(user, %{}, permissions: @all)

  @doc """
  Whether `person` (`everyone/2`) may answer a card at all: a master, the owner of the site, or a
  member of a project whose cards reach them (`may_answer`), as `members` (`members/1`) say.
  """
  @spec approver?(map(), [map()]) :: boolean()
  def approver?(%{owner?: true}, _members), do: true

  def approver?(%{id: id}, members),
    do: Enum.any?(members, &(&1.user_id == id and &1.may_answer))

  ## Scope

  defp scope(nil) do
    takes_part = in_records(nil)

    expr(
      (not is_nil(site_id) and (^holder() or ^member(nil) or ^takes_part)) or
        (is_nil(site_id) and ^takes_part)
    )
  end

  defp scope(site_id) do
    takes_part = in_records(site_id)

    expr(
      (site_id == ^site_id and (^holder() or ^member(site_id) or ^takes_part)) or
        (is_nil(site_id) and ^takes_part)
    )
  end

  defp holder do
    expr(
      exists(
        permissions,
        name in ^@covering or fragment("? LIKE 'admin:dashboard:automation:%'", name) or
          fragment("? LIKE 'admin:api:automation:%'", name)
      )
    )
  end

  defp member(site_id), do: in_site(expr(exists(ProjectMember, user_id == parent(id))), site_id)

  defp in_records(site_id) do
    [
      expr(exists(Workflow, owner_id == parent(id))),
      expr(exists(Run, started_by_id == parent(id))),
      expr(exists(Wait, answered_by_id == parent(id))),
      expr(exists(LevelChange, by_id == parent(id))),
      expr(exists(Removal, user_id == parent(id)))
    ]
    |> Enum.map(&in_site(&1, site_id))
    |> Enum.reduce(fn clause, all -> expr(^all or ^clause) end)
  end

  defp approver_expr(site_id) do
    owners = expr(exists(permissions, name in ^@owners))

    answers =
      in_site(expr(exists(ProjectMember, user_id == parent(id) and may_answer == true)), site_id)

    expr(is_nil(site_id) or ^owners or ^answers)
  end

  # An unrelated `exists` held to the site (when one is given): the filter of its target gets
  # `site_id == ^site_id` beside its own.
  defp in_site(%Ash.Query.Exists{} = exists, nil), do: exists

  defp in_site(%Ash.Query.Exists{expr: inner} = exists, site_id),
    do: %{exists | expr: expr(^inner and site_id == ^site_id)}

  defp count(query, name, resource, filter, site_id),
    do: aggregate(query, name, :count, resource, nil, filter: filter, site_id: site_id)

  defp exists_in(query, name, resource, filter, site_id),
    do: aggregate(query, name, :exists, resource, nil, filter: filter, site_id: site_id)

  defp aggregate(query, name, kind, resource, field, opts) do
    filter =
      case opts[:site_id] do
        nil -> opts[:filter]
        site_id -> expr(^opts[:filter] and site_id == ^site_id)
      end

    Ash.Query.aggregate(query, name, kind, resource,
      field: field,
      query: [filter: filter],
      authorize?: false,
      multitenancy: :bypass
    )
  end

  ## The roles and the cards

  @doc """
  The roles in the projects of `site_id` (nil: every site), each `%{id:, user_id:, project_id:,
  project:, role:, may_answer:, raise_to:, site_id:}`, the project's name in `project`. One query.
  """
  @spec members(String.t() | nil) :: [map()]
  def members(site_id) do
    ProjectMember
    |> Ash.Query.calculate(:project_name, :string, expr(project.name))
    |> Ash.read!(read_opts(site_id, :read_any))
    |> Enum.map(fn member ->
      %{
        id: member.id,
        user_id: member.user_id,
        project_id: member.project_id,
        project: member.calculations[:project_name],
        role: member.role,
        may_answer: member.may_answer,
        raise_to: member.raise_to,
        site_id: member.site_id
      }
    end)
    |> Enum.sort_by(&{&1.project || "", &1.user_id})
  end

  @doc """
  The decision cards of `site_id` (nil: every site) that wait for an answer, the soonest to end
  first, each with what the page shows: its title, who may answer (`asked`), the project of its
  run (`project_id`), the workflow that asked (`workflow`), whether it is a level card and who asked
  for it (`asked_by_id`), its site and when it ends. One query.
  """
  @spec waiting(String.t() | nil) :: [map()]
  def waiting(site_id) do
    Wait
    |> Ash.Query.filter(kind == :decision and state == :open)
    |> Ash.Query.select([
      :id,
      :site_id,
      :title,
      :asked,
      :purpose,
      :until,
      :inserted_at,
      :decision
    ])
    |> Ash.Query.calculate(
      :project_id,
      :uuid,
      expr(if is_nil(run_id), do: workflow.project_id, else: run.workflow.project_id)
    )
    |> Ash.Query.calculate(
      :workflow_name,
      :string,
      expr(if is_nil(run_id), do: workflow.name, else: run.workflow.name)
    )
    |> Ash.Query.sort([{:until, :asc_nils_last}, inserted_at: :asc, id: :asc])
    |> Ash.read!(read_opts(site_id, :cards))
    |> Enum.map(fn card ->
      %{
        id: card.id,
        site_id: card.site_id,
        title: card.title,
        asked: card.asked || [],
        level?: card.purpose == :level,
        until: card.until,
        inserted_at: card.inserted_at,
        asked_by: (card.decision || %{})["asked_by"],
        asked_by_id: (card.decision || %{})["asked_by_id"],
        project_id: card.calculations[:project_id],
        workflow: card.calculations[:workflow_name]
      }
    end)
  end

  defp read_opts(nil, action), do: [action: action, authorize?: false, tenant: nil]
  defp read_opts(site_id, _action), do: [authorize?: false, tenant: site_id]

  @doc """
  Whether the open `card` (`waiting/1`) waits for `person` (`everyone/2`), given the site's roles
  (`members/1`), as the deck of Decisions decides it.
  """
  @spec waits_for?(map(), map(), [map()]) :: boolean()
  def waits_for?(%{site_id: site_id}, %{site_id: other}, _members)
      when not is_nil(other) and other != site_id,
      do: false

  def waits_for?(_card, %{owner?: true}, _members), do: true
  def waits_for?(%{level?: true}, _person, _members), do: false

  def waits_for?(card, person, members),
    do: Enum.any?(card.asked, &names?(&1, card, person, members))

  defp names?("user:" <> id, _card, %{id: id}, _members), do: true

  defp names?("role:" <> role, %{project_id: project_id} = card, %{id: id}, members)
       when is_binary(project_id) do
    roles = role |> known_role() |> ProjectRole.answering(card.site_id)

    Enum.any?(
      members,
      &(&1.user_id == id and &1.project_id == project_id and &1.may_answer and &1.role in roles)
    )
  end

  defp names?("permission:" <> name, _card, person, _members),
    do: AccessPermissions.match?(person.user, %{}, permissions: [name])

  defp names?(_name, _card, _person, _members), do: false

  defp known_role(role) when role in ["viewer", "runner", "editor", "publisher"],
    do: String.to_existing_atom(role)

  defp known_role(_role), do: :publisher
end
