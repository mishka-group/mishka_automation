# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Trust.Index do
  @moduledoc """
  The Trust page (#168, layout C) at `/admin/dashboard/automation/trust?tab=&q=&kind=`:
  "Autonomy levels", how much each workflow may do without asking you. Its head counts the
  workflows on each level (each tile a link to them) and the requests to go up; under it four
  tabs, kept in the address as `?tab=`:

    * **Requests** (the first): the open requests to go up, a gervaz table on
      `MishkaAutomation.Wait` (`MishkaAutomation.Resources.Fragments.LevelRequestTable`), the
      ready ones first, 20 at a time, live. Pressing a row opens its panel
      (`MishkaAutomationWeb.Trust.Decide`): what we measured, your checklist, Raise and Refuse
      with Undo, and Show details.
    * **History**: every raise, drop, refusal, answer taken back, request closed and request
      expired, a gervaz table on `MishkaAutomation.LevelChange`
      (`MishkaAutomation.Resources.Fragments.LevelChangeTable`), newest first, live, with Search
      and a kind filter in the address (`q`, `kind`). **Export** asks for a CSV file of what it
      shows; its job writes it in the background (`MishkaAutomation.LedgerExport`), the page shows
      how far it got, then downloads it, and the bell keeps its link for 7 days.
    * **How levels work**: what each level lets each kind of step do, and the risk classes that
      always need a person (`MishkaAutomationWeb.Trust.Rules`). This month's numbers are read only
      when the tab opens, off the page's paint.
    * **Never allowed**: the site's blocklist, a gervaz table on `MishkaAutomation.BlockRule`
      (`:trust_rules`), each rule with its refusals this month, live. **Add a rule** opens its
      gervaz form (pick an installed step type or tool, or type a pattern; a master picks the
      site); pressing a rule opens its drawer, which reads its last refusals then, with **Lift
      this rule**.

  A site admin reads and decides for their site; a master on All sites reads every site, each
  row with its site, and a master with one site picked reads that site.

  ## Live and reads

  The page itself follows only what its head shows: the workflows of its sites (a workflow made,
  deleted, or whose level or state changed) and the level cards (`MishkaAutomation.Topics`).
  Everything else is its tables' own (gervaz `realtime`). A burst of changes reads the head once,
  in the background (`MishkaCmsCoreWeb.Live.Admin.Panel.read/3`), at most once every 2 s
  (`head_every`, in milliseconds, in this module's config); a read that fails shows Try again in
  the head, never a crash. When the opened request changes elsewhere, its panel reads it again.

  ## Telemetry

  The answers' events are `MishkaAutomationWeb.Trust.Decide`'s
  (`[:mishka_cms, :automation_card, :answered]`, `[:mishka_cms, :automation_card, :undone]`);
  the head's read is `[:mishka_cms, :automation_trust, :head_read]` (`head_read_event/0`), with
  the measurement `:count` (`1`) and the metadata `:site_id`, each time it starts.

  ## Test ids

  The page: `automation-trust-page`, `trust-requests` (the Requests table's id), `trust-history`,
  `trust-rules`, `trust-export` (with `trust-export-writing` while its job writes),
  `trust-history-filter-q`, `trust-history-filter-kind`, `trust-add-rule`, `trust-block-save`,
  `trust-ledger-download`; the blocks' own in `MishkaAutomationWeb.Trust.Parts`,
  `MishkaAutomationWeb.Trust.Cells` and `MishkaAutomationWeb.Trust.Decide`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.trust")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Ash.Query

  alias MishkaAutomation.{BlockRule, LevelChange, Scope, Topics}
  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Resources.Fragments.LevelChangeTable
  alias MishkaAutomation.Trust.{ExpiryForm, RecordForm}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Trust.{Decide, Page, Parts, Rules}
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, Panel, UrlNames, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.AsyncResult

  @drawer "trust-drawer"
  @rule_drawer "trust-rule-drawer"
  @block "trust-block-window"
  @head_read [:mishka_cms, :automation_trust, :head_read]
  @history_names [prefix: "lc", filters: [:q, :kind, :by_itself]]
  @history_filters ~w(q kind by_itself)

  @doc "The telemetry event of a head read, see the moduledoc."
  @spec head_read_event() :: [atom()]
  def head_read_event, do: @head_read

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(
        page_title: gettext("Autonomy levels"),
        context: %{actor: socket.assigns.current_user}
      )
      |> assign(tab: "requests", params: %{}, history_state: nil, history_filters: %{})
      |> assign(head: AsyncResult.loading(), head_at: nil, head_timer: nil)
      |> assign(month: AsyncResult.loading(), month_read?: false, kinds: [], risks: [])
      |> assign(drawer: nil, rule: AsyncResult.loading(), form_round: 0, blocking?: false)
      |> assign(writing: nil, download: nil)
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Toast.attach()
      |> Decide.attach(after: &head_soon/1)
      |> MishkaAutomationWeb.Live.tables(&head_topics/1, &head_soon/1, halt: false)
      |> MishkaAutomationWeb.Live.newer(["trust-history"])
      |> read_head()

    {:ok, new_socket}
  end

  defp head_topics(site_id), do: Topics.workflows(site_id) ++ Topics.level_cards(site_id)

  @impl true
  def handle_params(params, uri, socket) do
    tab = Helpers.pick(params["tab"], Parts.tabs(), "requests")
    own = Map.take(params, @history_filters)

    new_socket =
      socket
      |> assign(tab: tab, params: own)
      |> assign(history_filters: %{q: own["q"], kind: own["kind"], by_itself: own["by_itself"]})
      |> assign(history_state: UrlNames.decode(own, uri, LevelChange, @history_names))
      |> opened(tab)

    {:noreply, new_socket}
  end

  defp opened(%{assigns: %{month_read?: false}} = socket, "levels") do
    user = socket.assigns.current_user

    case connected?(socket) do
      true ->
        socket
        |> assign(kinds: Rules.kinds(), risks: Rules.risks(), month_read?: true)
        |> Panel.read(:month, fn ->
          Rules.month(user, MishkaAutomation.Workflow.Trust.month_start(user.site_id))
        end)

      false ->
        assign(socket, kinds: Rules.kinds(), risks: Rules.risks())
    end
  end

  defp opened(socket, _tab), do: socket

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

  ## What the person presses

  @impl true
  def handle_event("trust_" <> _name = event, params, socket),
    do: Decide.handle_event(event, params, socket)

  def handle_event("open", %{"what" => what, "key" => key}, socket) do
    new_socket =
      case drawer(socket, what, key) do
        nil -> socket
        drawer -> socket |> assign(:drawer, drawer) |> Windows.open(@drawer, :drawer)
      end

    {:noreply, new_socket}
  end

  def handle_event("rule_open", %{"id" => id}, socket) when is_binary(id) do
    user = socket.assigns.current_user

    new_socket =
      socket
      |> assign(:rule, AsyncResult.loading())
      |> Panel.read(:rule, fn -> read_rule(user, id) end)
      |> Windows.open(@rule_drawer, :drawer)

    {:noreply, new_socket}
  end

  def handle_event("unblock", _params, %{assigns: %{rule: %{ok?: true, result: rule}}} = socket) do
    confirm = [
      title: gettext(~s(Lift "%{rule}"?), rule: rule.pattern),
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
        |> Toast.push(:ok, gettext(~s("%{rule}" is lifted.), rule: rule.pattern))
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

  defp refusal(%Ash.Error.Invalid{errors: [%{message: message} | _rest]}) when is_binary(message),
    do: message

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
  def handle_info({:toast_undo, {:trust_undo, _id}} = message, socket),
    do: decided(message, socket)

  def handle_info({:form_saved, :create, %form{}} = message, socket)
      when form in [RecordForm, ExpiryForm],
      do: decided(message, socket)

  def handle_info({:form_cancelled, form} = message, socket)
      when form in [RecordForm, ExpiryForm],
      do: decided(message, socket)

  def handle_info({:form_saved, :create, %BlockRule{pattern: pattern}}, socket) do
    new_socket =
      socket
      |> Windows.close(@block)
      |> assign(:blocking?, false)
      |> Toast.push(
        :ok,
        gettext(~s("%{rule}" is never allowed now, at any level.), rule: pattern)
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
        %Phoenix.Socket.Broadcast{topic: "automation:workflow:" <> _rest} = message,
        socket
      ) do
    new_socket =
      case head_changed?(message) do
        true -> LivePage.heard_row(socket, message, %{}, &head_soon/1)
        false -> socket
      end

    {:noreply, new_socket}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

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
  defp exported(
         %{assigns: %{writing: %{id: id} = writing}} = socket,
         %{event: "progress", payload: %{id: id, written: written}}
       ),
       do: assign(socket, :writing, %{writing | written: written})

  defp exported(socket, %{event: event, payload: %{id: id, state: :ready, count: count}})
       when event in ["build", "fail"] do
    unfollow(id)

    text =
      ngettext(
        "The history is exported: 1 entry as a CSV file. A link is in your notifications.",
        "The history is exported: %{count} entries as a CSV file. A link is in your notifications.",
        count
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
    assigns = assign(assigns, :head_words, Parts.head(assigns.drawer))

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
            "How much each workflow may do without asking you. A level goes up only when you raise it, from what its runs show."
          )}
        </:sub>
      </Components.page_head>

      <Parts.levels head={@head} />

      <Parts.tab_bar
        tab={@tab}
        asking={@head.result && @head.result.asking}
        query={Map.take(@params, ["q", "kind"])}
      />

      <section :if={@tab == "requests"} role="tabpanel" data-testid="trust-tab-requests-panel">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id="trust-requests"
          resource={MishkaAutomation.Wait}
          current_user={@current_user}
        />
      </section>

      <section
        :if={@tab == "history"}
        role="tabpanel"
        class="flex flex-col gap-3"
        data-testid="trust-tab-history-panel"
      >
        <p
          :if={by_itself_text(@params["by_itself"])}
          class="flex flex-wrap items-center gap-2 text-[12.5px] font-semibold text-[#5f5c55]"
          data-testid="trust-history-kept"
        >
          {by_itself_text(@params["by_itself"])}
          <.link
            navigate={Routes.trust_path(tab: "history")}
            class="text-[#4f4bcc] underline"
            data-testid="trust-history-every"
          >
            {gettext("Show every entry")}
          </.link>
        </p>
        <MishkaAutomationWeb.Live.newer_line
          table="trust-history"
          count={@newer["trust-history"]}
          noun={:entries}
        />
        <.live_component
          :if={@history_state}
          module={MishkaGervaz.Table.Web.Live}
          id="trust-history"
          resource={LevelChange}
          current_user={@current_user}
          url_state={@history_state}
        >
          <:filter_actions>
            <Components.action_button
              type="button"
              icon="download"
              phx-click="export"
              disabled={@writing != nil}
              data-testid="trust-export"
            >
              {gettext("Export")}
            </Components.action_button>
          </:filter_actions>
        </.live_component>
        <div
          :if={@writing}
          role="status"
          class="text-[12px] font-semibold text-[#3b37a8]"
          data-testid="trust-export-writing"
        >
          {gettext("Writing the file: %{written} of %{count} entries…",
            written: @writing.written,
            count: @writing.count
          )}
        </div>
      </section>

      <section :if={@tab == "levels"} role="tabpanel" data-testid="trust-tab-levels-panel">
        <Parts.matrix kinds={@kinds} risks={@risks} month={@month} />
      </section>

      <section
        :if={@tab == "never"}
        role="tabpanel"
        class="flex flex-col gap-3"
        data-testid="trust-tab-never-panel"
      >
        <div class="flex flex-wrap items-center justify-between gap-3">
          <p class="m-0 text-xs font-medium text-[#6f6d68]">
            {gettext(
              "No workflow may run these, at any level, whatever a person, a budget or a prompt says."
            )}
          </p>
          <Components.action_button
            variant={:primary}
            icon="plus"
            icon_stroke="2.2"
            phx-click="block"
            data-testid="trust-add-rule"
          >
            {gettext("Add a rule")}
          </Components.action_button>
        </div>
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id="trust-rules"
          resource={BlockRule}
          current_user={@current_user}
        />
      </section>

      <Decide.windows
        request={@trust_request}
        form={@trust_form}
        round={@trust_round}
        user={@current_user}
      />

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
        title={(@rule.ok? && @rule.result.pattern) || gettext("A rule")}
        sub={gettext("Never allowed, at any level")}
        icon="shield"
        tone={:danger}
        ui={UIAdapter}
      >
        <Panel.panel
          :let={rule}
          async={@rule}
          key={:rule}
          error={gettext("This rule could not be read. It may be lifted already.")}
        >
          <Parts.rule_body rule={rule} />
        </Panel.panel>
        <:actions>
          <Components.action_button phx-click={Windows.ask_close("trust-rule-drawer")}>
            {gettext("Close")}
          </Components.action_button>
          <Components.action_button
            :if={@rule.ok?}
            variant={:danger}
            phx-click="unblock"
            data-testid="trust-rule-lift"
          >
            {gettext("Lift this rule")}
          </Components.action_button>
        </:actions>
      </Windows.drawer>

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
