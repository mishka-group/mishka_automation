# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Section do
  @moduledoc """
  How a section of Checks and learning (`MishkaAutomation.Hooks.ChecksPage`) and its page
  (`MishkaAutomationWeb.Live.Admin.Dashboard.Checks.Index`) speak. A section is a live component:
  it reads by itself, off the first paint (`Phoenix.LiveView.start_async/3`), and draws its own
  windows and drawers.

  ## What the page gives

  `id` (`id/1` of its part), `part` and `context`, on every change of the page's address:

      %{actor:, site_id:, all_sites:, params:, numbers:}

  `actor` holds their permissions; `params` is the address's query as it stands, strings by name; `numbers` is what the page read
  once for all of them (`t:MishkaAutomationWeb.Checks.Numbers.t/0`), nil until then. A section names its
  parameters in its moduledoc, reads each with a default for a word it does not know, and changes
  one with a link or `go/2`, so an address opens the page as it was seen.

  A section is drawn, and reads, only while its tab is shown. What it must still show when the person
  comes back is in the address; a press that leads to another tab is a link to `tab_path/3`.

  ## Every site, or one

  A master on All sites has `site_id` nil and `all_sites` true: a section then shows every site's, each
  record with its site (`MishkaAutomationWeb.Components.site_label/1`), read a page at a time through an
  action that only a master may run. It never asks for a site to be picked. The Site filter beside the tabs
  (`site` of the address) narrows the tab to one: its sections are made anew with that site's `site_id`, the
  master as its admin for `actor`, and `all_sites` false, as they are on a picked site. What stands above the
  tabs stays on every site.

  A press on a row acts on the row's own site, as `MishkaAutomation.Scope.at/2` of the actor and that site,
  and one record opens whatever site is picked, read by `MishkaAutomation.Scope.everywhere/1`. For a site
  admin the first is nil and the second themselves, so another site's record is one that is not there. A window that makes
  something has a Site field for a master who shows every site
  (`MishkaAutomation.Helpers.SiteField`). `at_site/2` is the context of one site, for a drawer.

  ## What a section may say of itself

    * `topics/1`, a function of a site id: what the page follows for it;
    * `undoes?/1`: whether the Undo of a message (the term it was sent with, `MishkaGervaz.Toast`) is
      its own. The page then opens its tab before it tells it, so an Undo works from any tab.

  ## What the page tells it

  `update(%{heard: message}, socket)`, where `message` is:

    * `{:moved, topics}`: broadcasts came on `topics` (a `MapSet`), a burst together; `:all` after
      the page's Live button was held and let go. A section reads again when one of its own is
      among them (`moved?/3`). The page follows what `MishkaAutomation.Topics.checks/1` names and
      what a section's own `topics/1` (a function of a site id) answers;
    * `{:head, key, params}`: a head button with no `handle` was pressed;
    * `{:answer, event, params}`: the person said yes to what the section asked (`ask/4`), with
      their `"reason"` when it asked for one;
    * `{:closed, id}`: a window or drawer of the page closed, however it did;
    * any other message the page got: a gervaz form's `{:form_saved, …}`, `{:toast_undo, …}`,
      `:refresh_due` (`MishkaAutomationWeb.Live.Refresh`). A message reaches every section, so one
      takes only what it knows is its own.

  Rows of a gervaz table with `realtime` reach it by themselves.

  ## What it asks of the page

    * `window/2`, `drawer/1`: opens or closes one of its own windows or drawers
      (`MishkaCmsCoreWeb.Live.Admin.Windows`), so closing one whose form holds changes asks first;
    * `ask/4`: a question before something that cannot simply be undone
      (`MishkaCmsCoreWeb.Live.Admin.Ask`);
    * `forget/1`: takes away the messages whose Undo has nothing left to undo;
    * `go/2`: the address with some of its parameters changed. A form's hook, which has no socket of
      the section, sends the page `{:checks_go, changes}` for the same.

  ## What it is drawn with

  `card/1`, `head/1` and `failed/1` are its look, and `only/1` the chip that says what its list is kept to.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Scope
  alias MishkaAutomation.Settings.Features
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaCmsCoreWeb.Live.Admin.PageParts
  alias Phoenix.LiveView.Socket

  # Where a topic names its site, for any of them.
  @any "any"

  @doc """
  The id a part's component is drawn with, which `Phoenix.LiveView.send_update/2` finds it by; with the
  site its tab is narrowed to, so that another site's is made anew.
  """
  @spec id(PageParts.Part.t(), String.t() | nil) :: String.t()
  def id(%{key: key}, site \\ nil) do
    id = "checks-part-" <> String.replace(key, ".", "-")
    if site, do: id <> "-" <> site, else: id
  end

  @doc """
  Whether one of the topics moved that `topics`, a function of a site id, names for `site_id`, or for any site
  when that is nil: `heard` is a `{:moved, topics}`'s second part.

      iex> topics = &["automation:check_pack:" <> &1 <> ":changed"]
      iex> heard = MapSet.new(["automation:check_pack:0190b6f0-0000-7000-8000-000000000001:changed"])
      iex> MishkaAutomationWeb.Checks.Section.moved?(heard, topics, nil)
      true
      iex> MishkaAutomationWeb.Checks.Section.moved?(heard, topics, "0190b6f0-0000-7000-8000-000000000002")
      false
  """
  @spec moved?(MapSet.t(String.t()) | :all, (String.t() -> [String.t()]), String.t() | nil) ::
          boolean()
  def moved?(:all, _topics, _site_id), do: true

  def moved?(heard, topics, nil) do
    every = topics.(@any)
    Enum.any?(heard, &(of_any(&1) in every))
  end

  def moved?(heard, topics, site_id),
    do: site_id |> topics.() |> Enum.any?(&MapSet.member?(heard, &1))

  defp of_any(topic) do
    topic
    |> String.split(":")
    |> Enum.map_join(":", &if(Helpers.uuid(&1), do: @any, else: &1))
  end

  @doc """
  The context of the site `site_id` for who the reader of `context` is there, or nil where they have no say:
  what a drawer of one record is drawn with, whatever site the page shows. A link of it to another tab keeps
  that tab to the site when the page shows every one; where the page shows another site (`elsewhere?`) it has
  no such link.
  """
  @spec at_site(map(), String.t()) :: map() | nil
  def at_site(%{site_id: site_id} = context, site_id), do: context

  def at_site(%{actor: actor} = context, site_id) do
    with %{} = there <- Scope.at(actor, site_id) do
      follows = if context.all_sites, do: %{"site" => site_id}, else: %{}

      context
      |> Map.merge(%{actor: there, site_id: site_id, all_sites: false, numbers: nil})
      |> Map.merge(%{follows: follows, elsewhere?: not context.all_sites})
    end
  end

  @doc "`id`, of a live component a section draws, with the site its tab is narrowed to, so that another site's is made anew."
  @spec of(map(), String.t()) :: String.t()
  def of(%{params: %{"site" => "" <> site}}, id), do: id <> "-" <> site
  def of(_context, id), do: id

  @doc """
  Starts a section's first read (`MishkaAutomationWeb.Live.Refresh.refresh/3`) once its page is
  connected, once however often the section is updated; `started?` says it began.
  """
  @spec first(Socket.t(), (Socket.t() -> (-> term()))) :: Socket.t()
  def first(%{assigns: %{started?: true}} = socket, _read), do: socket

  def first(socket, read) do
    case Phoenix.LiveView.connected?(socket) do
      true -> socket |> assign(started?: true) |> Refresh.refresh(read, now: true)
      false -> socket
    end
  end

  @doc "`socket` on the page a pager sent, `page`, and read again; as it was for what is no page."
  @spec turned(Socket.t(), term(), (Socket.t() -> (-> term()))) :: Socket.t()
  def turned(socket, page, read) do
    case Integer.parse(to_string(page)) do
      {number, ""} when number in 1..10_000 ->
        socket |> assign(page: number) |> Refresh.refresh(read, now: true)

      _no_page ->
        socket
    end
  end

  @doc "Opens (`:open`) or closes (`:close`) the window or drawer `id` of a section."
  @spec window(:open | :close, String.t()) :: :ok
  def window(step, id) when step in [:open, :close] and is_binary(id),
    do: tell({:checks_window, step, id})

  @doc "Opens the drawer `id` of a section."
  @spec drawer(String.t()) :: :ok
  def drawer(id) when is_binary(id), do: tell({:checks_window, :open, id, :drawer})

  @doc """
  Asks the person `confirm` (the keys of `MishkaGervaz.Question`, and `reason:`); their yes comes
  back to the section of `socket` as `{:answer, event, params}`.
  """
  @spec ask(Socket.t(), keyword(), String.t(), map()) :: Socket.t()
  def ask(%{assigns: %{id: id}} = socket, confirm, event, params \\ %{}) do
    tell({:checks_ask, id, confirm, event, params})
    socket
  end

  @doc "Takes away the page's toasts whose Undo (the term it was sent with, `MishkaGervaz.Toast`) `stale?` answers true for."
  @spec forget((term() -> boolean())) :: :ok
  def forget(stale?) when is_function(stale?, 1), do: tell({:checks_forget, stale?})

  @doc "The address of the page with `changes` made to the parameters it has; nil takes one out."
  @spec path(map(), map()) :: String.t()
  def path(%{params: params}, changes), do: params |> Map.merge(changes) |> Routes.checks_path()

  @doc """
  The address of the tab `tab` with `changes` alone: what the tab it was pressed on was kept to does not
  follow there, but the site. The browser goes to the page's tabs, so what opened is in view.
  """
  @spec tab_path(map(), String.t(), map()) :: String.t()
  def tab_path(context, tab, changes \\ %{}),
    do: Routes.checks_tab_path(tab, context |> follows() |> Map.merge(changes))

  @doc "What of the address goes with the reader to another tab: the site the page's tabs are kept to."
  @spec follows(map()) :: map()
  def follows(%{follows: follows}), do: follows
  def follows(%{params: params}), do: Map.take(params, ["site"])

  @doc "What opens a pack or a check of the site `site_id` (`at` of the address), for `path/2` and `tab_path/3`: none where the page shows that site."
  @spec at(map(), String.t() | nil) :: map()
  def at(%{site_id: site_id}, site_id), do: %{"at" => nil}
  def at(_context, site_id), do: %{"at" => site_id}

  @doc "Goes to `path/2`, with the page and what it has read left as they are."
  @spec go(Socket.t(), map()) :: Socket.t()
  def go(%{assigns: %{context: context}} = socket, changes),
    do: Phoenix.LiveView.push_patch(socket, to: path(context, changes))

  @doc "`go/2` from what a section hears."
  @spec go_page(map()) :: :ok
  def go_page(changes) when is_map(changes), do: tell({:checks_go, changes})

  defp tell(message) do
    send(self(), message)
    :ok
  end

  ## The look

  @doc "A section's white card."
  attr(:id, :string, default: nil)
  attr(:class, :any, default: nil)
  attr(:rest, :global)
  slot(:inner_block, required: true)

  def card(assigns) do
    ~H"""
    <section
      id={@id}
      class={[
        "scroll-mt-20 rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)] max-[640px]:p-4",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </section>
    """
  end

  @doc "A section's title and the line under it, with what stands on their right."
  attr(:title, :string, required: true)
  slot(:sub)
  slot(:inner_block)

  def head(assigns) do
    ~H"""
    <div class="flex flex-wrap items-start justify-between gap-x-3 gap-y-2.5">
      <div class="min-w-0 flex-[1_1_240px]">
        <h2 class="m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]">{@title}</h2>
        <div :if={@sub != []} class="mt-[3px] text-[12.5px] font-medium leading-[1.5] text-[#6f6d68]">
          {render_slot(@sub)}
        </div>
      </div>
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc "Whether `actor` may open Checks and learning, for a page that leads to it."
  @spec opens?(map() | nil) :: boolean()
  def opens?(actor),
    do: Features.on?(:checks) and SidebarMenu.opens?(actor, "automation.checks")

  @doc "Numbers beside each other, each with what it counts, and where its press leads when it has a `to`."
  attr(:facts, :list, required: true, doc: "`%{key:, value:, says:}` and `to:`")
  attr(:testid, :string, required: true, doc: "each is this with its key")

  def facts(assigns) do
    ~H"""
    <dl class="m-0 mt-3.5 grid grid-cols-[repeat(auto-fit,minmax(138px,1fr))] gap-2">
      <div
        :for={fact <- @facts}
        class="flex flex-col rounded-xl bg-[#faf9f6] px-3 py-2.5"
        data-testid={"#{@testid}-#{fact.key}"}
      >
        <dt class="order-last text-[11.5px] font-medium text-[#6f6d68]">
          <.link
            :if={fact[:to]}
            {fact.to}
            class="font-bold text-[#4f4bcc] no-underline hover:underline"
          >
            {fact.says}
          </.link>
          <span :if={!fact[:to]}>{fact.says}</span>
        </dt>
        <dd class={[
          "m-0 text-[17px] font-semibold tracking-[-0.02em] text-[#17161a]",
          Components.space_font()
        ]}>
          {fact.value}
        </dd>
      </div>
    </dl>
    """
  end

  @doc "What a list is kept to, as a chip whose press takes that away (`to`, a `path/2`)."
  attr(:to, :string, required: true)
  attr(:title, :string, required: true, doc: "what the press does")
  attr(:testid, :string, required: true)
  slot(:inner_block, required: true)

  def only(assigns) do
    ~H"""
    <.link
      patch={@to}
      title={@title}
      aria-label={@title}
      class="inline-flex min-h-[30px] max-w-full items-center gap-1.5 rounded-lg border border-[#c3c1f0] bg-[#f2f1fc] px-2 py-1 text-[11.5px] font-bold text-[#4f4bcc] no-underline max-[640px]:min-h-11"
      data-testid={@testid}
    >
      <span class="truncate">{render_slot(@inner_block)}</span>
      <Components.glyph name="x" size={10} stroke="2.4" />
    </.link>
    """
  end

  @doc "What a section says when it could not read: why nothing is lost, and Try again (`event` of `target`)."
  attr(:title, :string, required: true)
  attr(:event, :string, default: "retry")
  attr(:target, :any, required: true)
  attr(:testid, :string, required: true)

  def failed(assigns) do
    ~H"""
    <Components.list_state
      status={:error}
      title={@title}
      text={gettext("Nothing was changed. Try again in a moment.")}
      testid={@testid}
    >
      <:action>
        <Components.action_button
          phx-click={@event}
          phx-target={@target}
          data-testid={@testid <> "-retry"}
        >
          {gettext("Try again")}
        </Components.action_button>
      </:action>
    </Components.list_state>
    """
  end
end
