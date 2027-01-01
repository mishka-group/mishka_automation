# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RecordSite do
  @moduledoc """
  What the page of one record does when a master picks another site in the top bar.

      on_mount({MishkaAutomationWeb.RecordSite, :workflow})
      on_mount(MishkaCmsCore.Accounts.AdminSite)

  The core mounts a page again where it is, and there the record of the site before is not found. So a page
  that shows one site's record goes to the list the record is in instead, for the site that was picked, with a
  line that says whose the record is. It stays the core's to answer when nothing would be missing: All sites was
  picked, the record is of the picked site, or it is of no site alone (a built-in MCP or suite, a skill of every
  site, a kind of provider nobody connected), which the picked site has too.

  It goes before the core's hook, which answers the pick itself. The record is read from the page's assigns, so
  it costs no query.

  A page opened with another site picked, from a link in an email say, finds nothing either: `why/2` is what it
  says to a master. The page of the decision cards finds the card on every site for a master, beside the picked
  site's list, and `beside/2` is what it says over it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [attach_hook: 4, push_navigate: 2, put_flash: 3]

  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.People.Page, as: People
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @typedoc "What a page shows one of."
  @type kind ::
          :workflow
          | :run
          | :card
          | :trace
          | :task
          | :machine
          | :bot
          | :team
          | :suite
          | :client
          | :mcp
          | :server
          | :note
          | :skill
          | :connection
          | :provider
          | :person

  @doc "The `on_mount` hook of the page of one `kind`."
  @spec on_mount(kind(), map() | :not_mounted_at_router, map(), Phoenix.LiveView.Socket.t()) ::
          {:cont, Phoenix.LiveView.Socket.t()}
  def on_mount(kind, _params, _session, socket),
    do: {:cont, attach_hook(socket, :record_site, :handle_info, &heard(kind, &1, &2))}

  defp heard(kind, {:admin_site_chosen, chosen}, socket) do
    with true <- chosen != AdminSite.all(),
         {%{site_id: "" <> own}, name} when own != chosen <- shown(kind, socket.assigns) do
      text =
        gettext("\"{$name}\" belongs to {$site}. This is the list of {$picked}.",
          name: to_string(name),
          site: site(own),
          picked: site(chosen)
        )

      new_socket =
        socket |> put_flash(:info, text) |> push_navigate(to: list(kind), replace: true)

      {:halt, new_socket}
    else
      _nothing_would_be_missing -> {:cont, socket}
    end
  end

  defp heard(_kind, _message, socket), do: {:cont, socket}

  defp site(site_id), do: People.site_name(site_id) || gettext("another site")

  # The record a page shows and its name; nil for none, and for one the picked site has as well.
  defp shown(:card, %{
         card_id: "" <> _id,
         deck: %{ok?: true, result: %{chosen: %{title: title} = card}}
       }),
       do: {card, title}

  defp shown(:card, _no_card), do: nil
  defp shown(:trace, %{trace_read: %{run: run}, trace: %{title: title}}), do: {run, title}
  defp shown(:trace, _no_trace), do: nil

  defp shown(:suite, %{at: at, suite: suite, page_title: title}),
    do: if(Helpers.uuid(at), do: {suite, title})

  defp shown(:person, %{found: %{person: person}}), do: {person, person.name}
  defp shown(:person, _not_read), do: nil
  defp shown(:provider, %{provider: %{row: row, name: name}}), do: {row, name}
  defp shown(kind, assigns), do: {assigns[kind], assigns.page_title}

  defp list(:workflow), do: Routes.workflows_path()
  defp list(:run), do: Routes.runs_path()
  defp list(:card), do: Routes.decisions_path()
  defp list(:trace), do: Routes.control_path()
  defp list(kind) when kind in [:task, :machine], do: Routes.agents_path()
  defp list(kind) when kind in [:bot, :team], do: Routes.bots_path()
  defp list(:suite), do: Routes.evals_path()
  defp list(:client), do: Routes.hub_clients_path()
  defp list(kind) when kind in [:mcp, :server], do: Routes.hub_path()
  defp list(:note), do: Routes.knowledge_path()
  defp list(:skill), do: Routes.library_path()
  defp list(:connection), do: Routes.settings_path("connections")
  defp list(:provider), do: Routes.settings_path("models")
  defp list(:person), do: Routes.people_path()

  @doc """
  Why a record is not on its page: `text`, and for a master who looks at one site, that it may be another
  site's and where to look. Nobody else is told of other sites.
  """
  @spec why(map(), String.t()) :: String.t()
  def why(%{site_id: "" <> site_id} = user, text) do
    case AdminSite.master?(user) do
      true ->
        gettext(
          "You are looking at {$site} only. This address may be of another site: pick that one, or All sites, in the top bar. What it names may also be gone.",
          site: site(site_id)
        )

      false ->
        text
    end
  end

  def why(_master_on_all_sites, text), do: text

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
          site: site(own),
          picked: site(picked)
        )

      false ->
        nil
    end
  end

  def beside(_user, _card), do: nil
end
