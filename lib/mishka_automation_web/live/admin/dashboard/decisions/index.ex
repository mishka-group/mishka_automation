# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index do
  @moduledoc """
  The Decisions page (#30) at `/admin/dashboard/automation/decisions?tab=&card=`: the deck of the
  cards runs wait on, one card at a time, and the answers given lately.

  Who sees which card is the one rule of who may answer (`MishkaAutomation.Decisions.Audience`,
  the deck reads' `MishkaAutomation.Resources.Preparations.MayAnswer`):
  a person the cards that name them, a site's admin every card of their site, a master every card
  of every site. A master sees each card's site, and narrows the deck by site (on All sites only)
  and by workflow (`MishkaAutomation.Decisions.DeckForm`, `?site=&workflow=`); someone who reads
  more than the cards that name them switches between "Everything I can see" and "Assigned to me"
  (`?mine=1`), and the tab counts follow it (#124). Anyone narrows it to the cards marked Urgent
  (`?urgent=1`), which carry that word in the list and on the card. A deck so narrowed to nothing says what
  narrowed it ("Nothing assigned to you", "No card matches this site and workflow"), never that
  nothing waits, and "See every card" opens the same tab with no pick. An MCP hub card whose call
  acts as someone with more rights than the reader, such as a master's card on a site admin's
  deck, is shown to be read only: the line of
  `MishkaAutomation.Resources.Validations.MayAnswer.locks/2` stands where its answers would be, and
  the card, open or ended, says none of its record's words
  (`MishkaAutomation.Resources.Preparations.Veiled`).

  The page is thin. A card is its wait (ADR 0007); the deck reads only the cards the person may
  answer (`MishkaAutomation.Wait`'s `:deck_waiting`, `:deck_answered`, `:deck_expired`), counted
  with the same reads, in one block that reads by itself (`MishkaCmsCoreWeb.Live.Admin.Panel`).
  The tab and the card are in the address; with no card the first one of the tab is chosen, and a
  tab change clears it. Every answer is an action of the wait (`:answer`, `:give`, `:take_back`,
  and their `:master_` twins for a master, `MishkaAutomation.Scope`), whose refusals are shown as
  they are written. Its windows are gervaz forms, each over a resource
  with no table: Reject (`MishkaAutomation.Decisions.RejectForm`), Ask for changes (`ChangesForm`),
  Give it (`GiveForm`, a search combobox of the people who may answer the card) and Reminders and
  end times (`RulesForm`); a refusal is drawn in the form.

  Its tabs are the parts of `automation.decisions`'s `:tab` slot
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`), Automation's own (`MishkaAutomationWeb.Decisions.Parts`)
  and another extension's alike: a plugin's tab is drawn in the deck. The chosen card draws the
  `:panel` parts under "Who may answer" and the `:card_action` parts beside its buttons.

  Below 900px the page works as a mail app does: with no card in the address it shows the head,
  the tabs and the list of cards (and "Answered lately" as cards); a card pressed there opens on
  its own view (`?card=`, so the browser's Back and a reload keep it), with "Back to the list" at
  the top and its answers in a bar held at the bottom of the screen, with "Look at the next one
  first", which opens the next waiting card and leaves this one waiting. An answered or ended card
  opens the same way, where from 900px up it opens in the drawer. The switch is the breakpoint's
  classes alone, so from 900px up the page is as it always was.

  An answer is shown before the page moves on, so it is never mistaken for a failed press. The
  answered card stays in the list for a moment (`@settle_ms`) in the answer's colour, green for
  Approved and rose for Rejected, with a check and the word; the card's side says the same in a
  short success state. Then the card fades and folds out of the list (`phx-remove`, in the
  browser) and the page opens the next waiting card, the one of the same run first, then of the same
  site and workflow, then the same site, then any, under a label that says it is another card ("Next
  waiting card · 1 of 672", and its site on All sites). A run often asks again a moment later: its
  card then takes the place of the one the page opened by itself, for `@run_asks_ms` and only while
  the person has pressed and typed nothing. With no card left it says "Nothing waiting". An answer
  that fails leaves the page on its card with the error in a toast. A card answered by someone
  else shows the same state and goes the same way (live, below). Under `prefers-reduced-motion`
  the state shows and the page moves on with no motion.

  Live: it follows the site's cards (`MishkaAutomation.Topics.cards/1`) and the roles of its
  people in its projects (`Topics.members/1`: a role given or taken moves who may answer a card,
  so which cards the reader sees). A card keeps the workflow's name it was asked with
  (`decision.workflow_name`), so a rename does not move it. A change reads the deck once for a
  burst (`LivePage.soon/2`); a card that arrived is washed once and announced in a toast
  with "Open it"; one answered elsewhere leaves, and so does one that ended (its `:expire` job
  broadcasts on the same topic). An answered or ended card that is open while its run still goes
  follows that run too (`Topics.run_row/1`), so it says how the run ended the moment it does. The
  time left is said as the design says it ("54 min", "2 h 59 min") and counts down in the browser
  (`MishkaAutomationWeb.Decisions.Parts.time_left/1`), so the page keeps no clock and sends nothing
  while it waits.

  ## Queries

  One read of the deck (`deck/5`): the three tab counts, the tab's cards (each with its run's state,
  in the same query, so an answered card says whether its run still goes on), the newest answered and
  ended cards for "Answered lately" (the tab's own cards when it is one of them), the names on
  all of them (one query, none when no card names anyone), and for the chosen card the people who
  may answer it (`MishkaAutomation.Decisions.People.may_answer/2`, one query however many people the
  site has) and, for an open MCP hub card, what locks it for
  the reader (one). An address that names a card no tab holds reads whether its run closed it (one, then its run and who stopped it, one each):
  the page then says the run was stopped, by whom, with a link to it. The Answered tab with no card
  chosen also reads how every answer went (`answer_kind` and `waited_seconds` only), for its
  summary.

  ## Telemetry

    * `[:mishka_cms, :automation_card, :answered]` after a person answers on this page, with the
      metadata `:wait_id`, `:kind` (`"approved"`, `"rejected"`, `"answered"`) and `:user_id`;
      measurement `:count` (`1`).
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.decisions")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :card})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Ash.Query

  alias MishkaAutomation.CardClass
  alias MishkaAutomation.Decisions.{AnswerForm, ChangesForm, DeckForm, GiveForm, People}
  alias MishkaAutomation.Decisions.{Card, CardForm, NamedRecords, RejectForm, RulesForm, Settings}
  alias MishkaAutomation.Engine.CoveredWrites
  alias MishkaAutomation.Guard.Said
  alias MishkaAutomation.Hub.AskedCard
  alias MishkaAutomation.Knowledge.ShareCard
  alias MishkaAutomation.Resources.Changes.KnowledgeShareUndo
  alias MishkaAutomation.Resources.Preparations.{DeckOrder, MayAnswer}
  alias MishkaAutomation.Resources.Validations.MayAnswer, as: Answers
  alias MishkaAutomation.Resources.Validations.MayTakeBack
  alias MishkaAutomation.{Scope, Topics}
  alias MishkaAutomation.Settings.Features
  alias MishkaAutomation.StepType.Recover
  alias MishkaAutomation.Wait
  alias MishkaAutomation.Workflow.{Archived, Trust}
  alias MishkaAutomationWeb.Components

  alias MishkaAutomationWeb.Decisions.{
    Asker,
    BotAsked,
    Draft,
    Parts,
    Press,
    RejectWindow,
    ToolKey
  }

  alias MishkaAutomationWeb.Guard.WordsLine
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.{PersonLink, RecordSite, Routes}
  alias MishkaAutomationWeb.Run.Page, as: RunPage
  alias MishkaAutomationWeb.Run.Parts, as: RunParts
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Trust.Page, as: TrustPage
  alias MishkaAutomationWeb.UIAdapter
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.Media.Derivatives
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, Panel, RecordPage, Windows}
  alias MishkaGervaz.{Errors, Toast}

  @page MishkaAutomation.Events.decisions_page()
  @path "/admin/dashboard/automation/decisions"
  @drawer "card-drawer"
  @reject "reject-window"
  @changes "changes-window"
  @give "give-window"
  @rules "rules-window"
  @lately 6
  @answered_page 20
  @open_page 50
  @answered_event [:mishka_cms, :automation_card, :answered]
  @settle_ms 700
  @run_asks_ms 5_000
  @pubsub MishkaCmsCore.PubSub

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    context = %{actor: user, site_id: user.site_id}

    new_socket =
      socket
      |> assign(page_title: gettext("Decisions"), context: context, params: %{}, picks: %{})
      |> assign(master?: AdminSite.master?(user), reads_all?: MayAnswer.reads_all?(user))
      |> assign(tabs: PageParts.all(@page, :tab, context), tab: nil, card_id: nil, from_card: nil)
      |> assign(panels: PageParts.all(@page, :panel, context))
      |> assign(card_actions: PageParts.all(@page, :card_action, context))
      |> assign(choice: nil, older: 0, fresh: MapSet.new(), drawer: nil)
      |> assign(window_card: nil, answerers: [], rules: nil, round: 0)
      |> assign(settling: %{}, shown_answer: MapSet.new(), held: nil, arrived: nil)
      |> Press.guard(nil)
      |> Windows.attach(start_over: :round, inline: ["question-"])
      |> Leave.attach(params: ["tab", "card"], changed?: &answer_typed?/1)
      |> Press.attach(&opened_for(&1.window_card))
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.follow(&topics/1)
      |> assign(:followed_run, nil)
      |> attach_hook(:decisions_run, :after_render, &follow_run/1)
      |> attach_hook(:decisions_run_asks, :after_render, &run_asks/1)
      |> attach_hook(:decisions_pressed, :handle_event, fn _event, _params, socket ->
        {:cont, let_run_go(socket)}
      end)

    {:ok, new_socket}
  end

  defp topics(site_id), do: Topics.cards(site_id) ++ Topics.members(site_id)

  # Follows the run of the card the page draws while that run goes, and lets the one before go. The
  # run may have ended between the deck's read and here, so the page reads once more
  # (`:run_followed`).
  defp follow_run(%{assigns: %{followed_run: followed}} = socket) do
    case going_run(socket) do
      ^followed ->
        socket

      run_id ->
        for topic <- run_topics(followed), do: Phoenix.PubSub.unsubscribe(@pubsub, topic)
        for topic <- run_topics(run_id), do: Phoenix.PubSub.subscribe(@pubsub, topic)
        if run_id, do: send(self(), :run_followed)
        assign(socket, :followed_run, run_id)
    end
  end

  # The run of the answer asked again (`open_run_card/2`), told once: the page is drawn again and again
  # while the card waits.
  defp run_asks(
         %{assigns: %{arrived: %{run_id: run_id}, deck: %{ok?: true, loading: nil}}} = socket
       ) do
    case Enum.find(socket.assigns.deck.result.cards, &asks_for?(&1, run_id)) do
      nil ->
        socket

      card ->
        send(self(), {:run_asks, socket.assigns.arrived.id, card.id})
        let_run_go(socket)
    end
  end

  defp run_asks(socket), do: socket

  defp asks_for?(%{state: :open, run_id: run_id}, run_id), do: true
  defp asks_for?(_card, _run_id), do: false

  defp let_run_go(%{assigns: %{arrived: %{run_id: _run_id} = arrived}} = socket),
    do: assign(socket, :arrived, Map.delete(arrived, :run_id))

  defp let_run_go(socket), do: socket

  defp run_topics(nil), do: []
  defp run_topics(run_id), do: Topics.run_row(run_id)

  defp going_run(%{assigns: %{deck: %{ok?: true, result: %{chosen: %{} = card}}}})
       when card.state != :open and card.run_state in [:held, :queued, :running, :waiting],
       do: card.run_id

  defp going_run(_socket), do: nil

  @impl true
  def handle_params(params, _uri, socket) do
    tab = RecordPage.tab(socket.assigns.tabs, params)
    card_id = Helpers.id(params["card"])

    own =
      params
      |> Helpers.address(["tab"])
      |> Map.merge(if(card_id, do: %{"card" => card_id}, else: %{}))

    new_socket =
      socket
      |> assign(params: own, tab: tab, card_id: card_id)
      |> assign(:picks, picks(socket.assigns, params))
      |> assign(from_card: if(is_nil(card_id), do: socket.assigns.card_id))
      |> assign(choice: if(card_id == socket.assigns.card_id, do: socket.assigns.choice))
      |> assign(older: if(same_tab?(socket.assigns.tab, tab), do: socket.assigns.older, else: 0))
      |> assign(held: nil)
      |> arrive(card_id, tab)
      |> read_deck()

    {:noreply, new_socket}
  end

  # Whether an address is the page's own, opened after an answer (`move_on/3`): then the answered
  # card's side keeps its answer until the next card is read; any other address lets it go.
  defp arrive(socket, card_id, tab) do
    arrived = arrived(socket.assigns.arrived, card_id, tab)

    socket
    |> assign(:arrived, arrived)
    |> update(:settling, &keep_done(&1, arrived))
  end

  defp keep_done(settling, nil),
    do: Map.reject(settling, fn {_id, entry} -> Map.has_key?(entry, :done) end)

  defp keep_done(settling, _own), do: settling

  # The note over a card the page opened by itself after an answer stays while that card is
  # open, and the "Nothing waiting" state while no card is chosen on the Waiting tab.
  defp arrived(%{id: id} = arrived, id, _tab), do: arrived
  defp arrived(:empty, nil, %{key: "waiting"}), do: :empty
  defp arrived(_arrived, _card_id, _tab), do: nil

  # The deck's picks in the address, as the page keeps them: `site` for a master on All sites,
  # `workflow` for a master, `mine` for someone who reads more than the cards that name them, and
  # `urgent` for anyone.
  # Anything else, or an id that is not one, is dropped.
  defp picks(assigns, params) do
    %{current_user: user, master?: master?, reads_all?: reads_all?} = assigns

    %{
      "site" => is_nil(user.site_id) && Helpers.uuid(params["site"]),
      "workflow" => master? && Helpers.uuid(params["workflow"]),
      "mine" => reads_all? && params["mine"] == "1" && "1",
      "urgent" => params["urgent"] == "1" && "1"
    }
    |> Map.reject(fn {_key, value} -> value in [nil, false] end)
  end

  ## Reading

  # The card the page keeps open: the one in the address, else the one it holds while it shows
  # the answer of the card it chose by itself (with no card in the address, the answered card
  # would hand the place to the next one the moment the deck is read again).
  defp focus(%{card_id: nil, held: held}), do: held
  defp focus(%{card_id: card_id}), do: card_id

  defp read_deck(socket) do
    %{current_user: user, tab: tab, older: older, picks: picks} = socket.assigns
    tenant = user.site_id
    key = tab && tab.key
    card_id = focus(socket.assigns)

    guarded = socket.assigns.guarded
    page = self()

    Panel.read(socket, :deck, fn ->
      deck = deck(user, tenant, key, card_id, older, picks)
      if Press.guarded?(guarded, deck.chosen), do: Press.over_soon(page, guarded)
      {:ok, deck}
    end)
  end

  @doc false
  def deck(user, tenant, tab, card_id, older, picks \\ %{}) do
    user = AccessPermissions.with_permissions(user)
    opts = [actor: user, tenant: tenant, args: arguments(picks)]

    counts = %{
      waiting: count(:deck_waiting, opts),
      answered: count(:deck_answered, opts),
      expired: count(:deck_expired, opts)
    }

    cards = cards(tab, opts, older)
    lately = lately(tab, cards, opts)
    named = named(cards ++ lately, opts[:actor])
    cards = Enum.map(cards, named)
    everywhere = everywhere(opts)

    chosen =
      tab
      |> chosen(cards, card_id, everywhere)
      |> as_now(everywhere)
      |> Asker.linked(user)
      |> BotAsked.told(everywhere[:actor])

    %{
      counts: counts,
      cards: cards,
      chosen: chosen,
      records: NamedRecords.of(chosen, user),
      beyond: beyond(chosen, cards, counts, opts),
      ended: ended(chosen, card_id, everywhere),
      locked: locked(chosen, user),
      people: people(chosen, user),
      streak: streak(chosen, everywhere),
      missing: missing(chosen, everywhere),
      lately: Enum.map(lately, named),
      summary: summary(tab, chosen, opts),
      sites: sites(user, cards ++ lately ++ List.wrap(chosen))
    }
  end

  # An open card that changes a record says what the record holds now: one that changed since the
  # card was drawn is drawn again before it is shown, as a yes to it would do. A card whose key ran out
  # ends, and is shown as it ended.
  defp as_now(%{state: :open, purpose: :hub} = card, opts) do
    with {:changed, _sentence} <- looked_again(card),
         %{} = now <- card_of([], card.id, [:deck_waiting, :deck_expired], opts) do
      now
    else
      _as_shown -> card
    end
  end

  defp as_now(card, opts), do: as_read(card, opts[:actor])

  defp looked_again(card) do
    case AskedCard.changes_record?(card) do
      true -> AskedCard.look_again(card)
      false -> AskedCard.key_over?(card) && {:changed, nil}
    end
  end

  # The card as `user` reads it: what is read for them with it, such as the note a share's card asks
  # about or what a yes also lets through, stands on its decision. The deck draws it, and a press is
  # compared with it (`Press`).
  defp as_read(card, user) do
    person = CardForm.everywhere(user)
    card |> ShareCard.with_note(person) |> CoveredWrites.as_read_by(person)
  end

  # A card opened by its address is read where the person may answer it: a master's on every site,
  # whatever site they picked. The card names its site.
  defp everywhere(opts) do
    actor = CardForm.everywhere(opts[:actor])
    Keyword.merge(opts, actor: actor, tenant: actor.site_id)
  end

  # The deck reads' arguments for the page's picks.
  defp arguments(picks) do
    %{
      site_id: picks["site"],
      workflow_id: picks["workflow"],
      only_mine: picks["mine"] == "1",
      only_urgent: picks["urgent"] == "1"
    }
  end

  # The name of each card's site, for a master (who always sees whose a card is), from the
  # sites the node keeps in memory (`SiteState`): no query.
  defp sites(user, cards) do
    case AdminSite.master?(user) do
      true ->
        for site_id <- cards |> Enum.map(& &1.site_id) |> Enum.uniq(),
            {:ok, %{name: name}} <- [SiteState.get(site_id)],
            into: %{},
            do: {site_id, name}

      false ->
        %{}
    end
  end

  defp query(action, opts), do: query(Wait, action, opts)

  defp query(cards, action, opts),
    do:
      Ash.Query.for_read(cards, action, opts[:args] || %{}, Keyword.take(opts, [:actor, :tenant]))

  # What the page draws of a card, and its group and its end, by which its place in the deck is counted.
  defp loads(opts) do
    person = DeckOrder.args(opts[:actor])
    Parts.run_loads() ++ [deck_group: person, deck_end: person]
  end

  defp same_tab?(%{key: key}, %{key: key}), do: true
  defp same_tab?(_was, _now), do: false

  defp open_total(counts, "waiting"), do: counts.waiting
  defp open_total(counts, "expired"), do: counts.expired

  defp cards("waiting", opts, older), do: read!(:deck_waiting, opts, @open_page + older)
  defp cards("answered", opts, older), do: read!(:deck_answered, opts, @answered_page + older)
  defp cards("expired", opts, older), do: read!(:deck_expired, opts, @open_page + older)
  defp cards(_plugin_tab, _opts, _older), do: []

  # The newest answered and ended cards, newest first: what "Answered lately" lists.
  defp lately(tab, cards, opts) do
    answered = if tab == "answered", do: cards, else: read!(:deck_answered, opts, @lately)
    expired = if tab == "expired", do: cards, else: read!(:deck_expired, opts, @lately)

    (Enum.take(answered, @lately) ++ Enum.take(expired, @lately))
    |> Enum.sort_by(&(&1.answered_at || &1.until), {:desc, DateTime})
    |> Enum.take(@lately)
  end

  # The approvals in a row of the chosen card's workflow, for "Tired of this card?": one read of
  # its evidence (`MishkaAutomation.Workflow.Trust.numbers/1`) and its rule, none for a level card.
  defp streak(%{purpose: purpose, decision: %{"workflow_id" => id}} = card, opts)
       when purpose != :level and is_binary(id) do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :site_id, :trust_rule])
    |> Ash.Query.load(:evidence)
    |> Ash.read_one(actor: opts[:actor], tenant: card.site_id)
    |> case do
      {:ok, %{evidence: evidence} = workflow} ->
        %{approved: Trust.numbers(evidence).streak, needs: Trust.rule_of(workflow).in_a_row}

      _not_read ->
        nil
    end
  end

  defp streak(_card, _opts), do: nil

  # A level card's gate lines not on record yet, read before its Approve is drawn, so a request
  # that cannot go up says so instead of being refused once pressed.
  defp missing(
         %{purpose: :level, state: :open, decision: %{"workflow_id" => id} = d} = card,
         opts
       )
       when is_binary(id) do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :site_id, :trust_rule])
    |> Ash.Query.load(:evidence)
    |> Ash.read_one(actor: opts[:actor], tenant: card.site_id)
    |> case do
      {:ok, %{evidence: evidence} = workflow} ->
        Trust.missing(evidence, d["evidence"], Trust.rule_of(workflow), d["to"] || 2)

      _not_read ->
        []
    end
  end

  defp missing(_card, _opts), do: []

  # Why the reader may only read the chosen card: its workflow is archived, or it is an open MCP hub
  # card that acts as someone with more rights, or one about a note its owner has not asked to share or
  # that is gone (`MishkaAutomation.Resources.Validations.MayAnswer.locks/2`).
  defp locked(%{state: :open, workflow_archived: true}, _user), do: Archived.lock_sentence()

  defp locked(%{state: :open, purpose: :hub} = card, user),
    do: Map.get(Answers.locks([card], user), card.id)

  # The read of the card asked the same rule for the person (`Veiled`).
  defp locked(%{state: :open, purpose: :share, hub_lock: lock}, _user),
    do: Answers.lock_sentence(lock)

  defp locked(_card, _user), do: nil

  defp people(nil, _actor), do: []

  defp people(card, actor) do
    for user <- People.shown(card) do
      name = MishkaAutomation.People.shown(user, actor)
      page = if user.site_id == card.site_id, do: PersonLink.path(user.id, name, actor)
      %{id: user.id, name: name, page: page}
    end
  end

  # How every answered card went, for the Answered tab with no card chosen: how many of each
  # answer, and the time half of them were answered within.
  defp summary("answered", nil, opts) do
    answers =
      :deck_answered
      |> query(opts)
      |> Ash.Query.select([:answer_kind, :waited_seconds])
      |> Ash.read!(Keyword.take(opts, [:actor, :tenant]) ++ [page: false])

    waits = answers |> Enum.map(& &1.waited_seconds) |> Enum.reject(&is_nil/1) |> Enum.sort()

    %{
      kinds: Enum.frequencies_by(answers, & &1.answer_kind),
      half: Enum.at(waits, div(length(waits) - 1, 2))
    }
  end

  defp summary(_tab, _chosen, _opts), do: nil

  defp read!(action, opts, limit) do
    action
    |> query(opts)
    |> Ash.Query.load(loads(opts))
    |> Ash.Query.limit(limit)
    |> Ash.read!(Keyword.take(opts, [:actor, :tenant]) ++ [page: false])
  end

  defp count(action, opts) do
    action
    |> query(opts)
    |> Ash.count!(Keyword.take(opts, [:actor, :tenant]))
  end

  # The card in the address, else the first waiting one on the Waiting tab; one answered or ended
  # is still found by its id, so a link from the bell or a toast opens it. One the page opened by
  # itself (`{:open, id}`) stays open while it waits, whatever comes in before it.
  defp chosen("waiting", cards, nil, _opts), do: Enum.find(cards, &(&1.state == :open))

  defp chosen("waiting", cards, {:open, id}, opts),
    do: card_of(cards, id, [:deck_waiting], opts) || chosen("waiting", cards, nil, opts)

  defp chosen(_tab, cards, card_id, opts) when is_binary(card_id),
    do: card_of(cards, card_id, [:deck_waiting, :deck_answered, :deck_expired], opts)

  defp chosen(_tab, _cards, _none, _opts), do: nil

  defp card_of(cards, card_id, actions, opts) do
    Enum.find(cards, &(&1.id == card_id)) ||
      Enum.find_value(actions, fn action ->
        MayAnswer.by_address()
        |> query(action, opts)
        |> Ash.Query.load(loads(opts))
        |> Ash.Query.filter(id == ^card_id)
        |> Ash.read!(Keyword.take(opts, [:actor, :tenant]) ++ [page: false])
        |> with_people(opts[:actor])
        |> List.first()
      end)
  end

  # Where a waiting card stands that the list does not show, or shows last while more wait: how
  # many wait before it and the id of the one after it, the first again after the last, nil when
  # it is the only one. Read only for such a card, and never for one of a site the deck does not show.
  defp beyond(%{state: :open, hub_lock: :owner_first} = card, _cards, _counts, opts),
    do: %{before: nil, next: after_id(card, opts)}

  defp beyond(%{state: :open, id: id} = card, cards, %{waiting: waiting}, opts) do
    at = Enum.find_index(cards, &(&1.id == id))

    cond do
      opts[:tenant] not in [nil, card.site_id] -> nil
      at && (at + 1 < length(cards) or waiting <= length(cards)) -> nil
      at -> %{before: at, next: after_id(card, opts)}
      true -> %{before: before(card, opts), next: after_id(card, opts)}
    end
  end

  defp beyond(_chosen, _cards, _counts, _opts), do: nil

  # In the deck's own order (`MishkaAutomation.Resources.Preparations.DeckOrder`).
  defp before(card, opts) do
    :deck_waiting
    |> query(opts)
    |> DeckOrder.before(card, opts[:actor])
    |> Ash.count!(Keyword.take(opts, [:actor, :tenant]))
  end

  defp after_id(%{id: id} = card, opts) do
    waiting = query(:deck_waiting, opts)

    waiting |> DeckOrder.later(card, opts[:actor]) |> first_id(opts) ||
      waiting |> Ash.Query.filter(id != ^id) |> first_id(opts)
  end

  defp first_id(query, opts) do
    query
    |> Ash.Query.select([:id])
    |> Ash.Query.limit(1)
    |> Ash.read!(Keyword.take(opts, [:actor, :tenant]) ++ [page: false])
    |> Enum.find_value(& &1.id)
  end

  # A card opened by its address that no tab holds: its run closed it, or it is gone (or not the
  # reader's to answer), nil then. Read only for such an address, with the run it was of, as the
  # reader may see it, in the card's own site.
  defp ended(nil, card_id, opts) when is_binary(card_id) do
    Wait
    |> Ash.Query.for_read(:deck_stopped, %{}, Keyword.take(opts, [:actor, :tenant]))
    |> Ash.Query.filter(id == ^card_id)
    |> Ash.Query.load(:run_state)
    |> Ash.read_one!()
    |> case do
      nil -> nil
      card -> Map.merge(%{card: card}, run_of(card, opts[:actor]))
    end
  end

  defp ended(_chosen, _card_id, _opts), do: nil

  defp run_of(%{run_id: id, site_id: site_id}, actor) do
    MishkaAutomation.Run
    |> Ash.Query.for_read(:read_any, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(id == ^id)
    |> Ash.read_one()
    |> case do
      {:ok, %{} = run} ->
        %{run: run, stopped_by: RunPage.stopped_by(run, actor)}

      _not_theirs ->
        %{run: nil, stopped_by: nil}
    end
  end

  # The people a card names on the page (who it asks, who it was given to, who answered), by name,
  # in one query (`MishkaAutomation.People.by_id/2`): the card's reader may answer it, and a master is
  # named as the reader may see them.
  defp with_people([], _actor), do: []
  defp with_people(cards, actor), do: Enum.map(cards, named(cards, actor))

  # Reads the people `cards` name, in one query, and gives back what names them on a card.
  defp named(cards, actor) do
    people =
      cards
      |> Enum.flat_map(
        &[
          Asker.acts_as(&1),
          &1.given_to_id,
          &1.given_by_id,
          &1.answered_by_id
          | People.named_ids(&1)
        ]
      )
      |> MishkaAutomation.People.by_id(actor)

    fn card ->
      People.put_named(
        %{
          card
          | given_to: people[card.given_to_id],
            given_by: people[card.given_by_id],
            answered_by: people[card.answered_by_id]
        },
        people
      )
      |> Asker.named(people)
      |> ToolKey.titled()
    end
  end

  ## The address

  @impl true
  def handle_event("tab", %{"tab" => tab}, socket),
    do: {:noreply, Leave.open(socket, address(socket.assigns.picks, %{"tab" => tab}))}

  def handle_event("pick", %{"id" => id}, socket) do
    tab = socket.assigns.tab && socket.assigns.tab.key
    to = address(socket.assigns.picks, %{"tab" => tab, "card" => id})

    case chosen_open(socket.assigns) do
      ^id -> {:noreply, push_patch(socket, to: to)}
      _another -> {:noreply, Leave.open(socket, to)}
    end
  end

  def handle_event("choose", %{"option" => value}, socket),
    do: {:noreply, assign(socket, :choice, value)}

  def handle_event("older", _params, socket) do
    more = if socket.assigns.tab && socket.assigns.tab.key == "answered", do: 10, else: @open_page
    new_socket = socket |> update(:older, &(&1 + more)) |> refresh()
    {:noreply, new_socket}
  end

  ## Answers

  def handle_event("approve", params, socket),
    do:
      with_read_card(socket, params, fn card ->
        sure(socket, card, params, "do_approve", fn -> approve(socket, card) end)
      end)

  def handle_event("do_approve", params, socket),
    do: with_read_card(socket, params, &approve(socket, &1))

  # The person read the words from outside the card names, so the rest of its run goes by its level
  # (`MishkaAutomation.Guard.Floor`).
  def handle_event("vouch", params, socket),
    do:
      with_read_card(socket, params, fn card ->
        sure(socket, card, params, "do_vouch", fn -> vouch(socket, card) end)
      end)

  def handle_event("do_vouch", params, socket),
    do: with_read_card(socket, params, &vouch(socket, &1))

  def handle_event("approve_anyway", params, socket) do
    with_read_card(socket, params, fn card ->
      d = card.decision || %{}

      confirm = [
        title: gettext("Raise it before its rule is met?"),
        body:
          Trust.missing_text(deck_missing(socket)) <>
            " " <> gettext("The history keeps your reason and these lines."),
        tone: :danger,
        confirm_label: gettext("Raise anyway"),
        reason: [
          label: gettext("Why it goes up anyway (kept in the history)"),
          placeholder: d["prompt"] || gettext("A person watches every run this week"),
          required: true
        ]
      ]

      Ask.ask(socket, confirm, card, "do_approve_anyway", pressed(card, params))
    end)
  end

  def handle_event("do_approve_anyway", params, socket) do
    anyway = params |> Map.get("reason", "") |> String.trim() |> String.slice(0, 500)

    with_read_card(socket, params, fn card ->
      answered(socket, card, %{"answer" => "approved"}, %{anyway: anyway}, fn ->
        Card.answered_text(card, :approved)
      end)
    end)
  end

  def handle_event("answer", params, socket),
    do: with_read_card(socket, params, &answer(socket, &1, answer_of(&1, socket.assigns.choice)))

  def handle_event("recover", %{"answer" => "stop"} = params, socket) do
    with_read_card(
      socket,
      params,
      &Ask.ask(socket, Parts.stop_question(), &1, "do_recover_stop", pressed(&1, params))
    )
  end

  def handle_event("recover", %{"answer" => way} = params, socket),
    do: with_read_card(socket, params, &recover(socket, &1, way, %{}))

  def handle_event("do_recover_stop", params, socket),
    do: with_read_card(socket, params, &recover(socket, &1, "stop", params))

  # A card whoever may answer it can only close: its note is gone, or only the person it acts as may
  # read what it is about.
  def handle_event("close_card", params, socket) do
    with_read_card(socket, params, fn card ->
      {why, done} = closing(card)
      answered(socket, card, %{"answer" => "rejected", "note" => why}, fn -> done end)
    end)
  end

  def handle_event("open_reject", %{"id" => id}, socket),
    do: with_card(socket, id, &open_window(socket, &1, @reject))

  def handle_event("open_changes", %{"id" => id}, socket),
    do: with_card(socket, id, &open_window(socket, &1, @changes))

  def handle_event("open_give", %{"id" => id}, socket) do
    with_card(socket, id, fn card ->
      people = People.may_answer(card, socket.assigns.current_user.id)

      socket
      |> assign(:answerers, Enum.map(people, & &1.id))
      |> open_window(card, @give)
    end)
  end

  def handle_event("take_back", %{"id" => id}, socket),
    do: {:noreply, take_back(socket, id)}

  def handle_event("look", %{"id" => id}, socket) do
    with_card(socket, id, fn card ->
      user = socket.assigns.current_user
      card = as_read(card, user)
      records = NamedRecords.of(card, user)
      named = %{card | decision: NamedRecords.put(card.decision, records)}

      socket |> assign(:drawer, {:look, named}) |> Windows.open(@drawer, :drawer)
    end)
  end

  def handle_event("open_card", %{"id" => id}, socket) do
    with_card(socket, id, fn card ->
      socket |> assign(:drawer, {:card, card}) |> Windows.open(@drawer, :drawer)
    end)
  end

  def handle_event("close_drawer", _params, socket),
    do: {:noreply, Windows.close(socket, @drawer)}

  def handle_event("card_action", %{"key" => key} = params, socket),
    do: {:noreply, PageParts.handle(socket.assigns.card_actions, key, socket, params)}

  def handle_event("do_answer", %{"id" => id, "answer" => %{} = form}, socket),
    do: with_card(socket, id, &answer(socket, &1, form))

  ## Reminders and end times

  def handle_event("open_rules", _params, socket) do
    %{site_id: site_id} = socket.assigns.current_user
    rules = site_id |> Settings.get() |> RulesForm.defaults()

    new_socket =
      socket
      |> assign(:rules, Map.put(rules, :sources, Settings.sources(site_id)))
      |> update(:round, &(&1 + 1))
      |> Windows.open(@rules)

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  ## Live

  @impl true
  # Only a followed run that stands elsewhere than the card says moves the page.
  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "automation:run:" <> _id,
          payload: %{data: %{state: state}}
        } = message,
        socket
      ) do
    case chosen_run_state(socket) do
      ^state -> {:noreply, socket}
      _other -> {:noreply, LivePage.heard_row(socket, message, %{}, &refresh/1)}
    end
  end

  def handle_info(:run_followed, socket), do: {:noreply, LivePage.soon(socket, &refresh/1)}

  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &refresh/1)}

  def handle_info({:settle, id}, socket) do
    case Map.fetch(socket.assigns.settling, id) do
      {:ok, %{phase: :showing} = entry} -> {:noreply, move_on(socket, id, entry)}
      _leaving_or_gone -> {:noreply, socket}
    end
  end

  def handle_info({:card_guard_over, id}, socket), do: {:noreply, Press.over(socket, id)}

  def handle_info({:run_asks, open_id, id}, socket),
    do: {:noreply, open_run_card(socket, open_id, id)}

  def handle_info({:let_run_go, id}, %{assigns: %{arrived: %{id: id}}} = socket),
    do: {:noreply, let_run_go(socket)}

  def handle_info({:folded, id}, socket) do
    case Map.fetch(socket.assigns.settling, id) do
      {:ok, %{phase: :leaving} = entry} -> {:noreply, fold_away(socket, id, entry)}
      _other -> {:noreply, socket}
    end
  end

  def handle_info({:deck_pick, pick, id}, socket) do
    tab = socket.assigns.tab && socket.assigns.tab.key
    picks = Map.put(socket.assigns.picks, pick, id)
    picks = if pick == "site", do: Map.delete(picks, "workflow"), else: picks
    {:noreply, Leave.open(socket, address(picks, %{"tab" => tab}))}
  end

  # A date long past may be a slip of the year: the answer is held until the person says it is meant.
  def handle_info({:form_saved, :create, %AnswerForm{card_id: id, answer: form}}, socket) do
    with_card(socket, id, fn card ->
      case AnswerForm.long_past(card, form) do
        [] ->
          answer(socket, card, form)

        past ->
          params = %{"id" => id, "answer" => form}
          Ask.ask(socket, Parts.past_question(past), card, "do_answer", params)
      end
    end)
  end

  def handle_info({:form_saved, :create, %RejectForm{} = done}, socket) do
    words = rejected_text(socket.assigns.window_card)
    {:noreply, after_answer(socket, done, "rejected", words)}
  end

  def handle_info({:form_saved, :create, %ChangesForm{} = done}, socket) do
    words = sent_back_text(socket.assigns.window_card)
    {:noreply, after_answer(socket, done, "changes", words)}
  end

  def handle_info({:form_saved, :create, %GiveForm{card_id: id}}, socket),
    do: {:noreply, given(socket, id)}

  def handle_info({:form_saved, :create, %RulesForm{}}, socket) do
    new_socket =
      socket
      |> Windows.close(@rules)
      |> Toast.push(:ok, gettext("The reminders and end times are saved."))

    {:noreply, new_socket}
  end

  def handle_info({:toast_undo, {:take_back, id}}, socket),
    do: {:noreply, take_back(socket, id)}

  def handle_info(_message, socket), do: {:noreply, socket}

  # A change heard live reads the deck in place (no skeleton): a waiting card that was not on it
  # is washed once and told in a toast. While the deck is being read for another tab or card, that
  # read is asked again instead: its answer began before the change and would come last.
  defp refresh(%{assigns: %{deck: %{loading: loading}}} = socket) when loading != nil,
    do: read_deck(socket)

  defp refresh(socket) do
    %{current_user: user, tab: tab, older: older, picks: picks} = socket.assigns
    open_id = chosen_id(socket)
    open = focus(socket.assigns) || (open_id && {:open, open_id})
    deck = deck(user, user.site_id, tab && tab.key, open, older, picks)
    before = shown_cards(socket)
    shown = Enum.map(before, & &1.id)
    new = Enum.reject(deck.cards, &(&1.state != :open or &1.id in shown))

    socket
    |> assign(:deck, Phoenix.LiveView.AsyncResult.ok(deck))
    |> assign(:fresh, MapSet.new(new, & &1.id))
    |> tell_new(new)
    |> settle_answered_elsewhere(before, open_id, deck)
    |> guard_other(open_id, deck.chosen)
  end

  # A change heard live may put a card where another or none stood, with no card in the address:
  # nobody pressed for it, so it is guarded. After an answer given elsewhere the answered card is
  # held first, and `open_next/3` guards the next one.
  defp guard_other(%{assigns: %{held: nil}} = socket, open_id, %{id: id}) when id != open_id do
    Press.over_soon(self(), id)
    Press.guard(socket, id)
  end

  defp guard_other(socket, _open_id, _same_or_none), do: socket

  # A waiting card that left the Waiting tab because someone else answered it shows the answer in
  # its place for a moment, as one answered here does, before it goes. One that ended, or is not
  # in the deck's reach any more, just leaves.
  defp settle_answered_elsewhere(
         %{assigns: %{tab: %{key: "waiting"}}} = socket,
         before,
         open_id,
         deck
       ) do
    still = MapSet.new(deck.cards, & &1.id)

    gone =
      for {card, at} <- Enum.with_index(before),
          card.state == :open,
          card.id not in still,
          card.id not in socket.assigns.shown_answer,
          do: {card, at}

    case gone do
      [] -> socket
      _gone -> socket |> tell_ended(open_id, deck) |> answered_elsewhere(gone, open_id)
    end
  end

  defp settle_answered_elsewhere(socket, _before, _open_id, _deck), do: socket

  # The card open on the page went because its agent took it back, or its call can't happen any
  # more: why, in a toast, from
  # the newest ended cards the deck just read.
  defp tell_ended(socket, open_id, deck) do
    case Enum.find(deck.lately, &(&1.id == open_id and &1.state in [:taken_back, :cancelled])) do
      nil -> socket
      card -> Toast.push(socket, :warn, lately_then(card) <> ".")
    end
  end

  defp answered_elsewhere(socket, gone, open_id) do
    user = socket.assigns.current_user
    ids = Enum.map(gone, fn {card, _at} -> card.id end)

    answers =
      :deck_answered
      |> query(actor: user, tenant: user.site_id)
      |> Ash.Query.load(Parts.run_loads())
      |> Ash.Query.filter(id in ^ids)
      |> Ash.read!(actor: user, tenant: user.site_id, page: false)
      |> with_people(user)
      |> Map.new(&{&1.id, &1})

    Enum.reduce(gone, socket, fn {card, at}, acc ->
      case answers[card.id] do
        nil ->
          acc

        answered ->
          acc
          |> tell_answered(answered, open_id, user.id)
          |> hold_open(card.id, open_id)
          |> start_settling(card, at, answered_by_other(answered, user.id))
      end
    end)
  end

  # The card open on the page gives its place to the next one: who answered it, and what.
  defp tell_answered(socket, %{id: id} = answered, id, me) do
    who = if answered.answered_by_id != me, do: Parts.person(answered.answered_by)
    Toast.push(socket, :info, answered_words(who, answered.answer_kind, answered.title))
  end

  defp tell_answered(socket, _another, _open_id, _me), do: socket

  # `who` is nil for the person who reads it; "answered" says no more than that it was.
  defp answered_words(nil, :answered, title),
    do: gettext("You answered \"{$title}\" somewhere else.", title: title)

  defp answered_words(nil, kind, title),
    do:
      gettext("You answered \"{$title}\" somewhere else: {$answer}.",
        title: title,
        answer: Parts.answer_entry(kind).label
      )

  defp answered_words(who, :answered, title),
    do: gettext("{$name} answered \"{$title}\".", name: who, title: title)

  defp answered_words(who, kind, title),
    do:
      gettext("{$name} answered \"{$title}\": {$answer}.",
        name: who,
        title: title,
        answer: Parts.answer_entry(kind).label
      )

  defp answered_by_other(%{answered_by_id: me} = answered, me),
    do: %{kind: answered.answer_kind, words: nil}

  defp answered_by_other(answered, _me) do
    words =
      gettext("{$answer} by {$name}.",
        answer: Parts.answer_entry(answered.answer_kind).label,
        name: Parts.person(answered.answered_by)
      )

    %{kind: answered.answer_kind, words: words}
  end

  defp shown_cards(%{assigns: %{deck: %{ok?: true, result: %{cards: cards}}}}), do: cards
  defp shown_cards(_socket), do: []

  defp tell_new(socket, []), do: socket

  defp tell_new(socket, [card | _]) do
    Toast.push(socket, :warn, gettext("A new decision waits: {$title}", title: card.title),
      patch: address(socket.assigns.picks, %{"tab" => "waiting", "card" => card.id}),
      link_label: gettext("Open it")
    )
  end

  ## Doing it

  defp approve(socket, card) do
    answered(socket, card, %{"answer" => "approved"}, fn ->
      Card.answered_text(card, :approved)
    end)
  end

  defp deck_missing(%{assigns: %{deck: %{ok?: true, result: %{missing: missing}}}}), do: missing
  defp deck_missing(_socket), do: []

  defp answered(socket, card, answer, words), do: answered(socket, card, answer, %{}, words)

  defp answered(%{assigns: %{settling: settling}} = socket, %{id: id}, _answer, _extra, _words)
       when is_map_key(settling, id),
       do: socket

  defp answered(socket, %{state: state} = card, _answer, _extra, _words) when state != :open,
    do: Toast.push(socket, :error, CardForm.settled_text(card, socket.assigns.current_user))

  defp answered(socket, card, answer, extra, words) do
    actor = CardForm.answering(socket.assigns.current_user, card)

    case Scope.update(card, :answer, Map.put(extra, :answer, answer), actor) do
      {:ok, done} ->
        after_answer(
          socket,
          %{
            card_id: done.id,
            run_id: done.run_id,
            workflow_id: done.workflow_id,
            purpose: done.purpose,
            decision: done.decision
          },
          answer_kind(answer),
          words.()
        )

      {:error, error} ->
        toast_refusal(socket, error)
    end
  end

  # What follows an answer, given on the card or in one of its windows' forms: it is counted, the
  # windows close, a toast offers to follow the run and the card shows its answer for a moment
  # (`settling/4`) before the page opens the next one (`{:settle, id}`, `move_on/2`). The answer
  # is never followed by a jump: the person sees the card answered first.
  defp after_answer(socket, %{card_id: id} = done, kind, words) do
    :telemetry.execute(@answered_event, %{count: 1}, %{
      wait_id: id,
      kind: kind,
      user_id: socket.assigns.current_user.id
    })

    socket
    |> Windows.close(@reject)
    |> Windows.close(@changes)
    |> assign(:choice, nil)
    |> Toast.push(answer_tone(kind), words, follow(done))
    |> settling(id, %{kind: answer_atom(kind), words: words})
  end

  defp answer_atom("approved"), do: :approved
  defp answer_atom("rejected"), do: :rejected
  defp answer_atom("changes"), do: :changes
  defp answer_atom(_answered), do: :answered

  # The toast's tone follows the answer: approved green, rejected rose, changes indigo.
  defp answer_tone("rejected"), do: :error
  defp answer_tone("changes"), do: :info
  defp answer_tone(_approved), do: :ok

  # Starts the moment a card shows its answer: the card of the list (when the deck lists it) and
  # the card's side take the answer's colour, and `{:settle, id}` comes after `settle_ms/0`. `at`
  # is the card's place in the list, nil for one the list does not show. A card's answer shows once
  # (`shown_answer`), however late the deck's own read follows it.
  defp start_settling(socket, card, at, answer) do
    Process.send_after(self(), {:settle, card.id}, settle_ms())

    entry = Map.merge(answer, %{card: card, at: at, phase: :showing})

    socket
    |> update(
      :settling,
      &(&1
        |> Map.reject(fn {_id, entry} -> Map.has_key?(entry, :done) end)
        |> Map.put(card.id, entry))
    )
    |> update(:shown_answer, &MapSet.put(&1, card.id))
  end

  # The card answered here, found in the deck (in the list, else as the chosen one).
  defp settling(socket, id, answer) do
    cards = shown_cards(socket)

    case {Enum.find_index(cards, &(&1.id == id)), socket.assigns.deck} do
      {nil, %{ok?: true, result: %{chosen: %{id: ^id} = chosen}}} ->
        socket |> hold(id) |> start_settling(chosen, nil, answer)

      {nil, _unread} ->
        start_settling(socket, %{id: id, site_id: nil, decision: nil}, nil, answer)

      {at, _deck} ->
        socket |> hold(id) |> start_settling(Enum.at(cards, at), at, answer)
    end
  end

  # Holds the card answered elsewhere when it was the one open beside the list with no card in
  # the address, since the deck read after the answer has already chosen the next one.
  defp hold_open(socket, id, id), do: hold(socket, id)
  defp hold_open(socket, _id, _open_id), do: socket

  # Holds the card answered here when it is the one chosen with no card in the address.
  defp hold(%{assigns: %{card_id: nil}} = socket, id), do: assign(socket, :held, id)
  defp hold(socket, _id), do: socket

  defp settle_ms, do: Application.get_env(:mishka_automation, :decision_settle_ms, @settle_ms)

  # The fold's own time, and a little for the browser to end it.
  defp fold_ms,
    do: Application.get_env(:mishka_automation, :decision_fold_ms, Parts.fold_ms() + 40)

  # The card shown its answer long enough: it fades and folds out of the list in its place (its
  # row's `leaving`), and when it was the one open beside it the page opens the next waiting card
  # at once, or says nothing waits. Its side keeps the answer (`done`) until the deck is read again
  # with the next card, so the answered card never shows its buttons again in between.
  # `{:folded, id}` follows when the fold is over.
  defp move_on(socket, id, %{card: answered} = entry) do
    next = next_card(socket, answered, id)
    chosen? = id in [socket.assigns.held, chosen_id(socket)]
    entry = if chosen?, do: Map.put(entry, :done, true), else: entry

    Process.send_after(self(), {:folded, id}, fold_ms())

    socket
    |> update(:settling, &Map.put(&1, id, %{entry | phase: :leaving}))
    |> then(&if(chosen?, do: open_next(&1, answered, next), else: &1))
  end

  # The fold is over: the card leaves the page's list for good. The side of the chosen one keeps
  # its answer until the next card is read.
  defp fold_away(socket, id, %{done: true} = entry) do
    socket
    |> update(:settling, &Map.put(&1, id, %{entry | phase: :gone}))
    |> without_card(id)
  end

  defp fold_away(socket, id, _entry) do
    socket
    |> update(:settling, &Map.delete(&1, id))
    |> without_card(id)
  end

  defp chosen_id(%{assigns: %{deck: %{ok?: true, result: %{chosen: %{id: id}}}}}), do: id
  defp chosen_id(_socket), do: nil

  defp chosen_run_state(%{assigns: %{deck: %{ok?: true, result: %{chosen: %{} = card}}}}),
    do: card.run_state

  defp chosen_run_state(_socket), do: nil

  # An answer typed for a card that was answered or ended meanwhile is no longer drawn.
  defp answer_typed?(%{dirty_inline: dirty} = assigns),
    do: MapSet.member?(dirty, "question-#{chosen_open(assigns)}")

  defp chosen_open(%{deck: %{ok?: true, result: %{chosen: %{state: :open, id: id}}}}), do: id
  defp chosen_open(_assigns), do: nil

  defp open_next(socket, _answered, nil) do
    socket
    |> assign(:arrived, :empty)
    |> push_patch(to: address(socket.assigns.picks, %{"tab" => "waiting"}), replace: true)
  end

  defp open_next(socket, answered, next) do
    arrived = %{id: next.id, same_site?: next.site_id == answered.site_id}

    socket
    |> assign(:arrived, Map.merge(arrived, awaited_run(answered, next)))
    |> Press.guard(next.id)
    |> push_patch(
      to: address(socket.assigns.picks, %{"tab" => "waiting", "card" => next.id}),
      replace: true
    )
  end

  # The run whose next card the page still waits for: the answered card's, when what opens is not of it.
  defp awaited_run(%{run_id: run_id}, %{run_id: run_id}), do: %{}

  defp awaited_run(%{run_id: run_id}, %{id: id}) when is_binary(run_id) do
    Process.send_after(self(), {:let_run_go, id}, run_asks_ms())
    %{run_id: run_id}
  end

  defp awaited_run(_answered, _next), do: %{}

  defp run_asks_ms,
    do: Application.get_env(:mishka_automation, :decision_run_asks_ms, @run_asks_ms)

  # The answered run's next card in the place of `open_id`, which the page opened by itself. What the
  # person has begun there, or opened since, stays.
  defp open_run_card(%{assigns: %{arrived: %{id: open_id}}} = socket, open_id, id) do
    with false <- answer_typed?(socket.assigns),
         %{} = card <- Enum.find(shown_cards(socket), &(&1.id == id and &1.state == :open)) do
      open_next(socket, card, card)
    else
      _begun_or_gone -> socket
    end
  end

  defp open_run_card(socket, _open_id, _id), do: socket

  # The deck without a card the page has let go, so it does not come back for the moment before
  # the deck's own read follows the answer.
  defp without_card(%{assigns: %{deck: %{ok?: true, result: result} = deck}} = socket, id) do
    cards = Enum.reject(result.cards, &(&1.id == id))
    assign(socket, :deck, %{deck | result: %{result | cards: cards}})
  end

  defp without_card(socket, _id), do: socket

  # Where the answer's toast leads: the run, the workflow's level for a level card, the log an
  # alert's card came from, the note a share request's card approved, or the budget or provider
  # whose cap a card asked to raise.
  defp follow(%{purpose: :alert, decision: %{"link" => link} = card}) when is_binary(link),
    do: [navigate: link, link_label: alert_link(card)]

  # A note kept narrow may be its owner's alone, so its page may not open for who decided.
  defp follow(%{purpose: :share, answer_kind: :approved, decision: %{"link" => link}})
       when is_binary(link),
       do: [navigate: link, link_label: gettext("Open the note")]

  defp follow(%{purpose: :cap, decision: %{"link" => link}}) when is_binary(link),
    do: [navigate: link, link_label: gettext("Open its cap")]

  defp follow(%{purpose: :extension, decision: %{"link" => link}} = card) when is_binary(link) do
    label =
      if Parts.coding_job_path(card),
        do: gettext("Open the coding job"),
        else: gettext("Open its page")

    [navigate: link, link_label: label]
  end

  defp follow(%{run_id: nil, workflow_id: id}) when is_binary(id),
    do: [navigate: Routes.workflow_path(id, "trust"), link_label: gettext("Open its level")]

  defp follow(%{run_id: run_id}) when is_binary(run_id),
    do: [navigate: Routes.run_path(run_id), link_label: gettext("Follow the run")]

  defp follow(_card), do: []

  # The card of one failed receipt opens that receipt (`MishkaAutomation.Alert.OnReceipts`).
  defp alert_link(%{"failure" => failure}) when is_binary(failure),
    do: gettext("Open the receipt")

  defp alert_link(_card), do: gettext("Open the log")

  defp answer_kind(%{"answer" => kind}) when is_binary(kind), do: kind
  defp answer_kind(_form), do: "answered"

  defp open_window(socket, card, window) do
    socket
    |> assign(:window_card, {window, card})
    |> update(:round, &(&1 + 1))
    |> Windows.open(window)
  end

  defp given(socket, id) do
    case socket.assigns.current_user
         |> find_card(id)
         |> List.wrap()
         |> with_people(socket.assigns.current_user) do
      [given] ->
        socket
        |> Windows.close(@give)
        |> Toast.push(
          :info,
          gettext("Given to {$name}. It stays in your deck until someone answers.",
            name: Parts.person(given.given_to)
          ),
          undo: {:take_back, given.id}
        )
        |> refresh()

      [] ->
        socket |> Windows.close(@give) |> refresh()
    end
  end

  defp toast_refusal(socket, error),
    do: Toast.push(socket, :error, error_text(error))

  # The refusal's own sentence, its `%{...}` filled from its vars (`MishkaGervaz.Errors`).
  defp error_text(%{errors: [first | _]}), do: error_text(first)

  defp error_text(%{message: message} = error) when is_binary(message),
    do: Errors.extract_error_message(error)

  defp error_text(_error), do: gettext("This card could not be answered.")

  # The waiting card to open after `answered`: the one of the same run first, then of the same site
  # and workflow, then of the same site, then the first of any. A card still showing its own answer
  # is not one.
  defp next_card(socket, answered, answered_id) do
    case socket.assigns.deck do
      %{ok?: true, result: %{cards: cards}} ->
        waiting = Enum.filter(cards, &(&1.state == :open and &1.id != answered_id))
        waiting = Enum.reject(waiting, &Map.has_key?(socket.assigns.settling, &1.id))

        Enum.find(waiting, &same_run?(&1, answered)) ||
          Enum.find(waiting, &(same_site?(&1, answered) and same_workflow?(&1, answered))) ||
          Enum.find(waiting, &same_site?(&1, answered)) || List.first(waiting)

      _unread ->
        nil
    end
  end

  defp same_run?(%{run_id: run_id}, %{run_id: run_id}) when is_binary(run_id), do: true
  defp same_run?(_card, _answered), do: false

  defp same_site?(%{site_id: site}, %{site_id: site}), do: true
  defp same_site?(_card, _answered), do: false

  defp same_workflow?(%{decision: %{"workflow_id" => id}}, %{decision: %{"workflow_id" => id}})
       when is_binary(id),
       do: true

  defp same_workflow?(_card, _answered), do: false

  defp take_back(socket, id) do
    with_card_socket(socket, id, fn card ->
      case Scope.update(
             card,
             :take_back,
             CardForm.answering(socket.assigns.current_user, card)
           ) do
        {:ok, _back} ->
          socket
          |> Toast.push(:info, back_words(card, socket.assigns.current_user))
          |> refresh()

        {:error, error} ->
          toast_refusal(socket, error)
      end
    end)
  end

  defp back_words(%{given_by_id: id}, %{id: id}), do: gettext("The card is only yours again.")
  defp back_words(_card, _user), do: gettext("The card is no longer given to anyone.")

  # The card of a failed group takes one of its own three ways.
  defp recover(socket, card, way, params) do
    case way in Recover.ways() do
      true ->
        answered(socket, card, Parts.recover_answer(way, params), fn ->
          Recover.then_line(way) <> "."
        end)

      false ->
        socket
    end
  end

  defp answer(socket, _card, nil),
    do: Toast.push(socket, :warn, gettext("Pick one of the three answers first."))

  defp answer(socket, card, form),
    do: answered(socket, card, %{"answer" => form}, fn -> answered_words(card, form) end)

  defp answer_of(card, choice) do
    case Parts.options(card) do
      {name, _options} when is_binary(choice) and choice != "" -> %{name => choice}
      _fields_or_none -> nil
    end
  end

  defp answered_words(%{purpose: :cap}, _form),
    do: gettext("The cap is raised. Its model calls go on.")

  defp answered_words(%{purpose: :extension}, _form),
    do: gettext("Answered. The extension that asked was told.")

  defp answered_words(card, form) do
    label =
      case Parts.options(card) do
        {name, options} ->
          Enum.find_value(options, form[name], &(&1.value == form[name] && &1.label))

        nil ->
          Enum.map_join(form, ", ", fn {_key, value} -> to_string(value) end)
      end

    gettext("Answered: \"{$option}\". The run goes on.", option: label)
  end

  ## Helpers

  defp with_card(socket, id, fun) do
    {:noreply, with_card_socket(socket, id, fun)}
  end

  defp with_card_socket(socket, id, fun) do
    %{current_user: user} = socket.assigns

    case find_card(user, id) do
      nil -> Toast.push(socket, :warn, gettext("This card is not here any more."))
      card -> fun.(card)
    end
  end

  # The card an answering button was pressed on, only while it is still what the person read
  # (`Press`): a press on a card that is guarded does nothing, and one that changed is shown again.
  # It is compared as the person reads it (`as_read/2`), and answered as it is kept.
  defp with_read_card(socket, params, fun) do
    %{guarded: guarded, current_user: user} = socket.assigns

    with_card(socket, params["id"] || params["card"], fn card ->
      cond do
        Press.guarded?(guarded, card) -> socket
        card.state != :open -> fun.(card)
        card |> as_read(user) |> Press.read?(params["version"]) -> fun.(card)
        true -> changed(socket)
      end
    end)
  end

  defp vouch_title,
    do:
      gettext(
        ~s("I read it, go on" approves this, and nobody is asked again about these words in this run. "Approve" is for this one only.)
      )

  # A yes to a card of a class that is confirmed first asks in a window, which then sends `event`.
  defp sure(socket, card, params, event, yes) do
    case CardClass.fetch(card.card_class).info().confirm do
      nil ->
        yes.()

      confirm ->
        d = card.decision || %{}

        body =
          gettext("{$risk} This cannot be taken back from here.",
            risk: Parts.risk(d) || d["why"] || ""
          )

        Ask.ask(
          socket,
          [title: confirm.title, body: body, confirm_label: confirm.ok, tone: :info],
          card,
          event,
          pressed(card, params)
        )
    end
  end

  defp vouch(socket, card) do
    answered(socket, card, %{"answer" => "approved", "vouch" => true}, fn ->
      gettext("Approved. The rest of this run goes by its level.")
    end)
  end

  # What a confirming window sends once it is pressed: the card, and what was read of it.
  defp pressed(card, params), do: %{"id" => card.id, "version" => params["version"]}

  defp changed(socket) do
    socket
    |> Toast.push(:warn, Press.changed_text())
    |> refresh()
  end

  defp find_card(user, id) do
    actor = CardForm.everywhere(user)
    opts = [actor: actor, tenant: actor.site_id]

    Enum.find_value([:deck_waiting, :deck_answered, :deck_expired], fn action ->
      MayAnswer.by_address()
      |> Ash.Query.for_read(action, %{}, opts)
      |> Ash.Query.filter(id == ^id)
      |> Ash.read!(opts ++ [page: false])
      |> with_people(user)
      |> List.first()
    end)
  end

  ## What the template draws

  # Whose defaults a save of the window writes, said before it: a master on All sites writes every
  # site's.
  defp rules_for(%{site_id: nil}),
    do:
      gettext(
        "You are on All sites: a save sets the defaults of every site. A site that set its own keeps them, and a workflow can set its own."
      )

  defp rules_for(%{site_id: site_id} = user) do
    with true <- AdminSite.master?(user),
         {:ok, %{name: name}} <- SiteState.get(site_id) do
      gettext("The defaults for every card on {$site}. A workflow can set its own.", site: name)
    else
      _their_own_site ->
        gettext("The defaults for every card on this site. A workflow can set its own.")
    end
  end

  defp deck_counts(%{ok?: true, result: %{counts: counts}}), do: counts
  defp deck_counts(_deck), do: nil

  # A card of one's own opens in the panel; another person's answer and an ended card in a drawer.
  defp pick_event(%{state: :open}, _me), do: "pick"
  defp pick_event(%{state: :answered, answered_by_id: me}, me), do: "pick"
  defp pick_event(_card, _me), do: "open_card"

  # A deck the picks narrowed (Assigned to me, a site, a workflow) says what narrowed it, never
  # that nothing waits anywhere: cards outside the picks may well wait.
  defp narrowed?(picks), do: map_size(picks) > 0

  defp narrowed_title(%{"urgent" => "1"}), do: gettext("No urgent card here")
  defp narrowed_title(%{"mine" => "1"}), do: gettext("Nothing assigned to you")

  defp narrowed_title(%{"site" => _site, "workflow" => _workflow}),
    do: gettext("No card matches this site and workflow")

  defp narrowed_title(%{"workflow" => _workflow}), do: gettext("No card matches this workflow")
  defp narrowed_title(_picks), do: gettext("No card matches this site")

  defp pick_class(on?) do
    [
      "inline-flex min-h-7 items-center whitespace-nowrap border-0 border-b-2 border-solid px-0.5 text-[11.5px] font-bold leading-[normal] no-underline pointer-coarse:min-h-11",
      if(on?,
        do: "border-[#5b57d6] text-[#17161a]",
        else: "border-transparent text-[#6f6d68] hover:text-[#17161a]"
      )
    ]
  end

  defp narrowed_text, do: gettext("Only the cards that match what you picked show here.")

  # The deck's address on the same tab with no pick: every card the person may see.
  defp everything_address(tab), do: address(%{"tab" => tab && tab.key})

  defp empty_list_title(tab, picks) do
    case narrowed?(picks) do
      true -> narrowed_title(picks)
      false -> empty_list_title(tab)
    end
  end

  defp empty_list_title(%{key: "answered"}), do: gettext("You answered nothing yet today")
  defp empty_list_title(%{key: "expired"}), do: gettext("No card ended without an answer")
  defp empty_list_title(_tab), do: gettext("Nothing waits for you")

  defp empty_list_text(tab, picks) do
    case narrowed?(picks) do
      true -> narrowed_text()
      false -> empty_list_text(tab)
    end
  end

  defp empty_list_text(%{key: "answered"}),
    do: gettext("Cards you answer show here with what happened next.")

  defp empty_list_text(%{key: "expired"}),
    do:
      gettext(
        "A card that ends with no answer, or that its agent takes back, shows here with what followed."
      )

  defp empty_list_text(_tab),
    do: gettext("Every card is answered. New ones show here the moment a run asks.")

  defp none_narrowed?(deck, picks), do: deck.cards == [] and narrowed?(picks)

  # `card_id` is the card the address names: with none chosen it is one no tab holds.
  defp none_title(tab, deck, picks, card_id) do
    cond do
      deck.ended -> ended_title(deck.ended.card)
      is_binary(card_id) -> gettext("This card is not here")
      none_narrowed?(deck, picks) -> narrowed_title(picks)
      true -> none_title(tab, deck)
    end
  end

  # Where the button of an empty side leads, and its words. A card that is not here may have ended, so
  # its button opens the ended ones; the words are the same whether it is gone or not the reader's.
  defp none_switch(%{key: key}, %{ended: nil}, card_id)
       when is_binary(card_id) and key != "expired",
       do: {"expired", gettext("See what expired")}

  defp none_switch(%{key: "waiting"}, _deck, _card_id),
    do: {"answered", gettext("See what was answered")}

  defp none_switch(_tab, _deck, _card_id), do: {"waiting", gettext("See what waits")}

  defp none_text(tab, deck, picks, card_id, user) do
    cond do
      deck.ended ->
        ended_text(deck.ended, user)

      is_binary(card_id) ->
        RecordSite.why(user, gettext("It is gone, or it is not yours to answer."))

      none_narrowed?(deck, picks) ->
        narrowed_text()

      true ->
        none_text(tab, deck)
    end
  end

  defp ended_title(%{run_state: :cancelled}), do: gettext("This card's run was stopped")

  defp ended_title(%{run_state: state}) when state in [:failed, :succeeded, :warned],
    do: gettext("This card's run ended without an answer")

  defp ended_title(_going_on), do: gettext("This card is not asked any more")

  defp ended_text(%{card: %{run_state: :cancelled}, run: run, stopped_by: name}, user),
    do:
      gettext("{$who}. Nobody has to answer it any more.",
        who: RunParts.stopped_why(run, user, name)
      ) <> stopped_for(run)

  defp ended_text(%{card: %{run_state: state}}, _user)
       when state in [:failed, :succeeded, :warned],
       do: gettext("Nobody has to answer it any more.")

  defp ended_text(_going_on, _user), do: gettext("Its run went on without an answer.")

  defp stopped_for(%{error: why}) when is_binary(why) and why != "",
    do: " " <> gettext("Why: {$reason}", reason: MishkaAutomation.Engine.Errors.readable(why))

  defp stopped_for(_run), do: ""

  defp lately_empty_title(picks) do
    case narrowed?(picks) do
      true -> narrowed_title(picks)
      false -> gettext("Nothing was answered yet")
    end
  end

  defp lately_empty_text(picks) do
    case narrowed?(picks) do
      true -> narrowed_text()
      false -> gettext("Cards show here with what happened next once they are answered.")
    end
  end

  defp none_title(%{key: "expired"}, deck),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$n} card ended without an answer}}\n* {{{$n} cards ended without an answer}}",
        n: count_words(deck.counts.expired),
        count: deck.counts.expired
      )

  defp none_title(%{key: "answered"}, deck),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} card was answered}}\n* {{{$count} cards were answered}}",
        count: deck.counts.answered
      )

  defp none_title(_tab, _deck), do: gettext("The deck is empty")

  defp none_text(%{key: "expired"}, _deck),
    do:
      gettext(
        "Press one on the left to see what followed: each step says what it does when nobody answers."
      )

  defp none_text(%{key: "answered"}, %{summary: %{kinds: kinds, half: half}}) do
    counts =
      gettext(
        "{$approved} were approved, {$changes} went back for changes and {$rejected} were rejected.",
        approved: Map.get(kinds, :approved, 0) + Map.get(kinds, :answered, 0),
        changes: Map.get(kinds, :changes, 0),
        rejected: Map.get(kinds, :rejected, 0)
      )

    within =
      if half,
        do: " " <> gettext("Half of them were answered within {$time}.", time: within(half)),
        else: ""

    counts <>
      within <>
      " " <>
      gettext("Press one on the left to see who answered, where, and what happened next.")
  end

  defp none_text(_tab, _deck),
    do:
      gettext(
        "No run is waiting for a person right now. This page fills by itself when one asks."
      )

  # "Two", not "2": the design spells a small count in the empty panel's title.
  defp count_words(count) when count in 1..10,
    do:
      Enum.at(
        [
          gettext("One"),
          gettext("Two"),
          gettext("Three"),
          gettext("Four"),
          gettext("Five"),
          gettext("Six"),
          gettext("Seven"),
          gettext("Eight"),
          gettext("Nine"),
          gettext("Ten")
        ],
        count - 1
      )

  defp count_words(count), do: Localized.number(count)

  defp within(seconds) when seconds < 60,
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 second}}\n* {{{$count} seconds}}",
        count: seconds
      )

  defp within(seconds) when seconds < 3600,
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 minute}}\n* {{{$count} minutes}}",
        count: div(seconds, 60)
      )

  defp within(seconds),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 hour}}\n* {{{$count} hours}}",
        count: div(seconds, 3600)
      )

  defp lately_cols,
    do: "grid-cols-[minmax(0,1.5fr)_minmax(0,1.1fr)_150px_170px_70px_minmax(0,1.4fr)]"

  # Why a cancelled card ended stands beside it, under "Then".
  defp via(%{state: :cancelled}), do: nil

  defp via(%{state: state} = card) when state in [:expired, :taken_back],
    do: Parts.unanswered_text(card)

  defp via(%{answered_in: platform}) when is_binary(platform) do
    case MishkaAutomation.Plugins.fetch(:platforms, platform) do
      {:ok, module} -> gettext("from {$chat}", chat: module.info().label)
      :error -> gettext("from a chat")
    end
  end

  defp via(%{card_class: "risk"}), do: gettext("in the admin, a risky action")
  defp via(_card), do: gettext("in the admin")

  defp lately_waited(%{state: state, until: %DateTime{} = until, inserted_at: at})
       when state in [:expired, :taken_back, :cancelled],
       do: Parts.waited(DateTime.diff(until, at))

  defp lately_waited(card), do: Parts.waited(card.waited_seconds)

  # `until` is when it ended: what takes a card back or ends it writes the moment there.
  # A card an extension asked holds no call.
  defp never_answered(%{decision: %{"withdrawn" => _why}}, times),
    do: gettext("It ended {$ago}, after {$waited}. Nobody has to answer it any more.", times)

  defp never_answered(_call, times),
    do:
      gettext(
        "It ended {$ago}, after {$waited}. The call never ran, and nobody can answer it any more.",
        times
      )

  defp lately_then(%{state: :expired, decision: decision}), do: Card.expired_text(decision)
  defp lately_then(%{state: :taken_back} = card), do: Card.taken_back_text(card)
  defp lately_then(%{state: :cancelled} = card), do: Card.gone_text(card)

  defp lately_then(card), do: card.then_text

  defp by_name(%{answered_by_id: me}, me), do: gettext("You")
  defp by_name(card, _me), do: Parts.person(card.answered_by)

  defp drawer_title({:look, %{decision: %{"look" => %{"title" => title}}}}) when is_binary(title),
    do: title

  defp drawer_title({_kind, card}), do: card.title
  defp drawer_title(_none), do: ""

  defp drawer_icon({:card, card}), do: Parts.state_entry(card).icon
  defp drawer_icon(_look), do: "doc"

  defp drawer_tone({:card, card}), do: drawer_tone_name(Parts.state_entry(card).tone)
  defp drawer_tone(_look), do: :info

  defp drawer_tone_name(:bad), do: :danger
  defp drawer_tone_name(tone), do: tone

  defp drawer_chips({:card, card} = drawer),
    do: [{drawer_tone(drawer), Parts.state_entry(card).label}]

  defp drawer_chips(_drawer), do: []

  defp drawer_sub({:look, card} = drawer, _me),
    do: if(drawer_title(drawer) == card.title, do: made_by(card), else: said_by(card))

  defp drawer_sub({:card, %{state: :answered, answered_by_id: me} = card}, me),
    do: gettext("Answered by you {$ago}", ago: WorkflowParts.ago(card.answered_at))

  defp drawer_sub({:card, card}, _me), do: made_by(card)
  defp drawer_sub(_none, _me), do: ""

  defp made_by(card) do
    d = card.decision || %{}

    [Asker.text(card), d["workflow_name"], d["project_name"]]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end

  defp said_by(card),
    do: [card.title, Asker.text(card)] |> Enum.reject(&is_nil/1) |> Enum.join(" · ")

  attr(:card, :map, required: true)
  attr(:class, :any, default: nil)

  defp look_button(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="look"
      phx-value-id={@card.id}
      class={[
        "cursor-pointer border-0 bg-transparent py-0 text-[12px] font-extrabold leading-[normal] text-[#4f4bcc]",
        @class || "px-0"
      ]}
      data-testid="chosen-look"
    >
      {@card.decision["look"]["label"]}
    </button>
    """
  end

  # What the card shows itself needs no second button beside its chips.
  defp own_look?(%{"look" => %{} = look}), do: look["on_card"] != true
  defp own_look?(_decision), do: false

  defp look_note(%{purpose: :share}), do: gettext("A yes shares exactly this note.")

  defp look_note(%{decision: %{"level_gate" => true, "look" => %{"on_card" => true}}}),
    do: gettext("This is what the step does with it once you let it run.")

  defp look_note(%{decision: %{"look" => %{"on_card" => true}}}),
    do:
      gettext(
        "This is what the run holds at this step. The steps after the card may use it or not, as the workflow says."
      )

  defp look_note(%{purpose: :hub}),
    do: gettext("A yes runs the tool with exactly these values, once.")

  defp look_note(_card),
    do:
      gettext(
        "This is exactly what the run will use. Nothing changes between this view and the action."
      )

  defp drawer_workflow({:card, %{decision: %{} = decision}}), do: shown_workflow(decision)
  defp drawer_workflow(_drawer), do: nil

  # The draft behind a card of the page editor's assistant is hidden: it has no page to open.
  defp shown_workflow(%{"assistant_for" => id}) when is_binary(id), do: nil
  defp shown_workflow(decision), do: decision["workflow_id"]

  attr(:drawer, :any, required: true)
  attr(:me, :string, required: true)

  defp drawer_body(%{drawer: {:look, card}} = assigns) do
    decision = card.decision || %{}

    assigns =
      assign(assigns,
        card: card,
        look: decision["look"] || %{},
        links?: (decision["touched"] || []) == []
      )

    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="drawer-look">
      <Draft.draft :if={@look["text"]} text={@look["text"]} links?={@links?} />
      <Components.drawer_section
        :for={row <- @look["rows"] || []}
        title={row["name"]}
        testid="drawer-look-row"
      >
        <Draft.draft :if={@look["on_card"]} text={row["value"]} links?={@links?} />
        <p
          :if={!@look["on_card"]}
          class="m-0 whitespace-pre-wrap text-[12.5px] font-medium leading-5 text-[#3a382f] [overflow-wrap:anywhere]"
          phx-no-format
        >{row["value"]}</p>
      </Components.drawer_section>
      <div
        :if={@look["code"]}
        class={[Components.dark_block_class(), "rounded-xl px-[13px] py-[11px]"]}
      >
        <div class="mb-1.5 flex items-center justify-between gap-2">
          <span class="text-[10.5px] font-bold leading-[1.45] text-[#a5a1ff]">
            {@look["code_title"]}
          </span>
          <button
            id={"look-copy-#{@card.id}"}
            type="button"
            phx-hook="CopyToClipboard"
            data-copy={@look["code"]}
            data-testid="drawer-look-copy"
            class="group h-[22px] rounded-md border border-[#3a3840] px-2 text-[10.5px] font-bold text-[#c9c7d1] hover:text-white"
          >
            <span class="group-data-[copied]:hidden">{gettext("Copy")}</span>
            <span class="hidden group-data-[copied]:inline">{gettext("Copied")}</span>
          </button>
        </div>
        <div
          class={[
            Components.mono_font(),
            "whitespace-pre-wrap text-[11.5px] leading-[1.6] [overflow-wrap:anywhere] text-[#e8e6f0]"
          ]}
          phx-no-format
        >{@look["code"]}</div>
      </div>
      <Components.drawer_note>
        {look_note(@card)}
      </Components.drawer_note>
    </div>
    """
  end

  defp drawer_body(%{drawer: {:card, %{state: state} = card}} = assigns)
       when state in [:taken_back, :cancelled] do
    assigns = assign(assigns, :card, card)

    ~H"""
    <div
      class="flex flex-col gap-[18px]"
      data-testid={if(@card.state == :cancelled, do: "drawer-gone", else: "drawer-taken-back")}
    >
      <Parts.veiled card={@card} />
      <Components.drawer_section title={gettext("What happened")}>
        <p class="m-0 text-[12.5px] font-medium leading-5 text-[#3a382f] [overflow-wrap:anywhere]">
          {lately_then(@card)}. {never_answered(@card,
            ago: WorkflowParts.ago(@card.until),
            waited: Parts.waited(@card.until && DateTime.diff(@card.until, @card.inserted_at))
          )}
        </p>
      </Components.drawer_section>
      <Parts.added_lines card={@card} />
      <Components.drawer_section title={gettext("Who was asked")}>
        <Components.drawer_rows rows={[
          {gettext("People"), People.who(@card), nil},
          {gettext("Reminders sent"), @card.reminders_sent, "drawer-reminders"}
        ]} />
      </Components.drawer_section>
    </div>
    """
  end

  defp drawer_body(%{drawer: {:card, %{state: :expired} = card}} = assigns) do
    assigns = assign(assigns, :card, card)

    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="drawer-expired">
      <Parts.veiled card={@card} />
      <Components.drawer_section title={gettext("What happened")}>
        <p class="m-0 text-[12.5px] font-medium leading-5 text-[#3a382f]">
          {gettext("Nobody answered in time: it ended {$ago}, after {$waited}.",
            ago: WorkflowParts.ago(@card.until),
            waited: Parts.waited(@card.until && DateTime.diff(@card.until, @card.inserted_at))
          )}
          <span data-testid="drawer-expired-then">{Card.expired_text(@card.decision)}.</span>
        </p>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("Who was asked")}>
        <Components.drawer_rows rows={[
          {gettext("People"), People.who(@card), nil},
          {gettext("Reminders sent"), @card.reminders_sent, "drawer-reminders"}
        ]} />
      </Components.drawer_section>
    </div>
    """
  end

  defp drawer_body(%{drawer: {:card, card}} = assigns) do
    assigns = assign(assigns, :card, card)

    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="drawer-answer">
      <Parts.veiled card={@card} />
      <Components.drawer_section title={gettext("The answer")}>
        <Components.drawer_rows rows={[
          {gettext("Answer"), Parts.state_entry(@card).label, nil},
          {gettext("By"), by_name(@card, @me), nil},
          {gettext("Where"), via(@card), nil},
          {gettext("The run waited"), Parts.waited(@card.waited_seconds), nil}
        ]} />
      </Components.drawer_section>
      <Components.drawer_section
        :if={(@card.answer || %{})["note"] not in [nil, ""]}
        title={
          if @card.answer_kind == :rejected, do: gettext("The reason"), else: gettext("The words")
        }
      >
        <p
          :if={Parts.reason_word(@card.reason_kind)}
          class="m-0 mb-1 text-[12px] font-bold text-[#a23a52]"
        >
          {Parts.reason_word(@card.reason_kind)}
        </p>
        <p class="m-0 text-[12.5px] font-medium leading-5 text-[#3a382f]" data-testid="drawer-note">
          {@card.answer["note"]}
        </p>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("What happened next")}>
        <p class="m-0 text-[12.5px] font-medium leading-5 text-[#3a382f]">{@card.then_text}.</p>
      </Components.drawer_section>
      <Components.drawer_note>
        {gettext(
          "An answer is never changed afterwards. To undo its effect, start a new run or change the thing by hand."
        )}
      </Components.drawer_note>
    </div>
    """
  end

  defp drawer_body(assigns), do: ~H""

  attr(:tab, :map, default: nil)
  attr(:card_id, :string, required: true)
  attr(:at, :any, default: nil)
  attr(:picks, :map, default: %{})

  # Below 900px a card opened from the list has the whole screen: this row above it leads back to
  # the list, and a waiting card says where it stands in the deck. Hidden from 900px up, where the
  # list stays beside the card. A card that opens takes focus on its Back link, which brings the top
  # of the card into view (a hidden link takes none, so from 900px up nothing moves).
  defp phone_back(assigns) do
    ~H"""
    <div
      class="mb-2 hidden items-center justify-between gap-2 max-[900px]:flex"
      data-testid="phone-back-row"
    >
      <.link
        id={"phone-back-" <> @card_id}
        patch={address(@picks, %{"tab" => @tab && @tab.key})}
        phx-mounted={JS.focus()}
        class="-ms-1 inline-flex h-11 items-center gap-1 rounded-[10px] px-1 text-[13px] font-bold text-[#4f4bcc] no-underline outline-none focus-visible:ring-2 focus-visible:ring-[#c3c1f0]"
        data-testid="phone-back"
      >
        <Components.glyph name="back" size={18} stroke="2.2" />
        {gettext("Back to the list")}
      </.link>
      <span :if={@at} class="text-[12px] font-bold text-[#6f6d68]" data-testid="phone-pos">
        {gettext("Card {$n} of {$total}", n: elem(@at, 0), total: elem(@at, 1))}
      </span>
    </div>
    """
  end

  # Where the chosen waiting card stands among the waiting ones, as {n, total}; nil for any other
  # card.
  defp position(%{chosen: %{state: :open}} = deck), do: arrival(deck)
  defp position(_deck), do: nil

  # The waiting card after the chosen one in the deck, the first again after the last; nil when
  # the chosen card is the only one.
  defp next_card(%{chosen: %{state: :open}, beyond: %{next: next}}), do: next

  defp next_card(%{chosen: %{state: :open, id: id}, cards: [_one, _more | _rest] = cards}) do
    case Enum.find_index(cards, &(&1.id == id)) do
      nil -> nil
      at -> Enum.at(cards, rem(at + 1, length(cards))).id
    end
  end

  defp next_card(_deck), do: nil

  # The list of cards the page draws: the deck's, and in their old places the cards just answered
  # that the deck no longer holds, which stay for the moment their answer shows.
  defp list_cards(cards, settling) when settling == %{}, do: cards

  defp list_cards(cards, settling) do
    listed = MapSet.new(cards, & &1.id)

    settling
    |> Map.values()
    |> Enum.reject(&(&1.phase == :gone or is_nil(&1.at) or &1.card.id in listed))
    |> Enum.sort_by(& &1.at)
    |> Enum.reduce(cards, fn %{card: card, at: at}, acc ->
      List.insert_at(acc, min(at, length(acc)), card)
    end)
  end

  # The card whose answer the side shows: the one held, else the chosen one, while it settles.
  defp settled_id(settling, held, chosen) do
    Enum.find([held, chosen && chosen.id], &(&1 && Map.has_key?(settling, &1)))
  end

  defp leaving?(settling, id), do: match?(%{^id => %{phase: :leaving}}, settling)

  defp settled_kind(settling, id) do
    case settling do
      %{^id => %{phase: :gone}} -> nil
      %{^id => %{kind: kind}} -> kind
      _not_settling -> nil
    end
  end

  # Where the chosen waiting card stands among the waiting ones, as {n, total}: "1 of 672".
  defp arrival(%{chosen: %{id: id}, cards: cards, counts: counts, beyond: beyond}) do
    listed = cards |> Enum.filter(&(&1.state == :open)) |> Enum.find_index(&(&1.id == id))

    case listed || (beyond && beyond.before) do
      nil -> nil
      at -> {at + 1, max(counts.waiting, at + 1)}
    end
  end

  attr(:id, :string, required: true)
  attr(:settled, :map, required: true)

  # The card's side while its answer shows: the answer in the design's tone with its words, and
  # what comes next. The page opens the next card when `{:settle, id}` comes.
  defp settled_card(assigns) do
    tone = Parts.settled_tone(assigns.settled.kind)

    assigns =
      assign(assigns,
        tone: tone,
        words: assigns.settled.words || tone.label <> "."
      )

    ~H"""
    <section
      id={"settled-" <> @id}
      class={[
        "flex items-center gap-4 rounded-2xl border border-l-4 px-[22px] py-9 shadow-[0_1px_2px_rgba(30,28,24,0.04)] [animation:mk-fade_.15s] motion-reduce:[animation:none]",
        @tone.bg,
        @tone.border,
        @tone.edge
      ]}
      role="status"
      data-testid="card-settled-pane"
      data-card={@id}
      data-kind={@settled.kind}
    >
      <Parts.state_square entry={@tone} size={:lg} lively testid="card-settled-icon" />
      <div class="min-w-0">
        <div
          class={["text-[19px] font-semibold", @tone.fg, Components.space_font()]}
          data-testid="card-settled-title"
        >
          {@tone.label}
        </div>
        <div class="mt-0.5 text-[12.5px] font-medium text-[#3a382f]" data-testid="card-settled-words">
          {@words}
        </div>
      </div>
    </section>
    """
  end

  attr(:text, :string, required: true, doc: "nil when the card is of the picked site")

  # Over a card of another site than the picked one, opened by its address.
  defp beside_note(assigns) do
    ~H"""
    <div
      :if={@text}
      class="mb-2 flex items-center gap-2 rounded-xl border border-[#dcdaf7] bg-[#f2f1fc] px-3.5 py-2 text-[12px] font-semibold text-[#3a382f]"
      role="note"
      data-testid="card-of-another-site"
    >
      <Components.glyph name="globe" size={14} stroke="2.2" />
      <span class="min-w-0">{@text}</span>
    </div>
    """
  end

  attr(:arrived, :map, required: true)
  attr(:card, :map, required: true)
  attr(:site, :string, default: nil)
  attr(:at, :any, default: nil)

  # The label over a card the page opened by itself after an answer, so it is plain that this is
  # another card: where it stands among the waiting ones, its title and, for a master, its site.
  defp arrived_note(assigns) do
    ~H"""
    <div
      id={"arrived-" <> @card.id}
      class="mb-2 flex flex-wrap items-center gap-x-2 gap-y-0.5 rounded-xl border border-[#dcdaf7] bg-[#f2f1fc] px-3.5 py-2 text-[12px] font-bold text-[#4f4bcc] [animation:mk-fade_.2s] motion-reduce:[animation:none]"
      data-testid="arrived-note"
      data-card={@card.id}
    >
      <Components.glyph name="chevr" size={14} stroke="2.2" />
      <span :if={@at} data-testid="arrived-position">
        {gettext("Next waiting card · {$n} of {$total}", n: elem(@at, 0), total: elem(@at, 1))}
      </span>
      <span :if={!@at} data-testid="arrived-position">{gettext("Next waiting card")}</span>
      <span :if={@site} class="font-semibold text-[#3a382f]" data-testid="arrived-site">
        {gettext("Next: {$title} · {$site}", title: @card.title, site: @site)}
      </span>
      <span
        :if={@site && !@arrived.same_site?}
        class="rounded-[20px] bg-white px-2 py-px text-[10.5px] font-extrabold"
        data-testid="arrived-other-site"
      >
        {gettext("Another site")}
      </span>
    </div>
    """
  end

  attr(:card, :map, required: true)

  # A card that ended with no answer in the place of an open one, opened by its address, from the list
  # below 900px, or ended while it was open: what the drawer says of it.
  defp ended_card(assigns) do
    ~H"""
    <section
      class="rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)] [animation:mk-fade_.2s]"
      data-testid="ended-card"
    >
      <div class="flex flex-wrap items-center gap-3 border-b border-[#f0efea] px-5 py-4">
        <Parts.state_square entry={Parts.state_entry(@card)} />
        <div class="min-w-0 flex-[1_1_200px]">
          <h2 class={["m-0 text-[17px] font-semibold text-[#17161a]", Components.space_font()]}>
            {@card.title}
          </h2>
          <Asker.line card={@card} />
          <ToolKey.line decision={@card.decision} />
          <div class="mt-0.5 text-[12px] font-medium text-[#6f6d68]">{Parts.from(@card)}</div>
        </div>
        <Parts.urgent card={@card} testid="chosen-urgent" />
        <Parts.tag entry={Parts.state_entry(@card)} />
      </div>
      <div class="px-5 py-4">
        <.drawer_body drawer={{:card, @card}} me="" />
      </div>
    </section>
    """
  end

  attr(:card, :map, required: true)
  attr(:missing, :list, default: [], doc: "a level card's gate lines not on record yet")
  attr(:choice, :string, default: nil)
  attr(:card_actions, :list, default: [])
  attr(:next, :string, default: nil, doc: "the id of the next waiting card, nil when none")
  attr(:next_to, :string, default: nil, doc: "the address of the next waiting card")
  attr(:guarded, :boolean, default: false, doc: "it came by itself a moment ago (`Press`)")

  # The answer buttons of a waiting card below 900px, where the card has the screen: a bar held at
  # the bottom of the screen while the card scrolls, Reject and the answer side by side for the
  # thumb as the design's phone board has them, the other answers under them, and "Look at the
  # next one first" when another card waits. From 900px up the card draws them in its own place.
  defp phone_bar(assigns) do
    card = assigns.card
    d = card.decision || %{}
    options = Parts.options(card)

    assigns =
      assign(assigns,
        question: d["kind"] == "question",
        recover: Recover.card?(d),
        options: options,
        fields: if(options, do: [], else: Parts.fields(card)),
        ok_text: ok_text(card.card_class, d["kind"])
      )

    ~H"""
    <div
      id={"phone-bar-" <> @card.id}
      class="sticky bottom-0 z-10 -mx-4 mt-3 hidden flex-col gap-2 border-t border-[#ecebe6] bg-[#f6f5f2]/95 px-4 pt-3 pb-[max(12px,env(safe-area-inset-bottom))] backdrop-blur max-[900px]:flex"
      data-testid="phone-bar"
    >
      <div :if={@recover} class="flex gap-2">
        <Parts.recover_ways
          card={@card}
          guarded={@guarded}
          testid="phone-way"
          class="h-[52px]! flex-[1_1_0] rounded-[15px]! px-1.5! leading-[normal]"
        />
      </div>
      <div :if={!@recover} class="flex gap-2">
        <button
          type="button"
          phx-click="open_reject"
          phx-value-id={@card.id}
          class="h-[52px] flex-[1_1_0] cursor-pointer rounded-[15px] border border-[#f0dcd8] bg-[#fdf3f1] px-1.5 text-[14px] leading-[normal] font-bold text-[#c0473d]"
          data-testid="phone-reject"
        >
          {gettext("Reject")}
        </button>
        <button
          :if={@question && @fields != []}
          type="submit"
          form={"question-#{@card.id}-form"}
          disabled={@guarded}
          class="h-[52px] flex-[1.6_1_0] cursor-pointer rounded-[15px] border-0 bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-1.5 text-[14px] leading-[normal] font-bold text-white shadow-[0_6px_16px_rgba(79,75,204,0.3)]"
          data-testid="phone-approve"
        >
          {@ok_text}
        </button>
        <button
          :if={!(@question && @fields != [])}
          type="button"
          phx-click={if @question, do: "answer", else: "approve"}
          phx-value-card={@card.id}
          phx-value-version={Press.version(@card)}
          disabled={@guarded or @missing != []}
          title={missing_title(@missing)}
          class={[
            "h-[52px] flex-[1.6_1_0] cursor-pointer rounded-[15px] border-0 bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-1.5 text-[14px] leading-[normal] font-bold text-white shadow-[0_6px_16px_rgba(79,75,204,0.3)] disabled:cursor-not-allowed disabled:opacity-55",
            @question && @options && !@choice && "opacity-55"
          ]}
          data-testid="phone-approve"
        >
          {@ok_text}
        </button>
      </div>
      <div class="flex flex-wrap gap-2">
        <Components.action_button
          :if={@card.decision["may_vouch"]}
          class="h-10 flex-[1_1_100%] px-2 leading-[normal]"
          phx-click="vouch"
          phx-value-card={@card.id}
          phx-value-version={Press.version(@card)}
          disabled={@guarded}
          title={vouch_title()}
          data-testid="phone-vouch"
        >
          {gettext("I read it, go on")}
        </Components.action_button>
        <Components.action_button
          :if={may_send_back?(@card)}
          class="h-10 flex-[1_1_calc(50%-4px)] px-2 leading-[normal]"
          phx-click="open_changes"
          phx-value-id={@card.id}
          data-testid="phone-changes"
        >
          {changes_text(@card)}
        </Components.action_button>
        <Components.action_button
          :for={action <- @card_actions}
          class="h-10 flex-[1_1_calc(50%-4px)] px-2 leading-[normal]"
          phx-click="card_action"
          phx-value-key={action.key}
          phx-value-id={@card.id}
          data-testid={"phone-card-action-" <> action.key}
        >
          {Gettext.gettext(MishkaCmsCore.Gettext, action.label)}
        </Components.action_button>
        <Components.action_button
          class="h-10 flex-[1_1_calc(50%-4px)] px-2 leading-[normal]"
          phx-click="open_give"
          phx-value-id={@card.id}
          data-testid="phone-give"
        >
          {if @card.given_to_id,
            do: gettext("Give it to another person"),
            else: gettext("Give it to someone else")}
        </Components.action_button>
      </div>
      <p
        :if={rounds = Card.rounds_text(@card.decision)}
        class="m-0 text-center text-[12px] font-medium text-[#5c5a54]"
        data-testid="phone-rounds"
      >
        {rounds}
      </p>
      <.link
        :if={@next}
        patch={@next_to}
        class="flex h-10 items-center justify-center text-[12.5px] font-bold text-[#4f4bcc] no-underline"
        data-testid="phone-next"
      >
        {gettext("Look at the next one first")}
      </.link>
    </div>
    """
  end

  attr(:card, :map, required: true)
  attr(:site, :string, default: nil, doc: "the card's site's name, shown to a master")
  attr(:people, :list, default: [])

  attr(:streak, :map,
    default: nil,
    doc: "The approvals in a row of its workflow, and the runs in a row its rule needs."
  )

  attr(:missing, :list,
    default: [],
    doc: "a level card's gate lines not on record yet; Approve waits for them"
  )

  attr(:me, :string, required: true)
  attr(:choice, :string, default: nil)
  attr(:panels, :list, default: [])
  attr(:card_actions, :list, default: [])
  attr(:context, :map, required: true)

  attr(:locked, :string,
    default: nil,
    doc: "why the reader may only read this card (`MayAnswer.locks/2`); no answer is offered"
  )

  attr(:guarded, :boolean, default: false, doc: "it came by itself a moment ago (`Press`)")
  attr(:records, :map, default: %{}, doc: "the names of the records it names (`NamedRecords`)")

  defp chosen_card(assigns) do
    card = assigns.card
    d = NamedRecords.put(card.decision, assigns.records) || %{}
    options = Parts.options(card)

    assigns =
      assign(assigns,
        d: d,
        open: card.state == :open,
        state: Parts.state_entry(card),
        question: d["kind"] == "question",
        recover: Recover.card?(d),
        next_rows: Parts.next_rows(card),
        options: options,
        fields: if(options, do: [], else: Parts.fields(card)),
        ok_text: ok_text(card.card_class, d["kind"]),
        workflow_id: shown_workflow(d)
      )

    ~H"""
    <section
      id={"chosen-" <> @card.id}
      class="overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)] [animation:mk-fade_.2s] motion-reduce:[animation:none]"
      data-testid="chosen-card"
    >
      <div class="flex flex-wrap items-center gap-3 border-b border-[#f0efea] px-[22px] py-5">
        <Parts.state_square entry={@state} />
        <div class="min-w-0 flex-[1_1_260px] [overflow-wrap:anywhere]" data-testid="chosen-head">
          <h2
            class={["m-0 text-[19px] font-semibold text-[#17161a]", Components.space_font()]}
            data-testid="chosen-title"
          >
            {@card.title}
          </h2>
          <Asker.line card={@card} />
          <ToolKey.line decision={@card.decision} />
          <div class="mt-0.5 text-[12px] font-medium text-[#6f6d68]">{Parts.from(@card)}</div>
          <div
            :if={@site}
            class="mt-0.5 text-[12px] font-semibold text-[#6f6d68]"
            data-testid="chosen-site"
          >
            {gettext("Site: {$site}", site: @site)}
          </div>
          <WordsLine.line said={Said.asked(@d["touched"] || [])} testid="chosen-words" class="mt-2.5" />
        </div>
        <Parts.urgent card={@card} testid="chosen-urgent" />
        <Components.action_button
          :if={@card.run_id}
          class="h-8!"
          navigate={Routes.run_path(@card.run_id)}
          data-testid="chosen-run"
        >
          {gettext("Open the run")}
        </Components.action_button>
        <Components.action_button
          :if={@card.purpose == :alert and is_binary((@card.decision || %{})["link"])}
          class="h-8!"
          navigate={@card.decision["link"]}
          data-testid="chosen-alert-log"
        >
          {alert_link(@card.decision)}
        </Components.action_button>
        <Components.action_button
          :if={@card.purpose == :share and is_binary((@card.decision || %{})["link"])}
          class="h-8!"
          navigate={@card.decision["link"]}
          data-testid="chosen-note"
        >
          {gettext("Open the note")}
        </Components.action_button>
        <Components.action_button
          :if={
            @card.purpose == :extension and is_binary((@card.decision || %{})["link"]) and
              is_nil(Parts.coding_job_path(@card))
          }
          class="h-8!"
          navigate={@card.decision["link"]}
          data-testid="chosen-extension-page"
        >
          {gettext("Open its page")}
        </Components.action_button>
        <Components.action_button
          :if={@card.purpose == :cap and is_binary((@card.decision || %{})["link"])}
          class="h-8!"
          navigate={@card.decision["link"]}
          data-testid="chosen-cap"
        >
          {gettext("Open its cap")}
        </Components.action_button>
        <Components.action_button
          :if={@card.purpose == :level}
          class="h-8!"
          navigate={Routes.trust_path()}
          data-testid="chosen-request"
        >
          {gettext("Open the request")}
        </Components.action_button>
        <Components.action_button
          :if={Parts.coding_job_path(@card)}
          class="h-8!"
          navigate={Parts.coding_job_path(@card)}
          data-testid="chosen-job"
        >
          {gettext("Open the coding job")}
        </Components.action_button>
        <Components.action_button
          :if={Parts.editor_link(@card)}
          variant={:icon}
          icon="ext"
          href={Parts.editor_link(@card)}
          target="_blank"
          rel="noopener"
          label={gettext("Open it in its editor, in a new tab")}
          title={gettext("Open it in its editor, in a new tab")}
          data-testid="chosen-editor"
        />
        <span
          :if={@open}
          class={[
            "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[11px] py-1 text-[10.5px] font-bold",
            @state.bg,
            @state.fg
          ]}
          data-testid="chosen-status"
        >
          <span class={["mk-pulse-a h-1.5 w-1.5 rounded-full", @state.dot]}></span>
          <Parts.time_left
            :if={@card.until}
            id={"chosen-left-" <> @card.id}
            until={@card.until}
            text={gettext("Waiting · {$left} left", left: "%{left}")}
          />
          <span :if={!@card.until}>{gettext("Waiting")}</span>
        </span>
        <Components.pill
          :if={!@open}
          entry={Parts.state_entry(@card)}
          testid="chosen-status"
        />
      </div>

      <div class="grid grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)] max-[1100px]:grid-cols-1">
        <div class="min-w-0 border-r border-[#f0efea] px-[22px] py-5 max-[1100px]:border-r-0">
          <div class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("What it wants to do")}</div>
          <div
            class="mt-2 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-[18px] py-4 [overflow-wrap:anywhere]"
            data-testid="chosen-wants"
          >
            <div
              class={[
                "text-[22px] font-medium leading-[1.2] text-[#17161a]",
                Components.serif_font()
              ]}
              data-testid="chosen-subject"
            >
              {@d["subject"]}
            </div>
            <p
              :if={since = Card.since(@card)}
              class="m-0 mt-2 text-[13px] font-medium leading-[1.6] text-[#8a6d1f]"
              data-testid="chosen-since"
            >
              {since}
            </p>
            <div
              :if={@d["body"]}
              class="mt-2 whitespace-pre-line text-[13px] font-medium leading-[1.6] text-[#3a382f]"
              data-testid="chosen-body"
              phx-no-format
            >{@d["body"]}</div>
            <img
              :if={@d["picture"]}
              src={Derivatives.url(@d["picture"], :medium)}
              alt={gettext("The picture this card asks about")}
              loading="lazy"
              class="mt-2.5 block h-auto max-h-[260px] max-w-full rounded-xl border border-[#ecebe6]"
              data-testid="chosen-picture"
            />
            <Parts.veiled card={@card} class="mt-2" />
            <Parts.asked_changes card={@card} class="mt-3" />
            <Parts.handed_on card={@card} class="mt-3">
              <:all><.look_button card={@card} /></:all>
            </Parts.handed_on>
            <p
              :if={@d["look"]["text"] && !@d["look"]["on_card"]}
              class="m-0 mt-2 line-clamp-4 border-s-2 border-[#ecebe6] ps-3 text-[12.5px] font-medium leading-[1.6] text-[#3a382f]"
              data-testid="chosen-look-opening"
            >
              {Draft.opening(@d["look"]["text"])}
            </p>
            <div
              :if={(@d["chips"] || []) != [] || own_look?(@d)}
              class="mt-2.5 flex flex-wrap items-center gap-1.5"
            >
              <Components.chip
                :for={chip <- @d["chips"] || []}
                testid="chosen-chip"
                class="max-w-full whitespace-normal!"
              >
                {chip}
              </Components.chip>
              <.look_button :if={own_look?(@d)} card={@card} class="px-1" />
            </div>
          </div>

          <BotAsked.words card={@card} class="mt-3.5" />
          <Parts.lets_through card={%{@card | decision: @d}} class="mt-4" />

          <Parts.added_lines card={@card} class="mt-3.5" />

          <div :if={@question && @open && @options} class="mt-3.5" data-testid="chosen-options">
            <div class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("Your answer")}</div>
            <div class="mt-2 grid grid-cols-3 gap-[9px] max-[700px]:grid-cols-1">
              <button
                :for={option <- elem(@options, 1)}
                type="button"
                phx-click="choose"
                phx-value-option={option.value}
                aria-pressed={to_string(@choice == option.value)}
                data-testid="chosen-option"
                class={[
                  "mk-card flex cursor-pointer items-start gap-[9px] rounded-[13px] border px-3 py-[11px] text-left leading-[normal]",
                  @choice == option.value && "border-[#5b57d6] bg-[#faf9ff]",
                  @choice != option.value && "border-[#e2e0d9] bg-white"
                ]}
              >
                <span class={[
                  "mt-px box-border h-4 w-4 flex-none rounded-full bg-white",
                  @choice == option.value && "border-[5px] border-solid border-[#5b57d6]",
                  @choice != option.value && "border-2 border-solid border-[#cfcdc6]"
                ]}></span>
                <span>
                  <span class="block text-[12.5px] font-bold text-[#17161a]">{option.label}</span>
                  <span
                    :if={option.note}
                    class="mt-0.5 block text-[11.5px] font-medium text-[#6f6d68]"
                  >
                    {option.note}
                  </span>
                </span>
              </button>
            </div>
          </div>

          <div :if={@d["risk"]} class="mt-4" data-testid="chosen-risk">
            <div class="text-[10.5px] font-bold text-[#6f6d68]">
              {if @recover,
                do: gettext("What going on leads to"),
                else: gettext("What a yes leads to")}
            </div>
            <div class="mt-2 rounded-xl border border-[#f3e3c3] bg-[#fdf8ee] px-[13px] py-[11px] text-[12.5px] font-semibold leading-[1.5] text-[#3a382f] [overflow-wrap:anywhere]">
              {@d["risk"]}
            </div>
          </div>

          <div
            :if={@next_rows != []}
            class="mt-4 text-[10.5px] font-bold text-[#6f6d68]"
            data-testid="chosen-next-title"
          >
            {next_title(@open, @question or @recover)}
          </div>
          <ol
            :if={@next_rows != []}
            class="m-0 mt-2 flex list-none flex-col gap-[7px] p-0"
            data-testid="chosen-next"
          >
            <li
              :for={{step, ran, n} <- @next_rows}
              class="flex items-center gap-2.5 text-[12.5px] font-semibold text-[#3a382f]"
              data-testid={is_nil(n) && "chosen-then"}
            >
              <span :if={is_nil(n)} class="mt-1 text-[10.5px] font-bold text-[#6f6d68]">{step}</span>
              <span
                :if={n}
                class={[
                  "flex h-[22px] w-[22px] flex-none items-center justify-center rounded-full bg-[#f2f1fc] text-[11px] font-bold text-[#4f4bcc]",
                  Components.mono_font()
                ]}
              >
                {n}
              </span>
              <span :if={n} class="min-w-0 [overflow-wrap:anywhere]">{step["text"]}</span>
              <Components.chip :if={n && step["effect"]}>
                {Parts.effect_word(step["effect"])}
              </Components.chip>
              <Components.chip :if={ran == false} testid="chosen-next-not-run">
                {gettext("did not run")}
              </Components.chip>
            </li>
          </ol>

          <div
            :if={@open && @locked}
            class="mt-5 rounded-xl border border-[#dcdbf5] bg-[#faf9ff] px-[13px] py-[11px] text-[12.5px] font-semibold text-[#3a382f]"
            data-testid="chosen-locked"
          >
            {@locked}
            <Components.action_button
              :if={closes_only?(@card)}
              class="mt-2.5 h-10 leading-[normal]"
              phx-click="close_card"
              phx-value-id={@card.id}
              phx-value-version={Press.version(@card)}
              disabled={@guarded}
              data-testid="chosen-close"
            >
              {if @card.purpose == :hub, do: gettext("End it"), else: gettext("Close it")}
            </Components.action_button>
          </div>

          <.live_component
            :if={@open && !@locked && @question && @fields != []}
            module={MishkaGervaz.Form.Web.Live}
            id={"question-" <> @card.id}
            resource={AnswerForm}
            current_user={@context.actor}
            submit={:external}
            notify_dirty
            defaults={%{card_id: @card.id, fields: @fields}}
          />

          <div :if={@open && !@locked} id={"answer-" <> @card.id}>
            <div
              :if={@missing != []}
              class="mt-5 rounded-xl border border-[#f1e2bf] bg-[#fdf8ec] px-[13px] py-[11px] text-[12.5px] font-medium text-[#3a382f]"
              data-testid="chosen-missing"
            >
              {gettext("It cannot go up yet. Every check of its rule must be met first.")}
              {Trust.missing_text(@missing)}
              <.link
                :if={@workflow_id}
                navigate={Routes.workflow_path(@workflow_id, "trust")}
                class="font-extrabold text-[#4f4bcc] no-underline"
                data-testid="chosen-missing-open"
              >
                {gettext("Put them on record")}
              </.link>
              <div :if={Trust.raiser?(@context.actor)} class="mt-2.5">
                <Components.action_button
                  variant={:danger}
                  phx-click="approve_anyway"
                  phx-value-id={@card.id}
                  phx-value-version={Press.version(@card)}
                  disabled={@guarded}
                  data-testid="chosen-approve-anyway"
                >
                  {gettext("Raise anyway, with a reason")}
                </Components.action_button>
              </div>
            </div>
            <div class="mt-5 flex flex-wrap gap-2.5 max-[900px]:hidden">
              <Parts.recover_ways
                :if={@recover}
                card={@card}
                guarded={@guarded}
                testid="chosen-way"
                class="h-10 leading-[normal]"
              />
              <button
                :if={@question && @fields != []}
                type="submit"
                form={"question-#{@card.id}-form"}
                disabled={@guarded}
                data-testid="chosen-approve"
                class="mk-btn inline-flex h-10 cursor-pointer items-center justify-center gap-[7px] rounded-[11px] border-0 bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[17px] text-[13px] font-bold leading-[normal] text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)]"
              >
                {@ok_text}
              </button>
              <button
                :if={!@recover && !(@question && @fields != [])}
                type="button"
                phx-click={if @question, do: "answer", else: "approve"}
                phx-value-card={@card.id}
                phx-value-version={Press.version(@card)}
                disabled={@guarded or @missing != []}
                title={missing_title(@missing)}
                aria-describedby={@missing != [] && "approve-why-#{@card.id}"}
                data-testid="chosen-approve"
                class={[
                  "mk-btn inline-flex h-10 cursor-pointer items-center justify-center gap-[7px] rounded-[11px] border-0 bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[17px] text-[13px] font-bold leading-[normal] text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)] disabled:cursor-not-allowed disabled:opacity-55",
                  @question && @options && !@choice && "opacity-55"
                ]}
              >
                {@ok_text}
              </button>
              <Components.action_button
                :if={@d["may_vouch"]}
                class="h-10 leading-[normal]"
                phx-click="vouch"
                phx-value-card={@card.id}
                phx-value-version={Press.version(@card)}
                disabled={@guarded}
                title={vouch_title()}
                data-testid="chosen-vouch"
              >
                {gettext("I read it, go on")}
              </Components.action_button>
              <Components.action_button
                :if={may_send_back?(@card)}
                class="h-10 leading-[normal]"
                phx-click="open_changes"
                phx-value-id={@card.id}
                data-testid="chosen-changes"
              >
                {changes_text(@card)}
              </Components.action_button>
              <Components.action_button
                :if={!@recover}
                class="h-10 border-[#f0dcd8] bg-[#fdf3f1]! leading-[normal] text-[#c0473d]"
                phx-click="open_reject"
                phx-value-id={@card.id}
                data-testid="chosen-reject"
              >
                {gettext("Reject with a reason")}
              </Components.action_button>
              <Components.action_button
                :for={action <- @card_actions}
                class="h-10 leading-[normal]"
                phx-click="card_action"
                phx-value-key={action.key}
                phx-value-id={@card.id}
                data-testid={"card-action-" <> action.key}
              >
                {Gettext.gettext(MishkaCmsCore.Gettext, action.label)}
              </Components.action_button>
              <span class="flex-auto"></span>
              <Components.action_button
                class="h-10 leading-[normal]"
                phx-click="open_give"
                phx-value-id={@card.id}
                data-testid="chosen-give"
              >
                {if @card.given_to_id,
                  do: gettext("Give it to another person"),
                  else: gettext("Give it to someone else")}
              </Components.action_button>
            </div>
            <p
              :if={@d["may_vouch"]}
              class="mt-2 mb-0 text-[12px] font-medium text-[#5c5a54]"
              data-testid="chosen-vouch-why"
            >
              {vouch_title()}
            </p>
            <p
              :if={@missing != [] && !(@question && @fields != [])}
              id={"approve-why-" <> @card.id}
              class="mt-2 text-[12px] font-semibold text-[#8a6d1f]"
              data-testid="chosen-approve-why"
            >
              {missing_title(@missing)}
            </p>
            <p
              :if={rounds = Card.rounds_text(@card.decision)}
              class="mt-2 mb-0 text-[12px] font-medium text-[#5c5a54] max-[900px]:hidden"
              data-testid="chosen-rounds"
            >
              {rounds}
            </p>

            <div
              :if={@card.given_to_id}
              class="mt-3 flex flex-wrap items-center gap-2.5 rounded-[13px] border border-[#dcdbf5] bg-[#faf9ff] px-[13px] py-2.5 [animation:mk-in_.25s]"
              data-testid="chosen-given"
            >
              <Components.avatar
                name={Parts.given_face(@card, @me)}
                class={Parts.avatar_class(Parts.given_face(@card, @me))}
              />
              <span class="flex-[1_1_240px] text-[12.5px] font-semibold text-[#3a382f]">
                {Parts.given_words(@card, @me)}
                <span
                  :if={@card.given_note not in [nil, ""]}
                  class="mt-0.5 block font-medium text-[#5c5a54]"
                  data-testid="chosen-given-note"
                >
                  {@card.given_note}
                </span>
              </span>
              <Components.action_button
                :if={MayTakeBack.may?(@card, @context.actor)}
                class="h-[30px]!"
                phx-click="take_back"
                phx-value-id={@card.id}
                data-testid="chosen-take-back"
              >
                {gettext("Take it back")}
              </Components.action_button>
            </div>
          </div>

          <div :if={@open && !@locked} class="mt-2.5 text-[12px] font-medium text-[#6f6d68]">
            {answer_note(@card)}
          </div>

          <Parts.result_box :if={!@open} card={@card} me={@me} />
        </div>

        <div class="flex min-w-0 flex-col gap-3.5 px-[22px] py-5">
          <span
            :if={Card.look_name(@d)}
            class="inline-flex w-fit items-center rounded-[20px] bg-[#eeedfb] px-[11px] py-1 text-[10.5px] font-bold text-[#4f4bcc]"
            data-testid="chosen-look"
          >
            {Card.look_name(@d)}
          </span>
          <div :if={@d["why"]}>
            <div class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("Why it asks")}</div>
            <div
              class="mt-[7px] rounded-xl border border-[#dcdbf5] bg-[#faf9ff] px-[13px] py-[11px] text-[12.5px] font-medium text-[#3a382f]"
              data-testid="chosen-why"
            >
              {@d["why"]}
            </div>
          </div>

          <div :if={(@d["proof"] || []) != []} data-testid="chosen-proof">
            <div class="flex items-center justify-between">
              <span class="text-[10.5px] font-bold text-[#6f6d68]">{if @card.purpose == :level,
                do: gettext("Its runs"),
                else: gettext("Evidence")}</span>
              <.link
                :if={@workflow_id}
                navigate={
                  if Features.on?(:checks),
                    do: Routes.findings_path(@workflow_id),
                    else: Routes.workflow_path(@workflow_id, "checks")
                }
                class="whitespace-nowrap text-[11px] font-extrabold text-[#4f4bcc] no-underline"
                data-testid="chosen-checks"
              >
                {gettext("Its checks")}
              </.link>
            </div>
            <div class="mt-[7px] flex flex-col gap-[7px]">
              <div
                :for={proof <- @d["proof"]}
                class="flex items-center gap-[9px] text-[12.5px] font-semibold text-[#3a382f]"
              >
                <span class={[
                  "h-2 w-2 flex-none rounded-full",
                  MishkaAutomationWeb.Design.tone(proof_tone(proof["tone"])).dot
                ]}></span>
                <span class="flex-auto">{proof["text"]}</span>
                <span class={["text-[11px] text-[#5c5a54]", Components.mono_font()]}>
                  {proof["value"]}
                </span>
              </div>
            </div>
          </div>

          <div>
            <div class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("Who may answer")}</div>
            <div
              :if={@people != []}
              class="mt-[7px] flex flex-wrap items-center gap-1"
              data-testid="chosen-people"
            >
              <.face :for={person <- @people} person={person} />
            </div>
            <div
              class="mt-1.5 text-[12.5px] font-semibold text-[#3a382f] [overflow-wrap:anywhere]"
              data-testid="chosen-who"
            >
              {People.who(@card)}
            </div>
            <div
              :if={others = People.others(@card)}
              class="mt-[3px] text-[11.5px] font-medium text-[#6f6d68]"
              data-testid="chosen-others"
            >
              {others}
            </div>
            <div :if={@d["workflow_name"]} class="mt-[3px] text-[11.5px] font-medium text-[#6f6d68]">
              {gettext("Asked by {$name}", name: @d["workflow_name"])}
            </div>
          </div>

          <PageParts.part
            :for={panel <- @panels}
            part={panel}
            id={"card-panel-" <> panel.key}
            record={@card}
            context={@context}
          />

          <.link
            :if={@workflow_id}
            navigate={Routes.workflow_path(@workflow_id, "trust")}
            class="mk-card block rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-[13px] py-[11px] text-[12px] font-medium text-[#3a382f] no-underline"
            data-testid="chosen-trust"
          >
            {tired(@card, @streak)}
            <span class="font-extrabold text-[#4f4bcc]">{gettext("Open its level")}</span>
          </.link>
        </div>
      </div>
    </section>
    """
  end

  attr(:person, :map, required: true)

  # A person of the card's site opens their page; a master has none there.
  defp face(assigns) do
    ~H"""
    <.link
      :if={@person.page}
      navigate={@person.page}
      title={@person.name}
      class={face_class(@person)}
    >
      {MishkaAutomation.People.initials(@person.name)}
    </.link>
    <span :if={!@person.page} title={@person.name} class={face_class(@person)}>
      {MishkaAutomation.People.initials(@person.name)}
    </span>
    """
  end

  defp face_class(%{name: name}),
    do: [
      "inline-flex h-6 w-6 flex-none items-center justify-center rounded-full text-[9.5px] font-extrabold no-underline",
      Parts.avatar_class(name)
    ]

  # Under a level card still open: what approving it does; once answered, what came of it. Under
  # a run's card: how many of its cards in a row were approved, and the rule its workflow earns the
  # next level by.
  defp tired(%{purpose: :level, state: :answered, answer_kind: :approved} = card, _streak),
    do: gettext("Raised one level, to level {$to}.", to: (card.decision || %{})["to"])

  defp tired(%{purpose: :level, state: state} = card, _streak) when state != :open,
    do: gettext("Stayed at level {$level}.", level: (card.decision || %{})["from"])

  defp tired(%{purpose: :level} = card, _streak) do
    case Trust.until((card.decision || %{})["evidence"]) do
      %DateTime{} = until ->
        gettext(
          "Approving raises it one level until {$day}. Refusing keeps the reason in the ledger.",
          day: TrustPage.day(until)
        )

      nil ->
        gettext(
          "Approving raises it one level until its expiry date, which is not on record yet. Refusing keeps the reason in the ledger."
        )
    end
  end

  defp tired(card, streak) do
    rule =
      gettext(
        "Tired of this card? When its last {$n} runs in a row finish well, the workflow can ask for a higher level.",
        n: (streak && streak.needs) || Trust.rule(card.site_id).in_a_row
      )

    case streak do
      %{approved: n} when n > 0 ->
        gettext(
          ".input {$count :number}\n.match $count\none {{Its last card was approved.}}\n* {{Its last {$count} cards were approved in a row.}}",
          count: n
        ) <> " " <> rule

      _none ->
        rule
    end
  end

  defp missing_title([]), do: nil

  defp missing_title(missing), do: Trust.approve_text(missing)

  defp proof_tone("warn"), do: :warn
  defp proof_tone("bad"), do: :bad
  defp proof_tone("ok"), do: :ok
  defp proof_tone(_unjudged), do: :mute

  # "Ask for changes" is offered on an approval with a step to go back to and a round left.
  defp may_send_back?(%{decision: %{"kind" => "approval", "back_to" => [_ | _]} = d}),
    do: d["may_send_back"] == true

  defp may_send_back?(_card), do: false

  defp closing(%{purpose: :hub}),
    do:
      {gettext("Ended by somebody who may not read what it is about."),
       gettext("Ended. The agent's call did not run.")}

  defp closing(_share),
    do:
      {gettext("Its note is not here any more."),
       gettext("Closed. Its note is not here any more.")}

  defp closes_only?(%{purpose: :share, state: :open, hub_lock: :gone}), do: true
  defp closes_only?(%{purpose: :hub, state: :open, hub_lock: :own}), do: true
  defp closes_only?(_card), do: false

  defp opened_for({_window, card}), do: card
  defp opened_for(nil), do: nil

  defp changes_text(card) do
    case Card.tries_again?(card) do
      true -> gettext("Try again")
      false -> gettext("Ask for changes")
    end
  end

  # The changes window's own words, for the card it was opened for.
  defp changes_sub({_window, card}) do
    case Card.tries_again?(card) do
      true ->
        gettext(
          "The step does its work once more with your words, then its checks read it again."
        )

      false ->
        gettext("The run goes back to an earlier step with your note, then asks again.")
    end
  end

  defp changes_sub(_none), do: changes_sub({nil, nil})

  defp changes_title({_window, card}), do: changes_text(card)
  defp changes_title(_none), do: changes_text(nil)

  defp sent_back_text({_window, card}) do
    case Card.tries_again?(card) do
      true ->
        gettext("It is tried again with your words. You are asked if a check stops it again.")

      false ->
        gettext("Sent back for changes. You are asked again when it is ready.")
    end
  end

  defp sent_back_text(_none), do: sent_back_text({nil, nil})

  # The card the window `window` was opened for, as a list of one to draw its form with.
  # Where the person a card is given to gets it: by email too when the card's site sends them so.
  defp give_words([%{site_id: site_id}]) do
    case Settings.email?(site_id) do
      true ->
        gettext("They get it in the admin and by email. You can still answer it until they do.")

      false ->
        give_words([])
    end
  end

  defp give_words(_no_card),
    do: gettext("They get it in the admin. You can still answer it until they do.")

  defp window_card({window, card}, window), do: [card]
  defp window_card(_other, _window), do: []

  defp answer_note(%{purpose: :cap}),
    do: gettext("A refusal leaves the cap as it is. An answer cannot be changed afterwards.")

  defp answer_note(%{purpose: :share}),
    do:
      gettext(
        "A refusal is kept with its reason. You can take an answer back for {$minutes} minutes, in Knowledge.",
        minutes: div(KnowledgeShareUndo.undo_seconds(), 60)
      )

  defp answer_note(%{decision: %{"kind" => "recover"}}),
    do: gettext("An answer cannot be changed afterwards.")

  defp answer_note(card) do
    case {card.purpose, Card.lesson?(card)} do
      {_run, true} ->
        gettext(
          "A refusal is kept with its reason and becomes a lesson to review. An answer cannot be changed afterwards."
        )

      {purpose, false} when purpose != :hub ->
        gettext("A refusal is kept with its reason. An answer cannot be changed afterwards.")

      _a_call ->
        gettext(
          "This answer covers this one call. A refusal is kept with its reason. An answer cannot be changed afterwards."
        )
    end
  end

  # The toast after the Reject window sent its answer: what came of the card it was opened for.
  defp rejected_text({_window, card}), do: Card.answered_text(card, :rejected)
  defp rejected_text(_none), do: Card.answered_text(nil, :rejected)

  # What "Ask for changes" opens with: the card, its steps it may go back to, the first chosen.
  defp changes_defaults(card) do
    steps = (card.decision || %{})["back_to"] || []
    first = List.first(steps) || %{}
    %{card_id: card.id, steps: steps, back_to: first["id"], lesson?: Card.lesson?(card)}
  end

  defp ok_text(_class, "question"), do: gettext("Answer")
  defp ok_text("pub", _kind), do: gettext("Approve and publish")
  defp ok_text(_class, _kind), do: gettext("Approve")

  @doc false
  def address(params) do
    query =
      params |> Enum.reject(fn {_key, value} -> value in [nil, ""] end) |> URI.encode_query()

    if query == "", do: @path, else: @path <> "?" <> query
  end

  @doc false
  def address(picks, params), do: address(Map.merge(picks, params))

  # The address of the deck with a pick that is on or off, "Assigned to me" (`mine`) or "Urgent".
  defp switch_address(picks, tab, pick, on?) do
    picks = if on?, do: Map.put(picks, pick, "1"), else: Map.delete(picks, pick)
    address(picks, %{"tab" => tab && tab.key})
  end

  @doc false
  def window_ids,
    do: %{drawer: @drawer, reject: @reject, give: @give, rules: @rules, changes: @changes}

  defp next_title(true, true), do: gettext("After your answer, this happens next")
  defp next_title(true, _approval), do: gettext("If you approve, this happens next")
  defp next_title(_answered, _question), do: gettext("The steps after this card")
end
