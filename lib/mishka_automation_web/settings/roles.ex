# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Roles do
  @moduledoc """
  The "Who may use it" part of the Settings page (#31): what each project role may do, as a table
  of the seven abilities with how many people hold the role (the site's real project members,
  read in one query), then the three permissions of the CMS that open Automation.

  Edit opens a window with a checkbox per ability (`MishkaAutomation.Settings.StandInForm`,
  `role:<role>`). The full admins' row has no Edit: it is a CMS permission
  (`admin:dashboard:automation:*`, or a CMS wildcard above it), so it links to the CMS's Users page,
  where it is given and taken, and to People, where a person's own row says what gives it. The
  window says where the two abilities no role holds are given: raising a level, person by person
  (a publisher's "May raise a workflow up to" on People), and changing these settings, a CMS
  permission (`admin:dashboard:automation:settings`). What a role may do is the site's
  `MishkaAutomation.Settings.Roles` table, the one every project policy reads, so a save changes
  what its people may do at once. A permission card names the first two people of the site who
  hold it and how many more (`MishkaAutomation.Settings.Roles.holders/3`, one query each), so the
  cards keep one height, and counts the site's live agent keys and its bots (one query each). All of it
  is read once and again when the page hears the roles, the permissions, the keys or the bots move
  (`{:settings_moved, kinds}`). "Change who has it" opens the CMS's Users page, where a permission is
  granted, "Give a role to a person" People and roles, "Open the bots" the page Bots.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias MishkaAutomation.{Bot, HubClient}
  alias MishkaAutomation.Settings.{Roles, StandInForm}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast

  @window "settings-role-window"
  @roles ~w(viewer runner editor publisher owner)
  @every %{Bot => :by_account, HubClient => :engine_read}
  @moved_by MapSet.new([:members, :people, :keys, :bots])
  @open {:under, "admin:dashboard:automation"}
  @api {:under, "admin:api:automation"}

  @impl true
  def mount(socket), do: {:ok, assign(socket, people: nil, cards: [], editing: nil, round: 0)}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket), do: {:ok, Frame.open(socket, assigns, :people, &fresh/1)}

  defp fresh(socket) do
    site_id = socket.assigns.context[:site_id]
    assign(socket, people: people(site_id), cards: permissions(site_id))
  end

  defp heard(socket, {:form_saved, _mode, %StandInForm{setting: setting}}) do
    Toast.send_toast(:ok, saved_text(setting, socket.assigns.context[:site_id]))
    closed(socket)
  end

  defp heard(socket, {:form_cancelled, StandInForm}), do: closed(socket)

  defp heard(socket, {:settings_moved, kinds}) do
    case MapSet.disjoint?(kinds, @moved_by) do
      true -> socket
      false -> fresh(socket)
    end
  end

  defp heard(socket, _message), do: socket

  defp closed(socket) do
    send(self(), {:settings_window, :close, @window})
    assign(socket, editing: nil, round: socket.assigns.round + 1)
  end

  @doc """
  How many people hold each project role on `site_id` (every site's on All sites): a person with
  the role in two projects counts once; `"owner"`, the full admins, is who holds
  `admin:dashboard:automation:*` or a CMS wildcard above it. Two queries.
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
    |> Map.put("owner", Roles.holders("admin:dashboard:automation:*", site_id, 1).count)
  end

  defp scoped(query, nil), do: query
  defp scoped(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  @impl true
  def handle_event("edit", %{"role" => "owner"}, socket), do: {:noreply, socket}

  def handle_event("edit", %{"role" => role}, socket) when role in @roles,
    do: {:noreply, open(socket, {:role, role})}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp open(socket, editing) do
    send(self(), {:settings_window, :open, @window})
    assign(socket, editing: editing, round: socket.assigns.round + 1)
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
        users: Routes.cms_users_path()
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
                <span class="block text-[11.5px] font-medium text-[#6f6d68]">
                  {role.sub}<MishkaAutomationWeb.People.Parts.permission_chip key={role[:permission]} />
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
                {role.people}
              </span>
              <span class="flex justify-end">
                <Components.action_button
                  :if={role.key == "owner"}
                  navigate={@users}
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
                  :if={role.key != "owner"}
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
              <div class="mt-2 text-[11.5px] font-medium text-[#6f6d68]">
                {permission.about}<MishkaAutomationWeb.People.Parts.permission_chip key={
                  permission.key
                } />
              </div>
              <div class="mt-2 flex flex-wrap gap-[5px]">
                <Components.chip :for={who <- permission.who} class="bg-white">{who}</Components.chip>
              </div>
              <div class="mt-2.5">
                <Components.action_button
                  :if={permission.id != "bots"}
                  navigate={@users}
                  class="h-[30px]! px-2.5! text-[11.5px]!"
                  data-testid={"settings-permission-" <> permission.id <> "-change"}
                >
                  {gettext("Change who has it")}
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
        icon="shield"
        title={window_title(@editing)}
        sub={window_sub(@editing)}
        request_close={Windows.ask_close(@window)}
        class="sm:w-[min(640px,calc(100vw-48px))]"
      >
        <.live_component
          :if={@editing}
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
            {gettext(
              "Changing these settings is a permission of the CMS, admin:dashboard:automation:settings, given on its Users page."
            )}
            <.link navigate={@users} class="font-bold text-[#4f4bcc] no-underline">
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
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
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
      sub: role_sub(key),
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

  defp role_sub("viewer"), do: gettext("Looks, changes nothing")
  defp role_sub("runner"), do: gettext("Starts runs and answers cards")
  defp role_sub("editor"), do: gettext("Builds and changes drafts")
  defp role_sub("publisher"), do: gettext("Puts a workflow live in its project")

  defp role_sub("owner"),
    do: gettext("Every part of Automation on this site, given in the CMS")

  defp permissions(site_id) do
    [
      %{
        id: "open",
        name: gettext("Open Automation"),
        about: gettext("Opens the Automation pages of the admin."),
        key: elem(@open, 1),
        who: who(Roles.holders(@open, site_id, 2)),
        icon: "eye",
        tone: :l
      },
      %{
        id: "api",
        name: gettext("Use the API and the hub"),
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

  defp window_title(nil), do: gettext("Who may use it")

  defp window_sub({:role, _role}),
    do: gettext("It applies in every project where a person has this role.")

  defp window_sub(nil), do: nil

  defp saved_text("role:" <> role, _site_id),
    do: gettext("The role \"{$role}\" was saved.", role: role_name(role))

  defp saved_text(_setting, _site_id), do: gettext("Saved.")
end
