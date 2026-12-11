# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.People.Show do
  @moduledoc """
  One person (#62) at `/admin/dashboard/automation/people/:id?tab=&act=`: their numbers, their
  role in each project and what they may do on top, the cards they have to answer, the workflows
  they made and what they did.

  The person is read as the reader reads People (`MishkaAutomationWeb.People.Page`): a person of
  another site is "not here". A master is named "a master" to a site's people, and the reader's own
  page says "You".

    * **Has to answer** is the deck of Decisions read as the person, a page at a time.
    * **Made by them** is the workflows they own as the reader may read them, a page at a time.
    * **Activity** merges the cards they answered, the levels they changed, the versions they
      published and the runs they started, a page at a time; an entry opens its drawer.
    * **Add a role** and a role's **Edit** open `MishkaAutomation.People.AccessForm` (one role in
      one project and "May answer decision cards of this project", on for a new role), with
      **Undo**; a role that replaces another in the same project says which it replaced.
    * **Remove from Automation** asks why, then keeps the person's roles and takes them away, and
      hands what they own to the first publisher of each project (`MishkaAutomation.Removal`);
      its toast's **Undo** and **Give the roles back** give it all back. It is not offered for
      the owner of the site, a master or the reader themselves, whom Removal refuses.

  Spend, the own agent and the bots come from `MishkaAutomationWeb.People.Sample`.

  Live: it follows the site's workflows, cards, roles and removals (`MishkaAutomation.Topics`) and
  reads the person again once for a burst of changes.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.people.person")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Ash.Query

  alias MishkaAutomation.People.{AccessForm, Roster}
  alias MishkaAutomation.{Removal, Scope, Topics}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.People.{Page, Parts, Sample}
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, Windows}
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind

  @window "person-access-window"
  @drawer "person-drawer"
  @tabs ~w(overview made activity)
  @undo_ms 10_000

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(page_title: gettext("Person"), context: %{actor: socket.assigns.current_user})
      |> assign(id: nil, found: nil, tab: "overview", act: "all", form: nil, form_round: 0)
      |> assign(cards_shown: 0, cards_more?: false, cards_loading?: true)
      |> assign(made_shown: 0, made_more?: false, made_loading?: true, made_total: 0)
      |> assign(acts_shown: 0, acts_more?: false, acts_loading?: true, acts: %{})
      |> assign(counts: %{"all" => 0, "card" => 0, "change" => 0, "run" => 0})
      |> assign(answer_time: nil, drawer: nil, act_key: nil)
      |> stream(:cards, [])
      |> stream(:made, [])
      |> stream(:entries, [])
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Toast.attach()
      |> LivePage.follow(&topics/1)

    {:ok, new_socket}
  end

  defp topics(site_id),
    do:
      Topics.workflows(site_id) ++
        Topics.cards(site_id) ++ Topics.members(site_id) ++ Topics.removals(site_id)

  @impl true
  def handle_params(%{"id" => id} = params, _uri, socket) do
    new_socket =
      socket
      |> assign(tab: Helpers.pick(params["tab"], @tabs, "overview"))
      |> assign(act: Helpers.pick(params["act"], Page.kinds(), "all"))
      |> read_person(id)
      |> read_acts()

    {:noreply, new_socket}
  end

  defp page_path(socket, changes) do
    %{tab: tab, act: act, id: id} = socket.assigns

    query =
      %{"tab" => tab, "act" => act}
      |> Map.merge(changes)
      |> Enum.reject(fn {_key, value} -> value in [nil, "overview", "all"] end)
      |> Enum.sort()

    case query do
      [] -> Routes.person_path(id)
      query -> Routes.person_path(id) <> "?" <> URI.encode_query(query)
    end
  end

  ## Reading

  # The person and their first pages are read when the page opens on them; a change of tab or of
  # the kind of entry reads only what it shows.
  defp read_person(%{assigns: %{id: id, found: %{}}} = socket, id), do: socket

  defp read_person(socket, id) do
    user = socket.assigns.current_user

    case Ecto.UUID.cast(id) do
      {:ok, id} ->
        found = Page.person(user, id)

        socket
        |> assign(id: id, found: found, act_key: nil)
        |> assign(page_title: (found && found.person.name) || gettext("Not here"))
        |> read_pages()

      :error ->
        assign(socket, id: id, found: nil, page_title: gettext("Not here"))
    end
  end

  defp read_pages(%{assigns: %{found: nil}} = socket), do: socket

  defp read_pages(socket) do
    %{current_user: user, found: found} = socket.assigns
    %{person: person, site_id: site_id} = found

    socket
    |> assign(cards_loading?: true, made_loading?: true)
    |> MishkaGervaz.Messages.start_async(:cards, fn -> Page.waiting(person, site_id, 0, user) end)
    |> MishkaGervaz.Messages.start_async(:made, fn -> Page.made(user, person, 0) end)
    |> MishkaGervaz.Messages.start_async(:numbers, fn ->
      {Page.answer_time(person, site_id), Page.activity_counts(person, site_id)}
    end)
  end

  defp read_acts(%{assigns: %{found: nil}} = socket), do: socket
  defp read_acts(%{assigns: %{act: act, act_key: act}} = socket), do: socket

  defp read_acts(socket) do
    %{found: %{person: person, site_id: site_id}, act: act} = socket.assigns

    socket
    |> assign(acts_loading?: true, act_key: act)
    |> MishkaGervaz.Messages.start_async(:acts, fn -> Page.activity(person, site_id, act, 0) end)
  end

  @impl true
  def handle_async(:cards, {:ok, page}, socket) do
    new_socket =
      socket
      |> stream(:cards, page.cards, reset: true)
      |> assign(cards_shown: length(page.cards), cards_more?: page.more?, cards_loading?: false)

    {:noreply, new_socket}
  end

  def handle_async(:cards_more, {:ok, page}, socket) do
    new_socket =
      socket
      |> stream(:cards, page.cards, at: -1)
      |> assign(
        cards_shown: socket.assigns.cards_shown + length(page.cards),
        cards_more?: page.more?
      )

    {:noreply, new_socket}
  end

  def handle_async(:made, {:ok, page}, socket) do
    new_socket =
      socket
      |> stream(:made, page.workflows, reset: true)
      |> assign(
        made_shown: length(page.workflows),
        made_more?: page.more?,
        made_loading?: false
      )

    {:noreply, new_socket}
  end

  def handle_async(:made_more, {:ok, page}, socket) do
    new_socket =
      socket
      |> stream(:made, page.workflows, at: -1)
      |> assign(
        made_shown: socket.assigns.made_shown + length(page.workflows),
        made_more?: page.more?
      )

    {:noreply, new_socket}
  end

  def handle_async(:acts, {:ok, page}, socket) do
    new_socket =
      socket
      |> stream(:entries, page.entries, reset: true)
      |> assign(
        acts_shown: length(page.entries),
        acts_more?: page.more?,
        acts_loading?: false,
        acts: Map.new(page.entries, &{&1.id, &1})
      )

    {:noreply, new_socket}
  end

  def handle_async(:acts_more, {:ok, page}, socket) do
    new_socket =
      socket
      |> stream(:entries, page.entries, at: -1)
      |> assign(
        acts_shown: socket.assigns.acts_shown + length(page.entries),
        acts_more?: page.more?,
        acts: Map.merge(socket.assigns.acts, Map.new(page.entries, &{&1.id, &1}))
      )

    {:noreply, new_socket}
  end

  def handle_async(:numbers, {:ok, {answer_time, counts}}, socket),
    do: {:noreply, assign(socket, answer_time: answer_time, counts: counts)}

  def handle_async(_name, {:exit, _reason}, socket),
    do:
      {:noreply,
       assign(socket, cards_loading?: false, made_loading?: false, acts_loading?: false)}

  defp refresh(socket) do
    socket
    |> assign(:found, nil)
    |> read_person(socket.assigns.id)
    |> assign(:act_key, nil)
    |> read_acts()
  end

  ## What the person presses

  @impl true
  def handle_event("tab", %{"tab" => tab}, socket) when tab in @tabs,
    do: {:noreply, push_patch(socket, to: page_path(socket, %{"tab" => tab}))}

  def handle_event("act", %{"act" => act}, socket),
    do:
      {:noreply,
       push_patch(socket,
         to: page_path(socket, %{"act" => Helpers.pick(act, Page.kinds(), "all")})
       )}

  def handle_event("cards_more", _params, %{assigns: %{found: %{} = found}} = socket) do
    %{current_user: user, cards_shown: shown} = socket.assigns

    {:noreply,
     MishkaGervaz.Messages.start_async(socket, :cards_more, fn ->
       Page.waiting(found.person, found.site_id, shown, user)
     end)}
  end

  def handle_event("made_more", _params, %{assigns: %{found: %{} = found}} = socket) do
    %{current_user: user, made_shown: shown} = socket.assigns

    {:noreply,
     MishkaGervaz.Messages.start_async(socket, :made_more, fn ->
       Page.made(user, found.person, shown)
     end)}
  end

  def handle_event("acts_more", _params, %{assigns: %{found: %{} = found}} = socket) do
    %{act: act, acts_shown: shown} = socket.assigns

    {:noreply,
     MishkaGervaz.Messages.start_async(socket, :acts_more, fn ->
       Page.activity(found.person, found.site_id, act, shown)
     end)}
  end

  def handle_event("open_entry", %{"id" => id}, socket) do
    new_socket =
      case Map.get(socket.assigns.acts, id) do
        nil -> socket
        entry -> socket |> assign(:drawer, entry) |> Windows.open(@drawer, :drawer)
      end

    {:noreply, new_socket}
  end

  def handle_event(
        "add_role",
        _params,
        %{assigns: %{found: %{person: %{removed?: true} = person}}} = socket
      ) do
    text =
      gettext("%{name} has no role any more. Give the roles back first.", name: person.name)

    {:noreply, Toast.push(socket, :warn, text)}
  end

  def handle_event("add_role", _params, %{assigns: %{found: %{} = found}} = socket) do
    defaults = %{
      site_id: found.site_id,
      user_id: found.person.id,
      role: "runner",
      may_answer: true
    }

    {:noreply, open_form(socket, %{title: gettext("Add a role"), defaults: defaults})}
  end

  def handle_event("edit_role", %{"id" => id}, %{assigns: %{found: %{} = found}} = socket) do
    new_socket =
      case Enum.find(found.person.roles, &(&1.id == id)) do
        nil ->
          socket

        member ->
          defaults = %{
            site_id: found.site_id,
            user_id: found.person.id,
            project_id: member.project_id,
            fixed_project: true,
            role: to_string(member.role),
            may_answer: member.may_answer,
            raise_to: to_string(member.raise_to || 0)
          }

          title =
            gettext("Role of %{name} in %{project}",
              name: found.person.name,
              project: member.project || gettext("a project")
            )

          open_form(socket, %{title: title, defaults: defaults})
      end

    {:noreply, new_socket}
  end

  def handle_event("owner_role", _params, %{assigns: %{found: %{person: person}}} = socket) do
    text =
      case person.master? do
        true -> gettext("A master has every role on every site. It cannot be lowered here.")
        false -> gettext("The owner of the site has every role. It cannot be lowered here.")
      end

    {:noreply, Toast.push(socket, :info, text)}
  end

  def handle_event("budget", _params, socket) do
    # TODO: open the person's budget form once the AI steps plugin stores budgets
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

  def handle_event("their_cards", _params, %{assigns: %{found: %{} = found}} = socket) do
    first = Parts.first(found.person)

    text =
      case found.waiting do
        0 ->
          gettext("Nothing waits for %{name}.", name: first)

        count ->
          ngettext(
            ~s(1 card waits for %{name}. It is listed under "Has to answer".),
            ~s(%{count} cards wait for %{name}. They are listed under "Has to answer".),
            count,
            name: first
          )
      end

    new_socket =
      socket
      |> push_patch(to: page_path(socket, %{"tab" => "overview"}))
      |> Toast.push(:info, text)

    {:noreply, new_socket}
  end

  def handle_event("remove", _params, %{assigns: %{found: %{person: person}}} = socket) do
    new_socket =
      cond do
        person.owner? ->
          Toast.push(socket, :warn, Removal.owner_text())

        person.me? ->
          Toast.push(socket, :warn, gettext("You cannot remove yourself."))

        true ->
          confirm = [
            title: gettext("Remove %{name} from Automation?", name: person.name),
            body:
              gettext(
                "They lose every role here and cannot open Automation. What they made stays and goes to the first publisher of each project. Their account of the CMS is not touched."
              ),
            tone: :danger,
            confirm_label: gettext("Remove them"),
            reason: [
              label: gettext("Why"),
              placeholder: gettext("They left the team"),
              required: true
            ]
          ]

          Ask.ask(socket, confirm, person, "do_remove", %{"id" => person.id})
      end

    {:noreply, new_socket}
  end

  def handle_event("do_remove", params, %{assigns: %{found: %{} = found}} = socket) do
    user = socket.assigns.current_user
    reason = String.trim(params["reason"] || "")
    input = %{user_id: found.person.id, reason: reason}

    new_socket =
      case Scope.create(Removal, :remove, input, user, found.site_id) do
        {:ok, removal} ->
          socket
          |> Toast.push(
            :ok,
            gettext("%{name} has no role in Automation any more.", name: found.person.name),
            undo: {:give_back, removal.id},
            ms: @undo_ms
          )
          |> refresh()

        {:error, error} ->
          Toast.push(socket, :error, refusal(error), ms: 8000)
      end

    {:noreply, new_socket}
  end

  def handle_event("give_back", _params, %{assigns: %{found: %{} = found}} = socket),
    do: {:noreply, give_back(socket, open_removal(found))}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp open_form(socket, form) do
    socket
    |> assign(:form, form)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(@window)
  end

  defp open_removal(%{person: person, site_id: site_id}) do
    id = person.id

    Removal
    |> Ash.Query.filter(user_id == ^id and is_nil(given_back_at))
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp give_back(socket, nil),
    do: Toast.push(socket, :warn, gettext("The roles are given back already."))

  defp give_back(socket, removal) do
    user = socket.assigns.current_user

    case Scope.update(removal, :give_back, %{}, user) do
      {:ok, _given} ->
        name = (socket.assigns.found && socket.assigns.found.person.name) || gettext("They")

        socket
        |> Toast.push(:ok, gettext("%{name} has the roles back.", name: name))
        |> refresh()

      {:error, error} ->
        Toast.push(socket, :error, refusal(error), ms: 8000)
    end
  end

  defp refusal(%Ash.Error.Forbidden{}),
    do: gettext("You may not do this. It needs the owner of the site or a master.")

  defp refusal(%{errors: [%{message: message} | _rest]}) when is_binary(message), do: message

  defp refusal(%{errors: [error | _rest]}), do: Exception.message(error)
  defp refusal(_error), do: gettext("It could not be done.")

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &refresh/1)}

  def handle_info({:form_saved, :create, %AccessForm{} = saved}, socket) do
    text =
      case socket.assigns.found do
        %{person: person, members: members} -> Page.saved_text(saved, person.name, members)
        nil -> Page.saved_text(saved, gettext("They"), [])
      end

    new_socket =
      socket
      |> Windows.close(@window)
      |> assign(:form, nil)
      |> Toast.push(:ok, text, undo: {:access, saved}, ms: @undo_ms)
      |> refresh()

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, AccessForm}, socket),
    do: {:noreply, Windows.close(socket, @window)}

  def handle_info({:toast_undo, {:access, saved}}, socket) do
    new_socket =
      case AccessForm.undo(saved, socket.assigns.current_user) do
        :ok ->
          socket
          |> Toast.push(:info, gettext("Taken back. The role is as it was."))
          |> refresh()

        {:error, _error} ->
          Toast.push(socket, :warn, gettext("It could not be taken back."))
      end

    {:noreply, new_socket}
  end

  def handle_info({:toast_undo, {:give_back, id}}, socket) do
    removal =
      Removal
      |> Ash.Query.filter(id == ^id and is_nil(given_back_at))
      |> Ash.read_one!(
        tenant: socket.assigns.found && socket.assigns.found.site_id,
        authorize?: false
      )

    {:noreply, give_back(socket, removal)}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  ## The page

  @impl true
  def render(%{found: nil} = assigns) do
    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-person-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
      />
      <Components.page_head
        title={gettext("Not here")}
        crumbs={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("People"), navigate: Routes.people_path()}
        ]}
      />
      <section
        class="rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
        data-testid="person-not-found"
      >
        <Components.list_state
          status={:empty}
          title={gettext("This person is not here")}
          text={
            gettext("Nobody of the sites you read has this address. They may belong to another site.")
          }
        >
          <:action>
            <Components.action_button navigate={Routes.people_path()}>
              {gettext("Back to People")}
            </Components.action_button>
          </:action>
        </Components.list_state>
      </section>
    </div>
    """
  end

  def render(assigns) do
    person = assigns.found.person

    assigns =
      assign(assigns,
        person: person,
        manage?: manage?(assigns.current_user, assigns.found),
        tiles: tiles(person, assigns.found, assigns.answer_time),
        usage: Sample.usage(person),
        agent: Sample.agent(person),
        bots: Sample.bots_of(person, [person]),
        extras: Page.extras(person)
      )

    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-person-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
      />

      <Components.page_head
        title={(@person.me? && gettext("You")) || @person.name}
        crumbs={crumbs(@person)}
        testid="person-head"
      >
        <:pill>
          <span
            :if={@person.live? and not @person.removed?}
            class="inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] bg-[#edf7f1] px-[11px] py-1 text-[10.5px] font-bold text-[#177a53]"
            data-testid="person-live"
          >
            <span class="mk-pulse-g h-[7px] w-[7px] rounded-full bg-[#1f9d6b]"></span>
            {gettext("active now")}
          </span>
          <Components.chip :for={tag <- tags(@person)} testid="person-tag">{tag}</Components.chip>
          <Components.site_label :if={@all_sites and @person.site} name={@person.site} />
        </:pill>
        <:sub>
          <span data-testid="person-sub">
            {gettext("%{role} · last seen %{seen}", role: @person.role_text, seen: @person.seen)}
          </span>
        </:sub>
        <:actions>
          <Components.action_button icon="coin" phx-click="budget" class="h-10">
            {gettext("Change the budget")}
          </Components.action_button>
          <Components.action_button
            :if={@manage? and !@person.removed?}
            variant={:primary}
            icon="plus"
            icon_stroke="2.2"
            phx-click="add_role"
            data-testid="person-add-role"
          >
            {gettext("Add a role")}
          </Components.action_button>
          <div class="relative" phx-click-away={JS.hide(to: "#person-menu")}>
            <button
              type="button"
              aria-label={gettext("More actions")}
              class="mk-b2 flex h-10 w-10 cursor-pointer items-center justify-center rounded-[10px] border border-[#ecebe6] bg-white text-[#3a382f]"
              phx-click={JS.toggle(to: "#person-menu", in: "mk-pop", display: "block")}
              data-testid="person-more"
            >
              <Components.glyph name="more" size={16} />
            </button>
            <div
              id="person-menu"
              class="absolute top-[46px] right-0 z-[7] hidden w-[240px] rounded-[14px] border border-[#ecebe6] bg-white p-2 shadow-[0_14px_34px_rgba(30,28,24,0.14)]"
              data-testid="person-menu"
            >
              <button
                type="button"
                phx-click={JS.hide(to: "#person-menu") |> JS.push("their_cards")}
                class="mk-row block w-full cursor-pointer rounded-[10px] border-0 bg-transparent px-2.5 py-2 text-left text-[12.5px] font-bold text-[#17161a]"
                data-testid="person-their-cards"
              >
                {gettext("Open their decisions")}
              </button>
              <button
                :if={@manage? and not @person.removed? and not @person.owner? and not @person.me?}
                type="button"
                phx-click={JS.hide(to: "#person-menu") |> JS.push("remove")}
                class="mk-row block w-full cursor-pointer rounded-[10px] border-0 bg-transparent px-2.5 py-2 text-left text-[12.5px] font-bold text-[#a23a52]"
                data-testid="person-remove"
              >
                {gettext("Remove from Automation")}
              </button>
            </div>
          </div>
        </:actions>
      </Components.page_head>

      <Parts.gone :if={@person.removed?} name={@person.name} />

      <Parts.person_stats tiles={@tiles} />

      <Components.tabs
        options={[
          %{value: "overview", label: gettext("Overview")},
          %{value: "made", label: gettext("Made by them"), count: count_or_nil(@person.made)},
          %{value: "activity", label: gettext("Activity"), count: @counts["all"]}
        ]}
        value={@tab}
        event="tab"
        testid="person-tabs"
      />

      <%!-- Every tab stays in the page, the others hidden, so their streams keep their rows. --%>
      <div
        class={[
          "grid grid-cols-[minmax(0,1.3fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1",
          @tab != "overview" && "hidden"
        ]}
        data-testid="person-overview"
      >
        <div class="flex min-w-0 flex-col gap-4">
          <Parts.roles_card
            person={@person}
            extras={@extras}
            may_manage?={@manage? and !@person.removed?}
          />
          <Parts.has_to_answer
            cards={@streams.cards}
            shown={@cards_shown}
            more?={@cards_more?}
            loading?={@cards_loading?}
            person={@person}
            answer_time={@answer_time}
          />
        </div>
        <div class="flex min-w-0 flex-col gap-4">
          <Parts.usage usage={@usage} may_manage?={@manage?} />
          <Parts.agent agent={@agent} />
          <Parts.bots_of bots={@bots} />
        </div>
      </div>

      <div class={@tab != "made" && "hidden"}>
        <Parts.made
          workflows={@streams.made}
          shown={@made_shown}
          total={@person.made}
          more?={@made_more?}
          loading?={@made_loading?}
          person={@person}
        />
      </div>

      <div class={@tab != "activity" && "hidden"}>
        <Parts.activity
          entries={@streams.entries}
          shown={@acts_shown}
          more?={@acts_more?}
          loading?={@acts_loading?}
          kind={@act}
          counts={@counts}
          person={@person}
        />
      </div>

      <Windows.drawer
        id="person-drawer"
        title={(@drawer && @drawer.text) || ""}
        sub={(@drawer && "#{@person.name} · #{@drawer.when}") || ""}
        icon={drawer_icon(@drawer)}
        tone={drawer_tone(@drawer)}
        chips={(@drawer && [{:mute, Parts.kind_word(@drawer.kind)}]) || []}
        ui={UIAdapter}
      >
        <div :if={@drawer} class="flex flex-col gap-3" data-testid="person-entry">
          <Components.drawer_section title={gettext("The entry")}>
            <Components.drawer_rows rows={entry_rows(@drawer, @person)} />
          </Components.drawer_section>
          <Components.drawer_note :if={@drawer.note} tone={:mute}>
            {@drawer.note}
          </Components.drawer_note>
          <Components.drawer_note tone={:mute}>
            {gettext("An entry is read from the record it names. It cannot be changed here.")}
          </Components.drawer_note>
        </div>
        <:actions>
          <Components.action_button phx-click={Windows.ask_close("person-drawer")}>
            {gettext("Close")}
          </Components.action_button>
          <Components.action_button
            :if={@drawer && entry_link(@drawer)}
            variant={:primary}
            navigate={entry_link(@drawer)}
            data-testid="person-entry-open"
          >
            {gettext("Open it")}
          </Components.action_button>
        </:actions>
      </Windows.drawer>

      <.access_window :if={@form} form={@form} round={@form_round} user={@current_user} />

      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp crumbs(person) do
    [
      %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
      %{label: gettext("People"), navigate: Routes.people_path()}
      | (person.main_project && [%{label: person.main_project}]) || []
    ]
  end

  defp tags(person) do
    tags =
      [
        person.made > 0 && gettext("Maker"),
        person.approver? && gettext("Approver")
      ]
      |> Enum.filter(& &1)

    case tags do
      [] -> [gettext("No work of their own yet")]
      tags -> tags
    end
  end

  defp count_or_nil(0), do: nil
  defp count_or_nil(count), do: count

  # Who may give roles and remove people here: a master, the owner of the site, or a publisher
  # of one of its projects (the member's own policies decide each save).
  defp manage?(user, found) do
    Roster.owner?(user) or
      Enum.any?(found.members, &(&1.user_id == user.id and &1.role == :publisher))
  end

  defp tiles(person, found, answer_time) do
    spend = Sample.spend(person)

    [
      %{
        key: "runs",
        label: gettext("Runs started"),
        value: person.runs,
        note: gettext("this month"),
        class: "bg-[#f2f1fc] text-[#4f4bcc]"
      },
      %{
        key: "made",
        label: gettext("Workflows made"),
        value: person.made,
        note: gettext("they own now"),
        class: "bg-[#eef1fb] text-[#3d55b8]"
      },
      %{
        key: "answered",
        label: gettext("Cards answered"),
        value: answered_value(person, found.waiting),
        note: answered_note(person, found.waiting),
        class: "bg-[#fbf1df] text-[#8a5a00]"
      },
      %{
        key: "answer_time",
        label: gettext("Usual answer time"),
        value: Page.duration(answer_time),
        note: gettext("last 30 days"),
        class: "bg-[#edf7f1] text-[#177a53]"
      },
      %{
        key: "spend",
        label: gettext("Spend this month"),
        value: Sample.money(spend.spent),
        note: gettext("of %{cap}", cap: Sample.money(spend.cap)),
        class: "bg-[#f2f1ec] text-[#5c5a54]",
        sample: Sample.why(:spend)
      }
    ]
  end

  defp answered_value(%{approver?: false, answered: 0}, 0), do: gettext("n/a")
  defp answered_value(person, _waiting), do: person.answered

  # A person whose roles send them no card still answers a card that names them (`user:<id>`).
  defp answered_note(%{approver?: true}, 0), do: gettext("last 7 days · none waits now")

  defp answered_note(%{approver?: true}, waiting),
    do:
      ngettext("last 7 days · 1 card waits now", "last 7 days · %{count} cards wait now", waiting)

  defp answered_note(_person, 0), do: gettext("no role sends them cards")

  defp answered_note(_person, waiting),
    do:
      ngettext(
        "no role sends them cards · 1 names them",
        "no role sends them cards · %{count} name them",
        waiting
      )

  defp drawer_icon(%{kind: "card"}), do: "checkc"
  defp drawer_icon(%{kind: "run"}), do: "play"
  defp drawer_icon(_entry), do: "edit"

  defp drawer_tone(%{tone: :ok}), do: :ok
  defp drawer_tone(%{tone: :bad}), do: :danger
  defp drawer_tone(%{tone: :warn}), do: :warn
  defp drawer_tone(%{tone: :info}), do: :info
  defp drawer_tone(_entry), do: :mute

  defp entry_rows(entry, person) do
    [
      {gettext("Who"), (person.me? && gettext("You")) || person.name},
      {gettext("When"), Calendar.strftime(entry.at, "%d %b %Y, %H:%M")},
      {gettext("Kind"), Parts.kind_word(entry.kind)},
      {gettext("Entry"), entry.ref}
    ]
  end

  defp entry_link(%{link: {:card, id}}), do: "/admin/dashboard/automation/decisions?card=" <> id
  defp entry_link(%{link: {:workflow, id}}) when is_binary(id), do: Routes.workflow_path(id)
  defp entry_link(%{link: {:run, id}}), do: Routes.run_path(id)
  defp entry_link(_entry), do: nil

  attr(:form, :map, required: true)
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  defp access_window(assigns) do
    assigns = assign(assigns, :form_id, "person-access-form-#{assigns.round}")

    ~H"""
    <UIAdapter.window
      id="person-access-window"
      icon="users"
      title={@form.title}
      sub={gettext("One role in one project. It takes effect at once.")}
      request_close={Windows.ask_close("person-access-window")}
      class="sm:w-[min(600px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={AccessForm}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@form.defaults}
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("Undo is offered for 10 seconds.")}
        </span>
        <button
          type="button"
          phx-click={Windows.ask_close("person-access-window")}
          class="h-10 rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
        >
          {gettext("Cancel")}
        </button>
        <button
          type="submit"
          form={@form_id <> "-form"}
          data-testid="person-access-save"
          class={[
            "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95",
            Tailwind.working_class()
          ]}
        >
          <Tailwind.working label={gettext("Saving…")}>
            {gettext("Save the role")}
          </Tailwind.working>
        </button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
