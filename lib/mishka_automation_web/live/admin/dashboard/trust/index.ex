# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Trust.Index do
  @moduledoc """
  Trust and budgets (#37) at `/admin/dashboard/automation/trust?request=&view=&kind=&alone=&period=&q=`: the
  ladder of levels, what runs alone and what waits, the requests to go up with the gate of the
  chosen one, the budgets, the ledger and the rules blocked at run time.

  The page is thin. The levels, the requests and the ledger are read as the person
  (`MishkaAutomationWeb.Trust.Page`): a site admin reads their site, a master on All sites every
  site, each row with its site. Every write is an action of the request's card, through
  `MishkaAutomation.Scope`, so its policies decide:

    * **Raise** asks first, then approves the card (`:answer`), which raises the workflow one
      level until its expiry date and writes the ledger
      (`MishkaAutomation.Resources.Changes.LevelAnswered`). With a line not on record it says
      which ones are missing instead.
    * **Refuse** asks why, then refuses the card; the reason is kept in the ledger.
    * The toast of a raise or a refusal has **Undo**, for
      `MishkaAutomation.Workflow.Trust.undo_seconds/0` and only for the person who answered:
      the card's `:undo_level_answer` puts the level back and opens the request again, and the
      ledger keeps the undo.
    * A line of the gate opens its drawer: "Put the proof on record" (`MishkaAutomation.Trust.RecordForm`),
      "Set the date" (`MishkaAutomation.Trust.ExpiryForm`) and "Take it off the record" go through
      the card's `:put_evidence`.

  **Export** makes a CSV file of the ledger as it is kept on the page (kind, words, alone, period)
  at once (`MishkaAutomation.LedgerExport`); the page downloads it in a hidden frame and the bell
  keeps its link for 7 days.

  The request chosen, the budgets' view, the ledger's kind, whether it keeps only what nobody made
  (`alone=true`, a level dropped by itself), its period (`today`, `month`: what the ladder's pills
  and the Overview count) and its words are in the address. The
  ledger is a stream read a page at a time (`ledger_more`), off the page's first paint
  (`start_async/3`). What each level may do is the engine's own rule, with this month's calls of
  each kind, the risk classes with this month's asks, and the site's blocklist with its refusals
  (`MishkaAutomationWeb.Trust.Rules`). **Add a rule** opens the gervaz form of
  `MishkaAutomation.BlockRule` (a master picks the site); a rule's drawer lists its last refusals
  and **Lift this rule** asks first, then removes it through `MishkaAutomation.Scope`. What nothing
  records yet (bots, budgets and spend) comes from `MishkaAutomationWeb.Trust.Sample`.

  The top (the ladder, what each level may do, the requests and the gate, the blocklist) is read
  once after the page connects (`start_async/3`), with a skeleton while it reads; a later address
  change only picks the request again from what it read. When the top or the ledger cannot be
  read, its block says so with **Try again** (`panel_retry`), which reads only that block again;
  the reason goes to the log, never to the page.

  Live: it follows the site's workflows, cards and blocklist (`MishkaAutomation.Topics`); a burst
  of changes reads the ladder, the kinds' calls, the risk classes' asks, the blocklist, the
  requests, the counts and the ledger's shown entries once
  (`MishkaCmsCoreWeb.Live.Admin.LivePage.soon/2`), so a raise or a refusal made elsewhere shows
  here at once.

  ## Telemetry

    * `[:mishka_cms, :automation_trust, :read_failed]` (`read_failed_event/0`) when a block
      could not be read, with the measurement `:count` (`1`) and the metadata `:part` (`:top`,
      `:ledger` or `:ledger_more`) and `:site_id`.
    * `[:mishka_cms, :automation_card, :answered]` after a person raises or refuses here, as the
      Decisions page sends it, with the metadata `:wait_id`, `:kind` (`"approved"`,
      `"rejected"`) and `:user_id`; measurement `:count` (`1`).
    * `[:mishka_cms, :automation_card, :undone]` after a person takes their answer back here,
      with the same metadata (`:kind` the answer taken back); measurement `:count` (`1`).
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.trust")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Logger

  alias MishkaAutomation.BlockRule
  alias MishkaAutomation.Decisions.CardForm
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.{Scope, Topics}
  alias MishkaAutomation.Trust.{ExpiryForm, RecordForm}
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Trust.{Page, Parts, Rules, Sample}
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, Panel, Windows}
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind
  alias Phoenix.LiveView.AsyncResult

  @drawer "trust-drawer"
  @record "trust-record-window"
  @expiry "trust-expiry-window"
  @block "trust-block-window"
  @views ~w(month today model)
  @kinds ~w(raised dropped refused)
  @periods ~w(today month)
  @scopes ~w(all workflow team project person)
  @answered_event [:mishka_cms, :automation_card, :answered]
  @undone_event [:mishka_cms, :automation_card, :undone]
  @failed_event [:mishka_cms, :automation_trust, :read_failed]

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user

    new_socket =
      socket
      |> assign(page_title: gettext("Trust and budgets"), context: %{actor: user})
      |> assign(site: Page.site_label(user))
      |> assign(params: %{}, view: "month", scope: "all", kind: nil, q: nil, chosen_id: nil)
      |> assign(alone: false, period: nil)
      |> assign(
        ladder: Map.new(1..4, &{&1, 0}),
        counts: %{},
        requests: [],
        chosen: nil,
        kinds: [],
        risks: [],
        blocked: []
      )
      |> assign(top: AsyncResult.loading())
      |> assign(
        shown: 0,
        more?: false,
        ledger_loading?: true,
        ledger_key: nil,
        ledger_failed: nil
      )
      |> assign(drawer: nil, form: nil, form_round: 0, answered: nil, download: nil)
      |> assign(blocking?: false)
      |> stream(:ledger, [])
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Toast.attach()
      |> LivePage.follow(&(Topics.workflows(&1) ++ Topics.cards(&1) ++ Topics.block_rules(&1)))
      |> start_top()

    {:ok, new_socket}
  end

  @doc "The telemetry event of a block that could not be read, see the moduledoc."
  @spec read_failed_event() :: [atom()]
  def read_failed_event, do: @failed_event

  @impl true
  def handle_params(params, _uri, socket) do
    new_socket =
      socket
      |> assign(params: Map.take(params, ~w(request view kind alone period q)))
      |> assign(view: Helpers.pick(params["view"], @views, "month"))
      |> assign(kind: Helpers.pick(params["kind"], @kinds, nil))
      |> assign(
        alone: params["alone"] == "true",
        period: Helpers.pick(params["period"], @periods, nil)
      )
      |> assign(q: Helpers.search_text(params["q"]), chosen_id: params["request"])
      |> pick_request()
      |> read_ledger()

    {:noreply, new_socket}
  end

  defp page_path(socket, changes), do: params_path(socket.assigns.params, changes)

  defp params_path(params, changes) do
    query =
      params
      |> Map.merge(changes)
      |> Enum.reject(fn {key, value} ->
        value in [nil, "", "all"] or {key, value} == {"view", "month"}
      end)
      |> Enum.sort()

    Routes.trust_path(query)
  end

  ## Reading

  defp start_top(socket) do
    case connected?(socket) do
      true ->
        user = socket.assigns.current_user

        socket
        |> assign(top: AsyncResult.loading())
        |> MishkaGervaz.Messages.start_async(:top, fn -> top(user) end)

      false ->
        socket
    end
  end

  defp read_top(socket) do
    socket
    |> assign(top(socket.assigns.current_user))
    |> assign(top: AsyncResult.ok(true))
    |> pick_request()
  end

  defp top(user) do
    month = Page.month_start()

    %{
      ladder: Page.ladder(user),
      kinds: Rules.kinds(user, month),
      risks: Rules.risks(user, month),
      blocked: Rules.blocked(user, month),
      counts: Page.ledger_counts(user, month),
      requests: Page.requests(user)
    }
  end

  defp pick_request(%{assigns: %{requests: requests, chosen_id: id}} = socket),
    do: assign(socket, :chosen, Enum.find(requests, &(&1.id == id)) || List.first(requests))

  defp failed(socket, part, reason) do
    Logger.warning("The Trust page could not read its #{part}: #{inspect(reason, limit: 8)}")

    :telemetry.execute(@failed_event, %{count: 1}, %{
      part: part,
      site_id: socket.assigns.current_user.site_id
    })

    socket
  end

  defp ledger_args(%{kind: kind, q: q, alone: alone, period: period, current_user: user}) do
    %{kind: kind && String.to_existing_atom(kind), q: q, alone: alone, since: since(period, user)}
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  # Where a period starts: today in the site's time zone, as the Overview counts it, and this
  # month as the ladder's pills count it.
  defp since("today", user),
    do: RunList.since("today", DateTime.utc_now(), RunList.zone(user.site_id))

  defp since("month", _user), do: Page.month_start()
  defp since(_always, _user), do: nil

  defp ledger_key(assigns), do: Map.take(assigns, [:kind, :q, :alone, :period])

  # The ledger is read again only when what keeps it changed: a new choice of request or of the
  # budgets' view keeps it as it is.
  defp read_ledger(socket) do
    case ledger_key(socket.assigns) == socket.assigns.ledger_key do
      true -> socket
      false -> read_new_ledger(socket)
    end
  end

  defp read_new_ledger(socket) do
    user = socket.assigns.current_user
    args = ledger_args(socket.assigns)

    socket
    |> assign(ledger_key: ledger_key(socket.assigns), ledger_loading?: true, ledger_failed: nil)
    |> MishkaGervaz.Messages.start_async(:ledger, fn -> Page.ledger(user, args, 0) end)
  end

  defp read_ledger_more(socket) do
    %{current_user: user, shown: shown} = socket.assigns
    args = ledger_args(socket.assigns)

    socket
    |> assign(ledger_failed: nil)
    |> MishkaGervaz.Messages.start_async(:ledger_more, fn -> Page.ledger(user, args, shown) end)
  end

  @impl true
  def handle_async(:top, {:ok, top}, socket) do
    new_socket =
      socket
      |> assign(top)
      |> assign(top: AsyncResult.ok(true))
      |> pick_request()

    {:noreply, new_socket}
  end

  def handle_async(:top, {:exit, reason}, socket) do
    new_socket =
      socket
      |> failed(:top, reason)
      |> assign(top: AsyncResult.failed(socket.assigns.top, reason))

    {:noreply, new_socket}
  end

  def handle_async(:ledger, {:ok, %{entries: entries, more?: more?}}, socket) do
    new_socket =
      socket
      |> stream(:ledger, entries, reset: true)
      |> assign(shown: length(entries), more?: more?, ledger_loading?: false)

    {:noreply, new_socket}
  end

  def handle_async(:ledger_more, {:ok, %{entries: entries, more?: more?}}, socket) do
    new_socket =
      socket
      |> stream(:ledger, entries, at: -1)
      |> assign(shown: socket.assigns.shown + length(entries), more?: more?)

    {:noreply, new_socket}
  end

  def handle_async(name, {:exit, reason}, socket) when name in [:ledger, :ledger_more] do
    new_socket =
      socket
      |> failed(name, reason)
      |> assign(ledger_loading?: false, ledger_failed: Atom.to_string(name))

    {:noreply, new_socket}
  end

  defp refresh(socket) do
    %{current_user: user, shown: shown} = socket.assigns
    page = Page.ledger(user, ledger_args(socket.assigns), 0, max(shown, Page.per()))

    socket
    |> read_top()
    |> stream(:ledger, page.entries, reset: true)
    |> assign(shown: length(page.entries), more?: page.more?, ledger_failed: nil)
    |> refresh_drawer()
  end

  # A line's drawer follows its request: when the request was answered elsewhere it closes.
  defp refresh_drawer(%{assigns: %{drawer: %{what: :line, line: %{key: key}}}} = socket) do
    case socket.assigns.chosen do
      %{lines: lines} = request ->
        line = Enum.find(lines, &(&1.key == key))
        assign(socket, :drawer, %{what: :line, line: line, request: request})

      nil ->
        socket |> assign(:drawer, nil) |> Windows.close(@drawer)
    end
  end

  defp refresh_drawer(socket), do: socket

  ## What the person presses

  @impl true
  def handle_event("pick", %{"id" => id}, socket),
    do: {:noreply, push_patch(socket, to: page_path(socket, %{"request" => id}))}

  def handle_event("budget_view", %{"view" => view}, socket),
    do:
      {:noreply,
       push_patch(socket, to: page_path(socket, %{"view" => Helpers.pick(view, @views, nil)}))}

  def handle_event("scope", %{"scope" => scope}, socket),
    do: {:noreply, assign(socket, :scope, Helpers.pick(scope, @scopes, "all"))}

  def handle_event("ledger_kind", %{"kind" => kind}, socket) do
    changes = %{"kind" => Helpers.pick(kind, @kinds, nil), "alone" => nil, "period" => nil}
    {:noreply, push_patch(socket, to: page_path(socket, changes))}
  end

  def handle_event("ledger_more", _params, socket), do: {:noreply, read_ledger_more(socket)}

  def handle_event("panel_retry", %{"key" => "top"}, socket), do: {:noreply, start_top(socket)}

  def handle_event("panel_retry", %{"key" => "ledger"}, socket),
    do: {:noreply, read_new_ledger(socket)}

  def handle_event("panel_retry", %{"key" => "ledger_more"}, socket),
    do: {:noreply, read_ledger_more(socket)}

  def handle_event("open", %{"what" => what, "key" => key}, socket) do
    new_socket =
      case drawer(socket, what, key) do
        nil -> socket
        drawer -> socket |> assign(:drawer, drawer) |> Windows.open(@drawer, :drawer)
      end

    {:noreply, new_socket}
  end

  def handle_event("raise", _params, %{assigns: %{chosen: %{full?: true} = request}} = socket) do
    # TODO: say "It also drops by itself when a check fails three times in a row." once the AI
    # checks are recorded and drop the level
    confirm = [
      title: gettext(~s(Raise "%{name}" to level %{n}?), name: request.name, n: request.to),
      body:
        gettext(
          "It is written to the ledger with your name and the 8 evidence lines. The raise ends on %{day}. Then it drops back to level %{from} until someone looks at it again.",
          day: Page.day(request.until),
          from: request.from
        ),
      tone: :info,
      confirm_label: gettext("Raise it")
    ]

    {:noreply, Ask.ask(socket, confirm, request, "do_raise", %{"id" => request.id})}
  end

  def handle_event("raise", _params, %{assigns: %{chosen: %{} = request}} = socket) do
    missing =
      request.lines
      |> Enum.reject(& &1.on?)
      |> Enum.map_join(", ", & &1.name)

    text =
      gettext("A promotion without evidence is refused. Not on record yet: %{lines}.",
        lines: missing
      )

    {:noreply, Toast.push(socket, :warn, text, ms: 7000)}
  end

  def handle_event("refuse", _params, %{assigns: %{chosen: %{} = request}} = socket) do
    confirm = [
      title: gettext(~s(Refuse the raise of "%{name}"?), name: request.name),
      body:
        gettext(
          "It stays at level %{from}. %{who} sees your reason and can ask again when the evidence is better.",
          from: request.from,
          who: request.asked_by
        ),
      tone: :danger,
      confirm_label: gettext("Refuse it"),
      reason: [
        label: gettext("Why (shown to %{who} and kept in the ledger)", who: request.asked_by),
        placeholder: gettext("The undo was never tried since the template changed"),
        required: true
      ]
    ]

    {:noreply, Ask.ask(socket, confirm, request, "do_refuse", %{"id" => request.id})}
  end

  def handle_event("do_raise", %{"id" => id}, socket) do
    new_socket =
      answer(socket, id, %{"answer" => "approved"}, fn request ->
        gettext(~s("%{name}" is at level %{n} until %{day}.),
          name: request.name,
          n: request.to,
          day: Page.day(request.until)
        )
      end)

    {:noreply, new_socket}
  end

  def handle_event("do_refuse", %{"id" => id} = params, socket) do
    answer = %{
      "answer" => "rejected",
      "note" => params["reason"] || "",
      "reason_kind" => "other"
    }

    new_socket =
      answer(socket, id, answer, fn request ->
        gettext(~s(Refused. "%{name}" stays at level %{n}.), name: request.name, n: request.from)
      end)

    {:noreply, new_socket}
  end

  def handle_event("block", _params, socket) do
    new_socket =
      socket
      |> assign(:blocking?, true)
      |> update(:form_round, &(&1 + 1))
      |> Windows.open(@block)

    {:noreply, new_socket}
  end

  def handle_event("unblock", %{"id" => id}, socket) do
    new_socket =
      case Enum.find(socket.assigns.blocked, &(&1.id == id)) do
        nil ->
          socket

        rule ->
          confirm = [
            title: gettext(~s(Lift "%{rule}"?), rule: rule.rule),
            body:
              gettext(
                "Workflows may run this kind of step again, at what their level lets them do."
              ),
            tone: :danger,
            confirm_label: gettext("Lift it")
          ]

          Ask.ask(socket, confirm, rule, "do_unblock", %{"id" => id})
      end

    {:noreply, new_socket}
  end

  def handle_event("do_unblock", %{"id" => id}, socket) do
    user = socket.assigns.current_user

    new_socket =
      with %{} = shown <- Enum.find(socket.assigns.blocked, &(&1.id == id)),
           {:ok, rule} <- block_rule(user, id),
           :ok <- Scope.destroy(rule, :destroy, user) do
        socket
        |> Windows.close(@drawer)
        |> assign(:drawer, nil)
        |> Toast.push(:ok, gettext(~s("%{rule}" is lifted.), rule: shown.rule))
        |> refresh()
      else
        _refused -> Toast.push(socket, :error, gettext("The rule could not be lifted."))
      end

    {:noreply, new_socket}
  end

  def handle_event("record", %{"line" => line}, %{assigns: %{chosen: %{} = request}} = socket) do
    {id, form} = record_form(socket.assigns.current_user, request, line)

    new_socket =
      socket
      |> Windows.close(@drawer)
      |> assign(:form, form)
      |> update(:form_round, &(&1 + 1))
      |> Windows.open(id)

    {:noreply, new_socket}
  end

  def handle_event("take_off", %{"line" => line}, %{assigns: %{chosen: %{} = request}} = socket) do
    user = socket.assigns.current_user
    name = Trust.name(line)

    new_socket =
      with {:ok, card} <- Trust.request(request.id, user),
           {:ok, _put} <- Scope.update(card, :put_evidence, %{line: line, off: true}, user) do
        socket
        |> Windows.close(@drawer)
        |> Toast.push(:warn, gettext(~s("%{name}" is off the record.), name: name))
        |> refresh()
      else
        {:error, error} -> Toast.push(socket, :error, refusal(error))
      end

    {:noreply, new_socket}
  end

  def handle_event("budget", _params, socket) do
    # TODO: open the budget form once the AI steps plugin stores budgets
    text =
      gettext("Budgets come with the AI steps. Until they do, the site's limits hold every run.")

    new_socket =
      Toast.push(socket, :info, text,
        navigate: Routes.settings_path("limits"),
        link_label: gettext("Open the limits"),
        ms: 7000
      )

    {:noreply, new_socket}
  end

  def handle_event("export", _params, socket) do
    user = socket.assigns.current_user

    new_socket =
      case MishkaAutomation.make_ledger_export(ledger_args(socket.assigns),
             actor: user,
             tenant: user.site_id
           ) do
        {:ok, export} ->
          text =
            ngettext(
              "The ledger was exported: 1 entry as a CSV file. A link is in your notifications.",
              "The ledger was exported: %{count} entries as a CSV file. A link is in your notifications.",
              export.count
            )

          socket
          |> assign(:download, Routes.ledger_export_path(export.id))
          |> Toast.push(:info, text, ms: 7000)

        {:error, error} ->
          Toast.push(socket, :error, refusal(error), ms: 8000)
      end

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp answer(socket, id, answer, said) do
    user = socket.assigns.current_user

    with %{} = request <- Enum.find(socket.assigns.requests, &(&1.id == id)),
         {:ok, card} <- Trust.request(id, user),
         {:ok, done} <- Scope.update(card, :answer, %{answer: answer}, user) do
      :telemetry.execute(@answered_event, %{count: 1}, %{
        wait_id: done.id,
        kind: answer["answer"],
        user_id: user.id
      })

      socket
      |> assign(:answered, %{card: done, request: request})
      |> Toast.push(:ok, said.(request), undo: {:undo_answer, done.id})
      |> push_patch(to: page_path(socket, %{"request" => nil}))
      |> refresh()
    else
      nil -> Toast.push(socket, :warn, gettext("This request is answered already."))
      {:error, error} -> Toast.push(socket, :error, refusal(error), ms: 8000)
    end
  end

  defp undone(:approved, request),
    do:
      gettext(~s(Taken back. "%{name}" is at level %{n} again, and its request is open.),
        name: request.name,
        n: request.from
      )

  defp undone(_rejected, request),
    do: gettext(~s(Taken back. The request of "%{name}" is open again.), name: request.name)

  defp refusal(error) do
    case CardForm.refused(error, RecordForm) do
      [%{message: message} | _rest] when is_binary(message) -> message
      _none -> gettext("It could not be done.")
    end
  end

  defp record_form(_user, request, "expiry") do
    defaults = %{card_id: request.id, until: nil, days: ExpiryForm.days()}
    {@expiry, %{id: @expiry, line: "expiry", request: request, defaults: defaults}}
  end

  defp record_form(user, request, line) do
    people =
      for person <- people(user, request),
          do: {MishkaAutomation.People.display(person), person.id}

    defaults = %{card_id: request.id, line: line, by_id: user.id, people: people}
    {@record, %{id: @record, line: line, request: request, defaults: defaults}}
  end

  # The people a line may be put on record by: the person on the page first, then those who may
  # raise the request's workflow as far as it asks.
  defp people(user, request) do
    %{site_id: site_id, workflow: workflow} = request.card
    raisers = Trust.raisers(site_id, workflow && workflow.project_id, request.to)
    [user | Enum.reject(raisers, &(&1.id == user.id))]
  end

  defp drawer(socket, "line", key) do
    with %{lines: lines} = request <- socket.assigns.chosen,
         %{} = line <- Enum.find(lines, &(&1.key == key)) do
      %{what: :line, line: line, request: request}
    end
  end

  defp drawer(socket, "kind", key),
    do: found(:kind, Enum.find(socket.assigns.kinds, &(&1.key == key)))

  defp drawer(socket, "risk", key),
    do: found(:risk, Enum.find(socket.assigns.risks, &(&1.key == key)))

  defp drawer(socket, "blocked", key) do
    case Enum.find(socket.assigns.blocked, &(&1.key == key)) do
      nil -> nil
      rule -> %{what: :blocked, rule: Map.put(rule, :last, Rules.last_hits(rule))}
    end
  end

  defp drawer(_socket, "model", key),
    do: found(:model, Enum.find(Sample.models(), &(&1.key == key)))

  defp drawer(socket, "entry", id),
    do: found(:entry, Page.ledger_entry(socket.assigns.current_user, id))

  defp drawer(_socket, _what, _key), do: nil

  # The rule as the person reads it: their site's, or any site's for a master.
  defp block_rule(user, id) do
    action = (Scope.master?(user) && :master_get) || :read
    Ash.get(BlockRule, id, action: action, actor: user, tenant: user.site_id)
  end

  defp found(_key, nil), do: nil
  defp found(key, value), do: %{:what => key, key => value}

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &refresh/1)}

  def handle_info(
        {:toast_undo, {:undo_answer, id}},
        %{assigns: %{answered: %{card: %{id: id} = card, request: request}}} = socket
      ) do
    user = socket.assigns.current_user

    new_socket =
      case Scope.update(card, :undo_level_answer, %{}, user) do
        {:ok, _open} ->
          :telemetry.execute(@undone_event, %{count: 1}, %{
            wait_id: card.id,
            kind: to_string(card.answer_kind),
            user_id: user.id
          })

          socket
          |> assign(:answered, nil)
          |> Toast.push(:info, undone(card.answer_kind, request))
          |> push_patch(to: page_path(socket, %{"request" => card.id}))
          |> refresh()

        {:error, error} ->
          Toast.push(socket, :error, refusal(error), ms: 8000)
      end

    {:noreply, new_socket}
  end

  def handle_info({:toast_undo, {:undo_answer, _id}}, socket),
    do: {:noreply, Toast.push(socket, :warn, gettext("It is too late to take this back."))}

  def handle_info({:trust_ledger_q, text}, socket) do
    new_socket =
      case Helpers.search_text(text) == socket.assigns.q do
        true ->
          socket

        false ->
          push_patch(socket,
            to: page_path(socket, %{"q" => Helpers.search_text(text)}),
            replace: true
          )
      end

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %form{}}, socket)
      when form in [RecordForm, ExpiryForm] do
    line = socket.assigns.form && socket.assigns.form.line

    new_socket =
      socket
      |> Windows.close(socket.assigns.form.id)
      |> assign(:form, nil)
      |> Toast.push(:ok, gettext(~s("%{name}" is on record.), name: Trust.name(line)))
      |> refresh()

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %BlockRule{pattern: pattern}}, socket) do
    new_socket =
      socket
      |> Windows.close(@block)
      |> assign(:blocking?, false)
      |> Toast.push(:ok, gettext(~s("%{rule}" is blocked at every level.), rule: pattern))
      |> refresh()

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, BlockRule}, socket),
    do: {:noreply, socket |> Windows.close(@block) |> assign(:blocking?, false)}

  def handle_info({:form_cancelled, form}, socket) when form in [RecordForm, ExpiryForm],
    do:
      {:noreply,
       Windows.close(socket, (socket.assigns.form && socket.assigns.form.id) || @record)}

  def handle_info(_message, socket), do: {:noreply, socket}

  ## The page

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:head, Parts.head(assigns.drawer || %{}))
      |> assign(:position, position(assigns.requests, assigns.chosen))

    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="automation-trust-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <Components.page_head
        live_held={@live_held}
        title={gettext("Trust and budgets")}
        crumbs={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Trust and budgets")}
        ]}
      >
        <:sub>
          {gettext(
            "Every workflow and bot has a level. The level is a ceiling, it is raised only from recorded evidence, and it drops by itself when something breaks."
          )}
        </:sub>
        <:actions>
          <Components.action_button
            icon="list"
            href="#ledger"
            class="h-10"
            data-testid="trust-open-ledger"
          >
            {gettext("Open the ledger")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            icon="plus"
            icon_stroke="2.2"
            phx-click="budget"
            data-testid="trust-new-budget"
          >
            {gettext("New budget")}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <Parts.sections />

      <Panel.panel
        :let={_read}
        async={@top}
        key={:top}
        rows={4}
        error={gettext("The levels and the requests could not be read.")}
        class="flex flex-col gap-4"
      >
        <Parts.ladder ladder={@ladder} counts={@counts} asking={length(@requests)} />

        <div class="grid grid-cols-[minmax(0,1.25fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1">
          <div class="flex min-w-0 flex-col gap-4">
            <Parts.matrix kinds={@kinds} risks={@risks} />
            <Parts.asks requests={@requests} chosen={@chosen} all_sites={@all_sites} />
          </div>
          <Parts.gate request={@chosen} position={@position} of={length(@requests)} />
        </div>
      </Panel.panel>

      <div class="grid grid-cols-[minmax(0,1.25fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1">
        <Parts.budgets view={@view} scope={@scope} site={@site} />
        <div class="flex min-w-0 flex-col gap-4">
          <Parts.ledger
            entries={@streams.ledger}
            counts={@counts}
            kind={@kind}
            alone={@alone}
            period={@period}
            every={params_path(@params, %{"alone" => nil, "period" => nil}) <> "#ledger"}
            q={@q}
            shown={@shown}
            more?={@more?}
            loading?={@ledger_loading?}
            failed={@ledger_failed}
            user={@current_user}
            all_sites={@all_sites}
          />
          <Parts.blocked :if={@top.ok?} rules={@blocked} all_sites={@all_sites} />
        </div>
      </div>

      <Windows.drawer
        id="trust-drawer"
        title={@head.title}
        sub={@head.sub}
        icon={@head.icon}
        tone={@head.tone}
        chips={@head.chips}
        ui={UIAdapter}
      >
        <Parts.drawer_body :if={@drawer} drawer={@drawer} />
        <:actions>
          <.drawer_actions drawer={@drawer} />
        </:actions>
      </Windows.drawer>

      <.record_window :if={@form} form={@form} round={@form_round} user={@current_user} />
      <.block_window :if={@blocking?} round={@form_round} user={@current_user} />

      <iframe
        :if={@download}
        id={"trust-download-" <> Path.basename(@download)}
        src={@download}
        class="hidden"
        title={gettext("Download")}
        data-testid="trust-ledger-download"
      ></iframe>

      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp position(requests, %{id: id}),
    do: (Enum.find_index(requests, &(&1.id == id)) || 0) + 1

  defp position(_requests, _chosen), do: 0

  attr(:drawer, :map, default: nil)

  defp drawer_actions(
         %{drawer: %{what: :line, line: %{measured?: false, on?: true} = line}} = assigns
       ) do
    assigns = assign(assigns, :line, line)

    ~H"""
    <Components.action_button
      variant={:danger_outline}
      phx-click="take_off"
      phx-value-line={@line.key}
      data-testid="trust-take-off"
    >
      {gettext("Take it off the record")}
    </Components.action_button>
    <Components.action_button variant={:primary} phx-click={Windows.ask_close("trust-drawer")}>
      {gettext("Close")}
    </Components.action_button>
    """
  end

  defp drawer_actions(%{drawer: %{what: :line, line: %{measured?: false} = line}} = assigns) do
    assigns = assign(assigns, :line, line)

    ~H"""
    <Components.action_button phx-click={Windows.ask_close("trust-drawer")}>
      {gettext("Close")}
    </Components.action_button>
    <Components.action_button
      variant={:primary}
      phx-click="record"
      phx-value-line={@line.key}
      data-testid="trust-record"
    >
      {(@line.key == "expiry" && gettext("Set the date")) || gettext("Put the proof on record")}
    </Components.action_button>
    """
  end

  defp drawer_actions(%{drawer: %{what: what}} = assigns)
       when what in [:kind, :risk, :entry, :model] do
    assigns = assign(assigns, :go, go(assigns.drawer))

    ~H"""
    <Components.action_button phx-click={Windows.ask_close("trust-drawer")}>
      {gettext("Close")}
    </Components.action_button>
    <Components.action_button variant={:primary} navigate={elem(@go, 1)} data-testid="trust-drawer-go">
      {elem(@go, 0)}
    </Components.action_button>
    """
  end

  defp drawer_actions(%{drawer: %{what: :blocked, rule: rule}} = assigns) do
    assigns = assign(assigns, :rule, rule)

    ~H"""
    <Components.action_button phx-click={Windows.ask_close("trust-drawer")}>
      {gettext("Close")}
    </Components.action_button>
    <Components.action_button
      variant={:danger}
      phx-click="unblock"
      phx-value-id={@rule.id}
      data-testid="trust-blocked-lift"
    >
      {gettext("Lift this rule")}
    </Components.action_button>
    """
  end

  defp drawer_actions(assigns) do
    ~H"""
    <Components.action_button variant={:primary} phx-click={Windows.ask_close("trust-drawer")}>
      {gettext("Close")}
    </Components.action_button>
    """
  end

  defp go(%{what: :kind}), do: {gettext("See the tools"), Routes.settings_path("plugins")}

  defp go(%{what: :risk}),
    do: {gettext("See the decisions"), "/admin/dashboard/automation/decisions"}

  defp go(%{what: :entry, entry: entry}),
    do: {gettext("Open the workflow"), Routes.workflow_path(entry.workflow_id, "trust")}

  defp go(%{what: :model}), do: {gettext("Models and prices"), Routes.settings_path("models")}

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  defp block_window(assigns) do
    assigns = assign(assigns, form_id: "trust-block-form-#{assigns.round}")

    ~H"""
    <UIAdapter.window
      id="trust-block-window"
      icon="shield"
      title={gettext("Block a kind of step")}
      sub={gettext("No workflow may run it, at any level, whatever a person or a prompt says.")}
      request_close={Windows.ask_close("trust-block-window")}
      class="sm:w-[min(600px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={BlockRule}
        current_user={@user}
        submit={:external}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("It is kept with your name. The engine checks it before every step.")}
        </span>
        <Components.action_button phx-click={Windows.ask_close("trust-block-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="trust-block-save"
        >
          {gettext("Block it")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  attr(:form, :map, required: true)
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  defp record_window(assigns) do
    assigns =
      assign(assigns,
        form_id: "#{assigns.form.id}-form-#{assigns.round}",
        resource: (assigns.form.line == "expiry" && ExpiryForm) || RecordForm,
        name: Trust.name(assigns.form.line)
      )

    ~H"""
    <UIAdapter.window
      id={@form.id}
      icon="checkc"
      title={
        (@form.line == "expiry" && gettext("Set the expiry date")) ||
          gettext("Put the proof on record")
      }
      sub={gettext("%{line} · %{name}", line: @name, name: @form.request.name)}
      request_close={Windows.ask_close(@form.id)}
      class="sm:w-[min(600px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@form.defaults}
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("It is kept with your name. It counts for this request only.")}
        </span>
        <button
          type="button"
          phx-click={Windows.ask_close(@form.id)}
          class="h-10 rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
        >
          {gettext("Cancel")}
        </button>
        <button
          type="submit"
          form={@form_id <> "-form"}
          data-testid="trust-record-save"
          class={[
            "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95",
            Tailwind.working_class()
          ]}
        >
          <Tailwind.working label={gettext("Saving…")}>
            {gettext("Put it on record")}
          </Tailwind.working>
        </button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
