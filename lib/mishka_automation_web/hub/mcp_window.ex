# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.McpWindow do
  @moduledoc """
  The New MCP and Edit window (#188, design board Hub, "New MCP"): `MishkaAutomation.HubMcp`'s
  gervaz form (`MishkaAutomation.Resources.Fragments.HubMcpAdmin`) in a window, sent from its
  footer, and what the form's fields read: the address as it is typed, the count of picked tools,
  the three "Who may use it" cards and the site's people.

  The page hears `{:form_saved, :create | :update, %HubMcp{}}` and `{:form_cancelled, HubMcp}`.

  ## Test ids

  `hub-mcp-window`, `hub-mcp-save`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Helpers, HubMcp}
  alias MishkaAutomationWeb.{Components, FormState, Pickers, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @id "hub-mcp-window"

  @doc "The window's id, for `MishkaCmsCoreWeb.Live.Admin.Windows.open/2` and `close/2`."
  @spec id() :: String.t()
  def id, do: @id

  @doc """
  What the Address field says under it: the whole address the typed key gives on the form's site
  ("Its address: https://shop.example.com/mcp/shop"), or its last part when the site has no host
  known yet. One read of the site's state in memory, no query.
  """
  @spec address_text(map()) :: String.t()
  def address_text(state) do
    case FormState.value(state, :key, "") do
      "" ->
        gettext(
          "Small letters, digits, _ and -, starting with a letter. It never changes once the MCP is made."
        )

      key ->
        case address_of(Pickers.site_id(state), key) do
          nil ->
            gettext("Its address ends in /mcp/{$key}. It never changes once the MCP is made.",
              key: key
            )

          url ->
            gettext("Its address: {$url}. It never changes once the MCP is made.", url: url)
        end
    end
  end

  defp address_of(site_id, key) when is_binary(site_id) do
    url =
      Helpers.Email.address(MishkaCmsCore.Runtime.States.SiteState.get(site_id), "/mcp/" <> key)

    if String.starts_with?(url, "http"), do: url
  end

  defp address_of(_no_site, _key), do: nil

  @doc "What the Tools field says under it: how an agent gets them, and how many are picked now."
  @spec tools_text(map()) :: String.t()
  def tools_text(state) do
    count = state |> picked() |> length()

    gettext(
      ".input {$count :number}\n.match $count\none {{One by one, up to {$most}, an extension's and an outside server's alike, beside the whole extensions, groups and servers above. 1 picked.}}\n* {{One by one, up to {$most}, an extension's and an outside server's alike, beside the whole extensions, groups and servers above. {$count} picked.}}",
      count: count,
      most: HubMcp.most_tools()
    )
  end

  defp picked(%{form: %Phoenix.HTML.Form{} = form}),
    do:
      form
      |> Phoenix.HTML.Form.input_value(:tools)
      |> MishkaAutomationWeb.Templates.ToolsPick.picks()

  defp picked(_state), do: []

  @doc """
  Who may use an MCP, as the form's four cards for the form's site: the fourth, Anyone, with no
  sign-in (#188 stage 7), is on for a site admin and a master, and off with its sentence only on a
  site a master closed (`MishkaAutomation.Hub.Open.allowed?/1`, the settings memory, no query);
  a master on All sites picks the site first.
  """
  @spec access_options(map()) :: [keyword()]
  def access_options(state) do
    opened? = MishkaAutomation.Hub.Open.allowed?(Pickers.site_id(state))

    access_options() ++
      [
        [
          label: gettext("Anyone, with no sign-in"),
          value: "open",
          disabled: not opened?,
          description:
            (opened? &&
               gettext(
                 "Any agent may call it with no key. Only reads of what the site's public pages show, always read only, within the limits below."
               )) ||
              gettext("A master closed this site to MCPs without sign-in.")
        ]
      ]
  end

  @doc "Who may use an MCP, as the form's three cards for a signed-in person."
  @spec access_options() :: [keyword()]
  def access_options do
    [
      [
        label: gettext("Staff of this site"),
        value: "staff",
        description:
          gettext(
            "A master, or anyone who holds something under the admin dashboard. The default."
          )
      ],
      [
        label: gettext("Only the people I list"),
        value: "people",
        description:
          gettext(
            "Only they, and a master, get a key or may approve an agent on it. Taken off the list, a key stops on its next call."
          )
      ],
      [
        label: gettext("Everyone of this site"),
        value: "everyone",
        description:
          gettext(
            "Any signed in person of the site, staff or not. A person who is not staff only reads, and only while \"Site users may connect agents\" is on."
          )
      ]
    ]
  end

  @doc "How an MCP sends its tools, as the form's three cards (`MishkaAutomation.HubMcp`'s `list_mode`)."
  @spec list_mode_options() :: [keyword()]
  def list_mode_options do
    [
      [
        label: gettext("Auto"),
        value: "auto",
        description:
          gettext(
            "Every tool at once while the list fits in the site's budget, else found by search. The default."
          )
      ],
      [
        label: gettext("Always search"),
        value: "search",
        description:
          gettext("An agent gets a few fixed tools and finds the rest by search, however few.")
      ],
      [
        label: gettext("Always the full list"),
        value: "full",
        description:
          gettext(
            "Every tool is sent at once, however many. A long list fills an agent's memory and costs more."
          )
      ]
    ]
  end

  @doc """
  What "How tools are sent" says under it: the site's list budget (`MishkaAutomation.Hub.Protocol.Full.budget/1`,
  the settings memory, no query), or that it has none.
  """
  @spec list_mode_text(map()) :: String.t()
  def list_mode_text(state) do
    case MishkaAutomation.Hub.Protocol.Full.budget(Pickers.site_id(state)) do
      nil ->
        gettext("This site sets no budget: on Auto every tool is sent at once.")

      budget ->
        gettext(
          "On Auto a list over {$budget} tokens is searched: the site's budget, on Automation's Settings page, Limits.",
          budget: budget
        )
    end
  end

  @doc "Who may use an MCP, as a person reads it on a chip."
  @spec access_text(atom(), non_neg_integer() | nil) :: String.t()
  def access_text(:people, count) when is_integer(count),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 person}}\n* {{{$count} people}}",
        count: count
      )

  def access_text(:people, _count), do: gettext("Listed people")
  def access_text(:everyone, _count), do: gettext("Everyone")
  def access_text(:open, _count), do: gettext("Open to anyone")
  def access_text(_staff, _count), do: gettext("Staff")

  @doc "Who may use an MCP, on a chip: as `access_text/2`, but an MCP open to anyone on a closed site is \"Closed to anyone\"."
  @spec access_text(atom(), non_neg_integer() | nil, boolean()) :: String.t()
  def access_text(:open, _count, true), do: gettext("Closed to anyone")
  def access_text(access, count, _closed?), do: access_text(access, count)

  @doc """
  The state of a made MCP for its pill: `"closed"` (open to anyone on a site a master closed),
  `"paused"` or `"on"`.
  """
  @spec state(boolean(), boolean()) :: String.t()
  def state(true, _paused?), do: "closed"
  def state(false, true), do: "paused"
  def state(false, false), do: "on"

  @doc "The words of a state of `state/2`, or of `\"off\"`, a built-in MCP turned off (ADR 0028)."
  @spec state_text(String.t()) :: String.t()
  def state_text("closed"), do: gettext("Closed by a master")
  def state_text("paused"), do: gettext("Paused")
  def state_text("off"), do: gettext("Off")
  def state_text(_on), do: gettext("On")

  @doc ~s(Whether the form's "Who may use it" is Anyone: the why and the limits show, the people do not.)
  @spec open?(map()) :: boolean()
  def open?(state), do: FormState.value(state, :access, "staff") == "open"

  @doc """
  Whether the form offers whole extensions, groups and servers and Leave out: not on an MCP open to
  anyone, which holds tools by name only (`MishkaAutomation.Resources.Validations.HubMcpOpen`).
  """
  @spec sections?(map()) :: boolean()
  def sections?(state), do: not open?(state)

  @doc """
  Whether the form offers Leave out: once it holds a whole extension, group or server (or already leaves
  something out), as a tool picked by name is left out by unticking it.
  """
  @spec leaves_out?(map()) :: boolean()
  def leaves_out?(state),
    do:
      sections?(state) and
        Enum.any?([:apps, :tool_groups, :servers, :excludes], &(listed(state, &1) != []))

  defp listed(%{form: %Phoenix.HTML.Form{} = form}, field),
    do:
      form
      |> Phoenix.HTML.Form.input_value(field)
      |> MishkaAutomationWeb.Templates.SectionsPick.picks()

  defp listed(_state, _field), do: []

  @doc """
  Whether the form offers "Include master-only tools": to a master only, on All sites or in one
  site they picked (`MishkaCmsCore.Accounts.AdminSite.master?/1`), as only a master may set it
  (`MishkaAutomation.Resources.Validations.HubMcpTools`); never on an open MCP.
  """
  @spec master_tools?(map()) :: boolean()
  def master_tools?(state),
    do:
      MishkaCmsCore.Accounts.AdminSite.master?(Map.get(state, :current_user)) and sections?(state)

  @doc "What the two limits of an open MCP say under them: the most the master lets them be."
  @spec limits_text(map()) :: String.t()
  def limits_text(state) do
    ceilings = MishkaAutomation.Hub.OpenLimits.ceilings(Pickers.site_id(state))
    defaults = MishkaAutomation.Hub.OpenLimits.mcp_defaults()

    gettext(
      "Empty: {$each} for one address and {$all} for all. At most {$each_most} and {$mcp_most} here.",
      each: defaults.each,
      all: defaults.all,
      each_most: ceilings.each_most,
      mcp_most: ceilings.mcp_most
    )
  end

  @doc ~s(Whether the form's "Who may use it" is "Only the people I list": the people field shows.)
  @spec people_listed?(map()) :: boolean()
  def people_listed?(state), do: FormState.value(state, :access, "staff") == "people"

  @doc "The people the form may list: the accounts of the form's site only, by email; none before a site is picked."
  @spec people(Ash.Query.t(), map()) :: Ash.Query.t()
  def people(query, state) do
    case Pickers.site_id(state) do
      nil ->
        Ash.Query.filter(query, false)

      site_id ->
        query |> Ash.Query.filter(site_id == ^site_id) |> Ash.Query.sort(email: :asc, id: :asc)
    end
  end

  @doc "Whether the page handed the Add a person form its MCP (One MCP's People tab): its picker is not drawn."
  @spec mcp_handed?(map()) :: boolean()
  def mcp_handed?(%{defaults: %{mcp_id: id}}) when is_binary(id), do: true
  def mcp_handed?(_state), do: false

  @doc "Whether the page handed the Add a person form its person (their Agent access): it is read only."
  @spec person_handed?(map()) :: boolean()
  def person_handed?(%{defaults: %{user_id: id}}) when is_binary(id), do: true
  def person_handed?(_state), do: false

  @doc """
  The MCPs the Add a person form may put its handed person on: those of listed people of the
  form's site that are on (`HubMcp`'s `:people_picker`) and that they are not on yet; none
  before a person and a site are known.
  """
  @spec listable_mcps(Ash.Query.t(), map()) :: Ash.Query.t()
  def listable_mcps(query, %{defaults: %{user_id: person}} = state) when is_binary(person) do
    case Pickers.site_id(state) do
      nil ->
        Ash.Query.filter(query, false)

      site_id ->
        Ash.Query.filter(
          query,
          site_id == ^site_id and not exists(people, user_id == ^person)
        )
    end
  end

  def listable_mcps(query, _state), do: Ash.Query.filter(query, false)

  @doc """
  Whether the New MCP form was opened for one person (New MCP for them, on their Agent access):
  "Who may use it" is "Only the people I list", read only, and its people start with them.
  """
  @spec person_fixed?(map()) :: boolean()
  def person_fixed?(%{defaults: %{fixed_person: id}}) when is_binary(id), do: true
  def person_fixed?(_state), do: false

  @doc "The New MCP form's values for `person` (their page's record), on their site."
  @spec for_person(map()) :: map()
  def for_person(%{id: id, site_id: site_id}),
    do: %{site_id: site_id, access: "people", people: [id], fixed_person: id}

  @manage ["admin:dashboard:automation:hub:manage", "admin:api:automation:hub:manage"]

  @doc """
  Whether `user` holds the hub's manage area: they make, change, pause and remove MCPs and their
  lists. No query when `user` carries its permissions (the hub pages load them once).
  """
  @spec manage?(map() | nil) :: boolean()
  def manage?(nil), do: false

  def manage?(user),
    do: MishkaCmsCore.Accounts.Checks.AccessPermissions.match?(user, %{}, permissions: @manage)

  @doc "The \"Made here\" table's State chips."
  @spec state_options() :: [{String.t(), String.t()}]
  def state_options, do: [{gettext("On"), "on"}, {gettext("Paused"), "paused"}]

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:mcp, :any, default: nil)
  attr(:site_id, :string, default: nil)
  attr(:person, :map, default: nil)

  @doc """
  The window, its form new for every `round`: New MCP, Edit of `mcp`, or New MCP for `person`
  (`for_person/1`).
  """
  def window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "hub-mcp-form-#{assigns.round}")
      |> assign(:resource, HubMcp)
      |> assign(:defaults, new_defaults(assigns.person, assigns.site_id))

    ~H"""
    <UIAdapter.window
      id="hub-mcp-window"
      icon="layers"
      title={title(@mcp, @person)}
      sub={gettext("A name, an address, the tools it holds and who may use it.")}
      request_close={Windows.ask_close("hub-mcp-window")}
      class="sm:w-[min(820px,calc(100vw-48px))]"
    >
      <.live_component
        :if={@mcp}
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        record_id={@mcp.id}
        submit={:external}
        notify_dirty
      />
      <.live_component
        :if={!@mcp}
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
          {(@mcp && gettext("Its address never changes. Keys on it keep working.")) ||
            gettext("It is on as soon as it is made. Keys are made on its page, never here.")}
        </span>
        <Components.action_button phx-click={Windows.ask_close("hub-mcp-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="hub-mcp-save"
        >
          {(@mcp && gettext("Save the MCP")) || gettext("Make the MCP")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  defp new_defaults(%{} = person, _site_id), do: for_person(person)
  defp new_defaults(nil, nil), do: %{}
  defp new_defaults(nil, site_id), do: %{site_id: site_id}

  defp title(%HubMcp{name: name}, _person), do: gettext("Edit \"{$name}\"", name: name)

  defp title(nil, %{} = person),
    do: gettext("New MCP for {$name}", name: MishkaAutomation.People.display(person))

  defp title(nil, nil), do: gettext("New MCP")
end
