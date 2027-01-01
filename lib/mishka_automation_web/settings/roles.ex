# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Roles do
  @moduledoc """
  The "Who may use it" part of the Settings page (#31): what each project role may do, as a table
  of the seven abilities with how many people hold the role (the site's real project members,
  read in one query), then the three permissions of the CMS that open Automation.

  Edit opens a window with a checkbox per ability (`MishkaAutomation.Settings.StandInForm`,
  `role:<role>`). The full admins' row changes nothing here: it is a CMS permission
  (`admin:dashboard:automation:*`, or a CMS wildcard above it), so "Users" opens the CMS's
  Users page with only them, those of the site or on All sites the masters, where it is given and taken, for whoever may open that page; for anybody else its Edit says that it
  cannot be changed, as the design does. The
  window says where the two abilities no role holds are given: raising a level, person by person
  (a publisher's "May raise a workflow up to" on People), and changing these settings, a CMS
  permission (`admin:dashboard:automation:settings`). What a role may do is the site's
  `MishkaAutomation.Settings.Roles` table, the one every project policy reads, so a save changes
  what its people may do at once. A permission card names the first two people of the site who
  hold it and how many more (`MishkaAutomation.Settings.Roles.holders/3`, one query each), so the
  cards keep one height, and counts the site's live agent keys and its bots (one query each). All of it
  is read once and again when the page hears the roles, the permissions, the keys or the bots move
  (`{:settings_moved, kinds}`). "Give a role to a person" opens People and roles, "Open the bots" the
  page Bots.

  "Change who has it" opens "Who has ..." (`MishkaAutomation.People.HoldersForm`): the people of the site
  who hold the permission, and below them the ones who keep it, each with why. A reader who may not
  change it, or a master on All sites, gets "See who has it": the same window with no form, saying why.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias MishkaAutomation.{Bot, HubClient, PlainWords}
  alias MishkaAutomation.People.{CmsAccess, Holders, HoldersForm, HoldersSearch}
  alias MishkaAutomation.Settings.{Roles, StandInForm}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast

  @window "settings-role-window"
  @roles ~w(viewer runner editor publisher owner)
  # How many people a group of the window shows, before "N more" and on each page after it.
  @named 20
  @every %{Bot => :by_account, HubClient => :engine_read}
  @moved_by MapSet.new([:members, :people, :keys, :bots])
  @open {:under, "admin:dashboard:automation"}
  @api {:under, "admin:api:automation"}

  @impl true
  def mount(socket),
    do: {:ok, assign(socket, people: nil, cards: [], editing: nil, rest: nil, round: 0)}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket), do: {:ok, Frame.open(socket, assigns, :people, &fresh/1)}

  defp fresh(socket) do
    site_id = socket.assigns.context[:site_id]

    assign(socket,
      people: people(site_id),
      cards: permissions(site_id),
      full_id: CmsAccess.all_permission_id()
    )
  end

  defp heard(socket, {:form_saved, _mode, %StandInForm{setting: setting}}) do
    Toast.send_toast(:ok, saved_text(setting, socket.assigns.context[:site_id]))
    closed(socket)
  end

  defp heard(socket, {:form_saved, _mode, %HoldersForm{permission: which, done: done}}) do
    Toast.send_toast(
      :ok,
      saved_and_lost(which, done, socket.assigns.context[:site_id]),
      undo_of(which, done)
    )

    socket |> closed() |> fresh()
  end

  defp heard(socket, {:toast_undo, {:holders_back, which, done}}) do
    case Holders.undo(done, socket.assigns.context[:actor]) do
      :ok ->
        Toast.send_toast(:ok, holders_text(which, socket.assigns.context[:site_id]))
        fresh(socket)

      {:error, _refused} ->
        Toast.send_toast(:error, gettext("It could not be undone. Somebody changed it since."))
        socket
    end
  end

  defp heard(%{assigns: %{rest: %{} = rest}} = socket, {:holders_q, words}),
    do: assign(socket, :rest, %{rest | q: words, page: 1})

  defp heard(socket, {:form_cancelled, form}) when form in [StandInForm, HoldersForm],
    do: closed(socket)

  defp heard(socket, {:settings_moved, kinds}) do
    case MapSet.disjoint?(kinds, @moved_by) do
      true -> socket
      false -> fresh(socket)
    end
  end

  defp heard(socket, _message), do: socket

  defp undo_of(_which, %{undo?: false}), do: []
  defp undo_of(which, done), do: [undo: {:holders_back, which, done}]

  defp closed(socket) do
    send(self(), {:settings_window, :close, @window})
    assign(socket, editing: nil, rest: nil, round: socket.assigns.round + 1)
  end

  @doc """
  How many people hold each project role on `site_id` (every site's on All sites): a person with
  the role in two projects counts once; `"owner"`, the full admins, is who holds
  `admin:dashboard:automation:*` or a CMS wildcard above it, on All sites the masters who do: the
  people its "Users" button opens. Two queries.
  """
  @spec people(String.t() | nil) :: %{String.t() => non_neg_integer()}
  def people(site_id) do
    MishkaAutomation.ProjectMember
    |> Ash.Query.for_read(:read_any)
    |> Ash.Query.select([:role, :user_id])
    |> scoped(site_id)
    |> Ash.read!(authorize?: false, page: false)
    |> Enum.uniq_by(&{&1.role, &1.user_id})
    |> Enum.frequencies_by(&to_string(&1.role))
    |> Map.put(
      "owner",
      Roles.holders("admin:dashboard:automation:*", site_id || :masters, 1).count
    )
  end

  defp scoped(query, nil), do: query
  defp scoped(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  @impl true
  def handle_event("edit", %{"role" => "owner"}, socket) do
    Toast.send_toast(
      :info,
      gettext("A full admin may do everything. This role cannot be changed.")
    )

    {:noreply, socket}
  end

  def handle_event("edit", %{"role" => role}, socket) when role in @roles,
    do: {:noreply, open(socket, {:role, role})}

  def handle_event("holders", %{"id" => which}, socket) do
    %{site_id: site_id, actor: actor} = socket.assigns.context

    new_socket =
      case Holders.known?(which) do
        true -> open(socket, {:holders, Holders.of(which, site_id, actor)})
        false -> socket
      end

    {:noreply, new_socket}
  end

  def handle_event("holders_rest", %{"group" => group}, socket),
    do: {:noreply, assign(socket, :rest, %{group: group, q: "", page: 1})}

  def handle_event("holders_page", %{"page" => page}, %{assigns: %{rest: %{} = rest}} = socket) do
    new_socket =
      case Integer.parse(to_string(page)) do
        {number, ""} when number > 0 -> assign(socket, :rest, %{rest | page: number})
        _not_a_page -> socket
      end

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp open(socket, editing) do
    send(self(), {:settings_window, :open, @window})
    assign(socket, editing: editing, rest: nil, round: socket.assigns.round + 1)
  end

  @impl true
  def render(assigns) do
    site_id = assigns.context[:site_id]

    assigns =
      assign(assigns,
        window: @window,
        form_id: "stand-in-#{assigns.round}",
        abilities: abilities(),
        roles: Enum.map(@roles, &role_row(&1, site_id, assigns.people)),
        users: CmsAccess.opens_users?(assigns.context[:actor]) && Routes.cms_users_path(),
        full_admins: Routes.cms_users_path(site_id, assigns.full_id),
        changes: Holders.changes(site_id, assigns.context[:actor])
      )

    ~H"""
    <div id={@id}>
      <Frame.part
        flush
        title={gettext("Who may use it")}
        sub={
          gettext(
            "A person gets a role for each project, on the People page. This table says what a role may do. A bot is a service account, so the same rules and the activity log apply to it."
          )
        }
        testid="settings-who"
      >
        <:tools>
          <Components.action_button
            icon="users"
            navigate={Routes.people_path()}
            data-testid="settings-who-give"
          >
            {gettext("Give a role to a person")}
          </Components.action_button>
        </:tools>

        <div class="overflow-x-auto">
          <div class="min-w-[760px]">
            <div class="grid grid-cols-[minmax(0,1.5fr)_repeat(7,minmax(0,0.62fr))_60px_64px] items-center gap-2 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]">
              <span>{gettext("Role")}</span>
              <span :for={{_key, label} <- @abilities} class="text-center text-[11px]">{label}</span>
              <span class="text-right">{gettext("People")}</span>
              <span></span>
            </div>
            <div
              :for={role <- @roles}
              class="mk-row grid grid-cols-[minmax(0,1.5fr)_repeat(7,minmax(0,0.62fr))_60px_64px] items-center gap-2 border-b border-[#f0efea] px-5 py-[11px]"
              data-testid={"settings-role-" <> role.key}
            >
              <span>
                <span class="block text-[13px] font-bold text-[#17161a]">{role.name}</span>
                <span
                  class="block text-[11.5px] font-medium text-[#6f6d68]"
                  title={role[:permission]}
                >
                  {role.sub}
                </span>
              </span>
              <span :for={{key, _label} <- @abilities} class="flex justify-center">
                <span
                  class={[
                    "flex h-5 w-5 items-center justify-center rounded-full text-[10px] font-extrabold text-white",
                    (key in role.may && "bg-[#1f9d6b]") || "bg-[#e4e2dc]"
                  ]}
                  data-on={to_string(key in role.may)}
                >
                  {if key in role.may, do: "✓"}
                </span>
              </span>
              <span class={[
                "text-right text-[13px] font-semibold tracking-[-0.02em] text-[#17161a]",
                Components.space_font()
              ]}>
                {Localized.number(role.people)}
              </span>
              <span class="flex justify-end">
                <Components.action_button
                  :if={role.key == "owner" and @users}
                  navigate={@full_admins}
                  title={
                    gettext(
                      "A full admin holds admin:dashboard:automation:* or a CMS wildcard above it. It is given and taken on the CMS's Users page."
                    )
                  }
                  class="h-[30px]! px-2.5! text-[11.5px]!"
                  data-testid="settings-role-owner-users"
                >
                  {gettext("Users")}
                </Components.action_button>
                <Components.action_button
                  :if={role.key != "owner" or !@users}
                  phx-click="edit"
                  phx-value-role={role.key}
                  phx-target={@myself}
                  class="h-[30px]! px-2.5! text-[11.5px]!"
                  data-testid={"settings-role-" <> role.key <> "-edit"}
                >
                  {gettext("Edit")}
                </Components.action_button>
              </span>
            </div>
          </div>
        </div>

        <div class="@container">
          <div class="grid grid-cols-1 gap-2.5 px-5 pt-4 pb-5 @2xl:grid-cols-3">
            <div
              :for={permission <- @cards}
              class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-[13px]"
              data-testid={"settings-permission-" <> permission.id}
            >
              <div class="flex items-center gap-[9px]">
                <Frame.tile tone={permission.tone} icon={permission.icon} size={30} />
                <span class="text-[13px] font-bold text-[#17161a]">{permission.name}</span>
              </div>
              <div class="mt-2 text-[11.5px] font-medium text-[#6f6d68]" title={permission.key}>
                {permission.about}
              </div>
              <div class="mt-2 flex flex-wrap gap-[5px]">
                <Components.chip :for={who <- permission.who} class="bg-white">{who}</Components.chip>
              </div>
              <div class="mt-2.5">
                <Components.action_button
                  :if={permission.id != "bots"}
                  phx-click="holders"
                  phx-value-id={permission.id}
                  phx-target={@myself}
                  class="h-[30px]! px-2.5! text-[11.5px]!"
                  data-testid={"settings-permission-" <> permission.id <> "-change"}
                >
                  {(permission.id in @changes && gettext("Change who has it")) ||
                    gettext("See who has it")}
                </Components.action_button>
                <Components.action_button
                  :if={permission.id == "bots"}
                  navigate={Routes.bots_path()}
                  class="h-[30px]! px-2.5! text-[11.5px]!"
                  data-testid="settings-permission-bots-open"
                >
                  {gettext("Open the bots")}
                </Components.action_button>
              </div>
            </div>
          </div>
        </div>
      </Frame.part>

      <UIAdapter.window
        id={@window}
        icon={(match?({:holders, _of}, @editing) && "key") || "shield"}
        title={window_title(@editing)}
        sub={window_sub(@editing)}
        request_close={Windows.ask_close(@window)}
        class="sm:w-[min(640px,calc(100vw-48px))]"
      >
        <.holders
          :if={match?({:holders, _of}, @editing)}
          of={elem(@editing, 1)}
          rest={@rest}
          myself={@myself}
          context={@context}
          form_id={@form_id}
        />
        <.live_component
          :if={match?({:role, _role}, @editing)}
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={StandInForm}
          current_user={@context.actor}
          submit={:external}
          notify_dirty
          defaults={form_defaults(@editing, @context[:site_id])}
        />
        <div
          :if={match?({:role, _role}, @editing)}
          class="mt-3 flex flex-col gap-1.5 text-[11.5px] font-medium text-[#6f6d68]"
          data-testid="settings-role-window-elsewhere"
        >
          <span>
            {gettext(
              "Raising a level is given person by person: a publisher's \"May raise a workflow up to\" in their role, on People."
            )}
            <.link navigate={Routes.people_path()} class="font-bold text-[#4f4bcc] no-underline">
              {gettext("Open People")}
            </.link>
          </span>
          <span>
            <span title="admin:dashboard:automation:settings">
              {gettext(
                "Changing these settings is a permission of the CMS, \"{$permission}\", given on its Users page.",
                permission: PlainWords.permission("admin:dashboard:automation:settings")
              )}
            </span>
            <.link :if={@users} navigate={@users} class="font-bold text-[#4f4bcc] no-underline">
              {gettext("Open the CMS users")}
            </.link>
          </span>
        </div>
        <:footer>
          <p
            :if={match?({:role, _role}, @editing)}
            class="m-0 flex-[1_1_200px] text-[11.5px] leading-[1.45] font-semibold text-[#6f6d68]"
          >
            {gettext(
              "A person keeps the role they have. What the role may do changes for all of them at once."
            )}
          </p>
          <span class="flex-auto"></span>
          <Components.action_button
            variant={:secondary}
            phx-click={Windows.ask_close(@window)}
            data-testid="settings-role-window-cancel"
          >
            {(shown_only?(@editing) && gettext("Close")) || gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            :if={!shown_only?(@editing)}
            variant={:primary}
            type="submit"
            form={@form_id <> "-form"}
            data-testid="settings-role-window-save"
          >
            {(match?({:role, _role}, @editing) && gettext("Save the role")) || gettext("Save")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>
    </div>
    """
  end

  attr(:of, :map, required: true, doc: "`MishkaAutomation.People.Holders.of/3`")

  attr(:rest, :map,
    default: nil,
    doc: "the group whose rest is open, as `holders_group/1` takes it"
  )

  attr(:myself, :any, required: true)
  attr(:context, :map, required: true)
  attr(:form_id, :string, required: true)

  # Who has one permission of the CMS: the form for whoever may change it, else the people alone; the
  # ones who keep it stand below with why. A group of more than `@named` opens its rest: a search and a
  # page of them at a time.
  defp holders(assigns) do
    assigns = assign(assigns, :kept, kept(assigns.of.locked))

    ~H"""
    <div class="flex flex-col gap-4" data-testid="settings-holders">
      <div :if={@of.changes?}>
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={HoldersForm}
          current_user={@context.actor}
          submit={:external}
          notify_dirty
          defaults={holders_defaults(@of, @context[:site_id])}
        />
        <p class="m-0 mt-2 text-[11.5px] leading-[1.5] font-medium text-[#6f6d68]">
          <span title={Holders.gives(@of.which)}>
            {gettext("Whoever you add gets \"{$permission}\".",
              permission: PlainWords.permission(Holders.gives(@of.which))
            )}
          </span>
          <span class="block" title={Holders.key(@of.which)}>
            {gettext("Whoever you take off loses \"{$permission}\" and everything under it.",
              permission: PlainWords.permission(Holders.key(@of.which))
            )}
          </span>
        </p>
      </div>

      <div :if={!@of.changes?}>
        <p
          class="m-0 mb-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5 text-xs font-medium text-[#5c5a54]"
          data-testid="settings-holders-why"
        >
          {@of.why}
        </p>
        <.holders_label>{gettext("People who have it")}</.holders_label>
        <.holders_group
          group="free"
          people={@of.free}
          rest={@rest}
          actor={@context.actor}
          myself={@myself}
          empty={gettext("Nobody but the ones below.")}
        />
      </div>

      <div :for={{why, people} <- @kept} data-testid={"settings-holders-kept-#{why}"}>
        <.holders_label>{kept_label(why)}</.holders_label>
        <.holders_group
          group={to_string(why)}
          people={people}
          rest={@rest}
          actor={@context.actor}
          myself={@myself}
          locked
        />
        <p class="m-0 mt-1.5 text-[11.5px] font-medium text-[#6f6d68]">{Holders.kept_text(why)}</p>
      </div>
    </div>
    """
  end

  attr(:group, :string, required: true)
  attr(:people, :list, required: true)
  attr(:rest, :map, default: nil, doc: "the group opened, its words (`q`) and its `page`")
  attr(:actor, :map, required: true)
  attr(:myself, :any, required: true)
  attr(:locked, :boolean, default: false)
  attr(:empty, :string, default: nil)

  defp holders_group(assigns) do
    open? = match?(%{group: group} when group == assigns.group, assigns.rest)
    found = if open?, do: found(assigns.people, assigns.rest.q), else: assigns.people
    pages = max(ceil(length(found) / @named), 1)
    page = if open?, do: min(assigns.rest.page, pages), else: 1

    assigns =
      assign(assigns,
        open?: open?,
        shown: Enum.slice(found, (page - 1) * @named, @named),
        more: length(found) - @named,
        page: page,
        pages: pages
      )

    ~H"""
    <div data-testid={"settings-holders-#{(@group == "free" && "shown") || "list-" <> @group}"}>
      <div
        :if={@open?}
        class="mb-2 [&_.grid]:block [&_label]:sr-only"
        data-testid="settings-holders-search"
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={"settings-holders-search-" <> @group}
          resource={HoldersSearch}
          current_user={@actor}
          submit={:external}
        />
      </div>
      <div class="flex flex-wrap gap-1.5">
        <Components.chip
          :for={person <- @shown}
          class={["max-w-full", @locked && "bg-[#f2f1ec]"]}
          title={person.site && "#{person.name} · #{person.site}"}
          testid="settings-holder"
        >
          <Components.glyph :if={@locked} name="lock" size={11} />
          <span class="truncate">{person.name}</span>
          <span :if={person.site} class="truncate font-medium text-[#6f6d68]">{person.site}</span>
        </Components.chip>
        <button
          :if={!@open? and @more > 0}
          type="button"
          phx-click="holders_rest"
          phx-value-group={@group}
          phx-target={@myself}
          class="cursor-pointer rounded-[7px] border border-[#dcdafa] bg-white px-2 py-[3px] text-[11px] font-bold text-[#4f4bcc] max-[640px]:min-h-11 max-[640px]:px-3"
          data-testid="settings-holders-more"
        >
          {gettext("{$count} more", count: @more)}
        </button>
        <span :if={@shown == []} class="text-xs font-medium text-[#6f6d68]">
          {(@open? && gettext("Nobody of them matches.")) || @empty}
        </span>
      </div>
      <div :if={@open? and @pages > 1} class="mt-2.5">
        <Components.pager
          page={@page}
          pages={@pages}
          event="holders_page"
          target={@myself}
          testid="settings-holders-pager"
        />
      </div>
    </div>
    """
  end

  defp found(people, q) do
    words = q |> String.downcase(:default) |> String.split()

    Enum.filter(people, fn person ->
      text = String.downcase("#{person.name} #{person.site}", :default)
      Enum.all?(words, &String.contains?(text, &1))
    end)
  end

  slot(:inner_block, required: true)

  defp holders_label(assigns) do
    ~H"""
    <div class="mb-1.5 text-xs font-bold text-[#3a382f]">{render_slot(@inner_block)}</div>
    """
  end

  # The ones who keep it by why, in one order; to a site's people two masters are one "A master".
  defp kept(locked) do
    by = Enum.group_by(locked, & &1.why)

    for why <- [:owner, :you, :master],
        people = by[why],
        do: {why, if(why == :master, do: Enum.uniq_by(people, & &1.name), else: people)}
  end

  defp kept_label(:owner), do: gettext("Owners")
  defp kept_label(:you), do: gettext("You")
  defp kept_label(:master), do: gettext("Masters")

  defp holders_defaults(of, site_id) do
    ids = Enum.map(of.free, & &1.id)

    %{
      permission: of.which,
      user_ids: ids,
      before: Enum.join(ids, ","),
      site_id: site_id,
      locked: Enum.map(of.locked, & &1.id)
    }
  end

  defp shown_only?({:holders, of}), do: !of.changes?
  defp shown_only?(_editing), do: false

  @doc "The seven abilities of a role, as `{key, label}`, in the order of the table."
  @spec abilities() :: [{String.t(), String.t()}]
  def abilities do
    labels = %{
      "see" => gettext("See workflows and runs"),
      "run" => gettext("Run by hand"),
      "answer" => gettext("Answer decision cards"),
      "edit" => gettext("Change a draft"),
      "publish" => gettext("Publish and pause"),
      "raise" => gettext("Raise a level or a budget"),
      "settings" => gettext("Change these settings")
    }

    Enum.map(Roles.abilities(), &{&1, labels[&1]})
  end

  defp role_row(key, site_id, people) do
    %{
      key: key,
      name: role_name(key),
      sub: role_sub(key, site_id),
      permission: key == "owner" && "admin:dashboard:automation:*",
      may: Roles.role_abilities(key, site_id),
      people: role_people(key, people || %{})
    }
  end

  defp role_people(key, people), do: Map.get(people, key, 0)

  defp role_name("viewer"), do: gettext("Viewer")
  defp role_name("runner"), do: gettext("Runner")
  defp role_name("editor"), do: gettext("Editor")
  defp role_name("publisher"), do: gettext("Publisher")
  defp role_name("owner"), do: gettext("Full admin")

  defp role_sub("viewer", _site_id), do: gettext("Looks, changes nothing")
  defp role_sub("runner", _site_id), do: gettext("Starts runs and answers cards")
  defp role_sub("editor", _site_id), do: gettext("Builds and changes drafts")
  defp role_sub("publisher", _site_id), do: gettext("Puts a workflow live in its project")

  defp role_sub("owner", nil),
    do: gettext("Masters with every part of Automation, given in the CMS")

  defp role_sub("owner", _site_id),
    do: gettext("Every part of Automation on this site, given in the CMS")

  defp permissions(site_id) do
    [
      %{
        id: "open",
        name: permission_name("open"),
        about: gettext("Opens the Automation pages of the admin."),
        key: elem(@open, 1),
        who: who(Roles.holders(@open, site_id, 2)),
        icon: "eye",
        tone: :l
      },
      %{
        id: "api",
        name: permission_name("api"),
        about: gettext("Calls Automation from other programs, through its API and the hub."),
        key: elem(@api, 1),
        who: who(Roles.holders(@api, site_id, 2)) ++ [keys_text(site_id)],
        icon: "plug",
        tone: :b
      },
      %{
        id: "bots",
        name: gettext("Bots, as service accounts"),
        about: bots_text(site_id),
        key: nil,
        who: [gettext("Seen in the activity log"), gettext("Keys revoked when ended")],
        icon: "bot",
        tone: :g
      }
    ]
  end

  defp permission_name("open"), do: gettext("Open Automation")
  defp permission_name("api"), do: gettext("Use the API and the hub")

  # Who holds nothing of Automation after a save is told of: taking it back is the message's Undo.
  defp saved_and_lost(which, %{lost: lost}, site_id) do
    case lost do
      [] -> holders_text(which, site_id)
      lost -> holders_text(which, site_id) <> " " <> lost_text(lost)
    end
  end

  defp lost_text([name]),
    do: gettext("{$name} has no permission of Automation now.", name: name)

  defp lost_text(names),
    do:
      gettext(
        ".input {$count :number}\n.match $count\n* {{{$count} people have no permission of Automation now.}}",
        count: length(names)
      )

  # The people of the site a card counts too.
  defp holders_text(which, site_id) do
    %{count: count} = Roles.holders(Holders.key(which), site_id, 1)

    gettext(
      ~s|.input {$count :number}\n.match $count\none {{Saved. 1 person has "{$name}".}}\n* {{Saved. {$count} people have "{$name}".}}|,
      count: count,
      name: permission_name(which)
    )
  end

  defp keys_text(site_id) do
    live = expr(is_nil(sign_in) and is_nil(revoked_at) and ends_at > now())

    gettext(
      ".input {$count :number}\n.match $count\n0 {{No agent key}}\none {{1 agent key}}\n* {{{$count} agent keys}}",
      count: count(HubClient, live, site_id)
    )
  end

  defp bots_text(site_id),
    do:
      gettext(
        ".input {$count :number}\n.match $count\n0 {{No bot yet. Each gets an account of its own}}\none {{1 bot, with an account of its own}}\n* {{{$count} bots, each with an account of its own}}",
        count: count(Bot, expr(is_nil(archived_at)), site_id)
      )

  # Every site's on All sites, whose page only a master opens.
  defp count(resource, filter, nil),
    do:
      resource
      |> Ash.Query.for_read(@every[resource])
      |> Ash.Query.filter(^filter)
      |> Ash.count!(authorize?: false)

  defp count(resource, filter, site_id),
    do:
      resource
      |> Ash.Query.filter(^filter)
      |> Ash.count!(tenant: site_id, authorize?: false)

  defp who(%{count: 0}), do: [gettext("Nobody yet")]

  defp who(%{count: count, names: names}) when count > length(names),
    do: names ++ [gettext("{$count} more", count: count - length(names))]

  defp who(%{names: names}), do: names

  defp form_defaults({:role, role}, site_id) do
    may = Roles.role_abilities(role, site_id)

    keys =
      for {key, label} <- abilities(),
          key not in ~w(raise settings),
          do: %{name: key, type: :checkbox, label: label}

    %{
      setting: "role:" <> role,
      label: gettext("It may"),
      required: true,
      keys: keys,
      values: Map.new(keys, &{&1.name, &1.name in may})
    }
  end

  defp window_title({:role, role}),
    do: gettext("What the role \"{$role}\" may do", role: role_name(role))

  defp window_title({:holders, of}),
    do: gettext("Who has \"{$permission}\"", permission: permission_name(of.which))

  defp window_title(nil), do: gettext("Who may use it")

  defp window_sub({:role, _role}),
    do: gettext("It applies in every project where a person has this role.")

  defp window_sub({:holders, _of}),
    do:
      gettext(
        "The CMS gives this permission to a person. It is checked on every page and every API call."
      )

  defp window_sub(nil), do: nil

  defp saved_text("role:" <> role, _site_id),
    do: gettext("The role \"{$role}\" was saved.", role: role_name(role))

  defp saved_text(_setting, _site_id), do: gettext("Saved.")
end
