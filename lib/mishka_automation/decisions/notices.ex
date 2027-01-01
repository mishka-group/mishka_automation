# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.Notices do
  @moduledoc """
  What the people who may answer a card are told, through the core's notifications
  (`MishkaCmsCore.Notify`, the bell):

    * `automation:card:given` to the person a card was given to;
    * `automation:card:new` when a card is made, to the people it names (`user:`), the holders of
      the permission it names (`permission:`) and the members of the run's project its `role:`
      names reach, as the card's own rule finds them
      (`MishkaAutomation.Decisions.Audience.named_role/2`, one query);
    * `automation:card:reminder` to the same people, and the person it was given to, when it waited
      too long, see below.

  The words of an MCP hub card are those of a record, so the person it acts as and the one it was
  given to, who may open it, read its title and who asks (`MishkaAutomation.Hub.Asked.who/1`), since the
  title names the agent by its own word; whoever only a permission reaches reads the title for
  anyone, which names no agent (`MishkaAutomation.Hub.Asked.title_for_anyone/1`), in the bell and by
  email.

  Each waits for the person it tells, so each is a `:warn` notice, amber in the bell. One about a
  card marked Urgent begins with that word, in the bell and in the email's subject.

  Each is a switch on the CMS's Settings page, for the site and for each person
  (`MishkaAutomation.Hooks.NoticeSettings`). Each links to the card on the Decisions page. The audience is read with no actor: who may
  answer is the card's own rule, not the reader's.

  ## Reminders

  A person gets at most one reminder of a site in the time it waits before it reminds, however many
  cards wait (`reminder/3`, ADR 0097). Who was told since is left out: by a notification, or by
  one the core's fan-out has yet to write. Reminders of one site that have somebody left to tell
  ring one after the other, each holding a Postgres advisory lock while it reads who was told and
  hands the bell over, until the card's change commits; the emails go after that.

  Somebody more than one open card waits for reads how many ("12 decisions wait for you") with the title of
  the oldest they may read whole, and it opens the deck; the others read of the card, which it opens. One read finds
  this for all the people of a reminder.

  A person has one unread reminder of a site: the next takes its place, and after any change of a
  card `settle_reminders/1` says the new number in it, or takes it back once no card waits for them.
  A reminder that was read stays as it was.

  The unread notices of a new card and of a card given to somebody are of that card
  (`replace_key`, its id): `take_back/1` takes them away once it waits for nobody any more.

  ## By email

  When the site sends cards by email too ("Send cards to", `automation.cards.channels`,
  `MishkaAutomation.Decisions.Settings`), each of these people also gets one email through the
  core's mail (`MishkaCmsCore.Mail`, the site's own provider and sender), about the card
  (`about: {MishkaAutomation.Wait, id}`) and with the purpose of its type
  (`automation_card_new`, `automation_card_reminder`, `automation_card_given`). The people are
  resolved as the bell's are (`MishkaCmsCore.Notify.Delivery.stream/2`), and the same switches
  hold: a type the site turned off, or a person turned off for themselves, sends no email. A
  reminder's email goes to the people its bell notice goes to, and to nobody else.

  ## In their own chat

  While "Chat" is among them, as it is unless a site changes it, each of these people who linked a chat account
  gets the card itself in their own chat with the bot (`MishkaAutomation.Channels.Cards.to_people/2`), which hears of
  it on `"automation:decision:changed"` after the commit, so a chat that fails keeps no run from going on. A person needs
  no email address for it.

  ## Telemetry

    * `[:mishka_cms, :automation_card, :emailed]` when a card's emails were handed to the mail
      (sent, or kept as not sent on the site's Email tab when it has no provider), with
      `:site_id`, `:wait_id`, `:type`; measurement `:count` (the people emailed).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ecto.Query, only: [from: 2]

  require Ash.Expr
  require Ash.Query
  require Logger

  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Decisions.Settings
  alias MishkaAutomation.Helpers.Email
  alias MishkaAutomation.Hub.Asked
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Knowledge.OwnCall
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaAutomation.Wait
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.{Localized, Mail, Notify}
  alias MishkaCmsCore.Notify.{Delivery, Notification}
  alias MishkaCmsCore.Notify.Workers.FanoutWorker
  alias MishkaCmsCore.Runtime.States.SiteState

  @source "mishka_automation"
  @emailed [:mishka_cms, :automation_card, :emailed]
  @new "automation:card:new"
  @given "automation:card:given"
  @reminder "automation:card:reminder"
  # The one unread reminder a person has of a site.
  @reminder_key "decisions"
  @deck "/admin/dashboard/automation/decisions"

  @typedoc "The words of a notice, where it leads and what its email's button says."
  @type said :: %{title: String.t(), body: String.t(), link: String.t(), open: String.t()}

  @doc "The telemetry event of a card's emails, see the moduledoc."
  @spec emailed_event() :: [atom()]
  def emailed_event, do: @emailed

  @doc "The address of the card `wait` on the Decisions page."
  @spec card_path(map()) :: String.t()
  def card_path(%{id: id}), do: @deck <> "?card=" <> id

  @doc "Tells the person `wait` was given to."
  @spec given(map(), map() | nil) :: :ok
  def given(%{given_to_id: nil}, _giver), do: :ok

  def given(wait, giver) do
    title =
      if urgent?(wait),
        do: gettext_noop("Urgent: a card was given to you"),
        else: gettext_noop("A card was given to you")

    deliver(
      wait,
      @given,
      of_card(
        wait,
        title,
        title_for(wait, {:users, [wait.given_to_id]})
      ),
      [users: [wait.given_to_id]],
      giver
    )
  end

  @doc "Tells the people who may answer `wait` that it waits for them."
  @spec new_card(map()) :: :ok
  def new_card(wait) do
    title =
      if urgent?(wait),
        do: gettext_noop("Urgent: a decision waits for you"),
        else: gettext_noop("A decision waits for you")

    audience = card_audience(wait)
    named = Keyword.get(audience, :users, [])

    audience
    |> Enum.group_by(&title_for(wait, &1))
    |> Enum.each(fn {body, part} ->
      # Whom the card names reads its words for them, never those for whoever a permission reaches too.
      except = if Keyword.has_key?(part, :users), do: [], else: named
      deliver(wait, @new, of_card(wait, title, body), part, nil, except)
    end)
  end

  @doc """
  Reminds the people who may answer `wait` that it still waits, but who a card of the site reminded
  in the `minutes` before `now`. Called in the transaction of the card's change; answers what was
  said to whom, for `email_reminder/2` once it committed.
  """
  @spec reminder(map(), pos_integer(), DateTime.t()) :: [{said(), [struct()]}]
  def reminder(%{site_id: site_id} = wait, minutes, now) do
    since = DateTime.add(now, -minutes, :minute)
    people = recipients(wait, @reminder, card_audience(wait))

    people
    |> but(told_since(people, site_id, since))
    |> said(wait)
    |> ring(wait, since)
  end

  @doc "Emails a reminder (`reminder/3`) to the people it rang for, when the site sends cards by email."
  @spec email_reminder(map(), [{said(), [struct()]}]) :: :ok
  def email_reminder(wait, rung) do
    if email?(wait),
      do: Enum.each(rung, fn {said, people} -> email(wait, @reminder, said, people) end),
      else: :ok
  end

  # The bells of one site's reminders ring one after the other: who was told is read again with
  # the lock held, so of two cards due together the second sees whom the first told.
  defp ring([], _wait, _since), do: []

  defp ring(groups, %{site_id: site_id} = wait, since) do
    :ok = one_at_a_time(site_id)
    told = groups |> Enum.flat_map(&elem(&1, 1)) |> told_since(site_id, since)

    for {said, people} <- groups, [_ | _] = people <- [but(people, told)] do
      audience = [users: Enum.map(people, & &1.id), replace_key: @reminder_key]
      bell(wait, @reminder, said, audience, nil)
      {said, people}
    end
  end

  defp one_at_a_time(site_id) do
    AshPostgres.DataLayer.Info.repo(Wait, :mutate).query!(
      "SELECT pg_advisory_xact_lock(hashtext($1))",
      ["mishka_automation_card_reminder:" <> site_id]
    )

    :ok
  end

  defp but(people, told), do: Enum.reject(people, &(&1.id in told))

  # Which of `people` a card of the site reminded since. The fan-outs are read first: one that ends
  # between the two reads has written its notifications.
  defp told_since([], _site_id, _since), do: MapSet.new()

  defp told_since(people, site_id, since) do
    ids = Enum.map(people, & &1.id)
    on_the_way = on_the_way(site_id)

    Notification
    |> Ash.Query.filter(user_id in ^ids and type == ^@reminder and inserted_at > ^since)
    |> Ash.Query.select([:user_id])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> MapSet.new(& &1.user_id)
    |> MapSet.union(on_the_way)
  end

  # Who the core's fan-out has yet to tell of a reminder of the site.
  defp on_the_way(site_id) do
    jobs =
      from(j in Oban.Job,
        where:
          j.worker == ^inspect(FanoutWorker) and
            j.state in ["available", "scheduled", "executing", "retryable"] and
            fragment("? ->> 'site_id'", j.args) == ^site_id and
            fragment("? -> 'attrs' ->> 'type'", j.args) == ^@reminder,
        select: fragment("? -> 'audience' -> 'ids'", j.args)
      )

    Oban.config() |> Oban.Repo.all(jobs) |> List.flatten() |> MapSet.new()
  end

  @doc """
  The people who are told that `what` happened to `wait` (`:asked`, `:given` or `:reminded`), while the site and
  they themselves keep that notice on. Of a reminder these are the ones it rang for (`reminder/3`), so somebody
  with many cards is reminded once in a chat too.
  """
  @spec people(map(), :asked | :given | :reminded) :: [map()]
  def people(%{given_to_id: id} = wait, :given),
    do: recipients(wait, "automation:card:given", users: [id])

  def people(wait, :asked), do: recipients(wait, "automation:card:new", card_audience(wait))

  def people(wait, :reminded),
    do: wait |> Ash.Resource.get_metadata(:rung) |> List.wrap() |> Enum.flat_map(&elem(&1, 1))

  # What each of `people` reads: of the card, or that more than one waits.
  defp said([], _wait), do: []

  defp said(people, wait) do
    oldest = oldest_of_more(people, wait)

    people
    |> Enum.group_by(fn %{id: id} ->
      own = title_for(wait, {:users, [id]})

      case oldest do
        %{^id => cards} -> {:more, cards.waiting, whole(cards) || own}
        _only_this -> {:one, own}
      end
    end)
    |> Enum.map(fn
      {{:one, title}, people} -> {of_the_one(wait, title), people}
      {{:more, waiting, title}, people} -> {of_many(waiting, title), people}
    end)
  end

  defp of_the_one(card, title) do
    still =
      if urgent?(card),
        do: gettext_noop("Urgent: a decision still waits for you"),
        else: gettext_noop("A decision still waits for you")

    of_card(card, still, title)
  end

  defp urgent?(%{decision: %{"urgent" => true}}), do: true
  defp urgent?(_card), do: false

  defp of_many(waiting, title) do
    %{
      title:
        Localized.unmark(
          gettext(
            ".input {$count :number}\n.match $count\none {{A decision still waits for you}}\n* {{{$count} decisions wait for you}}",
            count: waiting
          )
        ),
      body: title && gettext("{$title} and others", title: title),
      link: @deck,
      open: gettext_noop("Open Decisions")
    }
  end

  @doc """
  Takes back the unread notices of `wait`, a card that is no longer open: that it was made, and
  that it was given to somebody. One that was read stays.
  """
  @spec take_back(map()) :: :ok
  def take_back(%{id: id, site_id: site_id}) do
    for type <- [@new, @given] do
      case Notify.withdraw(type: type, replace_key: id, site_id: site_id) do
        :ok ->
          :ok

        {:error, reason} ->
          Logger.warning("The notices of a card could not be taken back: #{Raised.kinds(reason)}")
      end
    end

    :ok
  end

  @doc """
  Makes the unread reminders of `site_id` true again after a card changed: a person some cards
  still wait for reads the new number, or of the one that is left, and one nothing waits for has
  the reminder taken back. One read when nobody has one, and no email.
  """
  @spec settle_reminders(String.t()) :: :ok
  def settle_reminders(site_id), do: site_id |> unread_reminders() |> settle(site_id)

  defp settle([], _site_id), do: :ok

  # In the turn of the site's reminders, so of two cards answered at once the later count stands.
  defp settle([_ | _], site_id) do
    Ash.transact([Wait, Notification], fn ->
      :ok = one_at_a_time(site_id)
      rows = unread_reminders(site_id)
      cards = rows |> Enum.map(& &1.user_id) |> cards_of(site_id)

      rows
      |> Enum.group_by(&still(cards[&1.user_id]))
      |> Enum.find_value(:ok, fn {said, rows} -> refused(say(said, rows, site_id)) end)
    end)
    |> case do
      {:ok, :ok} ->
        :ok

      {:error, reason} ->
        Logger.warning("The unread reminders could not be settled: #{Raised.kinds(reason)}")
    end
  end

  defp refused(:ok), do: nil
  defp refused({:error, reason}), do: {:error, reason}

  defp unread_reminders(site_id) do
    Notification
    |> Ash.Query.filter(type == ^@reminder and replace_key == ^@reminder_key)
    |> Ash.Query.select([:user_id, :title, :body, :link])
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp still(nil), do: :nothing
  defp still(%{waiting: 1, title: "" <> _title} = card), do: of_the_one(card, whole(card))
  defp still(%{waiting: waiting} = cards), do: of_many(waiting, whole(cards))

  defp say(:nothing, rows, site_id), do: Notify.withdraw(of_rows(rows, site_id))

  defp say(said, rows, site_id) do
    said = Map.take(said, [:title, :body, :link])

    case Enum.reject(rows, &says?(&1, said)) do
      [] -> :ok
      stale -> Notify.restate(said, of_rows(stale, site_id))
    end
  end

  # With no title the reader may see, the number alone is told, and a row that says it keeps its words.
  defp says?(row, %{body: nil, title: title}), do: row.title == title
  defp says?(row, said), do: Map.take(row, [:title, :body, :link]) == said

  defp of_rows(rows, site_id) do
    [
      type: @reminder,
      replace_key: @reminder_key,
      site_id: site_id,
      users: Enum.map(rows, & &1.user_id)
    ]
  end

  # Of `people`, those more than `wait` waits for, by their id, as `cards_of/3` reads them.
  defp oldest_of_more(people, %{id: wait_id, site_id: site_id}),
    do: people |> Enum.map(& &1.id) |> cards_of(site_id, Ash.Expr.expr(id != ^wait_id))

  # Of the people `ids`, those an open card of the site waits for (one that is `such`), by their id:
  # how many wait, and the oldest they may read whole, its fields nil when they may read none so.
  defp cards_of(ids, site_id, such \\ true) do
    open = Ash.Expr.expr(site_id == ^site_id and state == :open and kind == :decision)
    site = {:site, site_id}

    User
    |> Ash.Query.filter(id in ^ids and ^Audience.waited_by(Ash.Expr.expr(^open and ^such), site))
    |> Ash.Query.select([:id])
    |> Ash.Query.calculate(:waiting, :integer, waiting(open, site))
    |> Ash.Query.calculate(:card_id, :uuid, oldest(:id, open, site))
    |> Ash.Query.calculate(:title, :string, oldest(:title, open, site))
    |> Ash.Query.calculate(:decision, :map, oldest(:decision, open, site))
    |> Ash.read!(tenant: nil, authorize?: false)
    |> Map.new(fn %{id: id, calculations: cards} -> {id, Map.put(cards, :id, cards.card_id)} end)
  end

  defp waiting(open, {:site, site_id} = site) do
    Ash.Expr.expr(
      count(Wait,
        tenant: ^site_id,
        query: [filter: ^open and ^Audience.waits_for(Audience.parent_person(), false, site)]
      )
    )
  end

  defp oldest(field, open, {:site, site_id} = site) do
    Ash.Expr.expr(
      first(Wait,
        field: ^field,
        tenant: ^site_id,
        query: [
          filter:
            ^open and ^Audience.waits_for(Audience.parent_person(), false, site) and
              ^Audience.hub_lock(Audience.parent_person()) == :none,
          sort: [inserted_at: :asc]
        ]
      )
    )
  end

  defp whole(%{title: nil}), do: nil
  defp whole(cards), do: whole_title(cards)

  defp of_card(wait, title, body),
    do: %{
      title: title,
      body: body,
      link: card_path(wait),
      open: gettext_noop("Open the card")
    }

  @doc """
  Whether what is told of `wait` outside its page says its words to the person `id`, nil for whoever is
  there: an MCP hub card's, which are its record's, to the one it acts as and the one it was given to
  alone, and to the first of them only when it is about something only they may read
  (`MishkaAutomation.Knowledge.OwnCall`).
  """
  @spec whole_for?(map(), String.t() | nil) :: boolean()
  def whole_for?(%{purpose: :hub}, nil), do: false

  def whole_for?(%{purpose: :hub, decision: decision} = wait, id),
    do:
      id == decision["acts_as"] or
        (id == wait.given_to_id and not OwnCall.own_card?(decision))

  def whole_for?(_wait, _id), do: true

  # The title of `wait` for a part of its audience: people named one by one, or whom a permission reaches.
  defp title_for(%{purpose: :hub} = wait, {kind, ids}) do
    case kind == :users and Enum.all?(ids, &whole_for?(wait, &1)) do
      true -> whole_title(wait)
      false -> Asked.title_for_anyone(wait.decision)
    end
  end

  defp title_for(wait, _audience), do: wait.title

  @doc """
  The title of `wait` for who may read all of it, in the bell, an email and a chat. That of an agent's card
  names the agent by its own word, so what it came with stands beside it (`MishkaAutomation.Hub.Asked.told/1`).
  """
  @spec whole_title(map()) :: String.t()
  def whole_title(%{decision: %{"card_class" => "hub", "tool" => "" <> _tool} = decision}),
    do: Asked.told(decision)

  def whole_title(%{title: title}), do: title

  defp deliver(wait, type, said, audience, actor, except \\ [])
  defp deliver(_wait, _type, _said, [], _actor, _except), do: :ok

  defp deliver(wait, type, said, audience, actor, except) do
    bell(wait, type, said, audience ++ [replace_key: wait.id], actor, except)

    if email?(wait),
      do: email(wait, type, said, wait |> recipients(type, audience) |> but(except))

    :ok
  end

  defp bell(wait, type, said, audience, actor, except \\ []) do
    Notify.deliver(
      %{
        type: type,
        title: said.title,
        body: said.body,
        icon: "hero-hand-raised",
        severity: :warn,
        link: said.link,
        source: @source,
        metadata: %{"wait_id" => wait.id, "run_id" => wait.run_id}
      },
      audience ++ [site_id: wait.site_id, actor: actor, except: except]
    )
  end

  defp email?(wait), do: Settings.email?(wait.site_id)

  defp email(wait, type, said, people) do
    site_id = wait.site_id
    url = Email.address(SiteState.get(site_id), said.link)
    people = Enum.filter(people, & &1.email)
    Enum.each(people, &send_email(&1, wait, type, said, url))

    :telemetry.execute(@emailed, %{count: length(people)}, %{
      site_id: site_id,
      wait_id: wait.id,
      type: type
    })
  end

  # The people of the audience, once each, as the bell resolves them, and only while the site and
  # the person keep the type on.
  defp recipients(wait, type, audience) do
    case MishkaCmsCore.Settings.get(Notify.setting_key(type), true, wait.site_id) do
      true ->
        pref = Notify.user_setting_key(type)

        audience
        |> Enum.flat_map(fn
          {:users, ids} -> [{:users, ids}]
          {:tenant_permissions, names} -> [{:permission, names, wait.site_id}]
        end)
        |> Stream.flat_map(&Delivery.stream(&1, []))
        |> Stream.uniq_by(& &1.id)
        |> Enum.filter(&MishkaCmsCore.Settings.get_user(pref, &1.id, true))

      _off ->
        []
    end
  end

  defp send_email(person, wait, type, said, url) do
    subject = Gettext.gettext(MishkaCmsCore.Gettext, said.title)
    open = Gettext.gettext(MishkaCmsCore.Gettext, said.open)
    key = Enum.join([type, wait.id, person.id, wait.reminders_sent, wait.given_at], ":")

    email =
      Mail.email(wait.site_id,
        to: to_string(person.email),
        subject: subject,
        html: Email.html(said.body, url, open),
        text: Email.text(said.body, url, open)
      )

    Mail.deliver(email,
      site_id: wait.site_id,
      purpose: String.replace(type, ":", "_"),
      about: {Wait, wait.id},
      idempotency_key: key
    )
  end

  # A card's audience: who it was given to, who it names by id and by permission, and the people
  # its `role:` names reach by the card's own rule, read in one query when it names a role.
  defp card_audience(wait) do
    {users, permissions, roles} = split(wait.asked)
    ids = List.wrap(wait.given_to_id) ++ users ++ role_people(roles, wait)

    Enum.reject(
      [users: Enum.uniq(ids), tenant_permissions: permissions],
      fn {_key, value} -> value == [] end
    )
  end

  defp role_people([], _wait), do: []
  defp role_people(_roles, %{run_id: nil}), do: []

  defp role_people(_roles, %{id: wait_id, site_id: site_id}) do
    named = Audience.named_role(Audience.parent_person(), {:site, site_id})

    User
    |> Ash.Query.filter(site_id == ^site_id and exists(Wait, id == ^wait_id and ^named))
    |> Ash.Query.select([:id])
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.map(& &1.id)
  end

  defp split(asked) do
    Enum.reduce(asked || [], {[], [], []}, fn
      "user:" <> id, {users, permissions, roles} -> {[id | users], permissions, roles}
      "permission:" <> name, {users, permissions, roles} -> {users, [name | permissions], roles}
      "role:" <> role, {users, permissions, roles} -> {users, permissions, [role | roles]}
      _other, acc -> acc
    end)
  end

  @doc """
  The audience of `MishkaCmsCore.Notify.deliver/2` for the names `asked` of a Notify step
  (`user:<id>`, `permission:<name>`, `role:<role>`, as a step's `to` holds them) on `site_id`: the
  users by id, the holders of the permissions on the site, and the members of the project of the
  run `run_id` a role reaches as a card's `role:` does (`MishkaAutomation.Decisions.Audience.reaches/2`:
  "May answer" on, the role answering at least that level; one query, only when a role is named).
  Empty when nobody is named. A card's own audience follows the card's rule instead (`new_card/1`).
  """
  @spec audience([String.t()] | nil, String.t(), String.t() | nil) :: keyword()
  def audience(asked, site_id, run_id) do
    {users, permissions, roles} = split(asked)
    ids = users ++ members(roles, site_id, run_id)

    Enum.reject(
      [users: Enum.uniq(ids), tenant_permissions: permissions],
      fn {_key, value} -> value == [] end
    )
  end

  defp members([], _site_id, _run_id), do: []
  defp members(_roles, _site_id, nil), do: []

  defp members(roles, site_id, run_id),
    do: read_members(roles, site_id, Ash.Expr.expr(exists(runs, id == ^run_id)))

  @doc """
  The ids of the members the roles `roles` (their names) reach in the project of the workflow
  `workflow_id`, as `audience/3` reaches them for one of its runs. One read, none for no role.
  """
  @spec role_members([String.t()], String.t(), String.t() | nil) :: [String.t()]
  def role_members([], _site_id, _workflow_id), do: []
  def role_members(_roles, _site_id, nil), do: []

  def role_members(roles, site_id, workflow_id),
    do: read_members(roles, site_id, Ash.Expr.expr(id == ^workflow_id))

  defp read_members(roles, site_id, workflow) do
    reach =
      roles
      |> Enum.flat_map(fn role ->
        Enum.filter(ProjectRole.roles(), &(Atom.to_string(&1) == role))
      end)
      |> Enum.map(&Audience.reaches(&1, {:site, site_id}))
      |> Enum.reduce(Ash.Expr.expr(false), &Ash.Expr.expr(^&2 or ^&1))

    MishkaAutomation.ProjectMember
    |> Ash.Query.filter(^reach and exists(project.workflows, ^workflow))
    |> Ash.Query.select([:user_id])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.map(& &1.user_id)
    |> Enum.uniq()
  end
end
