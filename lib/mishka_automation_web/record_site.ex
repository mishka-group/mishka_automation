# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RecordSite do
  @moduledoc """
  The page of one record works in the record's own site for a master, whatever they picked in the top bar.

      on_mount({MishkaAutomationWeb.RecordSite, :workflow})
      on_mount(MishkaCmsCore.Accounts.AdminSite)

  It goes before the core's hook. For a master it finds the site of the record the address names and hands the
  page the master as that site's admin (`MishkaCmsCore.Accounts.AdminSite.acting/2`), so what the page reads,
  offers and changes is that site's, and never more than the master may do there. `@whose` is the site's name
  while it is not the picked one, for the page to say (`MishkaAutomationWeb.Components.site_label/1`), and nil
  otherwise. Another pick in the top bar leaves the page as it is, with what was typed in it.

  Nothing is found for an address that is wrong, for a record of no site (a master's own row) and for what every
  site has (a built-in MCP, tool or suite, a provider nobody connected): there the core's hook follows the pick,
  unless the address names a site (`?site=`), whose the page then is. A site's own people are left as they are,
  so another site's record is not found for them, and `?site=` says nothing to them.

  ## One name on several sites

  A connection, a provider, an MCP and a skill are addressed by a name that several sites may have. The site is
  the one the address names (`?site=`), then the picked one, then the only one that has it. With several and
  none of those, nothing is found. So a link to one from a page of another site names its site.

  Two small queries for a master (the record's site and the site), one more where a name is not the picked
  site's; none for anybody else.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr, only: [ref: 1]
  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [attach_hook: 4, connected?: 1]

  alias MishkaAutomation.{
    Bot,
    CodingMachine,
    CodingTask,
    Connection,
    EvalSuite,
    HubClient,
    HubMcp,
    HubServer,
    KnowledgeNote,
    ModelProvider,
    Run,
    Skill,
    Workflow
  }

  alias MishkaAutomation.Hub.{Catalog, Group, Servers}
  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.People.Page, as: People
  alias MishkaCmsCore.Accounts.{AdminSite, User}
  alias MishkaCmsCore.Runtime.{Site, TimeZones}

  require Ash.Query

  # The record a page shows one of by its id: its resource and the read that reaches every site.
  @records %{
    workflow: {Workflow, :read_any},
    run: {Run, :read_any},
    task: {CodingTask, :engine_read},
    machine: {CodingMachine, :engine_read},
    bot: {Bot, :master_get},
    suite: {EvalSuite, :engine_read},
    client: {HubClient, :engine_read},
    server: {HubServer, :engine_read},
    note: {KnowledgeNote, :engine_read},
    person: {User, :picker_read}
  }

  # The same for what is addressed by a name, with what the address and the resource call it.
  @named %{
    mcp: {HubMcp, :master_get, "key", :key},
    skill: {Skill, :read, "slug", :slug},
    connection: {Connection, :engine_read, "slug", :slug},
    provider: {ModelProvider, :engine_read, "id", :slug}
  }

  @typedoc "What a page shows one of."
  @type kind ::
          :workflow
          | :run
          | :task
          | :machine
          | :bot
          | :suite
          | :client
          | :server
          | :note
          | :person
          | :mcp
          | :skill
          | :connection
          | :provider
          | :tool

  @doc "The `on_mount` hook of the page of one `kind`."
  @spec on_mount(kind(), map() | :not_mounted_at_router, map(), Phoenix.LiveView.Socket.t()) ::
          {:cont, Phoenix.LiveView.Socket.t()}
  def on_mount(kind, params, _session, socket) do
    new_socket =
      case socket.assigns[:current_user] do
        %{site_id: nil} = master -> in_site(socket, site(kind, params, master))
        _a_sites_own -> assign(socket, :whose, nil)
      end

    {:cont, new_socket}
  end

  @doc """
  The page of `socket` in `site` (`%{id:, name:}`, with what `current_user.site` shows), for the master who is on
  it: see the moduledoc. With nil it is left to the core's hook.
  """
  @spec in_site(Phoenix.LiveView.Socket.t(), map() | nil) :: Phoenix.LiveView.Socket.t()
  def in_site(socket, nil), do: assign(socket, :whose, nil)

  def in_site(%{assigns: %{current_user: master}} = socket, site) do
    :ok = TimeZones.put_site(site.id)

    socket
    |> assign(:current_user, %{AdminSite.acting(master, site.id) | site: site})
    |> assign(:all_sites, false)
    |> picked(AdminSite.chosen(master))
    |> hear_picks(master)
  end

  defp picked(%{assigns: %{current_user: %{site: site}}} = socket, chosen) do
    socket
    |> assign(:admin_site, chosen)
    |> assign(:whose, if(chosen != site.id, do: site.name))
  end

  defp hear_picks(socket, master) do
    case connected?(socket) do
      true ->
        Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, AdminSite.topic(master.id))
        attach_hook(socket, :record_site, :handle_info, &heard/2)

      false ->
        socket
    end
  end

  defp heard({:admin_site_chosen, chosen}, socket), do: {:halt, picked(socket, chosen)}
  defp heard(_message, socket), do: {:cont, socket}

  # A tool of an outside server is of the sites that have the server, a name as any other.
  defp site(:tool, %{"name" => name} = params, master) do
    asked = Helpers.uuid(params["site"])

    case Servers.prefix(name) && Servers.tool_site(name, asked || one(master)) do
      %Site{} = site -> site
      :several -> nil
      nil -> named_by(asked)
    end
  end

  defp site(kind, params, master) when is_map_key(@records, kind) do
    {resource, action} = @records[kind]

    with "" <> id <- Helpers.uuid(params["id"]),
         [%{site: %Site{} = site}] <-
           resource |> every_site(action, master) |> Ash.Query.filter(id == ^id) |> sites() do
      site
    else
      _not_here -> params["site"] |> Helpers.uuid() |> named_by()
    end
  end

  defp site(kind, params, master) when is_map_key(@named, kind) do
    {resource, action, param, field} = @named[kind]

    case Helpers.uuid(params["site"]) do
      nil ->
        resource
        |> every_site(action, master)
        |> named(field, params[param])
        |> only(one(master), every_sites?(kind, params[param]))

      asked ->
        named_by(asked)
    end
  end

  # An older address of a connection holds its id.
  defp named(query, field, name) do
    case Helpers.uuid(name) do
      nil -> Ash.Query.filter(query, ^ref(field) == ^name)
      id -> Ash.Query.filter(query, id == ^id)
    end
  end

  # The one site the master picked, nil on All sites.
  defp one(master) do
    chosen = AdminSite.chosen(master)
    if chosen != AdminSite.all(), do: chosen
  end

  defp named_by(nil), do: nil

  defp named_by(asked),
    do: Ash.get!(Site, asked, action: :read_any, authorize?: false, not_found_error?: false)

  # A name the picked site has too, a built-in one's say, is the picked site's.
  defp only(_query, "" <> _picked, true), do: nil

  defp only(query, picked, _every_sites?) do
    with false <- picked != nil and has?(query, picked),
         [%{site: %Site{} = site}] <- query |> Ash.Query.limit(2) |> sites() do
      site
    else
      _the_picked_ones_or_several -> nil
    end
  end

  defp has?(query, site_id),
    do: query |> Ash.Query.filter(site_id == ^site_id) |> Ash.exists?(authorize?: false)

  defp every_sites?(:provider, kind),
    do: match?({:ok, _module}, Plugins.fetch(:model_providers, kind))

  defp every_sites?(:mcp, key),
    do: match?(%Group{mcp_id: nil}, Catalog.group(key) || Catalog.at(nil, key))

  defp every_sites?(_named, _name), do: false

  defp every_site(resource, action, master),
    do: Ash.Query.for_read(resource, action, %{}, actor: master, authorize?: false)

  defp sites(query) do
    query
    |> Ash.Query.select([:id, :site_id])
    |> Ash.Query.load(:site)
    |> Ash.read!(authorize?: false, page: false)
  end

  @doc """
  `user` as the reader of one record that a list page opens beside its rows (a trace of the Control room): a
  master reads every site's, whatever site the list is of; a site's own people only their site's.
  """
  @spec reader(map()) :: map()
  def reader(user), do: if(AdminSite.master?(user), do: %{user | site_id: nil}, else: user)

  @doc "The name of a record's site, for a master whose page is not of that one site; nil for everybody else."
  @spec whose(map(), String.t() | nil) :: String.t() | nil
  def whose(%{site_id: own}, own), do: nil
  def whose(user, site_id), do: if(AdminSite.master?(user), do: site_name(site_id))

  @doc """
  What a page says over a `card` of another site than the one a master picked, whose list stands beside it: whose
  the card is and whose the list. Nil when they are of one site, on All sites and for everybody else.
  """
  @spec beside(map(), map() | nil) :: String.t() | nil
  def beside(%{site_id: "" <> picked} = user, %{site_id: "" <> own}) when own != picked do
    case AdminSite.master?(user) do
      true ->
        gettext(
          "This card belongs to {$site}. The list is of {$picked}, which you picked in the top bar.",
          site: site_name(own),
          picked: site_name(picked)
        )

      false ->
        nil
    end
  end

  def beside(_user, _card), do: nil

  defp site_name(site_id), do: People.site_name(site_id) || gettext("another site")
end
