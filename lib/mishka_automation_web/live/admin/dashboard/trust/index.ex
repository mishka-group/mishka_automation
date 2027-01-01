# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Trust.Index do
  @moduledoc """
  Autonomy levels (#168) at `/admin/dashboard/automation/trust`: how much each workflow may do
  without asking you, and what it may spend (#267), on one page. A jump bar under the head reaches
  each part; `?tab=requests`, `budgets`, `history`, `levels` or `never` scrolls to it: the address gets the part's section as its
  `#hash` (`MishkaAutomationWeb.Trust.Parts.part_id/1`), which LiveView scrolls to the top of
  the page, so the old tab links still land with the part's head in view; on a fresh page once
  the Requests rows (`requests_drawn`), the ladder and How levels work are in, so nothing that
  arrives above the part moves it.

    * **The ladder** (`MishkaAutomationWeb.Trust.Parts.levels/1`): the workflows on each level,
      each a link to them, how many ask to climb each step (a link to Requests kept to that move),
      this month's raises and drops by themselves, and the site's rule to go up, which a person with the
      settings area changes in a drawer (`MishkaAutomationWeb.Trust.SiteRule`, its test ids there).
    * **Requests**: the table on `MishkaAutomation.Wait`
      (`MishkaAutomation.Resources.Fragments.LevelRequestTable`, drawn by
      `MishkaAutomationWeb.Templates.TrustRequestRows`), those with every check on record first, 20
      at a time, live. Its filter bar keeps it to where the requests stand now (ready, needs
      checks, needs runs, closing soon, read from their workflows' evidence), to one move, and to
      what Search finds, each chip with its live count; they combine, and Clear filters takes
      them all off. The page owns the address (`?status=`, `?move=`, `?find=`): a press patches it
      (`requests_status`, `requests_move`, `requests_find`, `requests_clear`; picking the chip
      that is on takes it off) and the table reads it back, so a reload or Back keeps the list as
      it was. Pressing a row opens its panel beside the list, a sheet below 980px
      (`MishkaAutomationWeb.Trust.Decide.aside/1`): what we measured, your checklist, Raise and
      Refuse with Undo, and Show details.
    * **Budgets** (`MishkaAutomationWeb.Trust.Budgets.Parts`, for a reader of the spend,
      `MishkaAutomation.Spend.Page.reads?/1`): This month (the site's spend of its budget, the
      projection, a bar a day against the daily limit, the chips of `?show=` and the budget rows,
      a gervaz table on `MishkaAutomation.Budget` `:rows` drawn by
      `MishkaAutomationWeb.Templates.TrustBudgetRows`), Today and By model (`?view=today|model`),
      each one read of `MishkaAutomation.Spend.Budgets`. **New budget** in the head, a row, and
      **Change the site budget** open the form `MishkaAutomation.Trust.BudgetForm`
      (`MishkaAutomationWeb.Trust.Budgets.Form`); other pages open it through the address
      (`?budget=new` with `workflows`, `person`, `team` or `project`, or `?budget=<id>`, with
      `field=per_run` or `per_loop` to stand on that field), which the page
      clears once the form is open; one workflow, person or project that has a budget already
      opens that budget instead. The form reads the site's month budget itself (its hints), and
      a master on All sites gets that site's once they pick it (`{:site_picked, ...}`). A By model row opens its drawer, where it went by project.
      While the last refresh of the models' price list failed (`MishkaAutomation.Spend.Prices`), By
      model and a model's drawer say so with its date; **Try again** (`prices_refresh`) refreshes it.
      Another extension adds a block under Budgets: a `:panel` part of the page
      `"automation.trust"` (`MishkaAutomation.Events.trust_page/0`) on `"dashboard:page_parts"`,
      drawn with the context `:actor` and `:site_id`.
    * **History**: the last 30 days (raises, drops and refusals by day) and each kind's count,
      each a link that keeps History to it, then every entry newest first, a gervaz table on
      `MishkaAutomation.LevelChange` (`MishkaAutomation.Resources.Fragments.LevelChangeTable`,
      `MishkaAutomationWeb.Templates.TrustHistoryRows`), live, with Search and a kind filter in
      the address (`q`, `kind`). **Export** asks for a CSV file of what it shows; its job writes it
      in the background (`MishkaAutomation.LedgerExport`), the page shows how far it got, then
      downloads it, and the bell keeps its link for 7 days.
    * **How levels work**: what each level lets each kind of step do, this month's calls of each
      kind, and the risk classes that always need a person (`MishkaAutomationWeb.Trust.Rules`).
    * **Never allowed**: the site's blocklist on a dark box, a gervaz table on
      `MishkaAutomation.BlockRule` (`:trust_rules`, `MishkaAutomationWeb.Templates.TrustRuleRows`),
      each rule with its refusals this month, live. **Add a rule** opens its gervaz form (pick an
      installed step type or tool, or type a pattern; a master picks the site); pressing a rule
      opens its drawer, which reads its last refusals then, with **Lift this rule**.

  A site admin reads and decides for their site; a master on All sites reads every site, each
  row with its site, and a master with one site picked reads that site.

  ## Live and reads

  The page itself follows what its head shows: the workflows of its sites (a workflow made,
  deleted, or whose level or state changed), the level cards and the level history
  (`MishkaAutomation.Topics`). It follows the runs and the step runs of its sites too: a run that
  ends moves what its workflow's request measured, so the open requests of the workflows whose
  runs ended in a burst are drawn again in place (one read of their ids,
  `MishkaGervaz.Table.Web.Live.touch/3`), their chips counted again, the head read again and the
  opened request's panel read again when it is one of them; a step run moves this month's numbers
  of How levels work (the calls, the asks of each risk class, the refusals), read again at most
  once every 2 s as the head is, and a step the blocklist refused draws its rule's refusals again
  in Never allowed. It follows the site's spend too (`MishkaAutomation.Topics.spend/1`): a burst
  of calls reads the shown Budgets view again at most once every 2 s and draws again the budget
  rows the calls counted against, and those a run began or stopped to wait for (one read of their ids). Everything else is its tables' own
  (gervaz `realtime`); a change of
  a workflow also asks Requests to count its chips again (`MishkaGervaz.Table.Web.Live.recount/1`).
  A burst of changes reads the head (four aggregate reads) once, in the background (`MishkaCmsCoreWeb.Live.Admin.Panel.read/3`), at most once every 2 s
  (`head_every`, in milliseconds, in this module's config); a read that fails shows Try again in
  its part, never a crash. This month's numbers of How levels work are read after the page
  connects, then as the step runs move. While a part reads for the first time it shows one grey shape. When the opened
  request changes elsewhere, its panel reads it again.

  ## Telemetry

  The answers' events are `MishkaAutomationWeb.Trust.Decide`'s
  (`[:mishka_cms, :automation_card, :answered]`, `[:mishka_cms, :automation_card, :undone]`);
  the head's read is `[:mishka_cms, :automation_trust, :head_read]` (`head_read_event/0`), with
  the measurement `:count` (`1`) and the metadata `:site_id`, each time it starts. A read of the
  Budgets view is `[:mishka_cms, :automation_trust, :budgets_read]` (`budgets_read_event/0`),
  with `:count` and the metadata `:site_id` and `:view`.

  ## Test ids

  The page: `automation-trust-page`, `trust-tab-<tab>-panel` (each part's section, focusable),
  `trust-requests` (the Requests table's id), `trust-history`,
  `trust-rules`, `trust-export` (with `trust-export-writing` while its job writes),
  `trust-history-kept`, `trust-add-rule`, `trust-block-save`, `trust-ledger-download`,
  `trust-budget-new`, `trust-blocks` (the other extensions' blocks), `trust-model-drawer`; the
  blocks' own in `MishkaAutomationWeb.Trust.Budgets.Parts`, `MishkaAutomationWeb.Trust.Budgets.Form`, `MishkaAutomationWeb.Trust.Parts`, `MishkaAutomationWeb.Trust.Charts`,
  `MishkaAutomationWeb.Trust.Cells`, `MishkaAutomationWeb.Trust.Decide` and the three templates.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.trust")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Ash.Query

  alias MishkaAutomation.{
    BlockRule,
    Budget,
    LevelChange,
    PlainWords,
    Run,
    Scope,
    Spend,
    StepRun,
    Topics,
    Usage,
    Wait
  }

  alias MishkaAutomation.Decisions.RejectForm
  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Resources.Fragments.LevelChangeTable
  alias MishkaAutomation.Settings.{Installed, StandInForm, Store}
  alias MishkaAutomation.Trust.{BudgetForm, ExpiryForm, RecordForm}
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.{Components, Meanwhile, Routes, UIAdapter}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Trust.{Budgets, Decide, Page, Parts, Rules, SiteRule}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, Panel, UrlNames, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.AsyncResult
  alias Phoenix.LiveView.JS

  @drawer "trust-drawer"
  @rule_drawer "trust-rule-drawer"
  @block "trust-block-window"
  @head_read [:mishka_cms, :automation_trust, :head_read]
  @history_names [prefix: "lc", filters: [:q, :kind, :by_itself]]
  @history_filters ~w(q kind by_itself)
  @request_names [prefix: "rq", filters: [:status, :move, :find]]
  @request_filters ~w(status move find)
  @trust_page MishkaAutomation.Events.trust_page()
  @budget_names [prefix: "bg", filters: [:scope]]
  @budget_params ~w(view show)
  @model_drawer "trust-model-drawer"
  @budgets_read [:mishka_cms, :automation_trust, :budgets_read]
  @statuses ~w(ready checks runs closing)
  @moves ~w(1 2 3)

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"

  defp card, do: @card

  @doc "The telemetry event of a head read, see the moduledoc."
  @spec head_read_event() :: [atom()]
  def head_read_event, do: @head_read

  @doc "The telemetry event of a read of the Budgets part, see the moduledoc."
  @spec budgets_read_event() :: [atom()]
  def budgets_read_event, do: @budgets_read

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user

    new_socket =
      socket
      |> assign(page_title: gettext("Autonomy levels"), context: %{actor: user})
      |> assign(tab: nil, params: %{}, history_state: nil, history_filters: %{})
      |> assign(request_state: nil, rule: Trust.rule(user.site_id))
      |> assign(rule_values: nil, rule_own: AsyncResult.loading(), rule_refused: 0)
      |> assign(head: AsyncResult.loading())
      |> assign(head_at: nil, head_timer: nil, month_at: nil, month_timer: nil)
      |> assign(ended_in: MapSet.new(), blocked: MapSet.new())
      |> assign(month: AsyncResult.loading(), kinds: Rules.kinds(), risks: Rules.risks())
      |> assign(drawer: nil, rule_read: AsyncResult.loading(), form_round: 0, blocking?: false)
      |> assign(writing: nil, download: nil, drawn?: false, land: nil)
      |> assign(budgets?: Spend.Page.reads?(user), budget_view: nil, budget_show: "all")
      |> assign(budget_on?: Installed.budget_on?(user.site_id))
      |> assign(blocks: PageParts.all(@trust_page, :panel, %{actor: user, site_id: user.site_id}))
      |> assign(budget_state: nil, budget_block: AsyncResult.loading(), budget_form: nil)
      |> assign(budget_round: 0, spend_at: nil, spend_timer: nil, spent_in: [], held_by: [])
      |> assign(budget_model: nil, budget_model_read: AsyncResult.loading())
      |> assign(prices: Spend.Prices.state(), prices_trying?: false)
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Leave.attach(params: ["tab", "budget"])
      |> Toast.attach()
      |> Decide.attach(after: &head_soon/1, place: :aside)
      |> MishkaAutomationWeb.Live.tables(&head_topics/1, &head_soon/1, halt: false)
      |> MishkaAutomationWeb.Live.newer(["trust-history"])
      |> read_head()
      |> read_month()

    {:ok, new_socket}
  end

  defp head_topics(site_id),
    do:
      Topics.workflows(site_id) ++
        Topics.bots(site_id) ++
        Topics.level_cards(site_id) ++
        Topics.level_changes(site_id) ++
        Topics.runs(site_id) ++
        Topics.step_runs(site_id) ++
        Topics.spend(site_id) ++ Topics.cards(site_id) ++ Store.topics(site_id)

  @impl true
  def handle_params(params, uri, socket) do
    tab = Helpers.pick(params["tab"], Parts.tabs(), nil)
    names = @history_filters ++ @request_filters ++ @budget_params
    own = params |> Helpers.address(names) |> readable()
    requests = Map.take(own, @request_filters)
    view = Helpers.pick(params["view"], Budgets.Parts.views(), "month")
    show = Helpers.pick(params["show"], Budgets.Parts.chips(), "all")

    new_socket =
      socket
      |> assign(tab: tab, params: own)
      |> assign(history_filters: %{q: own["q"], kind: own["kind"], by_itself: own["by_itself"]})
      |> assign(history_state: UrlNames.decode(own, uri, LevelChange, @history_names))
      |> assign(request_state: UrlNames.decode(requests, uri, Wait, @request_names))
      |> assign(budget_state: budget_state(show, uri), budget_show: show)
      |> budget_view(view)
      |> budget_asked(params)
      |> scrolled(tab, uri)

    {:noreply, new_socket}
  end

  # A kind the ledger has, and a search no longer than its table's.
  defp readable(params) do
    for {name, value} <- params,
        name != "kind" or value in LevelChangeTable.kinds(),
        into: %{},
        do: {name, if(name == "q", do: String.slice(value, 0, 120), else: value)}
  end

  # A part the address names (`?tab=history`) is scrolled to once the page is connected: an
  # address without the part's `#hash` (an old link, a chip of the page) is patched to carry it,
  # and LiveView scrolls the section the hash names to the top, its head under the jump bar. A
  # focus would bring a section taller than the screen to its middle, with its head out of view.
  # Until the page is drawn (`drawn?/1`) the patch waits in `land`, which the render turns into a
  # patch the browser makes (`#trust-land`) once it is: scrolled sooner, what arrives above would
  # push the part far down.
  defp scrolled(socket, nil, _uri), do: assign(socket, :land, nil)

  defp scrolled(socket, tab, uri) do
    url = URI.parse(uri)
    land = URI.to_string(%URI{path: url.path, query: url.query, fragment: Parts.part_id(tab)})

    case {connected?(socket) and url.fragment in [nil, ""], drawn?(socket.assigns)} do
      {true, true} -> socket |> assign(:land, nil) |> push_patch(to: land, replace: true)
      {true, false} -> assign(socket, :land, land)
      {false, _drawn?} -> assign(socket, :land, nil)
    end
  end

  # Whether every part above another is in: the Requests rows (`requests_drawn`), the ladder and
  # How levels work.
  defp drawn?(%{drawn?: true, head: %AsyncResult{ok?: true}, month: %AsyncResult{ok?: true}}),
    do: true

  defp drawn?(_assigns), do: false

  defp read_month(socket) do
    user = socket.assigns.current_user

    case connected?(socket) do
      true ->
        socket
        |> assign(month_at: System.monotonic_time(:millisecond), month_timer: nil)
        |> Panel.read(:month, fn -> Rules.month(user, Trust.month_start(user.site_id)) end)

      false ->
        socket
    end
  end

  # A burst of step runs reads this month's numbers again at most once every `head_every`, as the
  # head, and draws again the rules of the blocklist that refused one of them.
  defp steps_moved(socket) do
    socket
    |> month_soon()
    |> rules_refused()
  end

  defp month_soon(%{assigns: %{month_timer: timer}} = socket) when is_reference(timer),
    do: socket

  defp month_soon(socket) do
    case head_wait(socket.assigns.month_at) do
      0 -> read_month(socket)
      wait -> assign(socket, :month_timer, Process.send_after(self(), :trust_month, wait))
    end
  end

  # The rules whose pattern refused a step since the last burst, by site: one read of their ids
  # a site, for the Never allowed table to draw their refusals again.
  defp rules_refused(%{assigns: %{blocked: blocked}} = socket) do
    blocked
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn {site_id, patterns} ->
      BlockRule
      |> Ash.Query.filter(pattern in ^patterns)
      |> Ash.Query.select([:id])
      |> ids_of(tenant: site_id, authorize?: false)
    end)
    |> touch("trust-rules")

    assign(socket, :blocked, MapSet.new())
  end

  # The workflows whose runs ended since the last burst: their open requests are drawn again (what
  # we measured, where they stand), the chips counted again, the head read again, and the opened
  # request's panel read again when it is one of them. One read of the requests' ids.
  defp runs_ended(%{assigns: %{ended_in: ended_in, current_user: user}} = socket) do
    Wait
    |> Ash.Query.for_read(:cards, %{}, Reads.reader(user) ++ [authorize?: false])
    |> Ash.Query.filter(
      purpose == :level and state == :open and workflow_id in ^MapSet.to_list(ended_in)
    )
    |> Ash.Query.select([:id])
    |> ids_of([])
    |> touch("trust-requests")

    MishkaGervaz.Table.Web.Live.recount("trust-requests")

    socket
    |> assign(:ended_in, MapSet.new())
    |> panel_moved(ended_in)
    |> head_soon()
  end

  defp ids_of(query, opts) do
    case Ash.read(query, opts) do
      {:ok, rows} -> Enum.map(rows, & &1.id)
      {:error, _error} -> []
    end
  end

  defp touch([], _table_id), do: :ok
  defp touch(ids, table_id), do: MishkaGervaz.Table.Web.Live.touch(table_id, ids)

  defp panel_moved(
         %{
           assigns: %{
             trust_open_id: open_id,
             trust_request: %AsyncResult{ok?: true, result: %{card: %{workflow_id: workflow_id}}}
           }
         } = socket,
         ended_in
       )
       when is_binary(open_id) do
    case MapSet.member?(ended_in, workflow_id) do
      true -> Decide.heard(socket, %{data: %{id: open_id}})
      false -> socket
    end
  end

  defp panel_moved(socket, _ended_in), do: socket

  ## The head

  defp read_head(socket) do
    case connected?(socket) do
      true ->
        user = socket.assigns.current_user
        :telemetry.execute(@head_read, %{count: 1}, %{site_id: user.site_id})

        socket
        |> assign(head_at: System.monotonic_time(:millisecond), head_timer: nil)
        |> Panel.read(:head, fn -> Page.head(user) end)

      false ->
        socket
    end
  end

  # A burst of changes reads the head once, and never sooner than `head_every` after the last.
  defp head_soon(%{assigns: %{head_timer: timer}} = socket) when is_reference(timer), do: socket

  defp head_soon(socket) do
    case head_wait(socket.assigns.head_at) do
      0 -> read_head(socket)
      wait -> assign(socket, :head_timer, Process.send_after(self(), :trust_head, wait))
    end
  end

  defp head_wait(nil), do: 0

  defp head_wait(at) do
    every = Application.get_env(:mishka_automation, __MODULE__, [])[:head_every] || 2_000
    max(at + every - System.monotonic_time(:millisecond), 0)
  end

  ## Budgets

  defp budget_state(show, uri) do
    scope = (show != "all" && show) || nil
    UrlNames.decode(%{"scope" => scope}, uri, Budget, @budget_names)
  end

  # A view the address names is read once the page is connected: a new view starts from its grey
  # shapes, the same view read again keeps its numbers until the new ones are in.
  defp budget_view(%{assigns: %{budget_view: view}} = socket, view), do: socket

  defp budget_view(socket, view) do
    socket
    |> assign(budget_view: view, budget_block: AsyncResult.loading())
    |> read_budgets()
  end

  defp read_budgets(%{assigns: %{budgets?: true, budget_view: view}} = socket)
       when is_binary(view) do
    case connected?(socket) do
      true ->
        user = socket.assigns.current_user
        site_id = user.site_id
        :telemetry.execute(@budgets_read, %{count: 1}, %{site_id: site_id, view: view})

        socket
        |> assign(spend_at: System.monotonic_time(:millisecond), spend_timer: nil)
        |> Panel.read(:budget_block, fn -> {:ok, budget_read(view, site_id, user)} end)

      false ->
        socket
    end
  end

  defp read_budgets(socket), do: socket

  defp budget_read("month", site_id, user), do: Spend.Budgets.month(site_id, user)
  defp budget_read("today", site_id, user), do: Spend.Budgets.today(site_id, user)
  defp budget_read("model", site_id, user), do: Spend.Budgets.models(site_id, user)

  # The address that opens the form (`?budget=new`, with what it is for, or `?budget=<id>`) opens
  # it once the page is connected, then leaves the address without it, so a reload does not open
  # it again.
  defp budget_asked(%{assigns: %{budgets?: true}} = socket, %{"budget" => asked} = params) do
    case connected?(socket) do
      true ->
        socket
        |> asked(asked, params)
        |> requests_patch(%{}, replace: true)

      false ->
        socket
    end
  end

  defp budget_asked(socket, _params), do: socket

  defp asked(socket, "new", params), do: params |> picked() |> budget_for(socket)
  defp asked(socket, id, params), do: budget_change(socket, id, focus(params["field"]))

  # The field a link names for the window to open on; nil opens it on its first one.
  defp focus(field) when field in ["per_run", "per_loop"], do: field
  defp focus(_field), do: nil

  # A link that names one workflow, person or project ("Change the budget", a person's "Change")
  # opens its budget when it has one, its month's before its day's: one read. Several workflows,
  # or one with no budget yet, open New budget with them picked.
  defp budget_for(picked, socket) do
    case one_thing(picked) do
      {scope, id} ->
        socket.assigns.current_user
        |> budget_row(
          Budget
          |> Ash.Query.filter(scope == ^scope and scope_id == ^id)
          |> Ash.Query.sort(period: :desc)
        )
        |> case do
          %Budget{} = budget -> open_budget_form(socket, change_form(budget))
          nil -> budget_new(socket, picked)
        end

      nil ->
        budget_new(socket, picked)
    end
  end

  defp one_thing(%{scope: "workflow", workflow_ids: [id]}), do: {:workflow, id}
  defp one_thing(%{scope: "person", person_id: id}), do: {:person, id}
  defp one_thing(%{scope: "project", project_id: id}), do: {:project, id}
  defp one_thing(%{scope: "team", team_id: id}), do: {:team, id}
  defp one_thing(_picked), do: nil

  defp picked(%{"workflows" => ids}) when is_binary(ids) do
    workflow_ids =
      ids
      |> String.split(",", trim: true)
      |> Enum.filter(&match?({:ok, _uuid}, Ecto.UUID.cast(&1)))
      |> Enum.take(BudgetForm.most())

    %{scope: "workflow", workflow_ids: workflow_ids}
  end

  defp picked(%{"person" => id}), do: one_picked(:person_id, "person", id)
  defp picked(%{"project" => id}), do: one_picked(:project_id, "project", id)
  defp picked(%{"team" => id}), do: one_picked(:team_id, "team", id)
  defp picked(_params), do: %{}

  defp one_picked(field, scope, id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> %{:scope => scope, field => uuid}
      :error -> %{}
    end
  end

  defp budget_new(socket, picked) do
    user = socket.assigns.current_user

    form = %{
      title: gettext("New budget"),
      sub:
        gettext(
          "Checked before every model call. A run that would pass it stops before it spends."
        ),
      defaults: Budgets.Form.new_defaults(user, picked)
    }

    open_budget_form(socket, form)
  end

  defp budget_change(socket, id, focus \\ nil) do
    user = socket.assigns.current_user

    case budget_row(user, Ash.Query.filter(Budget, id == ^id)) do
      %Budget{} = budget -> open_budget_form(socket, Map.put(change_form(budget), :focus, focus))
      nil -> Toast.push(socket, :error, gettext("This budget is not here any more."))
    end
  end

  defp budget_site(socket) do
    user = socket.assigns.current_user

    case budget_row(user, Ash.Query.filter(Budget, scope == :site and period == :month)) do
      %Budget{} = budget -> open_budget_form(socket, change_form(budget))
      nil -> budget_new(socket, %{scope: "site"})
    end
  end

  defp change_form(budget) do
    %{
      title:
        gettext("Budget of {$name}", name: Budgets.Cells.short_name(budget) |> capitalized()),
      sub: Budgets.Cells.spent_sentence(budget),
      defaults: Budgets.Form.change_defaults(budget)
    }
  end

  defp model_part({:model, provider, _provider_id, model}),
    do: %{kind: :model, provider: provider, model: model}

  defp model_part(kind), do: %{kind: kind}

  defp capitalized(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest
  defp capitalized(name), do: name

  # One budget as the person reads it, with what it spent and its name: one query.
  defp budget_row(user, query) do
    today = Spend.today(user.site_id)
    period = %{today: today, first: Date.beginning_of_month(today)}
    opts = Reads.reader(user)

    query
    |> Ash.Query.for_read((Scope.master?(user) && :every_site) || :read, %{}, opts)
    |> Ash.Query.load(spent: period, unpriced_calls: period)
    |> Ash.Query.load(:name)
    |> Ash.Query.limit(1)
    |> Ash.read_one(opts)
    |> case do
      {:ok, budget} -> budget
      {:error, _error} -> nil
    end
  end

  defp open_budget_form(socket, form) do
    socket
    |> assign(:budget_form, form)
    |> update(:budget_round, &(&1 + 1))
    |> Windows.open(Budgets.Form.id())
  end

  # The open budget was saved elsewhere: told over what is typed, and followed where nothing is.
  defp budget_saved(
         %{assigns: %{budget_form: %{defaults: %{budget_id: id}} = form, current_user: user}} =
           socket,
         message
       ) do
    case Meanwhile.saved_by(message, id, [:change, :master_change]) do
      {:ok, person} ->
        case Windows.dirty?(socket.assigns) do
          true ->
            said = Meanwhile.saved_words(person, user)
            assign(socket, :budget_form, Map.put(form, :saved_by, said))

          false ->
            followed(socket, form, budget_row(user, Ash.Query.filter(Budget, id == ^id)))
        end

      :none ->
        socket
    end
  end

  defp budget_saved(socket, _message), do: socket

  defp followed(socket, form, %Budget{} = budget),
    do: assign(socket, :budget_form, Map.merge(form, change_form(budget)))

  defp followed(socket, _form, nil), do: socket

  defp model_drawer(socket, part) do
    user = socket.assigns.current_user

    socket
    |> assign(:budget_model, part)
    |> assign(:budget_model_read, AsyncResult.loading())
    |> Panel.read(:budget_model_read, fn ->
      {:ok, Spend.Budgets.model(user.site_id, user, part)}
    end)
    |> Windows.open(@model_drawer, :drawer)
  end

  # A burst of spend (or a budget changed) reads the view again at most once every `head_every`,
  # and draws again the budget rows the calls counted against.
  defp spend_soon(%{assigns: %{spend_timer: timer}} = socket) when is_reference(timer),
    do: socket

  defp spend_soon(socket) do
    case head_wait(socket.assigns.spend_at) do
      0 -> spend_now(socket)
      wait -> assign(socket, :spend_timer, Process.send_after(self(), :trust_spend, wait))
    end
  end

  defp spend_now(socket) do
    socket
    |> budgets_spent()
    |> read_budgets()
  end

  # The budget rows the calls of the burst counted against, and those a run waits for or stopped
  # waiting for: one read of their ids, then the table draws those rows again with what they spent
  # now and the runs that wait.
  defp budgets_spent(%{assigns: %{spent_in: [], held_by: []}} = socket), do: socket

  defp budgets_spent(%{assigns: %{spent_in: usages, held_by: held_by}} = socket) do
    user = socket.assigns.current_user

    Budget
    |> Ash.Query.for_read((Scope.master?(user) && :every_site) || :read, %{}, Reads.reader(user))
    |> counted_against(usages, Enum.uniq(held_by))
    |> Ash.Query.select([:id])
    |> ids_of(Reads.reader(user))
    |> touch("trust-budgets")

    assign(socket, spent_in: [], held_by: [])
  end

  defp counted_against(query, usages, held_by) do
    workflows = ids_in(usages, :workflow_id)
    projects = ids_in(usages, :project_id)
    people = ids_in(usages, :person_id)
    teams = ids_in(usages, :team_id)

    Ash.Query.filter(
      query,
      id in ^held_by or
        (scope == :workflow and scope_id in ^workflows) or
        (scope == :project and scope_id in ^projects) or
        (scope == :person and scope_id in ^people) or
        (scope == :team and scope_id in ^teams)
    )
  end

  defp ids_in(usages, field),
    do: usages |> Enum.map(&Map.get(&1, field)) |> Enum.reject(&is_nil/1) |> Enum.uniq()

  ## What the person presses

  @impl true
  def handle_event("trust_" <> _name = event, params, socket),
    do: Decide.handle_event(event, params, socket)

  def handle_event("requests_drawn", _params, socket),
    do: {:noreply, assign(socket, :drawn?, true)}

  def handle_event("requests_status", params, socket) do
    status = Helpers.pick(params["status"], @statuses, nil)
    picked = if status == socket.assigns.params["status"], do: nil, else: status
    {:noreply, requests_patch(socket, %{"status" => picked})}
  end

  def handle_event("requests_move", params, socket) do
    move = Helpers.pick(params["move"], @moves, nil)
    picked = if move == socket.assigns.params["move"], do: nil, else: move
    {:noreply, requests_patch(socket, %{"move" => picked})}
  end

  def handle_event("requests_find", params, socket) do
    find = params |> Map.get("find", "") |> to_string() |> String.trim() |> String.slice(0, 120)
    {:noreply, requests_patch(socket, %{"find" => find}, replace: true)}
  end

  def handle_event("requests_clear", _params, socket),
    do: {:noreply, requests_patch(socket, Map.new(@request_filters, &{&1, nil}))}

  def handle_event("budget_view", %{"view" => view}, socket) do
    view = Helpers.pick(view, Budgets.Parts.views(), "month")
    {:noreply, requests_patch(socket, %{"view" => (view != "month" && view) || nil})}
  end

  def handle_event("budget_scope", %{"scope" => show}, socket) do
    show = Helpers.pick(show, Budgets.Parts.chips(), "all")
    {:noreply, requests_patch(socket, %{"show" => (show != "all" && show) || nil})}
  end

  def handle_event("budget_new", _params, socket), do: {:noreply, budget_new(socket, %{})}

  def handle_event("budget_open", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, budget_change(socket, id)}

  def handle_event("budget_site", _params, socket), do: {:noreply, budget_site(socket)}

  def handle_event("budget_delete", %{"id" => id}, socket) when is_binary(id) do
    user = socket.assigns.current_user

    new_socket =
      case budget_row(user, Ash.Query.filter(Budget, id == ^id)) do
        %Budget{} = budget ->
          Ask.ask(socket, Budgets.Form.delete_question(budget), budget, "do_budget_delete", %{
            "id" => id
          })

        nil ->
          Toast.push(socket, :error, gettext("This budget is not here any more."))
      end

    {:noreply, new_socket}
  end

  def handle_event("do_budget_delete", %{"id" => id}, socket) when is_binary(id) do
    new_socket =
      case BudgetForm.remove(id, socket.assigns.current_user) do
        {:ok, name} ->
          socket
          |> Windows.close(Budgets.Form.id())
          |> assign(:budget_form, nil)
          |> Toast.push(:ok, gettext("The budget of {$name} is deleted.", name: name))
          |> read_budgets()

        {:error, sentence} ->
          Toast.push(socket, :error, sentence)
      end

    {:noreply, new_socket}
  end

  def handle_event("budget_model", %{"key" => key}, socket) do
    new_socket =
      case Budgets.Parts.part_key(key) do
        nil -> socket
        part -> model_drawer(socket, part)
      end

    {:noreply, new_socket}
  end

  def handle_event("prices_refresh", _params, %{assigns: %{prices_trying?: true}} = socket),
    do: {:noreply, socket}

  def handle_event("prices_refresh", _params, socket) do
    user = socket.assigns.current_user

    new_socket =
      socket
      |> assign(:prices_trying?, true)
      |> MishkaGervaz.Messages.start_async(:prices, fn ->
        MishkaAutomation.refresh_prices(actor: user)
      end)

    {:noreply, new_socket}
  end

  def handle_event("open", %{"what" => what, "key" => key}, socket) do
    new_socket =
      case drawer(socket, what, key) do
        nil -> socket
        drawer -> socket |> assign(:drawer, drawer) |> Windows.open(@drawer, :drawer)
      end

    {:noreply, new_socket}
  end

  def handle_event("rule_settings", _params, socket) do
    user = socket.assigns.current_user

    case SiteRule.may?(user) do
      true ->
        new_socket =
          socket
          |> update(:form_round, &(&1 + 1))
          |> assign(rule_values: SiteRule.values(user), rule_own: AsyncResult.loading())
          |> assign(:rule_refused, 0)
          |> Panel.read(:rule_own, fn -> SiteRule.own(user) end)
          |> Windows.open(SiteRule.id(), :drawer)

        {:noreply, new_socket}

      false ->
        {:noreply, socket}
    end
  end

  def handle_event("rule_open", %{"id" => id}, socket) when is_binary(id) do
    user = socket.assigns.current_user

    new_socket =
      socket
      |> assign(:rule_read, AsyncResult.loading())
      |> Panel.read(:rule_read, fn -> read_rule(user, id) end)
      |> Windows.open(@rule_drawer, :drawer)

    {:noreply, new_socket}
  end

  def handle_event(
        "unblock",
        _params,
        %{assigns: %{rule_read: %{ok?: true, result: rule}}} = socket
      ) do
    confirm = [
      title: gettext("Lift \"{$rule}\"?", rule: PlainWords.rule(rule.pattern)),
      body:
        gettext("Workflows may run this kind of step again, as far as their level lets them."),
      tone: :danger,
      confirm_label: gettext("Lift it")
    ]

    {:noreply, Ask.ask(socket, confirm, rule, "do_unblock", %{"id" => rule.id})}
  end

  def handle_event("do_unblock", %{"id" => id}, socket) do
    user = socket.assigns.current_user

    new_socket =
      with {:ok, rule} <- block_rule(user, id),
           :ok <- Scope.destroy(rule, :destroy, user) do
        socket
        |> Windows.close(@rule_drawer)
        |> Toast.push(:ok, gettext("\"{$rule}\" is lifted.", rule: PlainWords.rule(rule.pattern)))
      else
        _refused -> Toast.push(socket, :error, gettext("The rule could not be lifted."))
      end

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

  def handle_event("export", _params, %{assigns: %{writing: nil}} = socket) do
    user = socket.assigns.current_user

    new_socket =
      case MishkaAutomation.make_ledger_export(export_args(socket.assigns.history_filters),
             actor: user,
             tenant: user.site_id
           ) do
        {:ok, export} ->
          Enum.each(
            Topics.ledger_export(export.id),
            &Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1)
          )

          assign(socket, :writing, %{id: export.id, written: 0, count: export.count})

        {:error, error} ->
          Toast.push(socket, :error, refusal(error), ms: 8000)
      end

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # The page's address with `changes` to the filters of Requests, the rest of what it keeps as it
  # is; the part's `tab` is left out, so a filter keeps the reader where they are.
  defp requests_patch(socket, changes, opts \\ []) do
    query = socket.assigns.params |> Map.merge(changes) |> UrlNames.query()
    to = if query == "", do: Routes.trust_path(), else: Routes.trust_path() <> "?" <> query
    push_patch(socket, Keyword.put(opts, :to, to))
  end

  defp export_args(filters) do
    kind = Helpers.pick(text(filters[:kind]), LevelChangeTable.kinds(), nil)

    q =
      case String.trim(text(filters[:q])) do
        "" -> nil
        text -> String.slice(text, 0, 120)
      end

    by_itself = Helpers.pick(text(filters[:by_itself]), ~w(today this_month), nil)
    %{kind: kind, q: q, by_itself: by_itself}
  end

  defp by_itself_text("today"), do: gettext("Only the levels that dropped by themselves today.")

  defp by_itself_text("this_month"),
    do: gettext("Only the levels that dropped by themselves this month.")

  defp by_itself_text(_every), do: nil

  defp text(value) when is_binary(value), do: value
  defp text(value) when is_atom(value) and not is_nil(value), do: Atom.to_string(value)
  defp text(_value), do: ""

  defp refusal(%Ash.Error.Invalid{errors: [%{message: message} = error | _rest]})
       when is_binary(message),
       do: MishkaGervaz.Errors.extract_error_message(error)

  defp refusal(_error), do: gettext("It could not be done.")

  defp drawer(socket, "kind", key),
    do: found(:kind, Enum.find(socket.assigns.kinds, &(&1.key == key)))

  defp drawer(socket, "risk", key),
    do: found(:risk, Enum.find(socket.assigns.risks, &(&1.key == key)))

  defp drawer(_socket, _what, _key), do: nil

  defp found(_key, nil), do: nil
  defp found(key, value), do: %{:what => key, key => value}

  # The rule as the person reads it (their site's, or any site's for a master), with its refusals
  # this month and the last three.
  defp read_rule(user, id) do
    opts = Reads.reader(user)

    BlockRule
    |> Ash.Query.for_read(Scope.action(user, :rows), %{}, opts)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.load(site_load(user))
    |> Ash.read_one(opts)
    |> case do
      {:ok, %BlockRule{} = rule} ->
        {:ok,
         %{
           id: rule.id,
           pattern: rule.pattern,
           why: rule.why,
           site: MishkaAutomationWeb.Helpers.site_name(rule),
           refused: rule.refused_since,
           hits: Rules.last_hits(rule)
         }}

      {:ok, nil} ->
        {:error, :gone}

      {:error, error} ->
        {:error, error}
    end
  end

  defp site_load(%{site_id: nil}), do: [:site]
  defp site_load(_user), do: []

  defp block_rule(user, id) do
    action = (Scope.master?(user) && :master_get) || :read
    Ash.get(BlockRule, id, action: action, actor: user, tenant: user.site_id)
  end

  ## What the page hears

  @impl true
  def handle_async(:prices, {:ok, {:ok, %{failed_at: nil}}}, socket) do
    new_socket =
      socket
      |> assign(prices_trying?: false, prices: Spend.Prices.state())
      |> Toast.push(:ok, gettext("The price list is up to date. Calls from now on use it."))

    {:noreply, new_socket}
  end

  def handle_async(:prices, _failed, socket) do
    new_socket =
      socket
      |> assign(prices_trying?: false, prices: Spend.Prices.state())
      |> Toast.push(:error, gettext("The price list could not be refreshed. Try again later."))

    {:noreply, new_socket}
  end

  @impl true
  def handle_info({:toast_undo, {:trust_undo, _id}} = message, socket),
    do: decided(message, socket)

  def handle_info({:form_saved, :create, %form{}} = message, socket)
      when form in [RecordForm, ExpiryForm, RejectForm],
      do: decided(message, socket)

  def handle_info({:form_cancelled, form} = message, socket)
      when form in [RecordForm, ExpiryForm, RejectForm],
      do: decided(message, socket)

  def handle_info({:form_saved, :create, %BudgetForm{} = saved}, socket) do
    {tone, text} = Budgets.Form.toast(saved)

    patched =
      case saved.outcome in [:changed, :lifted] do
        true -> socket
        false -> requests_patch(socket, %{"view" => nil, "show" => nil})
      end

    new_socket =
      patched
      |> Windows.close(Budgets.Form.id())
      |> assign(:budget_form, nil)
      |> Toast.push(tone, text)
      |> read_budgets()

    {:noreply, new_socket}
  end

  def handle_info({:site_picked, BudgetForm, site_id}, %{assigns: %{budget_form: %{}}} = socket) do
    hints =
      socket.assigns.current_user
      |> Budgets.Form.site_hints(site_id)
      |> Map.put(:site_id, site_id)

    new_socket = update(socket, :budget_form, &%{&1 | defaults: Map.merge(&1.defaults, hints)})
    {:noreply, new_socket}
  end

  def handle_info({:site_picked, BudgetForm, _site_id}, socket), do: {:noreply, socket}

  def handle_info({:form_cancelled, BudgetForm}, socket) do
    new_socket =
      socket
      |> Windows.close(Budgets.Form.id())
      |> assign(:budget_form, nil)

    {:noreply, new_socket}
  end

  def handle_info(:trust_spend, socket), do: {:noreply, spend_now(socket)}

  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %Ash.Notifier.Notification{data: %Usage{} = usage}} =
          message,
        socket
      ) do
    new_socket =
      socket
      |> update(:spent_in, &[usage | &1])
      |> LivePage.heard_row(message, %{}, &spend_soon/1)

    {:noreply, new_socket}
  end

  # Budget was switched on or off, here or on Settings, the price list was refreshed, or the site's rule changed.
  def handle_info({:automation_settings, _site_id, _key}, socket) do
    site_id = socket.assigns.current_user.site_id

    new_socket =
      assign(socket,
        budget_on?: Installed.budget_on?(site_id),
        prices: Spend.Prices.state(),
        rule: Trust.rule(site_id)
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %StandInForm{}}, socket) do
    new_socket =
      socket
      |> Windows.close(SiteRule.id())
      |> assign(:rule, Trust.rule(socket.assigns.current_user.site_id))
      |> Toast.push(:ok, gettext("The rule is saved. It holds from now on."))

    {:noreply, new_socket}
  end

  # Gervaz moves the focus to the top of a refused form in the update it queued just now; the move to the
  # refused input comes after that one.
  def handle_info({:form_failed, _form_id, _failure}, socket) do
    send(self(), :focus_refused)
    {:noreply, socket}
  end

  def handle_info(:focus_refused, socket),
    do: {:noreply, update(socket, :rule_refused, &(&1 + 1))}

  def handle_info({:form_cancelled, StandInForm}, socket),
    do: {:noreply, Windows.close(socket, SiteRule.id())}

  def handle_info(
        %Phoenix.Socket.Broadcast{
          payload: %Ash.Notifier.Notification{data: %Wait{purpose: :budget, held_by_id: id}}
        } = message,
        socket
      ) do
    new_socket =
      socket
      |> update(:held_by, &[id | &1])
      |> LivePage.heard_row(message, %{}, &spend_soon/1)

    {:noreply, new_socket}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:budget:" <> _rest} = message,
        socket
      ) do
    new_socket =
      socket |> budget_saved(message) |> LivePage.heard_row(message, %{}, &spend_soon/1)

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %BlockRule{pattern: pattern}}, socket) do
    new_socket =
      socket
      |> Windows.close(@block)
      |> assign(:blocking?, false)
      |> Toast.push(
        :ok,
        gettext("\"{$rule}\" is never allowed now, at any level.", rule: pattern)
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, BlockRule}, socket) do
    new_socket =
      socket
      |> Windows.close(@block)
      |> assign(:blocking?, false)

    {:noreply, new_socket}
  end

  def handle_info(:trust_head, socket), do: {:noreply, read_head(socket)}

  def handle_info({:trust_history_filter, values}, socket),
    do: {:noreply, assign(socket, :history_filters, values)}

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:ledger_export:" <> _id} = message,
        socket
      ),
      do: {:noreply, exported(socket, message)}

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:wait:level:" <> _rest, payload: payload} =
          message,
        socket
      ) do
    new_socket =
      socket
      |> Decide.heard(payload)
      |> LivePage.heard_row(message, %{}, &head_soon/1)

    {:noreply, new_socket}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:level_change:" <> _rest} = message,
        socket
      ),
      do: {:noreply, LivePage.heard_row(socket, message, %{}, &head_soon/1)}

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:workflow:" <> _rest} = message,
        socket
      ) do
    new_socket =
      case head_changed?(message) do
        true -> LivePage.heard_row(socket, message, %{}, &workflows_moved/1)
        false -> socket
      end

    {:noreply, new_socket}
  end

  # A bot made, ended, brought back or at another level moves the head's counts; the rest of what its topic tells,
  # and of a bot, does not.
  def handle_info(
        %Phoenix.Socket.Broadcast{event: "bot", payload: %{action: %{type: type}} = payload} =
          message,
        socket
      ) do
    moved? =
      type == :create or Enum.any?([:level, :archived_at], &changing?(payload.changeset, &1))

    new_socket =
      if moved?, do: LivePage.heard_row(socket, message, %{}, &head_soon/1), else: socket

    {:noreply, new_socket}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "automation:run:" <> _rest,
          payload: %Ash.Notifier.Notification{data: %Run{workflow_id: workflow_id}} = payload
        } = message,
        socket
      ) do
    new_socket =
      case ended?(payload) do
        true ->
          socket
          |> update(:ended_in, &MapSet.put(&1, workflow_id))
          |> LivePage.heard_row(message, %{}, &runs_ended/1)

        false ->
          socket
      end

    {:noreply, new_socket}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "automation:step_run:" <> _rest,
          payload: %Ash.Notifier.Notification{data: %StepRun{} = step_run}
        } = message,
        socket
      ) do
    new_socket =
      socket
      |> refused_by(step_run)
      |> LivePage.heard_row(message, %{}, &steps_moved/1)

    {:noreply, new_socket}
  end

  def handle_info(:trust_month, socket), do: {:noreply, read_month(socket)}

  def handle_info(_message, socket), do: {:noreply, socket}

  # A run's evidence moves only once it ends: its update that sets when it finished.
  defp ended?(%{action: %{type: :update}, changeset: %Ash.Changeset{} = changeset}),
    do: changing?(changeset, :finished_at)

  defp ended?(_payload), do: false

  defp refused_by(socket, %StepRun{level_gate: :blocked, blocked_by: pattern, site_id: site_id})
       when is_binary(pattern),
       do: update(socket, :blocked, &MapSet.put(&1, {site_id, pattern}))

  defp refused_by(socket, _step_run), do: socket

  # A workflow's level or state moves where its request stands: the head and the chips' counts.
  defp workflows_moved(socket) do
    MishkaGervaz.Table.Web.Live.recount("trust-requests")
    head_soon(socket)
  end

  defp decided(message, socket) do
    {_halt, new_socket} = Decide.handle_info(message, socket)
    {:noreply, new_socket}
  end

  # A workflow made or deleted moves the head's counts; an update only when its level or state
  # changed.
  defp head_changed?(%{event: event}) when event in ["created", "destroyed"], do: true

  defp head_changed?(%{payload: %Ash.Notifier.Notification{changeset: %Ash.Changeset{} = cs}}),
    do: Enum.any?([:level, :state], &changing?(cs, &1))

  defp head_changed?(_message), do: true

  defp changing?(changeset, name),
    do: Map.has_key?(changeset.attributes, name) or Keyword.has_key?(changeset.atomics, name)

  # The job of the export this page asked for: how far it got, then its file or why there is none.
  defp exported(socket, %{event: "progress"} = message), do: Helpers.progressed(socket, message)

  defp exported(socket, %{event: event, payload: %{id: id, state: :ready, count: count}})
       when event in ["build", "fail"] do
    unfollow(id)

    text =
      gettext(
        ".input {$count :number}\n.match $count\none {{The history is exported: 1 entry as a CSV file. A link is in your notifications.}}\n* {{The history is exported: {$count} entries as a CSV file. A link is in your notifications.}}",
        count: count
      )

    socket
    |> assign(writing: nil, download: Routes.ledger_export_path(id))
    |> Toast.push(:info, text, ms: 7000)
  end

  defp exported(socket, %{event: event, payload: %{id: id}}) when event in ["build", "fail"] do
    unfollow(id)

    socket
    |> assign(:writing, nil)
    |> Toast.push(:error, gettext("The history could not be exported. Try again."), ms: 8000)
  end

  defp exported(socket, _message), do: socket

  defp unfollow(id),
    do:
      Enum.each(
        Topics.ledger_export(id),
        &Phoenix.PubSub.unsubscribe(MishkaCmsCore.PubSub, &1)
      )

  ## The page

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        head_words: Parts.head(assigns.drawer),
        asking: assigns.head.result && assigns.head.result.asking,
        landing?: is_binary(assigns.land) and drawn?(assigns)
      )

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
        title={gettext("Autonomy levels")}
        crumbs={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Autonomy levels")}
        ]}
      >
        <:sub>
          {gettext(
            "How much each workflow may do without asking you. A level goes up only when you raise it, from what its runs show, and it drops by itself when runs start to fail."
          )}
        </:sub>
        <:actions :if={@budgets?}>
          <Components.action_button
            variant={:primary}
            icon="plus"
            phx-click="budget_new"
            data-testid="trust-budget-new"
          >
            {gettext("New budget")}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <Parts.tab_bar tab={@tab} asking={@asking} budgets={@budgets?} />
      <span
        :if={@landing?}
        id="trust-land"
        hidden
        phx-mounted={JS.patch(@land, replace: true)}
      ></span>

      <Parts.levels head={@head} rule={@rule} change?={SiteRule.may?(@current_user)} />

      <div class="grid grid-cols-[minmax(0,1fr)_minmax(320px,380px)] items-start gap-4 max-[980px]:grid-cols-1">
        <section
          id="trust-tab-requests-panel"
          tabindex="-1"
          aria-labelledby="trust-requests-title"
          class={[card(), "flex min-w-0 flex-col gap-3 pt-[18px] pb-4 outline-none scroll-mt-16"]}
          data-testid="trust-tab-requests-panel"
        >
          <div class="flex flex-wrap items-start justify-between gap-3 px-5">
            <div class="min-w-0">
              <h2
                id="trust-requests-title"
                class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}
              >
                {gettext("Asking to go up")}
                <span
                  :if={is_integer(@asking)}
                  class="ml-1 rounded-[10px] bg-[#fdf3dc] px-2 py-px align-middle text-[12px] font-bold text-[#8a5a00]"
                >
                  {Localized.number(@asking)}
                </span>
              </h2>
              <p class="m-0 mt-[3px] text-xs font-medium text-[#6f6d68]">
                {gettext(
                  "A person reads how its runs went, then decides. Those with every check on record come first, then the oldest."
                )}
              </p>
            </div>
          </div>
          <.live_component
            :if={@request_state}
            module={MishkaGervaz.Table.Web.Live}
            id="trust-requests"
            resource={Wait}
            current_user={@current_user}
            url_state={@request_state}
          />
        </section>

        <Decide.aside request={@trust_request} open_id={@trust_open_id} user={@current_user} />
      </div>

      <Budgets.Parts.card
        :if={@budgets?}
        on?={@budget_on?}
        view={@budget_view}
        scope={@budget_show}
        block={@budget_block}
        prices={@prices}
        prices_trying?={@prices_trying?}
        table={@budget_state}
        user={@current_user}
        site_name={Budgets.Form.site_name(@current_user)}
        every_site?={Scope.master?(@current_user)}
      />

      <div
        :if={@blocks != []}
        class="grid grid-cols-2 items-start gap-4 max-[1100px]:grid-cols-1"
        data-testid="trust-blocks"
      >
        <PageParts.part
          :for={block <- @blocks}
          part={block}
          id={"trust-block-" <> block.key}
          context={%{actor: @current_user, site_id: @current_user.site_id}}
        />
      </div>

      <div class="grid grid-cols-[minmax(0,1.35fr)_minmax(0,1fr)] items-start gap-4 max-[1180px]:grid-cols-1">
        <section
          id="trust-tab-history-panel"
          tabindex="-1"
          aria-labelledby="trust-history-title"
          class={[card(), "flex min-w-0 flex-col gap-3 pt-[18px] pb-4 outline-none scroll-mt-16"]}
          data-testid="trust-tab-history-panel"
        >
          <div class="flex flex-wrap items-start justify-between gap-3 px-5">
            <div class="min-w-0">
              <h2
                id="trust-history-title"
                class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}
              >
                {gettext("History")}
              </h2>
              <p class="m-0 mt-[3px] text-xs font-medium text-[#6f6d68]">
                {gettext(
                  "Every raise, drop, refusal, answer taken back and change of a rule, newest first. Times in each site's zone."
                )}
              </p>
            </div>
            <Components.action_button
              type="button"
              icon="download"
              phx-click="export"
              disabled={@writing != nil}
              title={gettext("Writes what History shows as a CSV file, in the background")}
              data-testid="trust-export"
            >
              {gettext("Export")}
            </Components.action_button>
          </div>
          <div
            :if={@writing}
            role="status"
            class="px-5 text-[12px] font-semibold text-[#3b37a8]"
            data-testid="trust-export-writing"
          >
            {gettext("Writing the file: {$written} of {$count} entries…",
              written: @writing.written,
              count: @writing.count
            )}
          </div>
          <Parts.history_head head={@head} kind={@params["kind"]} />
          <p
            :if={by_itself_text(@params["by_itself"])}
            class="m-0 flex flex-wrap items-center gap-2 px-5 text-[12.5px] font-semibold text-[#5f5c55]"
            data-testid="trust-history-kept"
          >
            {by_itself_text(@params["by_itself"])}
            <.link
              patch={Routes.trust_path(tab: "history")}
              class="text-[#4f4bcc] underline"
              data-testid="trust-history-every"
            >
              {gettext("Show every entry")}
            </.link>
          </p>
          <div class="px-5">
            <MishkaAutomationWeb.Live.newer_line
              table="trust-history"
              count={@newer["trust-history"]}
              noun={:entries}
            />
          </div>
          <.live_component
            :if={@history_state}
            module={MishkaGervaz.Table.Web.Live}
            id="trust-history"
            resource={LevelChange}
            current_user={@current_user}
            url_state={@history_state}
          />
        </section>

        <div class="flex min-w-0 flex-col gap-4">
          <section
            id="trust-tab-levels-panel"
            tabindex="-1"
            aria-labelledby="trust-how-title"
            class={[card(), "flex flex-col gap-3 px-5 py-[18px] outline-none scroll-mt-16"]}
            data-testid="trust-tab-levels-panel"
          >
            <div>
              <h2
                id="trust-how-title"
                class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}
              >
                {gettext("How levels work")}
              </h2>
              <p class="m-0 mt-[3px] text-xs font-medium text-[#6f6d68]">
                {gettext(
                  "The engine decides at run time from what a step does. A prompt cannot change it. Press a row to see which steps count."
                )}
              </p>
            </div>
            <Parts.matrix kinds={@kinds} risks={@risks} month={@month} rule={@rule} />
            <p class="m-0 text-[11px] font-medium text-[#8a877f]">
              {gettext(
                "\"Waits, for now\": at level 3 an outside or permanent step would run when the step is sure of itself. Nothing can say how sure a step is yet, so it waits for a person until a confidence plugin answers."
              )}
            </p>
          </section>

          <section
            id="trust-tab-never-panel"
            tabindex="-1"
            aria-labelledby="trust-never-title"
            class={[
              Components.dark_block_class(),
              "flex flex-col gap-3 rounded-2xl px-5 py-[18px] text-white outline-none scroll-mt-16"
            ]}
            data-testid="trust-tab-never-panel"
          >
            <div class="flex flex-wrap items-center justify-between gap-3">
              <h2
                id="trust-never-title"
                class={[
                  "m-0 flex items-center gap-2 text-base font-semibold text-white",
                  Components.space_font()
                ]}
              >
                <Components.glyph name="shield" size={16} />
                {gettext("Never allowed, at any level")}
              </h2>
              <button
                type="button"
                phx-click="block"
                class="mk-btn inline-flex h-8 cursor-pointer items-center gap-1.5 rounded-[10px] border-0 bg-white px-3 text-xs font-bold text-[#17161a]"
                data-testid="trust-add-rule"
              >
                <Components.glyph name="plus" size={13} stroke="2.2" />
                {gettext("Add a rule")}
              </button>
            </div>
            <p class="m-0 text-xs font-medium text-[#b3b0a8]">
              {gettext(
                "No workflow may run these, whatever a person or a prompt says. The engine checks them before every step and every tool call of an agent."
              )}
            </p>
            <p
              class="m-0 text-xs font-medium text-[#b3b0a8]"
              data-testid="trust-never-outside"
            >
              {gettext(
                "They hold for workflows only. An agent that connects from outside through the MCP hub may still use such a tool. To stop it there too, add a rule with Never for the tool on the hub's page."
              )}
              <.link navigate={Routes.hub_path()} class="font-bold text-white underline">
                {gettext("Open the MCP hub")}
              </.link>
            </p>
            <.live_component
              module={MishkaGervaz.Table.Web.Live}
              id="trust-rules"
              resource={BlockRule}
              current_user={@current_user}
            />
          </section>
        </div>
      </div>

      <Decide.record_windows form={@trust_form} round={@trust_round} user={@current_user} />

      <Windows.drawer
        id="trust-drawer"
        title={@head_words.title}
        sub={@head_words.sub}
        icon={@head_words.icon}
        tone={@head_words.tone}
        chips={@head_words.chips}
        ui={UIAdapter}
      >
        <Parts.drawer_body :if={@drawer} drawer={@drawer} month={@month} />
        <:actions>
          <Components.action_button variant={:primary} phx-click={Windows.ask_close("trust-drawer")}>
            {gettext("Close")}
          </Components.action_button>
        </:actions>
      </Windows.drawer>

      <Windows.drawer
        id="trust-rule-drawer"
        title={(@rule_read.ok? && PlainWords.rule(@rule_read.result.pattern)) || gettext("A rule")}
        sub={gettext("Never allowed, at any level")}
        icon="shield"
        tone={:danger}
        ui={UIAdapter}
      >
        <Panel.panel
          :let={rule}
          async={@rule_read}
          key={:rule_read}
          error={gettext("This rule could not be read. It may be lifted already.")}
        >
          <Parts.rule_body rule={rule} />
        </Panel.panel>
        <:actions>
          <Components.action_button phx-click={Windows.ask_close("trust-rule-drawer")}>
            {gettext("Close")}
          </Components.action_button>
          <Components.action_button
            :if={@rule_read.ok?}
            variant={:danger}
            phx-click="unblock"
            data-testid="trust-rule-lift"
          >
            {gettext("Lift this rule")}
          </Components.action_button>
        </:actions>
      </Windows.drawer>

      <SiteRule.drawer
        :if={@rule_values}
        values={@rule_values}
        own={@rule_own}
        form_id={"trust-rule-form-#{@form_round}"}
        refused={@rule_refused}
        user={@current_user}
      />

      <.block_window :if={@blocking?} round={@form_round} user={@current_user} />

      <Budgets.Form.window form={@budget_form} round={@budget_round} user={@current_user} />

      <Windows.drawer
        :if={@budgets?}
        id="trust-model-drawer"
        title={
          (@budget_model && Budgets.Parts.part_name(model_part(@budget_model))) || gettext("A model")
        }
        sub={gettext("Where it went this month, by project")}
        icon="chip"
        ui={UIAdapter}
      >
        <Panel.panel
          :let={model}
          async={@budget_model_read}
          key={:budget_model_read}
          error={gettext("This model's spend could not be read.")}
        >
          <Budgets.Parts.prices_note
            prices={@prices}
            trying?={@prices_trying?}
            site_id={@current_user.site_id}
            testid="trust-model-prices"
          />
          <Budgets.Parts.model_body model={model} />
        </Panel.panel>
        <:actions>
          <Components.action_button phx-click={Windows.ask_close("trust-model-drawer")}>
            {gettext("Close")}
          </Components.action_button>
          <Budgets.Parts.model_action part={@budget_model} user={@current_user} />
        </:actions>
      </Windows.drawer>

      <iframe
        :if={@download}
        id={"trust-download-" <> Path.basename(@download)}
        src={@download}
        class="hidden"
        title={gettext("Download")}
        data-testid="trust-ledger-download"
      ></iframe>

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  defp block_window(assigns) do
    assigns = assign(assigns, form_id: "trust-block-form-#{assigns.round}")

    ~H"""
    <UIAdapter.window
      id="trust-block-window"
      icon="shield"
      title={gettext("Never allow a kind of step")}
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
          {gettext("Never allow it")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
