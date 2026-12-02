# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index do
  @moduledoc """
  The Decisions page (#30) at `/admin/dashboard/automation/decisions?tab=&card=`: the deck of the
  cards runs wait on, one card at a time, and the answers given lately.

  The page is thin. A card is its wait (ADR 0007); the deck reads only the cards the person may
  answer (`MishkaAutomation.Wait`'s `:deck_waiting`, `:deck_answered`, `:deck_expired`), counted
  with the same reads, in one block that reads by itself (`MishkaCmsCoreWeb.Live.Admin.Panel`).
  The tab and the card are in the address; with no card the first one of the tab is chosen, and a
  tab change clears it. Every answer is an action of the wait (`:answer`, `:give`, `:take_back`),
  whose refusals are shown as they are written.

  Its tabs are the parts of `automation.decisions`'s `:tab` slot
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`), Automation's own (`MishkaAutomationWeb.Decisions.Parts`)
  and another extension's alike: a plugin's tab is drawn in the deck. The chosen card draws the
  `:panel` parts under "Who may answer" and the `:card_action` parts beside its buttons.

  Live: it follows the site's cards (`MishkaAutomation.Topics.cards/1`). A change reads the deck
  once for a burst (`LivePage.soon/2`); a card that arrived is washed once and announced in a toast
  with "Open it"; one answered elsewhere leaves. The time left ticks in the browser
  (`LivePage.countdown/1`).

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

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Ash.Query

  alias MishkaAutomation.CardClasses
  alias MishkaAutomation.Decisions.{People, Settings}
  alias MishkaAutomation.Topics
  alias MishkaAutomation.Wait
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Decisions.Parts
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.UIAdapter
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, PageParts, Panel, RecordPage, Windows}
  alias MishkaGervaz.Toast

  @page "automation.decisions"
  @path "/admin/dashboard/automation/decisions"
  @drawer "card-drawer"
  @reject "reject-window"
  @changes "changes-window"
  @give "give-window"
  @rules "rules-window"
  @lately 6
  @reject_start %{"reason_kind" => "wrong", "note" => ""}
  @answered_event [:mishka_cms, :automation_card, :answered]

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    context = %{actor: user, site_id: user.site_id}

    new_socket =
      socket
      |> assign(page_title: gettext("Decisions"), context: context, params: %{})
      |> assign(tabs: PageParts.all(@page, :tab, context), tab: nil, card_id: nil)
      |> assign(panels: PageParts.all(@page, :panel, context))
      |> assign(card_actions: PageParts.all(@page, :card_action, context))
      |> assign(choice: nil, older: 0, fresh: MapSet.new(), drawer: nil)
      |> assign(
        errors: %{},
        people: [],
        rules: nil,
        reject: @reject_start,
        give: %{},
        changes: %{}
      )
      |> Windows.attach()
      |> Toast.attach()
      |> LivePage.follow(&Topics.cards/1)

    {:ok, new_socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    tab = RecordPage.tab(socket.assigns.tabs, params)
    card_id = params["card"]

    new_socket =
      socket
      |> assign(params: Map.take(params, ["tab", "card"]), tab: tab, card_id: card_id)
      |> assign(choice: if(card_id == socket.assigns.card_id, do: socket.assigns.choice))
      |> read_deck()

    {:noreply, new_socket}
  end

  ## Reading

  defp read_deck(socket) do
    %{current_user: user, tab: tab, card_id: card_id, older: older} = socket.assigns
    tenant = user.site_id
    key = tab && tab.key

    Panel.read(socket, :deck, fn -> {:ok, deck(user, tenant, key, card_id, older)} end)
  end

  @doc false
  def deck(user, tenant, tab, card_id, older) do
    opts = [actor: user, tenant: tenant]

    counts = %{
      waiting: count(:deck_waiting, opts),
      answered: count(:deck_answered, opts),
      expired: count(:deck_expired, opts)
    }

    cards = cards(tab, opts)
    lately = read!(:deck_answered, opts, @lately + older)

    %{
      counts: counts,
      cards: cards,
      chosen: chosen(tab, cards, card_id, opts),
      lately: lately,
      summary: summary(lately)
    }
  end

  defp cards("waiting", opts), do: read!(:deck_waiting, opts, 50)
  defp cards("answered", opts), do: read!(:deck_answered, opts, 50)
  defp cards("expired", opts), do: read!(:deck_expired, opts, 50)
  defp cards(_plugin_tab, _opts), do: []

  defp read!(action, opts, limit) do
    Wait
    |> Ash.Query.for_read(action, %{}, Keyword.take(opts, [:actor, :tenant]))
    |> Ash.Query.limit(limit)
    |> Ash.read!(Keyword.take(opts, [:actor, :tenant]) ++ [page: false])
    |> with_people()
  end

  defp count(action, opts) do
    Wait
    |> Ash.Query.for_read(action, %{}, Keyword.take(opts, [:actor, :tenant]))
    |> Ash.count!(Keyword.take(opts, [:actor, :tenant]))
  end

  # The card in the address, else the first of the tab; one answered or ended is still found
  # by its id, so a link from the bell or a toast opens it.
  defp chosen(_tab, _cards, nil, _opts), do: nil

  defp chosen(_tab, cards, card_id, opts) do
    Enum.find(cards, &(&1.id == card_id)) ||
      Enum.find_value([:deck_waiting, :deck_answered, :deck_expired], fn action ->
        Wait
        |> Ash.Query.for_read(action, %{}, Keyword.take(opts, [:actor, :tenant]))
        |> Ash.Query.filter(id == ^card_id)
        |> Ash.read!(Keyword.take(opts, [:actor, :tenant]) ++ [page: false])
        |> with_people()
        |> List.first()
      end)
  end

  # The people a card names on the page (who it was given to, who answered), read in one query
  # with no actor: the card's reader may answer it, and only their email is shown.
  defp with_people([]), do: []

  defp with_people(cards) do
    ids = cards |> Enum.flat_map(&[&1.given_to_id, &1.answered_by_id]) |> Enum.reject(&is_nil/1)

    people =
      MishkaCmsCore.Accounts.User
      |> Ash.Query.filter(id in ^Enum.uniq(ids))
      |> Ash.read!(authorize?: false, tenant: nil)
      |> Map.new(&{&1.id, &1})

    Enum.map(cards, fn card ->
      %{card | given_to: people[card.given_to_id], answered_by: people[card.answered_by_id]}
    end)
  end

  defp summary(cards), do: Enum.frequencies_by(cards, & &1.answer_kind)

  ## The address

  @impl true
  def handle_event("tab", %{"tab" => tab}, socket),
    do: {:noreply, push_patch(socket, to: address(%{"tab" => tab}))}

  def handle_event("pick", %{"id" => id}, socket) do
    tab = socket.assigns.tab && socket.assigns.tab.key
    {:noreply, push_patch(socket, to: address(%{"tab" => tab, "card" => id}))}
  end

  def handle_event("choose", %{"option" => value}, socket),
    do: {:noreply, assign(socket, :choice, value)}

  def handle_event("older", _params, socket) do
    new_socket = socket |> update(:older, &(&1 + 10)) |> refresh()
    {:noreply, new_socket}
  end

  ## Answers

  def handle_event("approve", %{"card" => id}, socket),
    do: handle_event("approve", %{"id" => id}, socket)

  def handle_event("approve", %{"id" => id}, socket) do
    with_card(socket, id, fn card ->
      case CardClasses.fetch(card.card_class).confirm() do
        nil ->
          approve(socket, card)

        confirm ->
          body =
            gettext("%{risk} This cannot be undone from here.",
              risk: (card.decision || %{})["why"] || ""
            )

          Ask.ask(
            socket,
            [title: confirm.title, body: body, confirm_label: confirm.ok, tone: :danger],
            card,
            "do_approve",
            %{"id" => card.id}
          )
      end
    end)
  end

  def handle_event("do_approve", %{"id" => id}, socket),
    do: with_card(socket, id, &approve(socket, &1))

  def handle_event("answer", %{"card" => id} = params, socket),
    do: with_card(socket, id, &answer(socket, &1, answer_of(&1, params, socket.assigns.choice)))

  def handle_event("open_reject", %{"id" => id}, socket) do
    with_card(socket, id, fn _card ->
      socket |> assign(errors: %{}, reject: @reject_start) |> Windows.open(@reject)
    end)
  end

  def handle_event("open_changes", %{"id" => id}, socket) do
    with_card(socket, id, fn _card ->
      socket |> assign(errors: %{}, changes: %{}) |> Windows.open(@changes)
    end)
  end

  def handle_event("changes", %{"card" => id} = params, socket) do
    with_card(socket, id, fn card ->
      answer = %{
        "answer" => "changes",
        "back_to" => params["back_to"],
        "note" => params["note"] || ""
      }

      socket
      |> assign(:changes, Map.take(params, ["back_to", "note"]))
      |> answered(card, answer, fn ->
        gettext("Sent back for changes. You are asked again when it is ready.")
      end)
    end)
  end

  def handle_event("reject_change", params, socket),
    do: {:noreply, assign(socket, :reject, Map.take(params, ["reason_kind", "note"]))}

  def handle_event("reject", %{"card" => id} = params, socket) do
    with_card(socket, id, fn card ->
      answer = %{
        "answer" => "rejected",
        "note" => params["note"] || "",
        "reason_kind" => params["reason_kind"] || "wrong"
      }

      socket
      |> assign(:reject, Map.take(params, ["reason_kind", "note"]))
      |> answered(card, answer, fn ->
        gettext("Rejected. The run was stopped and the reason was kept.")
      end)
    end)
  end

  def handle_event("open_give", %{"id" => id}, socket) do
    with_card(socket, id, fn card ->
      people = People.may_answer(card, socket.assigns.current_user.id)
      socket |> assign(errors: %{}, people: people, give: %{}) |> Windows.open(@give)
    end)
  end

  def handle_event("give", %{"card" => id} = params, socket) do
    with_card(socket, id, fn card ->
      case MishkaAutomation.give_card(
             card,
             params["to_id"],
             %{note: params["note"]},
             acting(socket, card)
           ) do
        {:ok, given} ->
          [given] = with_people([given])

          socket
          |> Windows.close(@give)
          |> Toast.push(
            :info,
            gettext("Given to %{name}. It stays in your deck until someone answers.",
              name: Parts.person(given.given_to)
            ),
            undo: {:take_back, given.id}
          )
          |> refresh()

        {:error, error} ->
          assign(socket, errors: errors(error), give: Map.take(params, ["to_id", "note"]))
      end
    end)
  end

  def handle_event("take_back", %{"id" => id}, socket),
    do: {:noreply, take_back(socket, id)}

  def handle_event("look", %{"id" => id}, socket) do
    with_card(socket, id, fn card ->
      socket |> assign(:drawer, {:look, card}) |> Windows.open(@drawer, :drawer)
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

  ## Reminders and end times

  def handle_event("open_rules", _params, socket) do
    rules = Settings.get(socket.assigns.current_user.site_id)
    {:noreply, socket |> assign(rules: rules, errors: %{}) |> Windows.open(@rules)}
  end

  def handle_event("rules", params, socket) do
    channels = Map.get(params, "channels", [])

    case channels do
      [] ->
        errors = %{channels: gettext("Choose at least one place to send cards to.")}
        {:noreply, assign(socket, errors: errors, rules: as_typed(socket.assigns.rules, params))}

      _some ->
        {:noreply, save_rules(socket, params, channels)}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  ## Live

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &refresh/1)}

  def handle_info({:toast_undo, {:take_back, id}}, socket),
    do: {:noreply, take_back(socket, id)}

  def handle_info(_message, socket), do: {:noreply, socket}

  # A change heard live reads the deck in place (no skeleton): a waiting card that was not on it
  # is washed once and told in a toast.
  defp refresh(socket) do
    %{current_user: user, tab: tab, card_id: card_id, older: older} = socket.assigns
    deck = deck(user, user.site_id, tab && tab.key, card_id, older)
    new = Enum.reject(deck.cards, &(&1.state != :open or MapSet.member?(shown(socket), &1.id)))

    socket
    |> assign(:deck, Phoenix.LiveView.AsyncResult.ok(deck))
    |> assign(:fresh, MapSet.new(new, & &1.id))
    |> tell_new(new)
  end

  defp shown(%{assigns: %{deck: %{ok?: true, result: %{cards: cards}}}}),
    do: MapSet.new(cards, & &1.id)

  defp shown(_socket), do: MapSet.new()

  defp tell_new(socket, []), do: socket

  defp tell_new(socket, [card | _]) do
    Toast.push(socket, :warn, gettext("A new decision waits: %{title}", title: card.title),
      patch: address(%{"tab" => "waiting", "card" => card.id}),
      link_label: gettext("Open it")
    )
  end

  ## Doing it

  defp approve(socket, card) do
    answered(socket, card, %{"answer" => "approved"}, fn ->
      gettext("Approved. The run goes on.")
    end)
  end

  defp answered(socket, card, answer, words) do
    case MishkaAutomation.answer_wait(card, answer, acting(socket, card)) do
      {:ok, done} ->
        :telemetry.execute(@answered_event, %{count: 1}, %{
          wait_id: done.id,
          kind: answer_kind(answer),
          user_id: socket.assigns.current_user.id
        })

        next = next_card(socket, done.id)

        socket
        |> Windows.close(@reject)
        |> Windows.close(@changes)
        |> assign(choice: nil, errors: %{})
        |> Toast.push(:ok, words.(),
          navigate: Routes.run_path(done.run_id),
          link_label: gettext("Follow the run")
        )
        |> push_patch(to: address(%{"tab" => "waiting", "card" => next}))

      {:error, error} ->
        socket
        |> assign(:errors, errors(error))
        |> refused(error)
    end
  end

  defp answer_kind(%{"answer" => kind}) when is_binary(kind), do: kind
  defp answer_kind(_form), do: "answered"

  # A refusal of the Reject window is drawn under its words; any other in a toast.
  defp refused(socket, error) do
    case Windows.open?(socket.assigns, @reject) or Windows.open?(socket.assigns, @changes) do
      true -> socket
      false -> toast_refusal(socket, error)
    end
  end

  defp toast_refusal(socket, error),
    do: Toast.push(socket, :error, error_text(error))

  defp error_text(%{errors: [first | _]}), do: error_text(first)
  defp error_text(%{message: message}) when is_binary(message), do: message
  defp error_text(_error), do: gettext("This card could not be answered.")

  defp next_card(socket, answered_id) do
    case socket.assigns.deck do
      %{ok?: true, result: %{cards: cards}} ->
        cards
        |> Enum.find(&(&1.id != answered_id and &1.state == :open))
        |> then(&(&1 && &1.id))

      _unread ->
        nil
    end
  end

  defp take_back(socket, id) do
    with_card_socket(socket, id, fn card ->
      case MishkaAutomation.take_back_card(card, acting(socket, card)) do
        {:ok, _back} ->
          socket
          |> Toast.push(:info, gettext("The card is only yours again."))
          |> refresh()

        {:error, error} ->
          toast_refusal(socket, error)
      end
    end)
  end

  defp answer(socket, _card, nil),
    do: Toast.push(socket, :warn, gettext("Pick one of the three answers first."))

  defp answer(socket, card, form),
    do: answered(socket, card, %{"answer" => form}, fn -> answered_words(card, form) end)

  defp answer_of(card, params, choice) do
    case Parts.options(card) do
      {name, _options} when is_binary(choice) and choice != "" -> %{name => choice}
      {_name, _options} -> nil
      nil -> fields_answer(params["form"])
    end
  end

  defp fields_answer(form) when is_map(form) and map_size(form) > 0, do: form
  defp fields_answer(_form), do: nil

  defp answered_words(card, form) do
    label =
      case Parts.options(card) do
        {name, options} ->
          Enum.find_value(options, form[name], &(&1.value == form[name] && &1.label))

        nil ->
          Enum.map_join(form, ", ", fn {_key, value} -> to_string(value) end)
      end

    gettext("Answered: \"%{option}\". The run goes on.", option: label)
  end

  # What the person chose, kept on screen when the form is refused.
  defp as_typed(rules, params) do
    %{
      rules
      | remind_after: cast(nil, params["remind_after"] || "") || rules.remind_after,
        ends_after: cast(nil, params["ends_after"] || "") || rules.ends_after,
        on_end: params["on_end"] || rules.on_end,
        channels: Map.get(params, "channels", []),
        quiet_hours: params["quiet_hours"] == "true"
    }
  end

  defp save_rules(socket, params, channels) do
    user = socket.assigns.current_user
    keys = Settings.keys()

    values = %{
      keys.remind_after => params["remind_after"],
      keys.ends_after => params["ends_after"],
      keys.on_end => params["on_end"],
      keys.channels => channels,
      keys.quiet_hours => params["quiet_hours"] == "true"
    }

    saved =
      Enum.reduce_while(values, :ok, fn {key, value}, :ok ->
        case MishkaCmsCore.Settings.put_as(user, key, cast(key, value), site_id: user.site_id) do
          {:ok, _value} -> {:cont, :ok}
          {:error, error} -> {:halt, {:error, error}}
        end
      end)

    case saved do
      :ok ->
        socket
        |> Windows.close(@rules)
        |> Toast.push(:ok, gettext("The reminders and end times are saved."))

      {:error, _error} ->
        Toast.push(socket, :error, gettext("The reminders and end times could not be saved."))
    end
  end

  defp cast(_key, value) when is_list(value) or is_boolean(value), do: value

  defp cast(_key, value) when is_binary(value) do
    case Integer.parse(value) do
      {number, ""} -> number
      _text -> value
    end
  end

  defp cast(_key, value), do: value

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

  defp find_card(user, id) do
    opts = [actor: user, tenant: user.site_id]

    Enum.find_value([:deck_waiting, :deck_answered, :deck_expired], fn action ->
      Wait
      |> Ash.Query.for_read(action, %{}, opts)
      |> Ash.Query.filter(id == ^id)
      |> Ash.read!(opts ++ [page: false])
      |> List.first()
    end)
  end

  # The person, acting in the card's site (a master on All sites too).
  defp acting(socket, card), do: [actor: socket.assigns.current_user, tenant: card.site_id]

  defp errors(%{errors: errors}) when is_list(errors) do
    Map.new(errors, fn error ->
      {Map.get(error, :field) || :base, error_text(error)}
    end)
  end

  defp errors(_error), do: %{base: gettext("This card could not be answered.")}

  ## What the template draws

  defp deck_counts(%{ok?: true, result: %{counts: counts}}), do: counts
  defp deck_counts(_deck), do: nil

  defp chosen_card_id(%{ok?: true, result: deck}) do
    case deck.chosen || first_open(deck) do
      nil -> nil
      card -> card.id
    end
  end

  defp chosen_card_id(_deck), do: nil

  defp chosen_id(deck), do: chosen_card_id(%{ok?: true, result: deck})

  defp first_open(%{cards: cards}), do: Enum.find(cards, &(&1.state == :open))

  defp first_card(deck, %{key: "waiting"}, _me), do: first_open(deck)
  defp first_card(_deck, _tab, _me), do: nil

  # A card of one's own opens in the panel; another person's answer and an ended card in a drawer.
  defp pick_event(%{state: :open}, _me), do: "pick"
  defp pick_event(%{state: :answered, answered_by_id: me}, me), do: "pick"
  defp pick_event(_card, _me), do: "open_card"

  defp empty_list_title(%{key: "answered"}), do: gettext("You answered nothing yet today")
  defp empty_list_title(%{key: "expired"}), do: gettext("No card ended without an answer")
  defp empty_list_title(_tab), do: gettext("Nothing waits for you")

  defp empty_list_text(%{key: "answered"}),
    do: gettext("Cards you answer show here with what happened next.")

  defp empty_list_text(%{key: "expired"}),
    do: gettext("A card that ends with no answer shows here. It is never approved.")

  defp empty_list_text(_tab),
    do: gettext("Every card is answered. New ones show here the moment a run asks.")

  defp none_title(%{key: "expired"}, deck),
    do:
      ngettext(
        "%{count} card ended without an answer",
        "%{count} cards ended without an answer",
        deck.counts.expired
      )

  defp none_title(%{key: "answered"}, deck),
    do:
      ngettext(
        "%{count} card was answered",
        "%{count} cards were answered",
        deck.counts.answered
      )

  defp none_title(_tab, _deck), do: gettext("The deck is empty")

  defp none_text(%{key: "expired"}, _deck),
    do:
      gettext(
        "Press one on the left to see what happened. An ended card is never approved, and its run was stopped."
      )

  defp none_text(%{key: "answered"}, deck) do
    counts = deck.summary

    gettext(
      "%{approved} were approved, %{changes} went back for changes and %{rejected} were rejected. Press one on the left to see who answered, where, and what happened next.",
      approved: Map.get(counts, :approved, 0) + Map.get(counts, :answered, 0),
      changes: Map.get(counts, :changes, 0),
      rejected: Map.get(counts, :rejected, 0)
    )
  end

  defp none_text(_tab, _deck),
    do:
      gettext(
        "No run is waiting for a person right now. This page fills by itself when one asks."
      )

  defp lately_cols,
    do:
      "grid-cols-[minmax(0,2fr)_minmax(0,1.2fr)_130px_minmax(0,1.4fr)_70px_minmax(0,1.6fr)] max-[900px]:grid-cols-[minmax(0,1fr)_130px]"

  defp by_name(%{answered_by_id: me}, me), do: gettext("You")
  defp by_name(card, _me), do: Parts.person(card.answered_by)

  defp drawer_title({_kind, card}), do: card.title
  defp drawer_title(_none), do: ""

  defp drawer_icon({:look, _card}), do: "hero-document-text"
  defp drawer_icon({:card, %{state: :expired}}), do: "hero-clock"
  defp drawer_icon(_drawer), do: "hero-check-circle"

  defp drawer_sub({:look, card}, _me), do: Parts.from(card)

  defp drawer_sub({:card, %{state: :answered, answered_by_id: me} = card}, me),
    do: gettext("Answered by you %{ago}", ago: Parts.ago(card.answered_at))

  defp drawer_sub({:card, card}, _me) do
    d = card.decision || %{}
    [d["workflow_name"], d["project_name"]] |> Enum.reject(&is_nil/1) |> Enum.join(" · ")
  end

  defp drawer_sub(_none, _me), do: ""

  defp drawer_workflow({:card, %{decision: %{"workflow_id" => id}}}) when is_binary(id), do: id
  defp drawer_workflow(_drawer), do: nil

  attr(:drawer, :any, required: true)
  attr(:me, :string, required: true)

  defp drawer_body(%{drawer: {:look, card}} = assigns) do
    assigns = assign(assigns, :look, (card.decision || %{})["look"] || %{})

    ~H"""
    <div class="flex flex-col gap-4" data-testid="drawer-look">
      <div :if={@look["title"]} class="text-sm font-bold text-[#17161a]">{@look["title"]}</div>
      <p
        :if={@look["text"]}
        class="m-0 whitespace-pre-wrap text-[13px] leading-relaxed text-[#3a382f]"
      >
        {@look["text"]}
      </p>
      <pre
        :if={@look["code"]}
        class="m-0 overflow-x-auto rounded-xl bg-[#17161a] p-4 text-xs text-white"
      >{@look["code"]}</pre>
      <Components.banner tone={:mute}>
        {gettext(
          "This is exactly what the run will use. Nothing changes between this view and the action."
        )}
      </Components.banner>
    </div>
    """
  end

  defp drawer_body(%{drawer: {:card, %{state: :expired} = card}} = assigns) do
    assigns = assign(assigns, :card, card)

    ~H"""
    <div class="flex flex-col gap-4" data-testid="drawer-expired">
      <Components.pill entry={Parts.answer_entry(nil)} />
      <section>
        <h3 class="m-0 mb-1.5 text-xs font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
          {gettext("What happened")}
        </h3>
        <p class="m-0 text-[13px] text-[#3a382f]">
          {gettext(
            "Nobody answered in time: it ended %{ago}, after %{waited}. The run was stopped. An ended card is never approved, so nothing it asked for was done.",
            ago: Parts.ago(@card.until),
            waited: Parts.waited(@card.until && DateTime.diff(@card.until, @card.inserted_at))
          )}
        </p>
      </section>
      <section>
        <h3 class="m-0 mb-1.5 text-xs font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
          {gettext("Who was asked")}
        </h3>
        <dl class="m-0 grid grid-cols-[140px_1fr] gap-y-1.5 text-[13px]">
          <dt class="text-[#6f6d68]">{gettext("People")}</dt>
          <dd class="m-0 text-[#17161a]">{People.who(@card)}</dd>
          <dt class="text-[#6f6d68]">{gettext("Reminders sent")}</dt>
          <dd class="m-0 text-[#17161a]" data-testid="drawer-reminders">{@card.reminders_sent}</dd>
        </dl>
      </section>
    </div>
    """
  end

  defp drawer_body(%{drawer: {:card, card}} = assigns) do
    assigns = assign(assigns, :card, card)

    ~H"""
    <div class="flex flex-col gap-4" data-testid="drawer-answer">
      <Components.pill entry={Parts.answer_entry(@card.answer_kind)} />
      <section>
        <h3 class="m-0 mb-1.5 text-xs font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
          {gettext("The answer")}
        </h3>
        <dl class="m-0 grid grid-cols-[140px_1fr] gap-y-1.5 text-[13px]">
          <dt class="text-[#6f6d68]">{gettext("Answer")}</dt>
          <dd class="m-0 text-[#17161a]">{Parts.answer_entry(@card.answer_kind).label}</dd>
          <dt class="text-[#6f6d68]">{gettext("By")}</dt>
          <dd class="m-0 text-[#17161a]">{by_name(@card, @me)}</dd>
          <dt class="text-[#6f6d68]">{gettext("Where")}</dt>
          <dd class="m-0 text-[#17161a]">{gettext("in the admin")}</dd>
          <dt class="text-[#6f6d68]">{gettext("The run waited")}</dt>
          <dd class="m-0 text-[#17161a]">{Parts.waited(@card.waited_seconds)}</dd>
        </dl>
      </section>
      <section :if={(@card.answer || %{})["note"] not in [nil, ""]}>
        <h3 class="m-0 mb-1.5 text-xs font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
          {if @card.answer_kind == :rejected, do: gettext("The reason"), else: gettext("The words")}
        </h3>
        <p
          :if={Parts.reason_word(@card.reason_kind)}
          class="m-0 mb-1 text-xs font-bold text-[#a23a52]"
        >
          {Parts.reason_word(@card.reason_kind)}
        </p>
        <p class="m-0 text-[13px] text-[#3a382f]" data-testid="drawer-note">{@card.answer["note"]}</p>
      </section>
      <section>
        <h3 class="m-0 mb-1.5 text-xs font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
          {gettext("What happened next")}
        </h3>
        <p class="m-0 text-[13px] text-[#3a382f]">{@card.then_text}.</p>
      </section>
      <Components.banner tone={:mute}>
        {gettext(
          "An answer is never changed afterwards. To undo its effect, start a new run or change the thing by hand."
        )}
      </Components.banner>
    </div>
    """
  end

  defp drawer_body(assigns), do: ~H""

  attr(:name, :string, required: true)
  attr(:label, :string, required: true)
  attr(:value, :any, required: true)
  attr(:options, :list, required: true)

  defp rules_select(assigns) do
    ~H"""
    <label class="flex flex-col gap-1.5 text-xs font-bold text-[#3a382f]">
      {@label}
      <select
        name={@name}
        class="mk-field h-[42px] rounded-[11px] border border-[#ecebe6] bg-white px-3 text-[12.5px] font-semibold"
        data-testid={"rules-" <> @name}
      >
        <option
          :for={{word, value} <- @options}
          value={value}
          selected={to_string(value) == to_string(@value)}
        >
          {word}
        </option>
      </select>
    </label>
    """
  end

  attr(:card, :map, required: true)
  attr(:me, :string, required: true)
  attr(:choice, :string, default: nil)
  attr(:panels, :list, default: [])
  attr(:card_actions, :list, default: [])
  attr(:context, :map, required: true)

  defp chosen_card(assigns) do
    card = assigns.card
    d = card.decision || %{}
    class = CardClasses.fetch(card.card_class)
    options = Parts.options(card)

    assigns =
      assign(assigns,
        d: d,
        open: card.state == :open,
        question: d["kind"] == "question",
        options: options,
        fields: if(options, do: [], else: Parts.fields(card)),
        ok_text: ok_text(card.card_class, d["kind"]),
        confirm?: class.confirm() != nil
      )

    ~H"""
    <Components.card body_class="p-5" testid="chosen-card">
      <div class="flex flex-wrap items-start gap-3">
        <span class="flex h-10 w-10 flex-none items-center justify-center rounded-[12px] bg-[#fbf0e3] text-[#8a5a00]">
          <Components.glyph name="user" size={18} />
        </span>
        <div class="min-w-0 flex-1">
          <h2
            class={["m-0 text-[19px] font-semibold text-[#17161a]", Components.serif_font()]}
            data-testid="chosen-title"
          >
            {@card.title}
          </h2>
          <div class="text-xs font-medium text-[#6f6d68]">{Parts.from(@card)}</div>
        </div>
        <Components.action_button
          :if={@card.run_id}
          icon="ext"
          navigate={Routes.run_path(@card.run_id)}
          data-testid="chosen-run"
        >
          {gettext("Open the run")}
        </Components.action_button>
        <span
          :if={@open}
          class="inline-flex items-center gap-1.5 rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]"
          data-testid="chosen-status"
        >
          <span class="mk-pulse-a h-1.5 w-1.5 rounded-full bg-[#e0a23a]"></span>
          {gettext("Waiting")} ·
          <LivePage.countdown
            :if={@card.until}
            id={"status-left-#{@card.id}"}
            at={@card.until}
            done={gettext("ended")}
          />
        </span>
        <Components.pill
          :if={!@open}
          entry={Parts.answer_entry(@card.answer_kind)}
          testid="chosen-status"
        />
      </div>

      <div class="mt-5 grid grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)] gap-5 max-[1100px]:grid-cols-1">
        <div class="flex min-w-0 flex-col gap-4">
          <section>
            <h3 class="m-0 mb-2 text-xs font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
              {gettext("What it wants to do")}
            </h3>
            <Components.soft class="p-4">
              <div
                class={["text-[18px] leading-snug text-[#17161a]", Components.serif_font()]}
                data-testid="chosen-subject"
              >
                {@d["subject"]}
              </div>
              <p :if={@d["body"]} class="m-0 mt-2 text-[13px] text-[#3a382f]">{@d["body"]}</p>
              <div :if={(@d["chips"] || []) != []} class="mt-3 flex flex-wrap gap-1.5">
                <Components.chip :for={chip <- @d["chips"]}>{chip}</Components.chip>
              </div>
              <button
                :if={@d["look"]}
                type="button"
                phx-click="look"
                phx-value-id={@card.id}
                class="mt-3 border-0 bg-transparent p-0 text-xs font-extrabold text-[#4f4bcc]"
                data-testid="chosen-look"
              >
                {@d["look"]["label"]}
              </button>
            </Components.soft>
          </section>

          <section :if={@question && @open && @options} data-testid="chosen-options">
            <h3 class="m-0 mb-2 text-xs font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
              {gettext("Your answer")}
            </h3>
            <div class="grid grid-cols-3 gap-2 max-[700px]:grid-cols-1">
              <button
                :for={option <- elem(@options, 1)}
                type="button"
                phx-click="choose"
                phx-value-option={option.value}
                aria-pressed={to_string(@choice == option.value)}
                data-testid="chosen-option"
                class={[
                  "flex flex-col items-start gap-1 rounded-xl border bg-white p-3 text-left",
                  @choice == option.value && "border-[#5b57d6] bg-[#faf9ff]",
                  @choice != option.value && "border-[#e2e0d9]"
                ]}
              >
                <span class={[
                  "h-3.5 w-3.5 rounded-full",
                  @choice == option.value && "border-[5px] border-[#5b57d6]",
                  @choice != option.value && "border-2 border-[#cfcdc6]"
                ]}></span>
                <span class="text-[13px] font-bold text-[#17161a]">{option.label}</span>
                <span :if={option.note} class="text-[11.5px] font-medium text-[#6f6d68]">{option.note}</span>
              </button>
            </div>
          </section>

          <section :if={(@d["next"] || []) != []}>
            <h3 class="m-0 mb-2 text-xs font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
              {if @question,
                do: gettext("After your answer, this happens next"),
                else: gettext("If you approve, this happens next")}
            </h3>
            <ol class="m-0 flex list-none flex-col gap-2 p-0" data-testid="chosen-next">
              <li
                :for={{step, n} <- Enum.with_index(@d["next"], 1)}
                class="flex items-center gap-2.5 text-[13px] text-[#3a382f]"
              >
                <span class="flex h-5 w-5 flex-none items-center justify-center rounded-full bg-[#f2f1ec] text-[10.5px] font-extrabold">{n}</span>
                <span class="flex-1">{step["text"]}</span>
                <Components.pill entry={
                  Map.merge(MishkaAutomationWeb.Design.tone(Parts.effect_tone(step["effect"])), %{
                    label: Parts.effect_word(step["effect"]),
                    pulse: nil
                  })
                } />
              </li>
            </ol>
          </section>

          <form
            :if={@open}
            id={"answer-" <> @card.id}
            phx-submit={if @question, do: "answer", else: "approve"}
            class="flex flex-col gap-3"
          >
            <input type="hidden" name="card" value={@card.id} />
            <div
              :if={@question && @fields != []}
              class="flex flex-col gap-3"
              data-testid="chosen-fields"
            >
              <label
                :for={field <- @fields}
                class="flex flex-col gap-1.5 text-xs font-bold text-[#3a382f]"
              >
                {field["label"] || field["name"]}
                <input
                  type="text"
                  name={"form[#{field["name"]}]"}
                  class="mk-field h-[42px] rounded-[11px] border border-[#ecebe6] bg-white px-3 text-[12.5px] font-medium"
                />
              </label>
            </div>
            <div class="flex flex-wrap gap-2">
              <button
                type="submit"
                data-testid="chosen-approve"
                class={[
                  "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white",
                  @question && @options && !@choice && "opacity-55"
                ]}
              >
                {@ok_text}
              </button>
              <Components.action_button
                :if={may_send_back?(@card)}
                phx-click="open_changes"
                phx-value-id={@card.id}
                data-testid="chosen-changes"
              >
                {gettext("Ask for changes")}
              </Components.action_button>
              <Components.action_button
                phx-click="open_reject"
                phx-value-id={@card.id}
                data-testid="chosen-reject"
              >
                {gettext("Reject with a reason")}
              </Components.action_button>
              <Components.action_button
                phx-click="open_give"
                phx-value-id={@card.id}
                data-testid="chosen-give"
              >
                {if @card.given_to_id,
                  do: gettext("Give it to another person"),
                  else: gettext("Give it to someone else")}
              </Components.action_button>
              <Components.action_button
                :for={action <- @card_actions}
                phx-click="card_action"
                phx-value-key={action.key}
                phx-value-id={@card.id}
                data-testid={"card-action-" <> action.key}
              >
                {Gettext.gettext(MishkaCmsCore.Gettext, action.label)}
              </Components.action_button>
            </div>
            <p class="m-0 text-[11.5px] font-medium text-[#6f6d68]">
              {gettext("This answer covers this one call. An answer cannot be changed afterwards.")}
            </p>
          </form>

          <div
            :if={@open && @card.given_to_id}
            class="flex items-center gap-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-4 py-3"
            data-testid="chosen-given"
          >
            <Components.avatar name={Parts.person(@card.given_to)} />
            <span class="flex-1 text-[12.5px] font-medium text-[#3a382f]">
              {gettext(
                "You gave this card to %{name} %{ago}. They were told in the admin. You can still answer it until they do.",
                name: Parts.person(@card.given_to),
                ago: Parts.ago(@card.given_at)
              )}
            </span>
            <Components.action_button
              phx-click="take_back"
              phx-value-id={@card.id}
              data-testid="chosen-take-back"
            >
              {gettext("Take it back")}
            </Components.action_button>
          </div>

          <Parts.result_box :if={!@open} card={@card} me={@me} />
        </div>

        <div class="flex min-w-0 flex-col gap-4">
          <section :if={@d["why"]} class="rounded-xl bg-[#fbf0e3] px-4 py-3">
            <h3 class="m-0 mb-1 text-xs font-bold uppercase tracking-[0.08em] text-[#8a5a00]">
              {gettext("Why it asks")}
            </h3>
            <p class="m-0 text-[13px] text-[#3a382f]" data-testid="chosen-why">{@d["why"]}</p>
          </section>
          <section>
            <h3 class="m-0 mb-1.5 text-xs font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
              {gettext("Who may answer")}
            </h3>
            <p class="m-0 text-[13px] text-[#3a382f]" data-testid="chosen-who">{People.who(@card)}</p>
          </section>
          <PageParts.part
            :for={panel <- @panels}
            part={panel}
            id={"card-panel-" <> panel.key}
            record={@card}
            context={@context}
          />
        </div>
      </div>
    </Components.card>
    """
  end

  # "Ask for changes" is offered on an approval with a step to go back to and a round left.
  defp may_send_back?(%{decision: %{"kind" => "approval", "back_to" => [_ | _]} = d}),
    do: (d["round"] || 0) < (d["rounds_cap"] || 2)

  defp may_send_back?(_card), do: false

  defp chosen_back_to(%{ok?: true, result: deck}) do
    case deck.chosen || first_open(deck) do
      %{decision: %{"back_to" => steps}} when is_list(steps) -> steps
      _none -> []
    end
  end

  defp chosen_back_to(_deck), do: []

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
  def window_ids,
    do: %{drawer: @drawer, reject: @reject, give: @give, rules: @rules, changes: @changes}
end
