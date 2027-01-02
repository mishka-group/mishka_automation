# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.People.Page do
  @moduledoc """
  What People (#32) and one person (#62) read, and their words. The people come from
  `MishkaAutomation.People.Roster`; the reader's site decides whose: a site admin's site, a
  master's picked site, or every site for a master on All sites (`site_id/1`).

  ## Queries

    * `tiles/3`: none. The numbers at the top, the segment counts, "Waiting on people" and "What a
      role allows" are computed in the database once for the site and shared by its readers
      (`MishkaAutomation.People.Tiles`); this only words them for the reader.
    * `rows/5`: the rows of the table (`MishkaAutomation.PeopleRow`), each row's waiting cards
      counted in the database (one query, one for their permissions, one for the roles of the
      people read).
    * `manager?/1`: whether the reader may give a role (one query, none for a full admin).
    * `person/2`: one person with their numbers and how many cards wait for them (one query, one
      for their permissions) and the roles of their site (one).
    * `waiting/5`: one page of the cards waiting for a person, the deck of Decisions read as them
      (one query, and one count; one more for who asked a level card, when one is on the page).
    * `made/4`: one page of the workflows a person owns, as the reader reads them (one query and
      its loads, and one count on the first page).
    * `activity/5`: one page of what a person did: cards answered, levels changed, versions
      published and runs started, each a read (one to four queries).
    * `answer_time/2`: the usual answer time over the last 30 days (one query).
    * `spend/2`: none. What a person spent this month and their month budget are numbers of the
      people's own read (`MishkaAutomation.People.Roster`), so a page of people costs nothing more.
    * `usage/4`: "Usage this month" of one person; its 14 days are one query
      (`MishkaAutomation.Spend.Page.days/4`), read with the person's numbers.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Bots.Page, as: Bots
  alias MishkaAutomation.Coding.Machines
  alias MishkaAutomation.Decisions.{Audience, Card}
  alias MishkaAutomation.{LevelChange, People, Run, Version, Wait, Workflow}
  alias MishkaAutomation.People.Roster
  alias MishkaAutomation.Resources.Preparations.{MayAnswer, Veiled}
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomation.StepType.Page.Numbers.Median
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.Bots.Words, as: BotWords
  alias MishkaAutomationWeb.Decisions.Asker
  alias MishkaAutomationWeb.Decisions.Parts, as: DecisionParts
  alias MishkaAutomationWeb.Pickers
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.States.SiteState

  @per 10
  @active_seconds 300

  @doc "How many rows a page of a list shows."
  @spec per() :: pos_integer()
  def per, do: @per

  @doc "Whose people `user` reads: their site, or nil for a master on All sites."
  @spec site_id(map()) :: String.t() | nil
  def site_id(%{site_id: site_id}), do: site_id

  @doc """
  The four roles, each with its name and what it allows, lowest first: the one list of their words,
  which a project's People say too.
  """
  @spec roles() :: [%{key: atom(), name: String.t(), text: String.t()}]
  def roles do
    [
      %{
        key: :viewer,
        name: gettext("Viewer"),
        text: gettext("Sees workflows, runs and notes of the project.")
      },
      %{
        key: :runner,
        name: gettext("Runner"),
        text: gettext("Also starts a run by hand and answers cards sent to them.")
      },
      %{
        key: :editor,
        name: gettext("Editor"),
        text: gettext("Also builds and changes drafts, bots and notes.")
      },
      %{
        key: :publisher,
        name: gettext("Publisher"),
        text:
          gettext(
            "Also publishes a version, sets triggers, lowers a level and manages its people."
          )
      }
    ]
  end

  @doc "The name of a role."
  @spec role_name(atom()) :: String.t()
  def role_name(role), do: Enum.find(roles(), &(&1.key == role)).name

  @doc "What a role allows."
  @spec role_text(atom()) :: String.t()
  def role_text(role), do: Enum.find(roles(), &(&1.key == role)).text

  @doc """
  What a save of `MishkaAutomation.People.AccessForm` (`saved`) did to the person `name`, for its
  toast: a role given; a role in a project the person held already, replaced by another ("Changed
  Jonas from Publisher to Runner in Marketing."), the project named from `members`
  (`MishkaAutomation.People.Roster.members/1`); or the role kept with its cards changed.
  """
  @spec saved_text(struct(), String.t(), [map()]) :: String.t()
  def saved_text(%{created?: true, role: role}, _name, _members),
    do: gettext("The role is given: {$role}.", role: role_name(role))

  def saved_text(%{was_role: was, role: role} = saved, name, members)
      when not is_nil(was) and was != role do
    project =
      case Enum.find(members, &(&1.project_id == saved.project_id)) do
        %{project: project} when is_binary(project) -> project
        _unknown -> gettext("the project")
      end

    gettext("Changed {$name} from {$was} to {$role} in {$project}.",
      name: name,
      was: role_name(was),
      role: role_name(role),
      project: project
    )
  end

  def saved_text(%{role: role}, _name, _members),
    do: gettext("The role is saved: {$role}.", role: role_name(role))

  ## The top of People

  @doc """
  The numbers of `MishkaAutomation.People.Tiles` (one site's, or every site's), shaped for the
  reader `user` with no query: the numbers at the top (`stats`), the segment counts (`kinds`),
  what a role allows with how many hold it (`roles`), the cards waiting on people (`waits`, the
  people of each named as the reader may see them) and the `bots` that woke the most today with
  how many there are, for a reader of the bots area (`bot/1`). "on N people" counts the people the
  cards wait for, a full admin of Automation (who answers every card) apart.
  """
  @spec tiles(map(), map(), DateTime.t()) :: map()
  def tiles(numbers, user, now \\ DateTime.utc_now()) do
    askers = Map.new(numbers.askers, fn {id, person} -> {id, name(person, user)} end)

    %{
      stats: %{
        access: numbers.access,
        removed: numbers.removed,
        without: max(numbers.all - numbers.access - numbers.removed, 0),
        makers: numbers.makers,
        approvers: numbers.approvers,
        waiting: numbers.waiting,
        on: numbers.on,
        full: numbers.full,
        bots: numbers.bots.count,
        extra: numbers.extra
      },
      kinds: %{
        "all" => numbers.all,
        "makers" => numbers.makers,
        "approvers" => numbers.approvers
      },
      roles: for(role <- roles(), do: Map.put(role, :count, Map.get(numbers.roles, role.key, 0))),
      waits: Enum.map(numbers.cards, &wait(&1, askers, user, now)),
      bots: %{
        count: numbers.bots.count,
        list: if(Bots.may_read?(user), do: Enum.map(numbers.bots.list, &bot/1))
      }
    }
  end

  @doc "One bot as People draws it: its name, what it did today, its cost and its owner."
  @spec bot(map()) :: map()
  def bot(bot) do
    %{
      id: bot.id,
      name: bot.name,
      initials: People.initials(bot.name),
      did: did(bot),
      spend: BotWords.cost(bot.numbers.spent),
      owner: BotWords.owner(bot)
    }
  end

  defp did(%{state: :paused}), do: gettext("paused")
  defp did(%{state: :archived}), do: gettext("archived")

  defp did(%{numbers: %{woke_today: woke, asked_today: asked}}),
    do:
      gettext(
        ".input {$woke :number}\n.input {$asked :number}\n.match $woke $asked\none one {{1 wake today · asked a person 1 time}}\none * {{1 wake today · asked a person {$asked} times}}\n* one {{{$woke} wakes today · asked a person 1 time}}\n* * {{{$woke} wakes today · asked a person {$asked} times}}",
        woke: woke,
        asked: asked
      )

  @doc "The bots `person` answers for, for a reader of the bots area; nil for anyone else. One read."
  @spec bots_of(map(), map()) :: [map()] | nil
  def bots_of(person, user) do
    if Bots.may_read?(user),
      do: person.id |> Bots.owned(user) |> Enum.map(&bot/1)
  end

  # The people the card names come first; the full admins and the masters, whom every card
  # reaches, after them (`MishkaAutomation.People.Tiles`).
  defp wait(card, askers, user, now) do
    who =
      for person <- card.who,
          do: %{id: person.id, name: name(person, user), owner?: person.owner?}

    %{
      id: card.id,
      title: card.title || gettext("A decision"),
      from: card_from(card, askers),
      who: who,
      left: card.until && DecisionParts.left(card.until, now),
      until: card.until,
      hot?: DecisionParts.hot?(card, now),
      site: site_name(card.site_id)
    }
  end

  @doc """
  Whether `user` may give a person a role on People: a master, a full admin of Automation, or a
  publisher of one of the projects of their site who also holds the CMS permission for projects
  (one query, none for the first two and for who lacks the permission). The member's own policies
  decide each save.
  """
  @spec manager?(map()) :: boolean()
  def manager?(user) do
    Roster.owner?(user) or
      (Roster.project_area?(user) and Roster.publisher?(site_id(user), user.id))
  end

  @doc """
  The projects in which `user` may give, change and take away a role, from the `members` of the site
  (`person/2`): `:all` for a master and a full admin of Automation, else those they publish in, and
  none without the CMS permission for projects. No query.
  """
  @spec managed(map(), [map()]) :: :all | [String.t()]
  def managed(user, members) do
    cond do
      Roster.owner?(user) ->
        :all

      Roster.project_area?(user) ->
        for %{role: :publisher, user_id: id, project_id: project_id} <- members,
            id == user.id,
            do: project_id

      true ->
        []
    end
  end

  @doc """
  The names of the projects whose only publisher is the person `user_id`, from the `members` of the
  site: whom a role's or a person's removal warns about. No query.
  """
  @spec last_publisher_in([map()], String.t()) :: [String.t()]
  def last_publisher_in(members, user_id) do
    for {_project_id, [%{user_id: ^user_id} = member]} <-
          members |> Enum.filter(&(&1.role == :publisher)) |> Enum.group_by(& &1.project_id),
        do: member.project || gettext("a project")
  end

  @doc "What taking the last publisher out of `projects` (their names) means, or nil when there is none."
  @spec last_publisher_text([String.t()]) :: String.t() | nil
  def last_publisher_text([]), do: nil

  def last_publisher_text(projects) do
    gettext(
      "They are the only publisher of {$projects}: after this only a full admin of Automation or a master can publish there and manage its people.",
      projects: Localized.list(projects)
    )
  end

  @doc """
  Where a card comes from and who asked: "Publish a post · asked by Lena Fischer". A level card
  names who asked for it from `askers` (their id to their name, as the reader may read it); a
  look's card names what its step's Guard asked for (`look`, `MishkaAutomation.Decisions.Card.look_name/1`).
  """
  @spec card_from(map(), %{String.t() => String.t()}) :: String.t()
  def card_from(%{level?: true} = card, askers) do
    workflow = card.workflow || gettext("A workflow")

    case Map.get(askers, card[:asked_by_id]) do
      nil ->
        gettext("{$workflow} · asks to go up a level", workflow: workflow)

      who ->
        gettext("{$workflow} · go up a level · asked by {$who}", workflow: workflow, who: who)
    end
  end

  def card_from(%{look: look} = card, _askers) when is_binary(look),
    do:
      gettext("{$workflow} · {$look}",
        workflow: card.workflow || gettext("A workflow"),
        look: look
      )

  def card_from(card, _askers) do
    case card.asked_by do
      by when is_binary(by) and by != "" ->
        gettext("{$workflow} · asked by {$who}",
          workflow: card.workflow || gettext("A workflow"),
          who: by
        )

      _none ->
        card.workflow || gettext("A workflow")
    end
  end

  @doc """
  The choices of the project select: "All projects", then each project of the reader's site (of
  every site for a master on All sites, each with its site) that `user` may read, by name: every
  one for a master and who holds all of Automation, else the ones they hold a role in
  (`MishkaAutomation.Project`'s read policy). One query.
  """
  @spec projects(map()) :: [{String.t(), String.t()}]
  def projects(user) do
    site_id = site_id(user)

    query =
      case site_id do
        nil -> MishkaAutomation.Project
        site_id -> Ash.Query.filter(MishkaAutomation.Project, site_id == ^site_id)
      end

    projects =
      query
      |> Ash.Query.select([:id, :name, :slug, :site_id])
      |> Ash.Query.sort(name: :asc, id: :asc)
      |> Ash.read!(action: :read_any, actor: user)

    [
      {gettext("All projects"), "all"}
      | for(project <- projects, do: {project_label(project, site_id), project.id})
    ]
  end

  defp project_label(project, nil) do
    case site_name(project.site_id) do
      nil -> Pickers.project_name(project)
      site -> gettext("{$project} · {$site}", project: Pickers.project_name(project), site: site)
    end
  end

  defp project_label(project, _site_id), do: Pickers.project_name(project)

  ## The table

  @doc """
  The people `args` keeps (`q`, `project`, `kind`, `ids`), at most `limit` from `offset`, each
  shaped for its row (`shape/4`) with their roles, how many cards wait for them (`waiting`,
  counted in the people's own query) and what they spent (`spend/2`). One query and one for their
  permissions (`MishkaAutomation.People.Roster.rows/5`), one for the roles of the people read.
  """
  @spec rows(map(), map(), non_neg_integer(), pos_integer(), DateTime.t()) :: [map()]
  def rows(user, args, offset, limit, now \\ DateTime.utc_now()) do
    site_id = site_id(user)
    people = Roster.rows(site_id, Map.put(args, :reader, user), offset, limit, now)
    members = site_id |> Roster.members(Enum.map(people, & &1.id)) |> seen_by(user)

    Enum.map(people, fn person ->
      person
      |> shape(user, members, now)
      |> Map.put(:spend, spend(person, user))
    end)
  end

  @doc """
  A person of the roster as the pages draw them, for the reader `user`: their name (a master's as
  `MishkaAutomation.People` lets the reader see it, the reader's own as "You" where a page says
  so), their roles (`roles`), role words, whether they may answer cards, are active now, hold all
  of Automation, and when they were last seen. A person counts as having access (`access?`) only
  when they can open Automation (`MishkaAutomation.People.Roster.opens?/1`): a role in a project
  without a permission that opens it is "Has a role, cannot open Automation yet".
  """
  @spec shape(map(), map(), [map()], DateTime.t()) :: map()
  def shape(person, user, members, now \\ DateTime.utc_now()) do
    roles =
      members
      |> Enum.filter(&(&1.user_id == person.id))
      |> Enum.sort_by(&{is_nil(&1.project), -rank(&1.role), &1.project || ""})

    master? = is_nil(person.site_id)

    person
    |> Map.merge(%{
      name: name(person, user),
      me?: user && person.id == user.id,
      master?: master?,
      masked?: masked?(person, user),
      roles: roles,
      approver?: person.approver?,
      access?: not person.removed? and (person.owner? or holds_part?(person)),
      role_text: role_words(person, roles, master?),
      permission: person.owner? && full_key(person.full),
      main_project: main_project(roles),
      live?: active?(person.last_seen, now),
      active_left: active_left(person.last_seen, now),
      seen: seen(person.last_seen, now),
      site: site_name(person.site_id)
    })
  end

  # `members` with the name of a project `user` may not read taken out (`MishkaAutomation.Project`'s
  # read policy): the role stays for what the pages count and decide, `unseen?` keeps it unnamed.
  # One read, none for no members or for who holds all of Automation, who reads every project.
  defp seen_by([], _user), do: []

  defp seen_by(members, user) do
    case Roster.owner?(user) do
      true -> members
      false -> readable_only(members, user)
    end
  end

  defp readable_only(members, user) do
    ids = members |> Enum.map(& &1.project_id) |> Enum.uniq()

    readable =
      MishkaAutomation.Project
      |> Ash.Query.filter(id in ^ids)
      |> Ash.Query.select([:id])
      |> Ash.read!(action: :read_any, actor: user)
      |> MapSet.new(& &1.id)

    Enum.map(members, fn member ->
      case MapSet.member?(readable, member.project_id) do
        true -> member
        false -> Map.merge(member, %{project: nil, unseen?: true})
      end
    end)
  end

  defp rank(role), do: Enum.find_index(Roster.roles(), &(&1 == role)) || 0

  defp holds_part?(%{opens?: opens?}), do: opens?

  @doc "The name of `person` for the reader `user`, as `MishkaAutomation.People` names a master."
  @spec name(map(), map() | nil) :: String.t()
  def name(%{email: _email} = person, user) do
    case masked?(person, user) do
      true -> gettext("A master")
      false -> People.display(person)
    end
  end

  # A master's name is hidden from the reader unless it is their own or they may read masters.
  defp masked?(%{site_id: nil, id: id}, %{id: id}), do: false
  defp masked?(%{site_id: nil}, user), do: not People.may_read_masters?(user)
  defp masked?(_person, _user), do: false

  # A master's words carry what they made, so two masters whose names are hidden still differ.
  defp role_words(%{made: 0}, _roles, true), do: gettext("A master of every site · no workflow")

  defp role_words(%{made: made}, _roles, true),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{A master of every site · 1 workflow}}\n* {{A master of every site · {$count} workflows}}",
        count: made
      )

  defp role_words(%{removed?: true}, _roles, _master?), do: gettext("Removed from Automation")
  defp role_words(%{owner?: true} = person, _roles, _master?), do: full_words(person.full)

  defp role_words(%{opens?: false}, [_ | _], _master?),
    do: gettext("Has a role, cannot open Automation yet")

  defp role_words(_person, [top | rest], _master?) do
    first =
      gettext("{$role} in {$project}",
        role: role_name(top.role),
        project: top.project || gettext("a project")
      )

    case rest do
      [] ->
        first

      rest ->
        gettext(
          ".input {$count :number}\n.match $count\none {{{$first} · 1 more}}\n* {{{$first} · {$count} more}}",
          first: first,
          count: length(rest)
        )
    end
  end

  defp role_words(person, [], _master?) do
    if holds_part?(person),
      do: gettext("Opens Automation, no role in a project"),
      else: gettext("No role in Automation")
  end

  @doc """
  What gives a person all of Automation, in business words (`MishkaAutomation.People.Roster.full/1`):
  "Full access to Automation", "Full admin of the site", "A master of every site". The permission
  that gives it is `full_key/1`, in the hint of the words.
  """
  @spec full_words(term()) :: String.t()
  def full_words(:master), do: gettext("A master of every site")
  def full_words({:cms, _name}), do: gettext("Full admin of the site")
  def full_words(_other), do: gettext("Full access to Automation")

  @doc ~s{The CMS permission that gives a person all of Automation ("admin:dashboard:automation:*"), nil for a master.}
  @spec full_key(term()) :: String.t() | nil
  def full_key({:cms, name}), do: name
  def full_key({:automation, names}), do: Enum.join(names, ", ")
  def full_key(_other), do: nil

  defp main_project([%{project: project} | _rest]), do: project
  defp main_project([]), do: nil

  @doc "Whether `at` is within the last five minutes of `now`: the person is active now."
  @spec active?(DateTime.t() | nil, DateTime.t()) :: boolean()
  def active?(nil, _now), do: false
  def active?(at, now), do: DateTime.diff(now, at) < @active_seconds

  @doc "How many seconds of the five minutes `active?/2` counts are left; 0 for a person who is not active."
  @spec active_left(DateTime.t() | nil, DateTime.t()) :: non_neg_integer()
  def active_left(nil, _now), do: 0
  def active_left(at, now), do: max(@active_seconds - DateTime.diff(now, at), 0)

  @doc ~s(When the person was last seen: "active now", "12 min. ago", "yesterday", "on Nov 9", "not yet".)
  @spec seen(DateTime.t() | nil, DateTime.t()) :: String.t()
  def seen(nil, _now), do: gettext("not yet")

  def seen(at, now),
    do: if(active?(at, now), do: gettext("active now"), else: WorkflowParts.ago(at, now))

  @doc "The name of the site `site_id`, nil when it has none or is not known."
  @spec site_name(String.t() | nil) :: String.t() | nil
  def site_name(nil), do: nil

  def site_name(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: name}} -> name
      _missing -> nil
    end
  end

  @doc ~s(A wait in words: "45 s", "6 min", "2 h", "—" for none.)
  @spec duration(integer() | nil) :: String.t()
  def duration(nil), do: "—"
  def duration(seconds), do: DecisionParts.waited(seconds)

  @areas ~w(
    admin:dashboard:automation:workflow
    admin:dashboard:automation:run
    admin:dashboard:automation:decision
    admin:dashboard:automation:template
    admin:dashboard:automation:library
    admin:dashboard:automation:project
    admin:dashboard:automation:settings
  )

  @doc """
  "On top of the roles": what `person` may do beside their roles, from the CMS permissions the
  policies read, the projects whose cards reach them and how far they may raise the workflows of a
  project (`raise_to`, "Raises Content up to level 3"). For a master or a holder of all of
  Automation each chip is asked of the rule that decides it: every part of Automation, raising
  levels (`MishkaAutomation.Workflow.Trust.raiser?/1`), answering every card
  (`MishkaAutomation.Resources.Preparations.MayAnswer.reads_all?/1`).
  """
  @spec extras(map()) :: [String.t()]
  def extras(%{removed?: true}), do: []

  def extras(%{owner?: true, user: user}) do
    [
      {true, gettext("Every part of Automation")},
      {Trust.raiser?(user), gettext("Raises levels")},
      {MayAnswer.reads_all?(user), gettext("Answers every card")}
    ]
    |> Enum.filter(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  def extras(person) do
    held =
      for name <- @areas,
          AccessPermissions.match?(person.user, %{}, permissions: [name]),
          do: area_words(name)

    answering =
      case Enum.count(person.roles, &Roster.answers?/1) do
        0 ->
          []

        n ->
          [
            gettext(
              ".input {$count :number}\n.match $count\none {{Answers the cards of 1 project}}\n* {{Answers the cards of {$count} projects}}",
              count: n
            )
          ]
      end

    raising =
      for %{raise_to: to} = role <- person.roles,
          is_integer(to) and not Map.get(role, :unseen?, false),
          do:
            gettext("Raises {$project} up to level {$n}",
              project: role.project || gettext("a project"),
              n: to
            )

    held ++ answering ++ raising
  end

  defp area_words("admin:dashboard:automation:workflow"), do: gettext("Opens and runs workflows")
  defp area_words("admin:dashboard:automation:run"), do: gettext("Reads every run")
  defp area_words("admin:dashboard:automation:decision"), do: gettext("Opens the decisions")
  defp area_words("admin:dashboard:automation:template"), do: gettext("Uses the templates")
  defp area_words("admin:dashboard:automation:library"), do: gettext("Opens the Library")

  defp area_words("admin:dashboard:automation:project"),
    do: gettext("Manages projects and their people")

  defp area_words("admin:dashboard:automation:settings"), do: gettext("Changes the settings")

  ## One person

  @doc """
  The person `id` as `user` reads them, with the roles of their site (`%{person:, members:,
  site_id:, waiting:, only_read:}`), or nil when `user` may not read them (not a person of the reader's site).
  `waiting` is how many cards wait for them that they can answer or end, counted in the read of the
  person by the rule their "Has to answer" lists with (`waiting/5`), so the two never disagree, and
  `only_read` how many they can only read. With `kept?` a user of
  the reader's site with no part in Automation is read too (`MishkaAutomation.People.Roster.one/4`).
  """
  @spec person(map(), String.t(), DateTime.t(), boolean()) :: map() | nil
  def person(user, id, now \\ DateTime.utc_now(), kept? \\ false) do
    case Roster.one(site_id(user), id, now, kept?) do
      nil ->
        nil

      found ->
        site = found.site_id || site_id(user)
        members = site |> Roster.members() |> seen_by(user)
        person = shape(found, user, members, now)

        %{
          person: person,
          members: members,
          site_id: site,
          waiting: found.waiting,
          only_read: found.only_read,
          bots: bots_of(person, user),
          machines: Machines.owned(person.id, site, user)
        }
    end
  end

  # The cards that wait for `person`, as `reader` may read each.
  defp deck(person, site_id, reader),
    do:
      Wait
      |> Veiled.for_reader(reader)
      |> Ash.Query.for_read(:deck_waiting, %{},
        actor: person.user,
        authorize?: false,
        tenant: site_id
      )

  @doc """
  One page of the cards that wait for `person`, as the deck of Decisions lists them for them
  (`MishkaAutomation.Wait`'s `:deck_waiting` read as the person), but only those they can answer or
  end, as the number beside their name counts them
  (`MishkaAutomation.Decisions.Audience.acts_on/1`), in its order, each with
  what its row shows, who asked a level card named as `reader` may read them:
  `%{cards: [...], more?: boolean()}`.
  """
  @spec waiting(map(), String.t() | nil, non_neg_integer(), map(), DateTime.t()) ::
          %{cards: [map()], more?: boolean()}
  def waiting(person, site_id, offset, reader, now \\ DateTime.utc_now()) do
    %{person_id: id, person_site_id: own_site} = Audience.args(person.user)
    acts_on = id |> Audience.person(own_site) |> Audience.acts_on()

    person
    |> deck(site_id, reader)
    |> Ash.Query.filter(^Audience.open_cards() and ^acts_on)
    |> Ash.Query.calculate(
      :workflow_name,
      :string,
      Ash.Expr.expr(if is_nil(run_id), do: workflow.name, else: run.workflow.name)
    )
    |> Ash.read(page: [limit: @per, offset: offset], authorize?: false)
    |> case do
      {:ok, %{results: cards, more?: more?}} ->
        shaped = Enum.map(cards, &card_source/1)
        people = people_of(cards, shaped, reader)
        askers = Map.new(people, fn {id, %{name: name}} -> {id, name} end)

        rows =
          Enum.zip_with(cards, shaped, fn card, source ->
            card |> Asker.named(people) |> card_row(source, askers, now)
          end)

        %{cards: rows, more?: more?}

      _error ->
        %{cards: [], more?: false}
    end
  end

  # Who asked each level card and whom each agent's card acts as, named as
  # `MishkaAutomation.People.by_id/2` names them for the reader (a master as "A master" to a site's
  # people): one query, none when no such card shows.
  defp people_of(cards, shaped, user) do
    asked = Enum.map(shaped, &(&1.level? && &1[:asked_by_id]))

    (asked ++ Enum.map(cards, &Asker.acts_as/1))
    |> Enum.filter(&is_binary/1)
    |> People.by_id(user)
  end

  defp card_source(card) do
    decision = card.decision || %{}

    %{
      level?: card.purpose == :level,
      look: Card.look_name(decision),
      workflow: card.calculations[:workflow_name],
      asked_by: decision["asked_by"],
      asked_by_id: decision["asked_by_id"]
    }
  end

  defp card_row(card, source, askers, now) do
    %{
      id: card.id,
      title: card.title || gettext("A decision"),
      from: Asker.text(card) || card_from(source, askers),
      left: card.until && DecisionParts.left(card.until, now),
      until: card.until,
      hot?: DecisionParts.hot?(card, now)
    }
  end

  @doc """
  One page of the workflows `person` owns, as `user` may read them, the newest change first, each
  with its level, state, what it does now and its runs, and how many of them `user` may read
  (`count`, the Made by them tab's number): `%{workflows: [...], more?: boolean(), count:}`.
  """
  @spec made(map(), map(), non_neg_integer(), DateTime.t()) ::
          %{workflows: [map()], more?: boolean(), count: non_neg_integer() | nil}
  def made(user, person, offset, now \\ DateTime.utc_now()) do
    opts = [actor: user, tenant: user.site_id]
    action = MishkaAutomation.Run.List.read(user, :lanes)
    id = person.id

    Workflow
    |> Ash.Query.for_read(action, %{}, opts)
    |> Ash.Query.filter(owner_id == ^id)
    |> Ash.Query.unset([:load, :sort])
    |> Ash.Query.load([
      :shown_state,
      :trigger,
      :start_count,
      :live_run_count,
      :runs_today,
      project: [:name],
      latest_run: [:current_step_name]
    ])
    |> Ash.Query.sort(updated_at: :desc, id: :desc)
    |> Ash.read(opts ++ [page: [limit: @per, offset: offset, count: offset == 0]])
    |> case do
      {:ok, %{results: workflows, more?: more?} = page} ->
        %{
          workflows: Enum.map(workflows, &made_row(&1, user, now)),
          more?: more?,
          count: page.count
        }

      _error ->
        %{workflows: [], more?: false, count: nil}
    end
  end

  defp made_row(workflow, user, now) do
    %{
      id: workflow.id,
      name: workflow.name,
      sub:
        gettext("{$project} · {$starts}",
          project: (workflow.project && workflow.project.name) || gettext("No project"),
          starts: WorkflowParts.starts(workflow)
        ),
      level: workflow.level,
      state: workflow.shown_state,
      now: WorkflowParts.latest_line(workflow, user, now),
      runs: workflow.live_run_count || 0
    }
  end

  @doc """
  The usual time `person` took to answer a card over the last 30 days (the median of how long
  each waited, Postgres' `percentile_cont(0.5)`), in whole seconds; nil when they answered none.
  One query, answered in one row however many cards they answered.
  """
  @spec answer_time(map(), String.t() | nil, DateTime.t()) :: non_neg_integer() | nil
  def answer_time(person, site_id, now \\ DateTime.utc_now()) do
    since = DateTime.add(now, -30, :day)
    id = person.id
    opts = [authorize?: false, tenant: site_id]

    median = [
      {:usual, :custom,
       field: :waited_seconds, type: :float, implementation: {Median, field: :waited_seconds}}
    ]

    Wait
    |> Ash.Query.for_read(:cards, %{}, opts)
    |> Ash.Query.filter(
      answered_by_id == ^id and answered_at >= ^since and not is_nil(waited_seconds)
    )
    |> Ash.aggregate!(median, opts)
    |> seconds()
  end

  ## Spend

  @doc """
  What `person` spent this month against their month budget, for the reader `user`, as People's
  Spend column and one person's Spend tile draw it: `%{spent:, unpriced_calls:, cap:, pct:,
  warn?:}` from the people's read (`spent` and `cap` in dollars, `cap` nil when no budget is set, `pct` the share of
  the cap, `warn?` from three quarters on, as the design colours the bar). nil for a reader who
  may not read usage (`MishkaAutomation.Spend.Page.reads?/1`). No query.
  """
  @spec spend(map(), map()) :: map() | nil
  def spend(person, user) do
    case SpendPage.reads?(user) do
      true ->
        spent = Map.get(person, :spent) || Decimal.new(0)
        cap = Map.get(person, :cap)
        pct = SpendPage.pct(spent, cap)

        %{
          spent: spent,
          unpriced_calls: Map.get(person, :unpriced_calls) || 0,
          cap: cap,
          pct: pct,
          warn?: pct >= 75
        }

      false ->
        nil
    end
  end

  @doc ~s(The Spend cell of the table: "$12.40 of $40", "$12.40 · no limit set", or a dash.)
  @spec spend_text(map() | nil) :: String.t()
  def spend_text(nil), do: "—"

  def spend_text(%{cap: nil} = spend),
    do: gettext("{$spent} · no limit set", spent: spent_text(spend))

  def spend_text(%{cap: cap} = spend),
    do: Words.of(spend.spent, spend.unpriced_calls, SpendPage.money(cap, 0))

  @doc "What a person spent, as their Spend tile writes it (`MishkaAutomation.Spend.Words`)."
  @spec spent_text(map()) :: String.t()
  def spent_text(%{spent: spent, unpriced_calls: unpriced}), do: Words.cost(spent, unpriced)

  @doc ~s(The note under a person's spend: "of $40", or "no limit set".)
  @spec cap_text(map() | nil) :: String.t()
  def cap_text(%{cap: %Decimal{} = cap}), do: gettext("of {$cap}", cap: SpendPage.money(cap))
  def cap_text(_spend), do: gettext("no limit set")

  @doc """
  The days of "Usage this month" of `person`: what they spent on each of the last 14 days on
  `site_id` (nil: every site, for a master on All sites), as `user` reads it; nil for a reader who
  may not read usage. One query (`MishkaAutomation.Spend.Page.days/4`).
  """
  @spec usage_days(map(), String.t() | nil, map()) :: map() | nil
  def usage_days(person, site_id, user) do
    case SpendPage.reads?(user) do
      true -> SpendPage.days(site_id, person.id, user)
      false -> nil
    end
  end

  @doc """
  "Usage this month" of one person for the reader `user`: their spend (`spend/2`), the sentence of
  what happens at their limit, the three tiles (runs started, steps on their own agent, cards
  answered) and the bars of the last 14 days (`days`, from `usage_days/3`; flat until it is read),
  each a height in pixels, and the date of the first bar. nil for a reader who may not read
  usage.
  """
  @spec usage(map(), map() | nil, map()) :: map() | nil
  def usage(person, days, user) do
    case spend(person, user) do
      nil -> nil
      spend -> usage_of(person, days, spend)
    end
  end

  defp usage_of(person, days, spend) do
    %{
      spend: spend,
      limit: limit_text(spend),
      tiles: [
        %{value: Localized.number(Map.get(person, :runs, 0)), label: gettext("runs started")},
        %{
          value: Localized.number(Map.get(person, :own_steps, 0)),
          label: gettext("steps on their own agent")
        },
        %{
          value: Localized.number(Map.get(person, :answered, 0)),
          label: gettext("cards answered")
        }
      ],
      days: bars(days),
      first: first_day(days)
    }
  end

  defp limit_text(%{cap: nil}),
    do: gettext("No limit is set for them. The site budget still covers their runs.")

  defp limit_text(_spend),
    do: gettext("When it is reached: their runs wait and the owner is asked.")

  @bar 50

  defp bars(%{costs: costs}) do
    top = Enum.max(costs, Decimal, fn -> Decimal.new(0) end)

    Enum.map(costs, fn cost ->
      case Decimal.compare(top, 0) do
        :gt ->
          cost
          |> Decimal.mult(@bar)
          |> Decimal.div(top)
          |> Decimal.round(0)
          |> Decimal.to_integer()
          |> max(2)

        _none ->
          2
      end
    end)
  end

  defp bars(nil), do: List.duplicate(2, 14)

  defp first_day(%{first: first}), do: Localized.date(first, :MMMd)
  defp first_day(nil), do: gettext("14 days ago")

  defp seconds(%{usual: nil}), do: nil
  defp seconds(%{usual: usual}), do: round(usual)

  defp read(nil, action), do: [action: action, authorize?: false, tenant: nil]
  defp read(site_id, _action), do: [authorize?: false, tenant: site_id]

  defp workflow_name(nil) do
    MishkaAutomation.Workflow
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.select([:id, :name])
  end

  defp workflow_name(_site_id), do: [:name]

  ## Activity

  @kinds ~w(all card change run)

  @doc "The kinds the Activity tab keeps: all, cards answered, changes, runs."
  @spec kinds() :: [String.t()]
  def kinds, do: @kinds

  @doc """
  What `person` did in Automation on `site_id` in the last 30 days (the window
  `activity_counts/3` counts), the newest first, kept by `kind` (`"all"`, `"card"`, `"change"`,
  `"run"`): `limit` entries from `offset`, `%{entries: [...], more?:}`, each with a readable
  reference to its record (`ref`: "Run #1417", "Version 3", "Card: …"). Each
  source is read for its newest `offset + limit + 1` entries and they are merged, so a page costs
  one read of each source the kind takes: cards answered (`card`, as `reader` may read each), levels changed and versions
  published (`change`), runs started (`run`).
  """
  @spec activity(map(), String.t() | nil, String.t(), non_neg_integer(), map(), DateTime.t()) ::
          %{entries: [map()], more?: boolean()}
  def activity(person, site_id, kind, offset, reader, now \\ DateTime.utc_now()) do
    take = offset + @per + 1
    since = since(now)

    entries =
      kind
      |> sources()
      |> Enum.flat_map(fn
        :card -> answered(person.id, site_id, take, reader, {since, now})
        kind -> source(kind, person.id, site_id, take, {since, now})
      end)
      |> Enum.sort_by(& &1.at, {:desc, DateTime})

    %{
      entries: entries |> Enum.drop(offset) |> Enum.take(@per),
      more?: length(entries) > offset + @per
    }
  end

  defp sources("card"), do: [:card]
  defp sources("change"), do: [:level, :version]
  defp sources("run"), do: [:run]
  defp sources(_all), do: [:card, :level, :version, :run]

  # The window of the Activity tab: its entries and its counts (`activity_counts/3`) both read
  # the last 30 days.
  defp since(now), do: DateTime.add(now, -30, :day)

  defp answered(id, site_id, take, reader, {since, now}) do
    Wait
    |> Veiled.for_reader(reader)
    |> Ash.Query.filter(answered_by_id == ^id and answered_at >= ^since)
    |> Ash.Query.select([:id, :title, :answer_kind, :answered_at, :waited_seconds, :purpose])
    |> Ash.Query.sort(answered_at: :desc, id: :desc)
    |> Ash.Query.limit(take)
    |> Ash.read!(read(site_id, :cards))
    |> Enum.map(fn card ->
      %{
        id: "card-" <> card.id,
        kind: "card",
        tone: answer_tone(card.answer_kind),
        text: gettext("Answered \"{$title}\"", title: card.title || gettext("a decision")),
        ref: gettext("Card: {$title}", title: card.title || gettext("a decision")),
        note: answer_note(card),
        at: card.answered_at,
        when: when_text(card.answered_at, now),
        link: {:card, card.id}
      }
    end)
  end

  defp source(:level, id, site_id, take, {since, now}) do
    LevelChange
    |> Ash.Query.filter(by_id == ^id and kind != :created and inserted_at >= ^since)
    |> Ash.Query.load(workflow: workflow_name(site_id))
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.limit(take)
    |> Ash.read!(read(site_id, :master_ledger))
    |> Enum.map(fn entry ->
      name = (entry.workflow && entry.workflow.name) || gettext("A workflow")

      %{
        id: "level-" <> entry.id,
        kind: "change",
        tone: level_tone(entry.kind),
        text: level_text(entry, name),
        ref: level_ref(entry, name),
        note: entry.reason,
        at: entry.inserted_at,
        when: when_text(entry.inserted_at, now),
        link: {:workflow, entry.workflow_id}
      }
    end)
  end

  defp source(:version, id, site_id, take, {since, now}) do
    Version
    |> Ash.Query.filter(published_by_id == ^id and published_at >= ^since)
    |> Ash.Query.select([:id, :number, :workflow_id, :published_at, :note])
    |> Ash.Query.load(workflow: workflow_name(site_id))
    |> Ash.Query.sort(published_at: :desc, id: :desc)
    |> Ash.Query.limit(take)
    |> Ash.read!(read(site_id, :read_any))
    |> Enum.map(fn version ->
      %{
        id: "version-" <> version.id,
        kind: "change",
        tone: :info,
        text:
          gettext("Published v{$n} of \"{$name}\"",
            n: version.number,
            name: (version.workflow && version.workflow.name) || gettext("a workflow")
          ),
        ref: gettext("Version {$n}", n: version.number),
        note: version.note,
        at: version.published_at,
        when: when_text(version.published_at, now),
        link: {:workflow, version.workflow_id}
      }
    end)
  end

  defp source(:run, id, site_id, take, {since, now}) do
    Run
    |> Ash.Query.filter(started_by_id == ^id and inserted_at >= ^since)
    |> Ash.Query.select([:id, :number, :workflow_id, :inserted_at, :state, :warned, :sandbox])
    |> Ash.Query.load(workflow: workflow_name(site_id))
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.limit(take)
    |> Ash.read!(read(site_id, :read_any))
    |> Enum.map(fn run ->
      %{
        id: "run-" <> run.id,
        kind: "run",
        tone: run_tone(run),
        text:
          gettext("Started run \#{$n} of \"{$name}\"",
            n: run.number,
            name: (run.workflow && run.workflow.name) || gettext("a workflow")
          ),
        ref: gettext("Run \#{$n}", n: run.number),
        note: run.sandbox && gettext("In the sandbox"),
        at: run.inserted_at,
        when: when_text(run.inserted_at, now),
        link: {:run, run.id}
      }
    end)
  end

  defp answer_tone(:approved), do: :ok
  defp answer_tone(:rejected), do: :bad
  defp answer_tone(:changes), do: :warn
  defp answer_tone(_answered), do: :info

  defp answer_note(card) do
    words =
      case card.answer_kind do
        :approved -> gettext("Approved")
        :rejected -> gettext("Rejected")
        :changes -> gettext("Sent back for changes")
        _answered -> gettext("Answered")
      end

    case card.waited_seconds do
      nil -> words
      seconds -> gettext("{$words} after {$time}", words: words, time: duration(seconds))
    end
  end

  defp level_ref(%{evidence: %{"site_rule" => _values}}, _name), do: gettext("The site's rule")
  defp level_ref(_entry, name), do: gettext("Level of \"{$name}\"", name: name)

  defp level_tone(:raised), do: :ok
  defp level_tone(:dropped), do: :bad
  defp level_tone(_other), do: :mute

  defp level_text(%{kind: :raised, from: from, level: level}, name),
    do: gettext("Raised \"{$name}\" from {$from} to {$to}", name: name, from: from, to: level)

  defp level_text(%{kind: :dropped, from: from, level: level}, name),
    do: gettext("Lowered \"{$name}\" from {$from} to {$to}", name: name, from: from, to: level)

  defp level_text(%{kind: :refused, level: level}, name),
    do: gettext("Refused to raise \"{$name}\" to {$n}", name: name, n: level)

  defp level_text(%{kind: :rule, evidence: %{"site_rule" => _values}}, _name),
    do: gettext("Changed the site's rule for levels")

  defp level_text(%{kind: :rule, evidence: %{"rule" => %{"to" => nil}}}, name),
    do: gettext("Set \"{$name}\" back to the site's rule", name: name)

  defp level_text(%{kind: :rule}, name),
    do: gettext("Gave \"{$name}\" its own rule", name: name)

  defp level_text(_undone, name), do: gettext("Took back an answer on \"{$name}\"", name: name)

  defp run_tone(%{state: :failed}), do: :bad
  defp run_tone(%{state: state}) when state in [:running, :queued, :held], do: :info
  defp run_tone(%{state: :waiting}), do: :warn
  defp run_tone(%{state: :succeeded, warned: true}), do: :warn
  defp run_tone(%{state: :succeeded}), do: :ok
  defp run_tone(_other), do: :mute

  defp when_text(at, now) do
    case at |> SiteClock.local() |> DateTime.to_date() == SiteClock.page_today(now) do
      true -> SiteClock.text(at, "%H:%M")
      false -> WorkflowParts.ago(at, now)
    end
  end

  @doc """
  The counts of the Activity tab's kinds over the last 30 days for `person`: `%{"all" => n,
  "card" => n, "change" => n, "run" => n}`. One aggregate read of each source.
  """
  @spec activity_counts(map(), String.t() | nil, DateTime.t()) :: %{
          String.t() => non_neg_integer()
        }
  def activity_counts(person, site_id, now \\ DateTime.utc_now()) do
    since = since(now)
    id = person.id

    card =
      count(
        Wait,
        Ash.Query.filter(Wait, answered_by_id == ^id and answered_at >= ^since),
        site_id,
        :cards
      )

    level =
      count(
        LevelChange,
        Ash.Query.filter(
          LevelChange,
          by_id == ^id and kind != :created and inserted_at >= ^since
        ),
        site_id,
        :master_ledger
      )

    version =
      count(
        Version,
        Ash.Query.filter(Version, published_by_id == ^id and published_at >= ^since),
        site_id,
        :read_any
      )

    run =
      count(
        Run,
        Ash.Query.filter(Run, started_by_id == ^id and inserted_at >= ^since),
        site_id,
        :read_any
      )

    %{
      "all" => card + level + version + run,
      "card" => card,
      "change" => level + version,
      "run" => run
    }
  end

  defp count(_resource, query, site_id, action), do: Ash.count!(query, read(site_id, action))
end
