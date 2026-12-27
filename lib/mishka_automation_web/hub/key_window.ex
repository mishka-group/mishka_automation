# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.KeyWindow do
  @moduledoc """
  The "New access key" window (#67): `MishkaAutomation.HubClient`'s gervaz create form in a
  window, sent from its footer. The hub page opens it empty (`defaults/1`); One client opens it as
  "Let it connect again" for a revoked key (#182), filled from the old key (`from/1`): a revoked
  key is never brought back, so the person gets a fresh one with the same name, person, group,
  read only and calls a minute.

  One MCP's page opens it for that MCP alone (`for_mcp/4`): instead of the MCP's select, a badge
  names it, with its tool count and the way to make a key for another MCP (`fixed_mcp/2`, a gervaz
  notice); the select is not drawn but kept, so a save, refused or not, keeps the MCP (gervaz
  fills a field the form does not draw from its defaults). "Let it connect again" starts on the
  old key's MCP and says it may be changed (`from/1`, `group_text/1`).

  One person's Agent access opens it for that person (`for_person/1,3`, owner item 5): "It acts
  as" is the person, read only, and a forged one is never saved (gervaz fills a read only field
  from its defaults); the MCP is picked among those the person may use (`group_options/1`), or
  fixed to a row's own MCP; a site user's key starts read only and locked.

  The page hears `{:form_saved, :create, %HubClient{}}` with the new key's token in its
  `__metadata__`, and `{:form_cancelled, HubClient}`.

  ## A site user's key

  A site user's key never changes things (`MishkaAutomation.Resources.Validations.HubWrites`), so
  when "It acts as" names one, Read only is on and locked, with the sentence that says why
  (`person_picked/2`, the form's `on_validate` hook; `writes_locked?/1` and `read_only_text/1`
  draw it). The person is read once a pick, with their permissions; what the read found rides in
  the form's hidden `site_user` field until the next pick.

  ## Test ids

  `hub-key-window`, `hub-key-save`, `hub-key-fixed-mcp` (with `data-mcp`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Hub.{Auth, Caller, Catalog, Group}
  alias MishkaAutomation.Hub.Page.{Facts, McpPage}
  alias MishkaAutomation.Hub.Settings, as: HubSettings
  alias MishkaAutomation.{HubClient, HubMcp}
  alias MishkaAutomation.Resources.Validations.{HubGroup, HubWrites}
  alias MishkaAutomation.SiteClock
  alias MishkaAutomationWeb.{Components, FormState, Pickers, UIAdapter}
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @id "hub-key-window"

  @doc "The window's id, for `MishkaCmsCoreWeb.Live.Admin.Windows.open/2` and `close/2`."
  @spec id() :: String.t()
  def id, do: @id

  @doc """
  An empty key's values on `site_id`, the site's own (`MishkaAutomation.Hub.Settings.key_defaults/1`),
  or with a site to pick for a master on All sites, as a key ships.
  """
  @spec defaults(String.t() | nil) :: map()
  def defaults(nil), do: nil |> HubSettings.key_defaults() |> form_values()

  def defaults(site_id),
    do: site_id |> HubSettings.key_defaults() |> form_values() |> Map.put(:site_id, site_id)

  defp form_values(defaults), do: Map.update!(defaults, :ends_in_days, &Integer.to_string/1)

  @doc """
  An empty key's values on `site_id` for the MCP `key`, named `label`, holding `tools` tools, as
  its own page opens the window: the MCP is that one, shown as a badge (`fixed_mcp/2`) instead of
  its select, and a master's Site is read only, the MCP's own; a save, refused or not, never moves
  the key to another MCP or another site. The MCP's name and tool count ride in the form's hidden
  `fixed_group` and `fixed_tools` fields, so drawing them reads nothing.
  """
  @spec for_mcp(String.t() | nil, String.t(), String.t(), non_neg_integer()) :: map()
  def for_mcp(site_id, key, label, tools) do
    site_id
    |> defaults()
    |> Map.merge(%{group: key, fixed_group: label, fixed_tools: Integer.to_string(tools)})
  end

  @doc """
  A key's values for `person` (their page's record: `id`, `site_id`), as their Agent access opens
  the window, on `mcp` (a `MishkaAutomation.HubMcp`, a row's own New key) or with the MCPs they
  may use to pick from: the badge counts the MCP's tools as its own page does for `reader`
  (`MishkaAutomation.Hub.Page.McpPage.reach/2`), "It acts as" is them, read only, and whether they are a site user is read
  once, here, so Read only starts on and locked for one (`person_picked/2` keeps it).
  """
  @spec for_person(map(), HubMcp.t() | nil, map() | nil) :: map()
  def for_person(%{id: id, site_id: site_id}, mcp \\ nil, reader \\ nil) do
    site_user = site_user?(id, %{defaults: %{site_id: site_id}})

    mcp
    |> case do
      %{key: key, name: name} -> for_mcp(site_id, key, name, McpPage.reach(mcp, reader).tools)
      nil -> defaults(site_id)
    end
    |> Map.merge(%{user_id: id, fixed_person: "1", site_user: to_string(site_user)})
    |> then(&((site_user && Map.put(&1, :read_only, true)) || &1))
  end

  @doc "Whether the key form's person is fixed: the window was opened from their page (`for_person/3`)."
  @spec person_fixed?(map()) :: boolean()
  def person_fixed?(%{defaults: %{fixed_person: "1", user_id: id}}) when is_binary(id), do: true
  def person_fixed?(_state), do: false

  @doc """
  Whether the key form's Site is read only: the MCP is fixed (`for_mcp/4`), or the person is and
  the page handed their site (`for_person/3`; a master's own page picks one).
  """
  @spec site_fixed?(map()) :: boolean()
  def site_fixed?(state),
    do: group_fixed?(state) or (person_fixed?(state) and SiteField.handed?(state))

  defp fixed_person(%{defaults: %{fixed_person: "1", user_id: id}}) when is_binary(id), do: id
  defp fixed_person(_state), do: nil

  @doc "Whether the key form's MCP is fixed: the window was opened from its page (`for_mcp/4`)."
  @spec group_fixed?(map()) :: boolean()
  def group_fixed?(state), do: FormState.value(state, :fixed_group, "") != ""

  @doc "Whether the key form's MCP is a choice: the form draws its select (`group_fixed?/1` is false)."
  @spec group_free?(map()) :: boolean()
  def group_free?(state), do: not group_fixed?(state)

  @doc """
  What the key form says under MCP: that "Let it connect again" starts on the old key's MCP and
  may be changed, or what to pick.
  """
  @spec group_text(map()) :: String.t()
  def group_text(state) do
    case FormState.value(state, :again, "") do
      "" ->
        gettext("The address it may call: one built in, or one this site made.")

      _again ->
        gettext("It starts on the old key's MCP. You may pick another one.")
    end
  end

  @doc """
  The badge of a key form opened from an MCP's page (`for_mcp/4`, a gervaz notice drawn while
  `group_fixed?/1`): the MCP's name and tool count, read only, and how to make a key for another
  MCP. No query.
  """
  @spec fixed_mcp(map(), map()) :: Phoenix.LiveView.Rendered.t()
  def fixed_mcp(assigns, state) do
    assigns =
      assigns
      |> assign(:mcp, FormState.value(state, :fixed_group, ""))
      |> assign(:tools, state |> FormState.value(:fixed_tools, "0") |> Integer.parse() |> count())

    ~H"""
    <div class="mb-3 flex flex-col gap-1.5" data-testid="hub-key-fixed-mcp" data-mcp={@mcp}>
      <span class="text-[12px] font-bold text-[#3a382f]">{gettext("MCP")}</span>
      <span class="inline-flex w-fit items-center gap-2 rounded-full border border-[#e4e2f7] bg-[#f4f3fd] px-3 py-1.5 text-[12.5px] font-bold text-[#4f4bcc]">
        <Components.glyph name="key" size={13} />
        {@mcp}
        <span class="font-semibold text-[#6f6d68]">
          {gettext(
            ".input {$count :number}\n.match $count\none {{1 tool}}\n* {{{$count} tools}}",
            count: @tools
          )}
        </span>
      </span>
      <span class="text-[11.5px] font-medium leading-[1.5] text-[#6f6d68]">
        {gettext(
          "This key is for {$mcp} only. Start from the hub to make a key for another MCP.",
          mcp: @mcp
        )}
      </span>
    </div>
    """
  end

  defp count({count, ""}), do: count
  defp count(_none), do: 0

  @doc "A new key's values taken from the revoked `client`, on its own site."
  @spec from(HubClient.t()) :: map()
  def from(%HubClient{} = client) do
    client.site_id
    |> defaults()
    |> Map.merge(%{
      name: client.name,
      user_id: client.user_id,
      group: client.group,
      read_only: client.read_only,
      calls_a_minute: client.calls_a_minute,
      again: "1"
    })
  end

  @doc """
  The key form's `on_validate` hook: on a pick of "It acts as" (or on the first change of a form
  that came filled in), whether that person is a site user of the form's site, kept as
  `site_user`; while they are, `read_only` stays on. No pick, the maker, is staff: they hold the
  keys area. When nobody is picked, a pick of the MCP before the first save also answers why the
  maker may not use it, as the error under "It acts as", so the window says the cause and the way
  out before Make the key is pressed; of a person who is picked the form's own validation says it
  (`live_errors` speaks of a field that holds something).
  """
  @spec person_picked(map(), map()) :: map() | {map(), map()}
  def person_picked(%{"form" => %{} = form} = params, state) do
    site_user =
      case {params["_target"], form["site_user"]} do
        {["form", "user_id"], _known} -> site_user?(form["user_id"], state)
        {_target, known} when known in ["true", "false"] -> known == "true"
        {_target, _unknown} -> site_user?(present(form["user_id"]) || fixed_person(state), state)
      end

    picked = Map.put(form, "site_user", to_string(site_user))

    new_params = %{
      params
      | "form" => (site_user && Map.put(picked, "read_only", "true")) || picked
    }

    params["_target"]
    |> refusal(form, state)
    |> with_refusal(new_params)
  end

  def person_picked(params, _state), do: params

  # Nobody picked: the maker holds the key, and the form's own errors speak only of a field that
  # holds something, so a pick of the MCP before the first save asks here
  # (`MishkaAutomation.Resources.Validations.HubGroup.refusal_for/3`).
  defp refusal(["form", field], form, state) when field in ["user_id", "group"] do
    case submitted?(state) or present(form["user_id"]) != nil do
      true ->
        nil

      false ->
        site_id = Pickers.site_id(state)
        person = fixed_person(state) || state |> Map.get(:current_user) |> person_id()

        site_id
        |> Catalog.group(form["group"])
        |> HubGroup.refusal_for(site_id, person)
    end
  end

  defp refusal(_target, _form, _state), do: nil

  defp with_refusal(nil, params), do: params
  defp with_refusal(message, params), do: {params, %{user_id: [message]}}

  defp submitted?(%{form: %Phoenix.HTML.Form{source: %AshPhoenix.Form{submitted_once?: once?}}}),
    do: once?

  defp submitted?(_state), do: false

  defp present(value) when is_binary(value) and value != "", do: value
  defp present(_none), do: nil

  defp person_id(%{id: id}), do: id
  defp person_id(_nobody), do: nil

  defp site_user?(user_id, state) when is_binary(user_id) and user_id != "" do
    case Ash.get(User, user_id, load: [permissions: [:name]], authorize?: false) do
      {:ok, person} -> not Caller.staff_of?(person, Pickers.site_id(state))
      {:error, _gone} -> false
    end
  end

  defp site_user?(_maker, _state), do: false

  @doc """
  The key form's MCP choices on the form's site (`MishkaAutomationWeb.Pickers.site_id/1`), for its
  searchable select: "Built in", the groups in code, then "Made here", the MCPs that site made
  (`MishkaAutomation.Hub.Page.Facts.group_options/1`, one read of the site's MCPs). Opened for a
  person (`for_person/3`), only the MCPs that person may use: two reads more, of them and of the
  MCPs made for them (`MishkaAutomation.Hub.Auth.groups_for/2` and `mcps_for/3`).
  """
  @spec group_options(map()) :: [{String.t(), [{String.t(), String.t()}]}]
  def group_options(state) do
    built_in_keys = Enum.map(Catalog.groups(), & &1.key)
    site_id = Pickers.site_id(state)
    theirs = usable(fixed_person(state), site_id)

    {built_in, made} =
      site_id
      |> Facts.group_options(Map.get(state, :current_user))
      |> Enum.map(&{&1[:label], &1[:value]})
      |> Enum.filter(fn {_label, key} -> theirs == :all or MapSet.member?(theirs, key) end)
      |> Enum.split_with(fn {_label, key} -> key in built_in_keys end)

    [{gettext("Built in"), built_in}] ++
      for options <- [made], options != [], do: {gettext("Made here"), options}
  end

  defp usable(nil, _site_id), do: :all
  defp usable(_person, nil), do: MapSet.new()

  defp usable(person_id, site_id) do
    case Ash.get(User, person_id, load: [permissions: [:name]], authorize?: false) do
      {:ok, person} ->
        made =
          HubMcp
          |> Auth.mcps_for(person, site_id)
          |> Ash.Query.select([:key])
          |> Ash.read!(authorize?: false, tenant: site_id)

        person
        |> Auth.groups_for(site_id)
        |> Enum.concat(made)
        |> MapSet.new(& &1.key)

      {:error, _gone} ->
        MapSet.new()
    end
  end

  @doc """
  The key form's "It ends after" choices on the form's site, the site's own days for a new key
  among them (`MishkaAutomation.Hub.Page.Facts.end_options/1`).
  """
  @spec end_options(map()) :: [{String.t(), String.t()}]
  def end_options(state),
    do: Facts.end_options(HubSettings.key_defaults(Pickers.site_id(state)).ends_in_days)

  @doc """
  How a key sends its tools, as the key form's and "Change what it may call"'s three cards
  (`MishkaAutomation.HubClient`'s `list_mode`): as its MCP says (empty, the default), always
  search or always the full list.
  """
  @spec list_mode_options() :: [keyword()]
  def list_mode_options do
    [
      [
        label: gettext("As its MCP says"),
        value: "",
        description: gettext("Search or the full list, as the MCP sends its tools. The default.")
      ],
      [
        label: gettext("Always search"),
        value: "search",
        description:
          gettext("This key gets a few fixed tools and finds the rest by search, however few.")
      ],
      [
        label: gettext("Always the full list"),
        value: "full",
        description:
          gettext(
            "This key gets every tool at once, however many. A long list fills an agent's memory and costs more."
          )
      ]
    ]
  end

  @doc "Whether the key form's Read only is locked on: it acts as a site user (`person_picked/2`)."
  @spec writes_locked?(map()) :: boolean()
  def writes_locked?(state), do: FormState.value(state, :site_user, "false") == "true"

  @doc "What the key form says under Read only: why it is locked, or what turning it off does."
  @spec read_only_text(map()) :: String.t()
  def read_only_text(state) do
    case writes_locked?(state) do
      true ->
        HubWrites.only_staff()

      false ->
        scope_read_only_text(state)
    end
  end

  @doc """
  What "Change what it may call" says under Read only, and the key form for staff: what turning it
  off does or, once it is off on an MCP that holds only tools that read, that the MCP is what
  keeps it to reading. A read of the MCP's row only then, and only for one this site made.
  """
  @spec scope_read_only_text(map()) :: String.t()
  def scope_read_only_text(state) do
    with "false" <- FormState.value(state, :read_only, "true"),
         %Group{} = group <-
           Catalog.group(Pickers.site_id(state), FormState.value(state, :group, "")),
         true <- Group.only_reads?(group) do
      gettext(
        "It still only reads: every tool of this MCP does. Pick another MCP to let the agent change what you may change."
      )
    else
      _reads_or_may_change ->
        gettext(
          "Tools that change something are not in its list. Turn it off to let the agent change what you may change."
        )
    end
  end

  @doc "Whether the person on \"Change what it may call\" may only make the client do less (`MishkaAutomation.Resources.Validations.HubActsAs.may_give?/2`)."
  @spec less_only?(map()) :: boolean()
  def less_only?(%{defaults: %{gives?: false}}), do: true
  def less_only?(_state), do: false

  @doc "The most calls a minute such a person may set, under the box; nil for anybody else."
  @spec calls_text(map()) :: String.t() | nil
  def calls_text(state) do
    if less_only?(state),
      do: gettext("At most {$count :number}.", count: state.defaults[:calls_a_minute])
  end

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:defaults, :map, required: true)

  @doc "The window, its form new for every `round`."
  def window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "hub-key-form-#{assigns.round}")
      |> assign(:resource, HubClient)

    ~H"""
    <UIAdapter.window
      id="hub-key-window"
      icon="key"
      title={gettext("New access key")}
      sub={
        gettext("For a script or CI. It acts as a person, with at most that person's permissions.")
      }
      request_close={Windows.ask_close("hub-key-window")}
      class="sm:w-[min(680px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        defaults={@defaults}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            "The key is shown once, right after this. Only its first letters can be seen later."
          )}
        </span>
        <Components.action_button phx-click={Windows.ask_close("hub-key-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="hub-key-save"
        >
          {gettext("Make the key")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  @doc """
  What the drawer of a new key shows of the saved `client`: its name, group, read only, end, and
  the clear key once (its `token` metadata), with its full address on its own site's host
  (`MishkaAutomation.Hub.Page.Facts.origin/1`), whichever site the page is on. A rotated key says how
  many minutes its old one still works (`old_for`, 0 when it stopped).
  """
  @spec made(HubClient.t(), non_neg_integer() | nil) :: map()
  def made(%HubClient{} = client, old_for \\ nil) do
    %{
      old_for: old_for,
      name: client.name,
      group: client.group,
      read_only: client.read_only,
      token: client.__metadata__[:token],
      address: client.site_id |> Facts.origin() |> Facts.address(client.group),
      connect_name: MishkaAutomation.Hub.Connect.client_name(client.site_id, path(client.group)),
      ends_at: client.ends_at,
      id: client.id
    }
  end

  defp old_text(0),
    do:
      gettext("The old key stopped. Give the new one to whatever used it: only the key changes.")

  defp old_text(minutes),
    do:
      gettext(
        ".input {$minutes :number}\n.match $minutes\none {{The old key works for 1 more minute. Give the new one to whatever uses it: only the key changes.}}\n* {{The old key works for {$minutes} more minutes. Give the new one to whatever uses it: only the key changes.}}",
        minutes: minutes
      )

  defp path(group) do
    case Catalog.group(group) do
      %MishkaAutomation.Hub.Group{} = built_in -> MishkaAutomation.Hub.Group.address(built_in)
      nil -> group
    end
  end

  attr(:new_key, :map, default: nil)
  attr(:registration?, :boolean, default: true)
  attr(:target, :any, default: nil)

  @doc """
  The drawer that shows a new or a rotated key once (`made/2`): the key with Copy, then how to connect an agent
  with it (`MishkaAutomationWeb.Hub.Connect`, whose lines read it from `MISHKA_MCP_KEY`), and what it is.
  "I saved it" and closing it send the page `hub_key_done`, which drops the key for good, or the
  component `target` when one draws it (a person's Agent access).

  Test ids: `hub-key-drawer`, `hub-key-token`, `hub-key-copy`, `hub-key-old`, `hub-key-done`.
  """
  def drawer(assigns) do
    ~H"""
    <UIAdapter.drawer
      id="hub-key-drawer"
      title={(@new_key && gettext("The key \"{$name}\"", name: @new_key.name)) || gettext("The key")}
      sub={gettext("Shown once. Copy it now.")}
      icon="key"
      request_close={Phoenix.LiveView.JS.push("hub_key_done", target: @target)}
      data-testid="hub-key-drawer"
    >
      <div :if={@new_key} class="flex flex-col gap-4">
        <Components.drawer_section title={gettext("Key")}>
          <div class={["rounded-xl px-[13px] py-[11px]", Components.dark_block_class()]}>
            <span
              class={[
                Components.mono_font(),
                "text-[12.5px] text-[#e8e6f0] [overflow-wrap:anywhere]"
              ]}
              data-testid="hub-key-token"
            >
              {@new_key.token}
            </span>
          </div>
        </Components.drawer_section>
        <Components.drawer_note tone={:warn}>
          {gettext(
            "This is the only time the key is readable. Put it where your agent keeps its secrets, never in a repository."
          )}
        </Components.drawer_note>
        <Components.drawer_note :if={@new_key.old_for} tone={:info} testid="hub-key-old">
          {old_text(@new_key.old_for)}
        </Components.drawer_note>
        <Components.drawer_section title={gettext("Connect an agent with it")}>
          <.live_component
            module={MishkaAutomationWeb.Hub.Connect}
            id={"hub-key-connect-" <> @new_key.id}
            address={@new_key.address}
            name={@new_key.connect_name}
            ways={[:key]}
            registration?={@registration?}
          />
        </Components.drawer_section>
        <Components.drawer_section title={gettext("What it is")}>
          <Components.drawer_rows rows={[
            {gettext("MCP"), Facts.group_label(@new_key.group)},
            {gettext("May"),
             (@new_key.read_only && gettext("read only")) || gettext("change things")},
            {gettext("Ends"), SiteClock.text(@new_key.ends_at, "%-d %b %Y")}
          ]} />
        </Components.drawer_section>
      </div>
      <:actions>
        <Components.action_button
          :if={@new_key}
          phx-click={MishkaCmsCoreWeb.Live.Admin.LivePage.copy(@new_key.token)}
          data-testid="hub-key-copy"
        >
          {gettext("Copy the key")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          phx-click="hub_key_done"
          phx-target={@target}
          data-testid="hub-key-done"
        >
          {gettext("I saved it")}
        </Components.action_button>
      </:actions>
    </UIAdapter.drawer>
    """
  end
end
