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
  shows in its records: owns a workflow, started a run, answered a card, changed a level, is on
  the list of one of its MCPs (`MishkaAutomation.HubMcpPerson`), has an agent key or a sign-in of the
  MCP hub that acts as them (`MishkaAutomation.HubClient`: a buyer has no other part), or was removed
  from Automation (`MishkaAutomation.Removal`). A master (a user of no site) is a person of
  the site only through its records. `site_id` nil is every site at once, for a master on All
  sites.

  ## One read for the people

  `query/3` is one read of the core's accounts, with no tenant and no policy check (a page's
  reader may not read accounts; the page itself is gated), whose filter and numbers are unrelated
  `exists` and aggregates over Automation's own tables, each held to the site: workflows owned
  (`made`, a template's try and an archived one left out as the Workflows list leaves them out), the notes they added to
  Knowledge that others may read (`notes`: not the ones kept for them alone, waiting or archived),
  the bots they answer for (`bots`, archived ones left out),
  runs started this month
  (`runs`), cards answered in the last 7 days (`answered`), what they spent this month (`spent`, from
  the day lines of `MishkaAutomation.UsageDay`, the site's month) and their month budget (`cap`,
  nil when none is set; on All sites both are summed over the sites), on one person's read the
  steps their own agent did this month (`own_steps`, `MishkaAutomation.Usage`'s `own_agent`), the
  last thing they did (`last_run`, `last_answer`, `last_version`, `last_level`),
  whether they are removed now (`removed`) and how many open decision cards wait for them that
  they can answer or end (`waiting`, by the one rule of `MishkaAutomation.Decisions.Audience`; on one
  person's read the ones they can only read too, `only_read`), and whether they may
  answer a card at all (`approver_expr/1`). The database answers it in one query; their
  permissions are one more.

  ## Who a card waits for

  The rule is `MishkaAutomation.Decisions.Audience`'s, the deck's and the answer's: each row
  counts the open cards the person can answer or end in the same query (`waiting`), and the
  filters of the People numbers (`approver_expr/1`, `owner_expr/0`, `opens_expr/0`,
  `waited_expr/1`) ask it in the database. `MishkaAutomation.People.Tiles` counts with them.
  """

  require Ash.Query
  require Ash.Sort
  import Ash.Expr

  alias MishkaAutomation.Bots.Account
  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.People
  alias MishkaAutomation.SiteClock

  alias MishkaAutomation.{
    Bot,
    Budget,
    HubClient,
    HubMcpPerson,
    KnowledgeNote,
    LevelChange,
    ProjectMember,
    Removal,
    Run,
    Spend,
    Usage,
    UsageDay,
    Version,
    Wait,
    Workflow
  }

  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaAutomation.Settings.Roles
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.{Permission, User, UserPermission}

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @projects ["admin:dashboard:automation:project", "admin:api:automation:project"]
  # The CMS wildcards that hold all of the admin, searched in a person's names (never asked for
  # together): the whole CMS first, then each surface's.
  @covering ["*", "admin:*"] ++ ~w(admin:dashboard:* admin:api:*)
  @owners @covering ++ @all
  @fields [:id, :email, :name, :site_id]
  @counts ~w(made notes bots runs answered waiting only_read unpriced_calls own_steps)a
  @numbers [
    :made,
    :notes,
    :bots,
    :runs,
    :answered,
    :last_run,
    :last_answer,
    :last_version,
    :last_level,
    :removed,
    :waiting,
    :spent,
    :unpriced_calls,
    :cap
  ]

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
    month = SiteClock.month_start(site_id, now)

    times = %{
      week: DateTime.add(now, -7, :day),
      days30: DateTime.add(now, -30, :day),
      month: month,
      days: Spend.days(site_id, {:month, Spend.today(site_id, now)})
    }

    User
    |> Ash.Query.select(@fields)
    |> Ash.Query.filter(^scope(site_id))
    |> then(&Enum.reduce(numbers, &1, fn name, query -> number(query, name, times, site_id) end))
    |> Ash.Query.calculate(:approver, :boolean, approver_expr(site_id))
    |> Ash.Query.load(permissions: [:id, :name])
    |> Ash.Query.sort(email: :asc, id: :asc)
  end

  defp number(query, :made, _times, site_id),
    do:
      count(
        query,
        :made,
        Workflow,
        expr(owner_id == parent(id) and listed and is_nil(archived_at)),
        site_id
      )

  defp number(query, :notes, _times, site_id),
    do:
      count(
        query,
        :notes,
        KnowledgeNote,
        expr(added_by_id == parent(id) and state in [:fresh, :old] and scope != :personal),
        site_id
      )

  defp number(query, :bots, _times, site_id),
    do: count(query, :bots, Bot, expr(owner_id == parent(id) and is_nil(archived_at)), site_id)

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

  defp number(query, :spent, %{days: %{first: first, last: last}}, site_id),
    do:
      aggregate(query, :spent, :sum, UsageDay, :cost,
        filter: expr(person_id == parent(id) and day >= ^first and day <= ^last),
        site_id: site_id
      )

  defp number(query, :unpriced_calls, %{days: %{first: first, last: last}}, site_id),
    do:
      aggregate(query, :unpriced_calls, :sum, UsageDay, :unpriced_calls,
        filter: expr(person_id == parent(id) and day >= ^first and day <= ^last),
        site_id: site_id
      )

  defp number(query, :cap, _times, site_id),
    do:
      aggregate(query, :cap, :sum, Budget, :cap,
        filter: expr(scope == :person and scope_id == parent(id) and period == :month),
        site_id: site_id
      )

  defp number(query, :own_steps, %{days: %{first: first, last: last}}, site_id),
    do:
      aggregate(query, :own_steps, :count, Usage, :step_run_id,
        filter:
          expr(
            person_id == parent(id) and own_agent == true and day >= ^first and day <= ^last and
              not is_nil(step_run_id)
          ),
        site_id: site_id,
        uniq?: true
      )

  defp number(query, :waiting, _times, site_id),
    do:
      count(
        query,
        :waiting,
        Wait,
        open_cards_of(site_id, &Audience.acts_on/1),
        site_id
      )

  defp number(query, :only_read, _times, site_id),
    do:
      count(
        query,
        :only_read,
        Wait,
        open_cards_of(site_id, &Audience.only_reads/1),
        site_id
      )

  @doc """
  Keeps the people of `query/3` that `args` asks for: `q` (the words of their name or address,
  `MishkaAutomation.People.found_by/1`, or a part of the name of a role they hold, of "full access" or "full admin" for who holds all of Automation, or of "master", four
  letters at least),
  `project` (a role in that project; who holds all of Automation holds every project), `kind`
  (`"makers"`, who own a workflow; `"approvers"`, who may answer a card, `approver/2`) and `ids`
  (these people only, a row read again). `reader` is who reads: a master is found by name or address
  only by who may see those (`MishkaAutomation.People.may_read_masters?/1`) and by themselves, never
  without a reader.
  """
  @spec narrow(Ash.Query.t(), String.t() | nil, map()) :: Ash.Query.t()
  def narrow(query, site_id, args) do
    query
    |> words(site_id, args[:q], args[:reader])
    |> project(args[:project])
    |> kind(site_id, args[:kind])
    |> of_site(args[:site])
    |> ids(args[:ids])
  end

  defp of_site(query, nil), do: query
  defp of_site(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  defp ids(query, nil), do: query
  defp ids(query, ids), do: Ash.Query.filter(query, id in ^ids)

  defp words(query, _site_id, q, _reader) when q in [nil, ""], do: query

  defp words(query, site_id, q, reader) do
    text = String.downcase(q)
    roles = for role <- roles(), String.contains?(to_string(role), text), do: role

    holds =
      in_site(expr(exists(ProjectMember, user_id == parent(id) and role in ^roles)), site_id)

    Ash.Query.filter(
      query,
      (^People.found_by(text) and ^told(reader)) or ^holds or ^named_full(text) or
        ^named_master(text)
    )
  end

  defp told(reader) do
    case {People.may_read_masters?(reader), reader} do
      {true, _reader} -> true
      {false, %{id: id}} -> expr(not is_nil(site_id) or id == ^id)
      {false, _nobody} -> expr(not is_nil(site_id))
    end
  end

  defp named_full(text) do
    case String.length(text) >= 4 and
           Enum.any?(["full access", "full admin"], &String.contains?(&1, text)) do
      true -> full_expr()
      false -> expr(false)
    end
  end

  defp named_master(text) do
    case String.length(text) >= 4 and String.contains?("master", text) do
      true -> expr(is_nil(site_id))
      false -> expr(false)
    end
  end

  defp full_expr, do: expr(exists(permissions, name in ^@owners))

  defp project(query, nil), do: query

  defp project(query, project_id),
    do:
      Ash.Query.filter(
        query,
        exists(ProjectMember, user_id == parent(id) and project_id == ^project_id) or
          ^full_expr() or is_nil(site_id)
      )

  defp kind(query, site_id, "makers"),
    do: Ash.Query.filter(query, ^maker_expr(site_id))

  defp kind(query, site_id, "approvers"), do: Ash.Query.filter(query, ^approver_expr(site_id))
  defp kind(query, _site_id, _all), do: query

  @doc """
  Reads one page of the people of `site_id` that `args` keeps (`narrow/3`): `limit` from
  `offset`, `%{people: [...], more?: boolean()}`. One query, and one for their permissions.
  """
  @spec page(String.t() | nil, map(), non_neg_integer(), pos_integer(), DateTime.t()) ::
          %{people: [map()], more?: boolean()}
  def page(site_id, args, offset, limit, now \\ DateTime.utc_now()) do
    people = rows(site_id, args, offset, limit + 1, now)
    %{people: Enum.take(people, limit), more?: length(people) > limit}
  end

  @doc """
  The people of `site_id` that `args` keeps (`narrow/3`), at most `limit` from `offset`. One
  query, and one for their permissions.
  """
  @spec rows(String.t() | nil, map(), non_neg_integer(), pos_integer(), DateTime.t()) :: [map()]
  def rows(site_id, args, offset, limit, now \\ DateTime.utc_now()) do
    site_id
    |> query(now)
    |> narrow(site_id, args)
    |> Ash.Query.offset(offset)
    |> Ash.Query.limit(limit)
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.map(&person/1)
  end

  @doc "Whether `args` (`narrow/3`) leaves people out by words, a project, a site or a kind."
  @spec narrowed?(map()) :: boolean()
  def narrowed?(args),
    do:
      args[:q] not in [nil, ""] or not is_nil(args[:project]) or not is_nil(args[:site]) or
        args[:kind] not in [nil, "all"]

  @doc "How many people of `site_id` `args` keeps (`narrow/3`). One query."
  @spec matched(String.t() | nil, map()) :: non_neg_integer()
  def matched(site_id, args) do
    site_id
    |> query(DateTime.utc_now(), [])
    |> narrow(site_id, args)
    |> Ash.Query.unset([:load, :sort])
    |> Ash.count!(authorize?: false, tenant: nil)
  end

  @doc """
  The ids of the people a change of these moves: whom one of the decision cards `card_ids` of
  `site_id` (nil: of any site) waits or waited for, by the one rule of
  `MishkaAutomation.Decisions.Audience`, and who has a role in one of the projects
  `project_ids`. One query, none for no ids.
  """
  @spec moved_by(String.t() | nil, [String.t()], [String.t()]) :: [String.t()]
  def moved_by(_site_id, [], []), do: []

  def moved_by(site_id, card_ids, project_ids) do
    User
    |> Ash.Query.filter(
      ^waited_for(site_id, card_ids) or
        exists(ProjectMember, user_id == parent(id) and project_id in ^project_ids)
    )
    |> Ash.Query.select([:id])
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.map(& &1.id)
  end

  defp waited_for(_site_id, []), do: expr(false)
  defp waited_for(nil, card_ids), do: Audience.counted_by(expr(id in ^card_ids), :all)

  defp waited_for(site_id, card_ids),
    do: Audience.counted_by(expr(id in ^card_ids and site_id == ^site_id), {:site, site_id})

  @doc """
  The person `id` of `site_id` with their numbers, nil when they are not a person of it (another
  site's, or nobody). With `kept?` a user of the site who has no part in Automation is read too:
  a page that just took all of Automation from them keeps showing them, to give them a role. One
  query, and one for their permissions.
  """
  @spec one(String.t() | nil, String.t(), DateTime.t(), boolean()) :: map() | nil
  def one(site_id, id, now \\ DateTime.utc_now(), kept? \\ false) do
    case Ecto.UUID.cast(id) do
      {:ok, id} ->
        site_id
        |> query(now, [:own_steps, :only_read | @numbers])
        |> kept(site_id, kept?)
        |> Ash.Query.filter(id == ^id)
        |> Ash.read_one!(authorize?: false, tenant: nil)
        |> then(&(&1 && person(&1)))

      :error ->
        nil
    end
  end

  defp person(user) do
    numbers = user.aggregates

    @counts
    |> Map.new(&{&1, numbers[&1] || 0})
    |> Map.merge(%{
      id: user.id,
      email: to_string(user.email),
      name: user.name,
      site_id: user.site_id,
      user: user,
      removed?: numbers[:removed] == true,
      spent: numbers[:spent] || Decimal.new(0),
      cap: numbers[:cap],
      approver?: user.calculations[:approver] == true,
      owner?: owner?(user),
      full: full(user),
      opens?: opens?(user),
      last_seen:
        [:last_run, :last_answer, :last_version, :last_level]
        |> Enum.map(&numbers[&1])
        |> Enum.reject(&is_nil/1)
        |> Enum.max(DateTime, fn -> nil end)
    })
  end

  @doc """
  Whether `user` holds all of Automation, as a site's owner does, or is a master: one with no
  site, or one a page hands as a picked site's admin (`MishkaCmsCore.Accounts.AdminSite.master?/1`).
  """
  @spec owner?(map()) :: boolean()
  def owner?(%{site_id: nil}), do: true

  def owner?(user),
    do: AdminSite.master?(user) or AccessPermissions.match?(user, %{}, permissions: @all)

  @doc """
  Whether `user` holds the CMS permission for projects, which giving, changing and taking a role ask
  of a publisher too (`MishkaAutomation.ProjectMember`).
  """
  @spec project_area?(map()) :: boolean()
  def project_area?(user), do: AccessPermissions.match?(user, %{}, permissions: @projects)

  @doc """
  What gives `user` all of Automation, from the permissions they hold (loaded): `:master` for a
  master; `{:cms, name}` for a CMS wildcard that covers every part of the admin (`*`, `admin:*`,
  `admin:dashboard:*`, `admin:api:*`), the full admin of a site; `{:automation, names}` for
  Automation's own all-parts permissions (`admin:dashboard:automation:*`, `admin:api:automation:*`)
  held as they are; nil when nothing does.
  """
  @spec full(map()) :: :master | {:cms, String.t()} | {:automation, [String.t()]} | nil
  def full(%{site_id: nil}), do: :master

  def full(user) do
    names = names(user)

    case Enum.find(@covering, &(&1 in names)) do
      nil ->
        case Enum.filter(@all, &(&1 in names)) do
          [] -> nil
          held -> {:automation, held}
        end

      wildcard ->
        {:cms, wildcard}
    end
  end

  @doc """
  The permissions of `user` (loaded) that give them all of Automation as they are
  (`admin:dashboard:automation:*`, `admin:api:automation:*`), each `%{id:, name:}`: what "Take all
  of Automation away" takes.
  """
  @spec all_parts(map()) :: [%{id: String.t(), name: String.t()}]
  def all_parts(user) do
    for %{name: name} = permission <- held(user),
        name in @all,
        do: %{id: permission.id, name: name}
  end

  @doc """
  Whether `user` may open Automation at all: a master, or a holder of anything under
  `admin:dashboard:automation` (a wildcard above it included). A role in a project without it
  opens nothing.
  """
  @spec opens?(map()) :: boolean()
  def opens?(%{site_id: nil}), do: true

  def opens?(user),
    do: AccessPermissions.match?(user, %{}, permissions: [{:under, "admin:dashboard:automation"}])

  defp held(%{permissions: permissions}) when is_list(permissions), do: permissions
  defp held(_user), do: []

  defp names(user), do: user |> held() |> Enum.map(& &1.name)

  @doc """
  Whether the project's cards reach the member `member` (`members/1`) through their role: "May
  answer" is on and their role holds `answer` on its site (`MishkaAutomation.Settings.Roles`). A
  Viewer, as the roles ship, answers none.
  """
  @spec answers?(map()) :: boolean()
  def answers?(%{may_answer: true, role: role, site_id: site_id}),
    do: role in Roles.holding("answer", site_id)

  def answers?(_member), do: false

  ## Scope

  defp kept(query, _site_id, false), do: query

  defp kept(query, nil, true),
    do: query |> Ash.Query.unset(:filter) |> Ash.Query.filter(not is_nil(site_id))

  defp kept(query, site_id, true),
    do: query |> Ash.Query.unset(:filter) |> Ash.Query.filter(site_id == ^site_id)

  defp scope(nil) do
    takes_part = in_records(nil)

    expr(
      (not is_nil(site_id) and ^Account.person_expr() and
         (^holder() or ^member(nil) or ^takes_part)) or
        (is_nil(site_id) and ^takes_part)
    )
  end

  defp scope(site_id) do
    takes_part = in_records(site_id)

    expr(
      (site_id == ^site_id and ^Account.person_expr() and
         (^holder() or ^member(site_id) or ^takes_part)) or
        (is_nil(site_id) and ^takes_part)
    )
  end

  defp holder do
    expr(
      exists(
        UserPermission,
        user_id == parent(id) and
          exists(
            Permission,
            id == parent(permission_id) and
              (name in ^@covering or fragment("? LIKE 'admin:dashboard:automation:%'", name) or
                 fragment("? LIKE 'admin:api:automation:%'", name))
          )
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
      expr(exists(HubMcpPerson, user_id == parent(id))),
      expr(exists(HubClient, user_id == parent(id))),
      expr(exists(Removal, user_id == parent(id)))
    ]
    |> Enum.map(&in_site(&1, site_id))
    |> Enum.reduce(fn clause, all -> expr(^all or ^clause) end)
  end

  @doc """
  A filter of the accounts: the user may answer a card at all, as `MishkaAutomation.Decisions.Audience`
  decides it: a master or a holder of all of Automation (`owner_expr/0`), or a member of a project
  of `site_id` (nil: of any site) with "May answer" on and a role that holds `answer` on its
  site.
  """
  @spec approver_expr(String.t() | nil) :: Ash.Expr.t()
  def approver_expr(site_id) do
    sites = if is_nil(site_id), do: :all, else: {:site, site_id}

    answers =
      in_site(
        expr(
          exists(
            ProjectMember,
            user_id == parent(id) and may_answer == true and
              ^ProjectRole.answering_expr(:viewer, sites)
          )
        ),
        site_id
      )

    expr(^owner_expr() or ^answers)
  end

  @doc """
  A filter of the accounts: the user holds all of Automation, as `owner?/1` says of a loaded
  user: a master, or a holder of `admin:dashboard:automation:*` (or a wildcard covering it).
  """
  @spec owner_expr() :: Ash.Expr.t()
  def owner_expr, do: Audience.reads_all(Audience.row_person())

  @doc """
  A filter of the accounts: the user may open Automation, as `opens?/1` says of a loaded user: a
  master, or a holder of anything under `admin:dashboard:automation`.
  """
  @spec opens_expr() :: Ash.Expr.t()
  def opens_expr do
    under =
      expr(
        fragment("? LIKE 'admin:dashboard:automation:%'", name) or
          ^AccessPermissions.covers_expr(expr(name), "admin:dashboard:automation:*")
      )

    expr(
      is_nil(site_id) or
        exists(
          UserPermission,
          user_id == parent(id) and exists(Permission, id == parent(permission_id) and ^under)
        )
    )
  end

  @doc "A filter of the accounts: the people of `site_id` (nil: every site), as `query/3` reads them."
  @spec people_expr(String.t() | nil) :: Ash.Expr.t()
  def people_expr(site_id), do: scope(site_id)

  @doc "A filter of the accounts: the user is removed from Automation on `site_id` now."
  @spec removed_expr(String.t() | nil) :: Ash.Expr.t()
  def removed_expr(site_id),
    do: in_site(expr(exists(Removal, user_id == parent(id) and is_nil(given_back_at))), site_id)

  @doc "A filter of the accounts: the user owns a workflow of `site_id`, a template's try and an archived one left out."
  @spec maker_expr(String.t() | nil) :: Ash.Expr.t()
  def maker_expr(site_id),
    do:
      in_site(
        expr(exists(Workflow, owner_id == parent(id) and listed and is_nil(archived_at))),
        site_id
      )

  @doc """
  A filter of the accounts: an open decision card of `site_id` (nil: of any site) waits for the
  user, by the one rule of `MishkaAutomation.Decisions.Audience` asked person first
  (`MishkaAutomation.Decisions.Audience.counted_by/2`), so the database matches the people in
  one pass instead of walking the cards for each of them.
  """
  @spec waited_expr(String.t() | nil) :: Ash.Expr.t()
  def waited_expr(nil),
    do: Audience.counted_by(expr(kind == :decision and state == :open), :all)

  def waited_expr(site_id),
    do:
      Audience.counted_by(
        expr(kind == :decision and state == :open and site_id == ^site_id),
        {:site, site_id}
      )

  @doc """
  How many runs this month the person who started most of them on `site_id` (nil: every site)
  started, at least 1: the scale of the table's run bars. One query.
  """
  @spec max_runs(String.t() | nil, DateTime.t()) :: pos_integer()
  def max_runs(site_id, now \\ DateTime.utc_now()) do
    month = SiteClock.month_start(site_id, now)

    Run
    |> Ash.Query.filter(not is_nil(started_by_id) and inserted_at >= ^month)
    |> Ash.Query.select([:id])
    |> Ash.Query.calculate(
      :runs,
      :integer,
      expr(fragment("count(*) OVER (PARTITION BY ?)", started_by_id))
    )
    |> Ash.Query.sort([
      {Ash.Sort.expr_sort(fragment("count(*) OVER (PARTITION BY ?)", started_by_id), :integer),
       :desc}
    ])
    |> Ash.Query.limit(1)
    |> Ash.read!(read_opts(site_id, :read_any))
    |> case do
      [run] -> max(run.calculations[:runs], 1)
      [] -> 1
    end
  end

  # The cards that wait for the person of the row and are true to `rule`, by the one rule
  # (`Decisions.Audience`); the roles that answer are those of `site_id`'s table, or of each card's own
  # site on All sites.
  defp open_cards_of(site_id, rule) do
    person = Audience.parent_person()
    sites = if site_id, do: {:site, site_id}, else: :all
    expr(^Audience.open_cards_of(person, sites) and ^rule.(person))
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
      multitenancy: :bypass,
      uniq?: opts[:uniq?] == true
    )
  end

  ## The roles and the cards

  @doc """
  The roles in the projects of `site_id` (nil: every site), of the people `user_ids` only when
  given, each `%{id:, user_id:, project_id:, project:, role:, may_answer:, raise_to:, site_id:}`,
  the project's name in `project`. One query, none for no people.
  """
  @spec members(String.t() | nil, [String.t()] | :all) :: [map()]
  def members(site_id, user_ids \\ :all)
  def members(_site_id, []), do: []

  def members(site_id, user_ids) do
    ProjectMember
    |> of_people(user_ids)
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

  defp of_people(query, :all), do: query
  defp of_people(query, ids), do: Ash.Query.filter(query, user_id in ^ids)

  @doc "Whether the user `user_id` is a publisher of a project of `site_id` (nil: of any). One query."
  @spec publisher?(String.t() | nil, String.t()) :: boolean()
  def publisher?(site_id, user_id) do
    ProjectMember
    |> Ash.Query.filter(user_id == ^user_id and role == :publisher)
    |> Ash.exists?(read_opts(site_id, :read_any))
  end

  defp read_opts(nil, action), do: [action: action, authorize?: false, tenant: nil]
  defp read_opts(site_id, _action), do: [authorize?: false, tenant: site_id]
end
