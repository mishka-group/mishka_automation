# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Roles do
  @moduledoc """
  The "Who may use it" part of the Settings page (#31): what each project role may do, as a table
  of the seven abilities with how many people hold the role (the site's real project members,
  read in one query), then the three permissions of the CMS that open Automation.

  Edit opens a window with a checkbox per ability (`MishkaAutomation.Settings.StandInForm`,
  `role:<role>`), "Change who has it" one with a checkbox per CMS role (`permission:<id>`); the
  site owner's row cannot change. "Give a role to a person" opens People and roles, "Open the bots"
  the same page. What a role may do and who holds a permission are kept for the site
  (`MishkaAutomation.Settings.StandIns`) until the project policies and the core's roles read
  them.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Settings.{StandInForm, StandIns}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast

  @window "settings-role-window"
  @roles ~w(viewer runner editor publisher owner)

  @impl true
  def mount(socket), do: {:ok, assign(socket, people: nil, editing: nil, round: 0)}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :part, :record, :context]))
      |> read()

    {:ok, new_socket}
  end

  defp read(%{assigns: %{people: nil}} = socket),
    do: assign(socket, :people, people(socket.assigns.context[:site_id]))

  defp read(socket), do: socket

  defp heard(socket, {:form_saved, _mode, %StandInForm{setting: setting}}) do
    Toast.send_toast(:ok, saved_text(setting, socket.assigns.context[:site_id]))
    closed(socket)
  end

  defp heard(socket, {:form_cancelled, StandInForm}), do: closed(socket)
  defp heard(socket, _message), do: socket

  defp closed(socket) do
    send(self(), {:settings_window, :close, @window})
    assign(socket, editing: nil, round: socket.assigns.round + 1)
  end

  @doc """
  How many people hold each project role on `site_id` (every site's on All sites): a person with
  the role in two projects counts once. One query.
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
  end

  defp scoped(query, nil), do: query
  defp scoped(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  @impl true
  def handle_event("edit", %{"role" => "owner"}, socket) do
    Toast.send_toast(
      :info,
      gettext("The site owner may do everything. This role cannot be changed.")
    )

    {:noreply, socket}
  end

  def handle_event("edit", %{"role" => role}, socket) when role in @roles,
    do: {:noreply, open(socket, {:role, role})}

  def handle_event("permission", %{"id" => id}, socket) when id in ~w(open api),
    do: {:noreply, open(socket, {:permission, id})}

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
        permissions: permissions(site_id)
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
                <span class="block text-[11.5px] font-medium text-[#6f6d68]">{role.sub}</span>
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

        <div class="grid grid-cols-1 gap-2.5 px-5 pt-4 pb-5 md:grid-cols-3">
          <div
            :for={permission <- @permissions}
            class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-[13px]"
            data-testid={"settings-permission-" <> permission.id}
          >
            <div class="flex items-center gap-[9px]">
              <Frame.tile tone={permission.tone} icon={permission.icon} size={30} />
              <span class="text-[13px] font-bold text-[#17161a]">{permission.name}</span>
            </div>
            <div class={["mt-2 text-[10.5px] text-[#4f4bcc]", Components.mono_font()]}>
              {permission.key}
            </div>
            <div class="mt-2 flex flex-wrap gap-[5px]">
              <Components.chip :for={who <- permission.who} class="bg-white">{who}</Components.chip>
            </div>
            <div class="mt-2.5">
              <Components.action_button
                :if={permission.id != "bots"}
                phx-click="permission"
                phx-value-id={permission.id}
                phx-target={@myself}
                class="h-[30px]! px-2.5! text-[11.5px]!"
                data-testid={"settings-permission-" <> permission.id <> "-change"}
              >
                {gettext("Change who has it")}
              </Components.action_button>
              <Components.action_button
                :if={permission.id == "bots"}
                navigate={Routes.people_path()}
                class="h-[30px]! px-2.5! text-[11.5px]!"
                data-testid="settings-permission-bots-open"
              >
                {gettext("Open the bots")}
              </Components.action_button>
            </div>
          </div>
        </div>
      </Frame.part>

      <UIAdapter.window
        id={@window}
        icon={(match?({:role, _role}, @editing) && "shield") || "key"}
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
        <p
          :if={match?({:role, _role}, @editing)}
          class="mt-3 mb-0 text-[11.5px] font-medium text-[#6f6d68]"
        >
          {gettext(
            "Raising a level or a budget and changing these settings stay with the site owner."
          )}
        </p>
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

    Enum.map(StandIns.abilities(), &{&1, labels[&1]})
  end

  defp role_row(key, site_id, people) do
    %{
      key: key,
      name: role_name(key),
      sub: role_sub(key),
      may: StandIns.role_abilities(key, site_id),
      people: role_people(key, people || %{})
    }
  end

  # TODO: count the site's owners once the core says who owns a site; one owner per site until then.
  defp role_people("owner", _people), do: 1
  defp role_people(key, people), do: Map.get(people, key, 0)

  defp role_name("viewer"), do: gettext("Viewer")
  defp role_name("runner"), do: gettext("Runner")
  defp role_name("editor"), do: gettext("Editor")
  defp role_name("publisher"), do: gettext("Publisher")
  defp role_name("owner"), do: gettext("Site owner")

  defp role_sub("viewer"), do: gettext("Looks, changes nothing")
  defp role_sub("runner"), do: gettext("Starts runs and answers cards")
  defp role_sub("editor"), do: gettext("Builds and changes drafts")
  defp role_sub("publisher"), do: gettext("Puts a workflow live in its project")
  defp role_sub("owner"), do: gettext("Everything, on this site")

  defp permissions(site_id) do
    [
      %{
        id: "open",
        name: gettext("Open Automation"),
        key: "admin:dashboard:automation",
        who: StandIns.permission_roles("open", site_id),
        icon: "eye",
        tone: :l
      },
      %{
        id: "api",
        name: gettext("Use the API and the hub"),
        key: "admin:api:automation",
        # TODO: count the site's access keys once Automation issues them.
        who: StandIns.permission_roles("api", site_id) ++ [gettext("4 access keys")],
        icon: "plug",
        tone: :b
      },
      %{
        id: "bots",
        name: gettext("Bots, as service accounts"),
        # TODO: count the site's bots once Automation keeps them.
        key: gettext("12 accounts, each with its own role"),
        who: [gettext("Seen in the activity log"), gettext("Keys revoked when ended")],
        icon: "bot",
        tone: :g
      }
    ]
  end

  defp form_defaults({:role, role}, site_id) do
    may = StandIns.role_abilities(role, site_id)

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

  defp form_defaults({:permission, id}, site_id) do
    held = StandIns.permission_roles(id, site_id)
    keys = for role <- StandIns.cms_roles(), do: %{name: role, type: :checkbox, label: role}

    %{
      setting: "permission:" <> id,
      label: gettext("Roles that have it"),
      required: true,
      keys: keys,
      values: Map.new(keys, &{&1.name, &1.name in held})
    }
  end

  defp window_title({:role, role}),
    do: gettext(~s(What the role "%{role}" may do), role: role_name(role))

  defp window_title({:permission, id}),
    do: gettext(~s(Who has "%{permission}"), permission: permission_name(id))

  defp window_title(nil), do: gettext("Who may use it")

  defp window_sub({:role, _role}),
    do: gettext("It applies in every project where a person has this role.")

  defp window_sub({:permission, _id}),
    do:
      gettext(
        "These are roles of the CMS. The permission key is checked on every page and every API call."
      )

  defp window_sub(nil), do: nil

  defp permission_name("open"), do: gettext("Open Automation")
  defp permission_name(_api), do: gettext("Use the API and the hub")

  defp saved_text("role:" <> role, _site_id),
    do: gettext(~s(The role "%{role}" was saved.), role: role_name(role))

  defp saved_text("permission:" <> id, site_id) do
    count = length(StandIns.permission_roles(id, site_id))

    gettext(~s(Saved. %{count} roles have "%{permission}".),
      permission: permission_name(id),
      count: count
    )
  end

  defp saved_text(_setting, _site_id), do: gettext("Saved.")
end
