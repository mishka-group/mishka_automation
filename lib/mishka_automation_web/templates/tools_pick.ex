# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.ToolsPick do
  @moduledoc """
  The tools picker of the New MCP form (#188, design board Hub, "New MCP"): a mishka_gervaz field
  type of its own (`field :tools, MishkaAutomationWeb.Templates.ToolsPick`) over the tools of the
  form's site, searched and ticked by name. A site user is never offered a master's tool
  (`MishkaAutomation.Hub.Catalog.seen_by/2`, `open_to: :master`): no key of theirs could reach it,
  and the save refuses it (`MishkaAutomation.Resources.Validations.HubMcpTools`).

  Its field type draws a live component of the same module, which reads the site's tools once
  (`MishkaAutomation.Hub.Catalog.site_library/1`: what the site offers, the tools the hub page
  counts, from the catalogue in memory and one read of the site's outside servers) and again only when a master picks another site; a search, a source chip,
  "Only reads" and a page change read nothing:

    * a word finds a tool by its name and by what it does, every word of it;
    * the source chips (each extension, each outside server, with how many tools it has) and
      "Only reads" narrow the list; 10 tools a page, with Back and Next, listed in full (the window scrolls, the list does not);
    * a tick keeps its pick across a search and a page; the picks are counted above the list
      ("3 picked"), each with one press that drops it.

  Each pick goes to the form with `MishkaGervaz.Form.Web.Live.put_values/2`, so the form checks it
  at once (`MishkaAutomation.Resources.Validations.HubMcpTools`) and draws its sentence under the
  field; the picks also ride in the form as hidden `form[tools][]` inputs, so a save carries them.
  A master on All sites picks the site first: until then the field says so and lists nothing. A
  form for every site (the hub's rules of All sites) hands `all_sites: true` in its defaults and
  lists every tool of the hub.

  A rules form (`MishkaAutomation.Hub.RuleForm`, `rules: true` in its defaults, #193) lists the
  same tools, and two things more:

    * a pattern typed in the search box (`blog:*`, `*:*:refund`; `MishkaAutomation.Hub.Rule.pattern/1`)
      lists the tools it covers, under one row that picks the pattern itself: one rule over all of
      them, the ones still to come too;
    * a tool a rule already keeps from agents (Never or Only a person, `MishkaAutomation.Hub.Rules.cap/2`:
      an extension's, All sites' or the site's own), or one off on the site, is not listed, so a
      search that finds it says why in one line each (`tools-pick-held`, up to three) instead of
      "No tool matches": "An extension keeps accounts:token:* at Never, so a rule here would change
      nothing." A search that names such a rule itself (`accounts:token`, `accounts:token:*`) says
      it too, even when no tool of the site has that name yet. A rule saved over such a lock anyway is refused with the same reason
      (`MishkaAutomation.Resources.Changes.HubRuleChanged`).

  A form may name who answers its tools (`offer: {module, function, more}` in its defaults): a bot's lists
  those a bot may have, its maker may use and it lacks (`MishkaAutomation.Bots.Tools.pickable/3`).

  A form whose "Who may use it" is Anyone (`access` `"open"`, #188 stage 7) lists only the tools
  the site offers to anyone (`MishkaAutomation.Hub.Open.offer/1`, from the catalogue in memory:
  the same list the save takes), and says so above the list. A tool its extension opened that the
  site holds (off there, or a rule asks a person first) is not listed; a line under the list says
  why (`tools-pick-open-held`, `data-tool` and `data-cap`, up to three, those a search finds).
  Turning the form to Anyone takes off every pick the site does not offer to anyone and says how
  many (`tools-pick-taken-off`).

  Each row has an id of its tool (`<picker id>-row-<name, Base64>`) and the list is keyed by
  name, so a tick patches the row in place: the rows keep their order and their nodes, and the
  next press lands on the row it was aimed at. The picks' hidden inputs sit in a box of their own
  (`<picker id>-values`), so a tick that adds one never shifts the list's place among its
  siblings: the list stays the same node, the window keeps its scroll and the pressed row its
  focus. The source chips and each row's source carry the short names of the hub page's "What
  an agent may do" (`MishkaAutomation.Hub.Page.Agent.labels/1`), read once with the tools. The All chip counts the tools listed (on an open
  form, only those open to anyone).

  ## Enter in the search box

  Enter in a box inside a form submits it, and `Phoenix.LiveView.JS` cannot stop that. So the box
  marks the form while it has the focus (`search_mark/1`, a hidden `searching[<picker id>]` input
  set and cleared with `JS.set_attribute/2`), and this module, the form's `events` module, answers
  a save sent while any mark is set with nothing. Each picker has a mark of its own: the Tools
  picker, Leave out under it and the whole extensions and groups (`SectionsPick`), so an Enter in
  any of them is held, wherever it sits in the form. A press of the form's own button blurs the box
  first, so it saves.

  ## Its refusals

  The picker is tall (a search, the source chips, a page of rows, the picks), so the field's own
  refusals ("Pick at least one tool, a whole extension, a group or a server.", "These leave-outs take out
  every tool it holds. Leave fewer out.") are drawn at its top, in one `role="alert"` box
  (`tools-pick-errors`), where the window scrolls to after a refused save, and not under it: the
  stock field wrapper's copy under the picker is hidden
  (`MishkaAutomationWeb.UIAdapter.field_wrapper/1`, `data-role="automation-tools-pick"`).

  ## Test ids

  `tools-pick`, `tools-pick-errors`, `tools-pick-search`, `tools-pick-reads`, `tools-pick-source` (with `data-source`),
  `tools-pick-row` (with `data-tool`, `aria-checked` and `data-in-section`: a whole extension or
  group the form picked already holds it, so its row is greyed), `tools-pick-back`, `tools-pick-next`,
  `tools-pick-page`, `tools-pick-count`, `tools-pick-picked` (each `tools-pick-drop`),
  `tools-pick-no-site`, `tools-pick-empty`, `tools-pick-open-only`, `tools-pick-open-held`,
  `tools-pick-taken-off`, `tools-pick-values`, and on a
  rules form `tools-pick-pattern` (`data-tool`, `aria-checked`) and `tools-pick-held` (`data-tool`,
  `data-cap`).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext
  use MishkaGervaz.Form.Web.Events

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  alias MishkaAutomation.Hub.{Catalog, Group, Open, Rule, Rules}
  alias MishkaAutomation.Hub.Page.Agent
  alias MishkaAutomation.{PlainWords, Tools}
  alias MishkaAutomationWeb.{Components, Pickers}
  alias MishkaAutomationWeb.Hub.Cells
  alias MishkaAutomationWeb.Library.Page
  alias MishkaAutomationWeb.Templates.SectionsPick
  alias MishkaCmsCore.Localized
  alias Phoenix.HTML.Form, as: HtmlForm
  alias Phoenix.LiveView.JS

  @page 10

  ## The field type

  @doc "Draws the picker for the form's `tools` or `excludes` field: the live component of this module."
  @impl MishkaGervaz.Form.Behaviours.FieldType
  def render(assigns, config) do
    assigns =
      assigns
      |> assign(:field, field_of(config))
      |> assign(:in_sections, in_sections(assigns.state))
      |> assign(:site_id, Pickers.site_id(assigns.state) || every_site(assigns.state))
      |> assign(:open?, MishkaAutomationWeb.FormState.value(assigns.state, :access, "") == "open")
      |> assign(:rules?, rules_form?(assigns.state))
      |> assign(:from, offered_from(assigns.state))
      |> assign(:picked, picks(assigns[:value]))
      |> assign(:viewer, Map.get(assigns.state, :current_user))
      |> assign(:form_id, assigns.static.id)
      |> assign(:errors, assigns[:errors] || [])

    ~H"""
    <.live_component
      module={__MODULE__}
      id={@form_id <> ((@field == :excludes && "-excludes-pick") || "-tools-pick")}
      form_id={@form_id}
      field={@field}
      errors={@errors}
      in_sections={@in_sections}
      name={@name}
      site_id={@site_id}
      open?={@open?}
      rules?={@rules?}
      from={@from}
      picked={@picked}
      viewer={@viewer}
    />
    """
  end

  defp field_of(%{name: :excludes}), do: :excludes
  defp field_of(_tools), do: :tools

  # What the form's whole extensions, groups and servers already hold (`MishkaAutomation.Hub.Group`
  # of `holds: :sections`, the catalogue in memory): the names of the CMS tools they hold, and the
  # group itself for an outside tool, whose row carries its server; those rows are greyed, as
  # picking them adds nothing.
  defp in_sections(%{form: %Phoenix.HTML.Form{} = form}) do
    tools = Catalog.tools()

    sections = %{
      key: "form",
      label: "form",
      holds: :sections,
      apps: form |> HtmlForm.input_value(:apps) |> section_apps(tools),
      tool_groups: form |> HtmlForm.input_value(:tool_groups) |> picks(),
      servers: form |> HtmlForm.input_value(:servers) |> picks(),
      excludes: form |> HtmlForm.input_value(:excludes) |> picks(),
      master_tools: HtmlForm.input_value(form, :master_tools) in [true, "true"]
    }

    with %{apps: apps, tool_groups: groups, servers: servers}
         when apps != [] or groups != [] or servers != [] <- sections,
         {:ok, group} <- Group.builder(sections) do
      {for(tool <- Catalog.held(tools, group), into: MapSet.new(), do: tool.name), group}
    else
      _no_sections -> {MapSet.new(), nil}
    end
  end

  defp in_sections(_state), do: {MapSet.new(), nil}

  @doc """
  Whether a section the form picked already holds the picker's row `tool`: a CMS tool by its
  name (`in_sections`' names), an outside tool by its server, unless a leave-out names it. No
  query.
  """
  @spec held_above?({MapSet.t(String.t()), Group.t() | nil}, map()) :: boolean()
  def held_above?({names, group}, %{name: name} = tool),
    do: MapSet.member?(names, name) or by_server?(group, tool)

  defp by_server?(%Group{servers: [_ | _] = servers} = group, %{server_id: id, name: name})
       when is_binary(id),
       do: id in servers and not Group.excluded?(group, name)

  defp by_server?(_group, _tool), do: false

  defp section_apps(value, tools) do
    picked = value |> SectionsPick.picks() |> MapSet.new()

    tools
    |> Enum.map(& &1.app)
    |> Enum.uniq()
    |> Enum.filter(&(is_atom(&1) and MapSet.member?(picked, to_string(&1))))
  end

  # A rules form (`MishkaAutomation.Hub.RuleForm`) says so in its defaults (`rules: true`).
  defp rules_form?(%{defaults: %{rules: true}}), do: true
  defp rules_form?(_state), do: false

  # A form whose tools are not simply the site's names who answers them in its defaults
  # (`offer: {module, function, more}`, called with the site, the person and `more`).
  defp offered_from(%{defaults: %{offer: {_module, _function, _more} = from}}), do: from
  defp offered_from(_state), do: nil

  # A form for every site (the hub's rules of All sites, #193) says so in its defaults
  # (`all_sites: true`): it lists every tool of the hub instead of asking for a site first.
  defp every_site(%{defaults: %{all_sites: true}}), do: :all_sites
  defp every_site(_state), do: nil

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def sanitize(value, _config), do: picks(value)

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def parse_params(value, _config), do: picks(value)

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def validate(value, _config), do: {:ok, value}

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def default_ui, do: %{type: :tools_pick}

  @doc "The picked names of a field value: a list, a map of the inputs' indexes, or nothing."
  @spec picks(term()) :: [String.t()]
  def picks(list) when is_list(list),
    do: list |> Enum.filter(&(is_binary(&1) and &1 != "")) |> Enum.uniq()

  def picks(%{} = map), do: map |> Enum.sort() |> Enum.map(&elem(&1, 1)) |> picks()
  def picks(_none), do: []

  ## The form's events

  @doc """
  The form's events: a save sent by Enter in a picker's search box (any `searching` mark set,
  `search_mark/1`) is answered with nothing; every other event is the form's own.
  """
  @impl MishkaGervaz.Form.Web.Events
  def handle("save", %{"searching" => %{} = marks} = params, socket) do
    case "1" in Map.values(marks) do
      true -> {:noreply, socket}
      false -> super("save", params, socket)
    end
  end

  def handle(event, params, socket), do: super(event, params, socket)

  @doc """
  The hidden mark of a picker's search box, `searching[<id>]`: the box sets it to `"1"` while it
  has the focus and clears it as it loses it (`search_focus/1`, `search_blur/1`), so a save sent
  by Enter in it saves nothing (`handle/3`). Each picker names its own, so two pickers in one form
  never share one input.
  """
  attr(:id, :string, required: true)

  def search_mark(assigns) do
    ~H"""
    <input type="hidden" id={@id} name={"searching[" <> @id <> "]"} value="" />
    """
  end

  @doc "What a search box runs as it gets the focus: it sets its mark `id` (`search_mark/1`)."
  @spec search_focus(String.t()) :: JS.t()
  def search_focus(id), do: JS.set_attribute({"value", "1"}, to: "#" <> id)

  @doc "What a search box runs as it loses the focus: it clears its mark `id` (`search_mark/1`)."
  @spec search_blur(String.t()) :: JS.t()
  def search_blur(id), do: JS.set_attribute({"value", ""}, to: "#" <> id)

  ## The live component

  @impl Phoenix.LiveComponent
  def mount(socket) do
    new_socket =
      assign(socket,
        q: "",
        source: nil,
        reads?: false,
        page: 1,
        offer: [],
        held: [],
        offer_site: :none,
        names: %{},
        viewer: nil,
        open_names: MapSet.new(),
        open_held: [],
        taken_off: 0
      )

    {:ok, new_socket}
  end

  @impl Phoenix.LiveComponent
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :form_id, :name, :site_id, :picked, :viewer]))
      |> assign(:field, Map.get(assigns, :field, :tools))
      |> assign(:errors, Map.get(assigns, :errors, []))
      |> assign(:in_sections, Map.get(assigns, :in_sections, {MapSet.new(), nil}))
      |> assign(:open?, Map.get(assigns, :open?, false))
      |> assign(:rules?, Map.get(assigns, :rules?, false))
      |> assign(:from, Map.get(assigns, :from))
      |> offered(assigns.site_id)
      |> opened()

    {:ok, new_socket}
  end

  # An open form lists what the site offers to anyone (`Open.offer/1`, memory) and keeps only
  # those of its picks, saying how many it took off.
  defp opened(%{assigns: %{open?: true, site_id: site_id, picked: picked}} = socket)
       when is_binary(site_id) do
    {offered, held} = Open.offer(site_id)
    names = MapSet.new(offered, & &1.name)
    {kept, gone} = Enum.split_with(picked, &MapSet.member?(names, &1))

    socket
    |> assign(open_names: names, open_held: held)
    |> taken_off(kept, length(gone))
  end

  defp opened(socket), do: assign(socket, open_names: MapSet.new(), open_held: [], taken_off: 0)

  defp taken_off(socket, _kept, 0), do: socket

  defp taken_off(socket, kept, gone),
    do: socket |> put_picks(kept) |> assign(:taken_off, gone)

  defp offered(%{assigns: %{offer_site: site_id}} = socket, site_id), do: socket

  defp offered(socket, site_id) when is_binary(site_id), do: read(socket, site_id, site_id)
  defp offered(socket, :all_sites), do: read(socket, nil, :all_sites)
  defp offered(socket, site_id), do: offer({[], []}, socket, site_id)

  defp read(%{assigns: %{rules?: true, viewer: viewer}} = socket, site_id, key),
    do:
      site_id
      |> Catalog.library()
      |> Catalog.seen_by(viewer)
      |> kept_out(site_id)
      |> offer(socket, key)

  # Leave out lists the hub's own tools only, in memory: an outside server's tools join an MCP by
  # name alone, so there is nothing of them to leave out.
  defp read(%{assigns: %{field: :excludes, viewer: viewer}} = socket, site_id, key),
    do:
      nil
      |> Catalog.library()
      |> Catalog.on_site(site_id)
      |> Catalog.seen_by(viewer)
      |> then(&{&1, []})
      |> offer(socket, key)

  defp read(%{assigns: %{from: {module, function, more}, viewer: viewer}} = socket, site_id, key),
    do:
      module |> apply(function, [site_id, viewer | more]) |> then(&{&1, []}) |> offer(socket, key)

  defp read(%{assigns: %{viewer: viewer}} = socket, site_id, key),
    do: site_id |> Catalog.site_library(viewer) |> then(&{&1, []}) |> offer(socket, key)

  defp offer({tools, held}, socket, site_id),
    do:
      assign(socket,
        offer: tools,
        held: held,
        offer_site: site_id,
        page: 1,
        names: names(tools)
      )

  # A rules form's tools: those the site offers, and apart from them, each with why, the ones of
  # its applications that a rule keeps from agents (Never or a person's, `Rules.cap/2`) or that
  # are off there. One read of the outside servers (`Catalog.library/1`), the rest from memory.
  defp kept_out(tools, site_id) do
    set = Rules.of(site_id)
    open = tools |> Catalog.on_site(site_id) |> MapSet.new(& &1.name)

    tools
    |> Enum.filter(&Catalog.app_on?(&1.app, site_id))
    |> Enum.reduce({[], []}, fn tool, {offer, held} ->
      case {set |> Rules.cap(tool) |> kept(), MapSet.member?(open, tool.name)} do
        {nil, true} -> {[tool | offer], held}
        {nil, false} -> {offer, [{tool, {tool.name, :off, nil}} | held]}
        {why, _open} -> {offer, [{tool, why} | held]}
      end
    end)
    |> then(fn {offer, held} -> {Enum.reverse(offer), Enum.reverse(held, locks(set))} end)
  end

  # The rules that keep tools from every agent, by their own pattern, for a search that names one:
  # a rule may cover tools the site does not have yet.
  defp locks(set) do
    for %Rule{cap: cap, when: nil} = rule <- set.rules,
        cap in [:never, :person] and everyone?(rule.scope),
        do: {nil, kept(rule)}
  end

  defp everyone?(nil), do: true

  defp everyone?(scope),
    do:
      is_nil(scope.group) and is_nil(scope.client_id) and scope.who in [nil, :any] and
        scope.via in [nil, :any]

  defp kept(%Rule{cap: cap, tool: tool, source: source}) when cap in [:never, :person],
    do: {tool, cap, source}

  defp kept(_open_or_none), do: nil

  # Each source's short name, read once with the tools: the same names as the hub page's "What an
  # agent may do" (`MishkaAutomation.Hub.Page.Agent.labels/1`).
  defp names(tools) do
    keys = tools |> Enum.uniq_by(& &1.source) |> Map.new(&{&1.source, Agent.source(&1)})
    labels = keys |> Map.values() |> Agent.labels()

    Map.new(keys, fn {source, key} ->
      {source, Gettext.dgettext(MishkaCmsCore.Gettext, "default", Map.fetch!(labels, key))}
    end)
  end

  @impl Phoenix.LiveComponent
  def handle_event("tools_search", %{"tools_q" => text}, socket),
    do: {:noreply, assign(socket, q: String.slice(text, 0, 100), page: 1)}

  def handle_event("tools_source", %{"source" => source}, socket) do
    source = if source in ["", socket.assigns.source], do: nil, else: source
    {:noreply, assign(socket, source: source, page: 1)}
  end

  def handle_event("tools_reads", _params, socket),
    do: {:noreply, assign(socket, reads?: not socket.assigns.reads?, page: 1)}

  def handle_event("tools_page", %{"to" => to}, socket) do
    page = to |> Integer.parse() |> elem_or(1)
    {:noreply, assign(socket, :page, page)}
  end

  def handle_event("tools_toggle", %{"tool" => name}, socket) do
    picked = socket.assigns.picked

    new =
      case name in picked do
        true -> List.delete(picked, name)
        false -> picked ++ [name]
      end

    {:noreply, put_picks(socket, new)}
  end

  def handle_event("tools_drop", %{"tool" => name}, socket),
    do: {:noreply, put_picks(socket, List.delete(socket.assigns.picked, name))}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp elem_or({number, ""}, _default) when number > 0, do: number
  defp elem_or(_parsed, default), do: default

  defp put_picks(socket, picked) do
    _sent =
      MishkaGervaz.Form.Web.Live.put_values(socket.assigns.form_id, %{
        socket.assigns.field => picked
      })

    assign(socket, :picked, picked)
  end

  @doc """
  The tools of `offer` that `text` finds (every word in the name or in what it does), of `source`
  when given, only the reads when `reads?`: the list the picker pages through, those `text` finds by
  their name first (`MishkaAutomation.Hub.Catalog.ranked/2`), a pattern's by name. No query.
  """
  @spec found([Tools.t()], String.t(), String.t() | nil, boolean()) :: [Tools.t()]
  def found(offer, text, source, reads?) do
    match = matcher(text)

    offer
    |> Enum.filter(fn tool ->
      (is_nil(source) or tool.source == source) and (not reads? or tool.risk == :read) and
        match.(tool)
    end)
    |> best_first(text)
  end

  defp best_first(tools, text) do
    case Rule.pattern(text) do
      {:ok, _pattern} -> tools
      :error -> Catalog.ranked(tools, text)
    end
  end

  # A pattern (`blog:*`) finds the tools it covers; other text, every word in a tool's name or in
  # what it does.
  defp matcher(text) do
    case Rule.pattern(text) do
      {:ok, pattern} ->
        &Rule.names?(pattern, &1.name)

      :error ->
        words = text |> String.downcase() |> String.split(~r/\s+/u, trim: true)
        &matches?(&1, words)
    end
  end

  # The tools the site offers to anyone (`Open.offer/1`, read in `update/2`), by name.
  defp open_only(offer, names), do: Enum.filter(offer, &MapSet.member?(names, &1.name))

  # Why the tools of `Open.offer/1` the site holds are not listed: those the search finds, three.
  defp open_held_lines(held, text) do
    match = matcher(text)

    held
    |> Enum.filter(fn {tool, _cap} -> match.(tool) end)
    |> Enum.take(3)
    |> Enum.map(fn {tool, cap} -> {tool.name, cap, open_held_text(tool.name, cap)} end)
  end

  defp open_held_text(tool, :off), do: gettext("{$tool} is off on this site.", tool: tool)

  defp open_held_text(tool, :ask),
    do: gettext("Held: a rule of this site asks a person first for {$tool}.", tool: tool)

  defp open_held_text(tool, :person),
    do: gettext("Held: a rule of this site keeps {$tool} for a person.", tool: tool)

  defp open_held_text(tool, _never),
    do: gettext("Held: a rule of this site keeps {$tool} from agents.", tool: tool)

  defp matches?(_tool, []), do: true

  defp matches?(tool, words) do
    said = Tools.readable(tool.name, Map.get(tool, :resource))
    text = String.downcase("#{tool.name} #{said} #{tool.summary}")
    Enum.all?(words, &String.contains?(text, &1))
  end

  @impl Phoenix.LiveComponent
  def render(assigns) do
    offer =
      if assigns.open?, do: open_only(assigns.offer, assigns.open_names), else: assigns.offer

    found = found(offer, assigns.q, assigns.source, assigns.reads?)
    pages = max(div(length(found) + @page - 1, @page), 1)
    page = min(assigns.page, pages)
    shown = found |> Enum.drop((page - 1) * @page) |> Enum.take(@page)

    assigns =
      assigns
      |> assign(:found, length(found))
      |> assign(:shown, shown)
      |> assign(:pages, pages)
      |> assign(:shown_page, page)
      |> assign(:first, (page - 1) * @page + 1)
      |> assign(:sources, sources(offer))
      |> assign(:listed, length(offer))
      |> assign(:summaries, Map.new(assigns.offer, &{&1.name, &1}))
      |> assign(
        :pattern,
        pattern_of(assigns.rules? or assigns.field == :excludes, assigns.q, length(found))
      )
      |> assign(:held_lines, held_lines(assigns.held, assigns.q))
      |> assign(:open_held_lines, open_held_lines(assigns.open_held, assigns.q))
      |> assign(:searching_id, assigns.id <> "-searching")

    ~H"""
    <div
      id={@id}
      class="overflow-hidden rounded-xl border border-[#ecebe6] bg-white"
      data-role="automation-tools-pick"
      data-testid="tools-pick"
    >
      <div id={@id <> "-values"} class="hidden" data-testid="tools-pick-values">
        <.search_mark id={@searching_id} />
        <input type="hidden" name={@name <> "[]"} value="" />
        <input :for={name <- @picked} type="hidden" name={@name <> "[]"} value={name} />
      </div>

      <div
        :if={@errors != []}
        role="alert"
        class="flex flex-col gap-0.5 border-b border-[#f3d9de] bg-[#fdf3f5] px-3 py-2"
        data-testid="tools-pick-errors"
      >
        <p :for={message <- @errors} class="m-0 text-[11.5px] font-bold text-[#a23a52]">
          {message}
        </p>
      </div>

      <div
        :if={is_nil(@site_id)}
        class="px-4 py-6 text-center text-[12.5px] font-medium text-[#6f6d68]"
        data-testid="tools-pick-no-site"
      >
        {gettext("Pick the site first: its tools are listed here.")}
      </div>

      <div :if={@site_id} class="flex flex-col gap-2.5 border-b border-[#f0efea] p-3">
        <p
          :if={@open?}
          class="m-0 rounded-[9px] bg-[#fdf3dc] px-3 py-2 text-[11.5px] font-semibold text-[#8a5a00]"
          data-testid="tools-pick-open-only"
        >
          {gettext(
            "Only the tools their extension opened to anyone are listed: reads of what the site's public pages show."
          )}
        </p>
        <p
          :if={@open? and @taken_off > 0}
          class="m-0 rounded-[9px] bg-[#fdf3dc] px-3 py-2 text-[11.5px] font-semibold text-[#8a5a00]"
          data-testid="tools-pick-taken-off"
        >
          {gettext(
            ".input {$count :number}\n.match $count\none {{1 tool was taken off: it needs a sign-in.}}\n* {{{$count} tools were taken off: they need a sign-in.}}",
            count: @taken_off
          )}
        </p>
        <div class="flex items-center gap-2">
          <label class="flex h-10 min-w-0 flex-auto items-center gap-2 rounded-[11px] border border-[#ecebe6] bg-white px-3">
            <Components.glyph name="search" size={14} />
            <span class="sr-only">{gettext("Search the tools")}</span>
            <input
              type="search"
              name="tools_q"
              value={@q}
              autocomplete="off"
              placeholder={gettext("Search by name or by what it does")}
              phx-change="tools_search"
              phx-target={@myself}
              phx-debounce="200"
              phx-focus={search_focus(@searching_id)}
              phx-blur={search_blur(@searching_id)}
              class="min-w-0 flex-auto border-0 bg-transparent p-0 text-[13px] font-medium text-[#17161a] outline-none focus:ring-0"
              data-testid="tools-pick-search"
            />
          </label>
          <button
            type="button"
            phx-click="tools_reads"
            phx-target={@myself}
            aria-pressed={to_string(@reads?)}
            class={[
              "mk-b2 h-10 flex-none cursor-pointer rounded-[11px] border px-3 text-[12.5px] font-bold",
              (@reads? && "border-[#c9c6f5] bg-[#f2f1fc] text-[#4f4bcc]") ||
                "border-[#ecebe6] bg-white text-[#3a382f]"
            ]}
            data-testid="tools-pick-reads"
          >
            {gettext("Only reads")}
          </button>
        </div>
        <div
          class="flex flex-wrap gap-1.5"
          role="group"
          aria-label={gettext("Where the tools come from")}
        >
          <button
            type="button"
            phx-click="tools_source"
            phx-value-source=""
            phx-target={@myself}
            aria-pressed={to_string(is_nil(@source))}
            class={chip_class(is_nil(@source))}
            data-testid="tools-pick-source"
            data-source=""
          >
            {gettext("All")} <span class="text-[10.5px] opacity-70">{Localized.number(@listed)}</span>
          </button>
          <button
            :for={{source, count} <- @sources}
            type="button"
            phx-click="tools_source"
            phx-value-source={source}
            phx-target={@myself}
            aria-pressed={to_string(@source == source)}
            class={chip_class(@source == source)}
            data-testid="tools-pick-source"
            data-source={source}
          >
            {Map.get(@names, source, source)}
            <span class="text-[10.5px] opacity-70">{Localized.number(count)}</span>
          </button>
        </div>
      </div>

      <div :if={@site_id} id={@id <> "-list"} role="group" data-testid="tools-pick-list">
        <button
          :if={@pattern}
          id={row_id(@id, @pattern)}
          type="button"
          role="checkbox"
          aria-checked={to_string(@pattern in @picked)}
          phx-click="tools_toggle"
          phx-value-tool={@pattern}
          phx-target={@myself}
          class="mk-row flex w-full cursor-pointer items-start gap-3 border-0 border-b border-[#f4f3ef] bg-[#faf9f6] px-3 py-2.5 text-left"
          data-testid="tools-pick-pattern"
          data-tool={@pattern}
        >
          <span class={[
            "mt-0.5 flex h-[18px] w-[18px] flex-none items-center justify-center rounded-[5px] border",
            (@pattern in @picked && "border-[#4f4bcc] bg-[#4f4bcc] text-white") ||
              "border-[#cfcdc6] bg-white"
          ]}>
            <Components.glyph :if={@pattern in @picked} name="check" size={12} />
          </span>
          <span class="min-w-0 flex-auto">
            <span class="block text-[12.5px] font-bold text-[#17161a] [overflow-wrap:anywhere]">
              {PlainWords.rule(@pattern)} · {@pattern}
            </span>
            <span class="text-[11.5px] font-medium text-[#6f6d68]">
              {gettext(
                ".input {$count :number}\n.match $count\none {{One rule over the 1 tool it covers, and the ones still to come.}}\n* {{One rule over the {$count} tools it covers, and the ones still to come.}}",
                count: @found
              )}
            </span>
          </span>
        </button>
        <button
          :for={tool <- @shown}
          :key={tool.name}
          id={row_id(@id, tool.name)}
          type="button"
          role="checkbox"
          aria-checked={to_string(tool.name in @picked)}
          phx-click="tools_toggle"
          phx-value-tool={tool.name}
          phx-target={@myself}
          class={[
            "mk-row flex w-full cursor-pointer items-start gap-3 border-0 border-b border-[#f4f3ef] bg-transparent px-3 py-2.5 text-left",
            @field == :tools && held_above?(@in_sections, tool) && "opacity-55"
          ]}
          title={
            (@field == :tools && held_above?(@in_sections, tool) &&
               gettext("A whole extension, group or server picked above already holds it.")) ||
              tool.summary
          }
          data-testid="tools-pick-row"
          data-tool={tool.name}
          data-in-section={to_string(@field == :tools and held_above?(@in_sections, tool))}
        >
          <span class={[
            "mt-0.5 flex h-[18px] w-[18px] flex-none items-center justify-center rounded-[5px] border",
            (tool.name in @picked && "border-[#4f4bcc] bg-[#4f4bcc] text-white") ||
              "border-[#cfcdc6] bg-white"
          ]}>
            <Components.glyph :if={tool.name in @picked} name="check" size={12} />
          </span>
          <span class="min-w-0 flex-auto">
            <Cells.tool_name name={tool.name} />
            <span :if={tool.summary} class="line-clamp-2 text-[11.5px] font-medium text-[#6f6d68]">
              {tool.summary}
            </span>
          </span>
          <span
            :if={tool.source}
            class="flex-none rounded-[7px] bg-[#f2f1ec] px-2 py-0.5 text-[11px] font-bold whitespace-nowrap text-[#5c5a54] max-[900px]:hidden"
          >
            {Map.get(@names, tool.source, tool.source)}
          </span>
          <span class={[
            "flex-none rounded-[7px] px-2 py-0.5 text-[11px] font-bold whitespace-nowrap",
            tool.risk |> Page.risk_pill() |> elem(1)
          ]}>
            {Tools.risk_name(tool.risk)}
          </span>
        </button>
        <div
          :if={@held_lines != []}
          class="flex flex-col gap-1 border-b border-[#f4f3ef] bg-[#faf9f6] px-3 py-2.5"
        >
          <p
            :for={{tool, cap, text} <- @held_lines}
            class="m-0 flex items-start gap-2 text-[11.5px] font-medium text-[#5c5a54]"
            data-testid="tools-pick-held"
            data-tool={tool}
            data-cap={cap}
          >
            <span class="mt-px inline-flex flex-none text-[#8a877f]">
              <Components.glyph name="lock" size={12} />
            </span>
            <span>{text}</span>
          </p>
        </div>
        <div
          :if={@open? and @open_held_lines != []}
          class="flex flex-col gap-1 border-b border-[#f4f3ef] bg-[#faf9f6] px-3 py-2.5"
        >
          <p
            :for={{tool, cap, text} <- @open_held_lines}
            class="m-0 flex items-start gap-2 text-[11.5px] font-medium text-[#5c5a54]"
            data-testid="tools-pick-open-held"
            data-tool={tool}
            data-cap={cap}
          >
            <span class="mt-px inline-flex flex-none text-[#8a877f]">
              <Components.glyph name="lock" size={12} />
            </span>
            <span>{text}</span>
          </p>
        </div>
        <div
          :if={@shown == [] and @held_lines == [] and (not @open? or @open_held_lines == [])}
          class="px-4 py-6 text-center text-[12.5px] font-medium text-[#6f6d68]"
          data-testid="tools-pick-empty"
        >
          {(@offer == [] && gettext("This site has no tool yet.")) ||
            gettext("No tool matches. Try another word or source.")}
        </div>
      </div>

      <div
        :if={@site_id != nil and @found > 0}
        class="flex items-center gap-2 border-t border-[#f0efea] bg-[#faf9f6] px-3 py-2"
      >
        <span class={[Components.mono_font(), "flex-auto text-[11.5px] text-[#6f6d68]"]}>
          {gettext("{$first} to {$last} of {$count}",
            first: @first,
            last: @first + length(@shown) - 1,
            count: @found
          )}
        </span>
        <button
          type="button"
          phx-click="tools_page"
          phx-value-to={@shown_page - 1}
          phx-target={@myself}
          disabled={@shown_page <= 1}
          class="mk-b2 h-8 cursor-pointer rounded-[9px] border border-[#ecebe6] bg-white px-3 text-xs font-bold text-[#3a382f] disabled:cursor-default disabled:opacity-50"
          data-testid="tools-pick-back"
        >
          {gettext("Back")}
        </button>
        <span class="text-xs font-semibold text-[#3a382f]" data-testid="tools-pick-page">
          {gettext("Page {$page} of {$pages}", page: @shown_page, pages: @pages)}
        </span>
        <button
          type="button"
          phx-click="tools_page"
          phx-value-to={@shown_page + 1}
          phx-target={@myself}
          disabled={@shown_page >= @pages}
          class="mk-b2 h-8 cursor-pointer rounded-[9px] border border-[#ecebe6] bg-white px-3 text-xs font-bold text-[#3a382f] disabled:cursor-default disabled:opacity-50"
          data-testid="tools-pick-next"
        >
          {gettext("Next")}
        </button>
      </div>

      <div class="border-t border-[#f0efea] px-3 py-2.5" data-testid="tools-pick-picked">
        <div class="text-[12.5px] font-bold text-[#17161a]" data-testid="tools-pick-count">
          {gettext(
            ".input {$count :number}\n.match $count\none {{1 picked}}\n* {{{$count} picked}}",
            count: length(@picked)
          )}
        </div>
        <div :if={@picked == []} class="mt-0.5 text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("No tool picked yet. Press one to add it.")}
        </div>
        <div :if={@picked != []} class="mt-2 flex flex-wrap gap-1.5">
          <button
            :for={name <- @picked}
            type="button"
            phx-click="tools_drop"
            phx-value-tool={name}
            phx-target={@myself}
            aria-label={gettext("Drop {$tool}", tool: name)}
            title={(@summaries[name] && @summaries[name].summary) || name}
            class={[
              Components.mono_font(),
              "mk-b2 inline-flex cursor-pointer items-center gap-1.5 rounded-[8px] border border-[#ecebe6] bg-[#faf9f6] px-2 py-1 text-[11.5px] font-semibold text-[#3a382f]"
            ]}
            data-testid="tools-pick-drop"
          >
            {name}
            <Components.glyph name="x" size={11} />
          </button>
        </div>
      </div>
    </div>
    """
  end

  # The pattern a rules form offers as one pick: the text typed, when it is one and covers a tool.
  defp pattern_of(true, text, found) when found > 0 do
    case Rule.pattern(text) do
      {:ok, pattern} -> pattern
      :error -> nil
    end
  end

  defp pattern_of(_rules?, _text, _found), do: nil

  # Why the tools a search finds among those kept out are not listed: one line a rule, up to three.
  defp held_lines(_held, blank) when blank in [nil, ""], do: []

  defp held_lines(held, text) do
    {locks, tools} = Enum.split_with(held, &is_nil(elem(&1, 0)))
    names = tools |> Enum.map(&elem(&1, 0)) |> found(text, nil, false) |> MapSet.new(& &1.name)
    named = text |> String.trim() |> String.downcase()

    found = Enum.filter(tools, fn {tool, _why} -> MapSet.member?(names, tool.name) end)
    locked = Enum.filter(locks, fn {nil, {pattern, _cap, _source}} -> pattern =~ named end)

    (found ++ locked)
    |> Enum.map(&elem(&1, 1))
    |> Enum.uniq()
    |> Enum.take(3)
    |> Enum.map(fn {tool, cap, _source} = why -> {tool, cap, held_text(why)} end)
  end

  defp held_text({tool, :never, source}),
    do:
      gettext("{$from} keeps {$tool} at Never, so a rule here would change nothing.",
        from: Agent.source_text(source),
        tool: tool
      )

  defp held_text({tool, :person, source}),
    do:
      gettext("{$from} keeps {$tool} for a person, so agents cannot call it already.",
        from: Agent.source_text(source),
        tool: tool
      )

  defp held_text({tool, :off, _source}),
    do:
      gettext(
        "{$tool} is off on this site or set to Never in the Library, so a rule here would change nothing.",
        tool: tool
      )

  # A row's DOM id, the same for a tool on every render, so a tick patches its row in place and
  # the row under the pointer stays the tool it was.
  defp row_id(id, name), do: id <> "-row-" <> Base.url_encode64(name, padding: false)

  defp sources(offer) do
    offer
    |> Enum.frequencies_by(& &1.source)
    |> Map.delete(nil)
    |> Enum.sort()
  end

  @doc "The class of a chip of a picker, pressed (`true`) or not: the source chips here and the sections' (`MishkaAutomationWeb.Templates.SectionsPick`)."
  @spec chip_class(boolean()) :: String.t()
  def chip_class(true),
    do:
      "mk-b2 inline-flex cursor-pointer items-center gap-1 rounded-[8px] border border-[#c9c6f5] bg-[#f2f1fc] px-2 py-1 text-[11.5px] font-bold text-[#4f4bcc] max-[640px]:min-h-11"

  def chip_class(false),
    do:
      "mk-b2 inline-flex cursor-pointer items-center gap-1 rounded-[8px] border border-[#ecebe6] bg-white px-2 py-1 text-[11.5px] font-bold text-[#3a382f] max-[640px]:min-h-11"
end
