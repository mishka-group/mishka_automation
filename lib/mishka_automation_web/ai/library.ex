# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Library do
  @moduledoc """
  The Tools and Skills tabs of the workflow builder's Library, drawn as the board Editor draws
  them: a line that says what a press does, a search box, and the site's tools or skills under
  their headings, ten a page. A press gives the entry to the chosen AI step, one undo step, and the
  ones the step already has are marked.

  `refusal/2` says why nothing can be given, in the line and as a toast on a press: no AI step is
  chosen, the chosen one calls no tools, it has the most a step takes, or the page only shows the
  workflow. An entry a rule of the site keeps from every agent says so and is never given. A tool
  that reaches outside or cannot be taken back asks a person first, as one picked in the step's own
  Tools chip does (`MishkaAutomationWeb.Builder.Picks`).

  The Library has one search for its three tabs, kept by the builder: the box here sends its words
  to the Steps' table (`search_target`) and gets them back as `query`, so they stay when the tab
  changes.

  The entries are read once, when the tab opens, and not waited for
  (`MishkaAutomation.Builder.Shelf.read/3`: one query for the skills, at most one for the tools),
  on the workflow's site, whoever looks; a search, a page and a press read nothing.

  ## Test ids

  `ai-library-tools`, `ai-library-skills`, `ai-library-hint` (`data-refused`), `ai-library-group`,
  `ai-library-entry` (`data-name`, `data-given`), `ai-library-given`, `ai-library-held`,
  `ai-library-empty`, `ai-library-clear`, `ai-library-loading`, `ai-library-failed`,
  `ai-library-back`, `ai-library-next`, `ai-library-page`.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Builder.{SkillsSetup, ToolsSetup}
  alias MishkaAutomation.Builder.Shelf
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Shapes
  alias MishkaAutomationWeb.Builder.Picks
  alias MishkaAutomationWeb.Design.Icons
  alias MishkaCmsBuilder.{DocumentSession, Graph}
  alias MishkaCmsBuilderWeb.Live.KindHost
  alias MishkaCmsBuilderWeb.UIAdapters.Library, as: Pieces
  alias MishkaGervaz.Helpers
  alias MishkaGervaz.Messages

  @page 10

  @doc "The Tools tab's body, with the assigns the builder hands it."
  def tools(assigns), do: tab(assigns, :tools)

  @doc "The Skills tab's body, with the assigns the builder hands it."
  def skills(assigns), do: tab(assigns, :skills)

  defp tab(assigns, kind) do
    assigns = assign(assigns, :shelf_kind, kind)

    ~H"""
    <.live_component
      module={__MODULE__}
      id={"ai-library-#{@shelf_kind}"}
      kind={@shelf_kind}
      session={@session}
      viewer={@current_user}
      editable?={@editable?}
      q={@query}
      search_target={@search_target}
    />
    """
  end

  @impl Phoenix.LiveComponent
  def mount(socket), do: {:ok, assign(socket, page: 1, shelf: :loading)}

  @impl Phoenix.LiveComponent
  def update(assigns, socket) do
    new_socket =
      socket
      |> searched(assigns.q)
      |> assign(assigns)
      |> assign(:step, chosen(assigns.session))
      |> read()

    {:ok, new_socket}
  end

  # The first page again when the Library is searched by other words.
  defp searched(%{assigns: %{q: q}} = socket, q), do: socket
  defp searched(socket, _q), do: assign(socket, :page, 1)

  defp chosen(%{selection: {:node, id}, document: graph}) do
    case Graph.get(graph, id) do
      %Graph.Node{} = step -> step
      _gone -> nil
    end
  end

  defp chosen(_session), do: nil

  defp read(%{assigns: %{shelf: :loading} = assigns} = socket) do
    %{kind: kind, viewer: viewer, session: session} = assigns

    case (session.meta || %{})[:site_id] || session.site_id do
      nil ->
        assign(socket, :shelf, [])

      site_id ->
        socket
        |> assign(:shelf, :reading)
        |> Messages.start_async(:shelf, fn ->
          kind
          |> Shelf.read(site_id, viewer, about(kind, session))
          |> Enum.sort_by(&{Shelf.place(&1), &1.name})
        end)
    end
  end

  defp read(socket), do: socket

  # Whose workflow it is matters to a skill kept for some of them; a tool is given to any.
  defp about(:skills, session), do: [workflow_id: session.resource_id]
  defp about(:tools, _session), do: []

  @impl Phoenix.LiveComponent
  def handle_async(:shelf, result, socket), do: {:noreply, Picks.shelved(socket, result)}

  @impl Phoenix.LiveComponent
  def handle_event("again", _params, socket),
    do: {:noreply, socket |> assign(:shelf, :loading) |> read()}

  def handle_event("page", %{"to" => to}, socket), do: {:noreply, Picks.turned(socket, to)}

  def handle_event("give", %{"name" => name}, socket) do
    %{kind: kind, shelf: shelf, step: step} = socket.assigns
    refused = refusal(kind, socket.assigns)

    case {entry(shelf, name), given?(step, kind, name)} do
      {nil, _given?} ->
        :ok

      {_entry, true} ->
        KindHost.flash(
          :info,
          gettext(~s("{$step}" already has "{$name}".), step: step.label, name: name)
        )

      {_entry, false} when is_binary(refused) ->
        KindHost.flash(:error, refused)

      {entry, false} ->
        if Shelf.shut?(entry),
          do: KindHost.flash(:error, Picks.held_words(entry.held)),
          else: give(entry, socket.assigns)
    end

    {:noreply, socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp entry(shelf, name) when is_list(shelf), do: Enum.find(shelf, &(&1.name == name))
  defp entry(_not_read, _name), do: nil

  defp give(%{name: name} = entry, %{session: session, step: step, kind: kind} = assigns) do
    words = gettext(~s("{$name}" was given to "{$step}".), name: name, step: step.label)
    kept = gettext("Gave {$name} to {$step}", name: name, step: step.label)

    session.token
    |> DocumentSession.apply_ops(ops(kind, entry, step), kept,
      actor: assigns.viewer,
      params: %{"id" => session.resource_id}
    )
    |> case do
      {:ok, _session} -> KindHost.flash(:info, words, undo: true)
      {:error, sentence} when is_binary(sentence) -> KindHost.flash(:error, sentence)
      _refused -> KindHost.flash(:error, gettext("It could not be added. Try again."))
    end
  end

  # The same ops the step's own chips make, so a tool given here and one picked there are alike.
  defp ops(:tools, %{name: name} = entry, step) do
    ask = held_by(step, "ask_before")
    ask = if Shelf.asks_first?(entry), do: ask ++ [name], else: ask
    picked = %{"tools" => held_by(step, "tools") ++ [name], "ask" => ask}
    ToolsSetup.ops(step.id, %{"tools" => picked}, %{})
  end

  defp ops(:skills, %{name: name}, step) do
    picked = %{"skills" => held_by(step, "skills") ++ [name]}
    SkillsSetup.ops(step.id, %{"skills" => picked}, %{})
  end

  defp held_by(%{data: data}, key) do
    settings = Shapes.to_data((data || %{})["settings"] || %{})
    List.wrap(settings[key])
  end

  defp given?(nil, _kind, _name), do: false
  defp given?(step, kind, name), do: name in held_by(step, Atom.to_string(kind))

  @doc """
  Why nothing of `kind` can be given now, or nil: `assigns` hold the chosen `step` and `editable?`.
  """
  @spec refusal(:tools | :skills, map()) :: String.t() | nil
  def refusal(_kind, %{editable?: false}),
    do: gettext("This page only shows the workflow now, so nothing can be given to a step.")

  def refusal(:skills, %{step: nil}),
    do: gettext("Select an AI step or a Coding agent first, then give it skills.")

  def refusal(:tools, %{step: nil}),
    do: gettext("Select an AI step first, then give it tools or skills.")

  def refusal(kind, %{step: step}) do
    takes = takes(step.type)
    key = Atom.to_string(kind)

    cond do
      "skills" not in takes and kind == :skills ->
        gettext(
          "Select an AI step or a Coding agent first. Plain automation steps take no skills."
        )

      "skills" not in takes ->
        gettext("Select an AI step first. Plain automation steps take no tools or skills.")

      key not in takes and not asks_a_model?(step.type) ->
        gettext(
          "\"{$step}\" works with its coding agent's own tools and takes skills alone. Select a step that lets a model use tools.",
          step: step.label
        )

      key not in takes ->
        gettext(
          "\"{$step}\" asks a model once and calls no tools. Select a step that lets a model use tools.",
          step: step.label
        )

      length(held_by(step, key)) >= Picks.most(kind) ->
        gettext("\"{$step}\" has {$most}, the most a step takes. Remove one to add another.",
          step: step.label,
          most: Picks.most(kind)
        )

      true ->
        nil
    end
  end

  # A coding agent's step takes skills too, and is no AI step.
  defp asks_a_model?(type) do
    with {:ok, module} <- Plugins.fetch(:step_types, type), do: Plugins.values(module).kind == :ai
  end

  # Which of tools and skills the settings of a step of `type` hold.
  defp takes(type) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         settings when is_atom(settings) and not is_nil(settings) <-
           Plugins.values(module).settings do
      held = struct(settings)
      for key <- ~w(tools skills)a, Map.has_key?(held, key), do: Atom.to_string(key)
    else
      _no_settings -> []
    end
  end

  @impl Phoenix.LiveComponent
  def render(assigns) do
    shelf = if is_list(assigns.shelf), do: assigns.shelf, else: []
    found = Shelf.found(shelf, assigns.q)
    pages = max(div(length(found) + @page - 1, @page), 1)
    page = min(assigns.page, pages)

    assigns =
      assign(assigns,
        refused: refusal(assigns.kind, assigns),
        groups:
          found
          |> Enum.drop((page - 1) * @page)
          |> Enum.take(@page)
          |> Enum.chunk_by(& &1.group),
        found?: found != [],
        read?: is_list(assigns.shelf),
        pages: pages,
        shown_page: page
      )

    ~H"""
    <div id={@id} class="flex flex-col" data-testid={"ai-library-#{@kind}"}>
      <p
        role="status"
        data-testid="ai-library-hint"
        data-refused={to_string(@refused != nil)}
        class="mx-3.5 mb-0 mt-3 break-words rounded-[11px] border border-dashed border-(--pb-focus-line-5) bg-(--pb-focus-soft) px-[11px] py-[9px] text-[11.5px] font-semibold text-(--pb-focus)"
      >
        {@refused || gettext("Press one to give it to \"{$step}\".", step: @step.label)}
      </p>
      <%!-- The builder's own box is on the page too while the tabs change, so this one has its own id. --%>
      <Helpers.dynamic_component
        module={Pieces}
        function={:library_search}
        id={@id <> "-search"}
        query={@q}
        target={@search_target}
      />
      <div class="flex flex-col gap-3 px-3.5 py-3">
        <div :if={@shelf == :reading} data-testid="ai-library-loading" aria-busy="true">
          <span
            :for={_row <- 1..4}
            class="mb-[7px] block h-11 animate-pulse rounded-[11px] bg-(--pb-subtle)"
          ></span>
        </div>
        <p
          :if={@shelf == :failed}
          role="alert"
          class="m-0 text-[12px] font-semibold text-(--pb-danger)"
          data-testid="ai-library-failed"
        >
          {gettext("The list could not be read.")}
          <button
            type="button"
            phx-click="again"
            phx-target={@myself}
            class="border-0 bg-transparent p-0 font-bold text-(--pb-focus) underline"
          >
            {gettext("Try again")}
          </button>
        </p>
        <p
          :if={@read? and not @found?}
          class="m-0 rounded-[11px] border border-(--pb-border) bg-(--pb-float) px-3 py-3.5 text-center text-[12px] font-semibold text-(--pb-text-hint)"
          data-testid="ai-library-empty"
        >
          {empty_words(@kind, @q)}
          <button
            :if={@q != ""}
            type="button"
            phx-click="filter"
            phx-value-search=""
            phx-target={@search_target}
            class="border-0 bg-transparent p-0 font-bold text-(--pb-focus)"
            data-testid="ai-library-clear"
          >
            {gettext("Clear the search")}
          </button>
        </p>
        <section :for={[%{group: group} | _rest] = entries <- @groups} data-testid="ai-library-group">
          <Pieces.library_section title={group_words(group)} />
          <div class="grid gap-[7px]">
            <.entry
              :for={entry <- entries}
              id={@id <> "-" <> Base.url_encode64(entry.name, padding: false)}
              kind={@kind}
              entry={entry}
              given?={given?(@step, @kind, entry.name)}
              off?={@refused != nil or Shelf.shut?(entry)}
              target={@myself}
            />
          </div>
        </section>
        <div
          :if={@pages > 1}
          class="flex items-center justify-between gap-2 text-[11px] font-semibold text-(--pb-text-3)"
        >
          <Picks.turn
            to={@shown_page - 1}
            off={@shown_page <= 1}
            myself={@myself}
            testid="ai-library-back"
          >
            {gettext("Back")}
          </Picks.turn>
          <span data-testid="ai-library-page">
            {gettext("Page {$page} of {$pages}", page: @shown_page, pages: @pages)}
          </span>
          <Picks.turn
            to={@shown_page + 1}
            off={@shown_page >= @pages}
            myself={@myself}
            testid="ai-library-next"
          >
            {gettext("Next")}
          </Picks.turn>
        </div>
      </div>
    </div>
    """
  end

  attr(:id, :string, required: true)
  attr(:kind, :atom, required: true)
  attr(:entry, :map, required: true)
  attr(:given?, :boolean, required: true)
  attr(:off?, :boolean, required: true)
  attr(:target, :any, required: true)

  # An entry nothing can be done with now stays a button: a press says why.
  defp entry(assigns) do
    {tile, ink} = colours(assigns.entry.group)
    icon = if assigns.kind == :tools, do: "plug", else: "book"
    assigns = assign(assigns, tile: tile, ink: ink, icon: Icons.path(icon))

    ~H"""
    <button
      id={@id}
      type="button"
      phx-click="give"
      phx-value-name={@entry.name}
      phx-target={@target}
      aria-disabled={to_string(@off? or @given?)}
      title={@entry.sub}
      data-testid="ai-library-entry"
      data-name={@entry.name}
      data-given={to_string(@given?)}
      class={[
        "flex min-h-[44px] w-full min-w-0 items-center gap-2 rounded-[11px] border border-(--pb-border) bg-(--pb-float) px-2 py-1.5 text-left text-[11.5px] font-semibold text-(--pb-text-code)",
        ((@off? or @given?) && "cursor-default") || "cursor-pointer hover:border-(--pb-border-hover)",
        @off? && not @given? && "opacity-60"
      ]}
    >
      <span
        class="grid size-[26px] flex-none place-items-center rounded-[8px]"
        style={"background:#{@tile};color:#{@ink}"}
      >
        <svg
          width="14"
          height="14"
          viewBox="0 0 24 24"
          aria-hidden="true"
          fill="none"
          stroke="currentColor"
          stroke-width="1.7"
          stroke-linecap="round"
          stroke-linejoin="round"
        >
          <path d={@icon} />
        </svg>
      </span>
      <span class="min-w-0 flex-1">
        <span class="block break-words">{@entry.name}</span>
        <span
          :if={Shelf.shut?(@entry)}
          class="block text-[11px] text-(--pb-warning-6)"
          data-testid="ai-library-held"
        >
          {Picks.held_words(@entry.held)}
        </span>
      </span>
      <span
        :if={@given?}
        class="flex-none whitespace-nowrap rounded-full bg-(--pb-success-soft-4) px-2 py-0.5 text-[10.5px] font-bold text-(--pb-success)"
        data-testid="ai-library-given"
      >
        {gettext("In this step")}
      </span>
    </button>
    """
  end

  defp colours(:cms), do: {"var(--pb-warning-soft-6)", "var(--pb-warning-6)"}
  defp colours(:outside), do: {"var(--pb-focus-cool-soft)", "var(--pb-focus-cool)"}
  defp colours(:package), do: {"var(--pb-focus-soft-2)", "var(--pb-focus)"}
  defp colours(_web_or_site), do: {"var(--pb-success-soft-4)", "var(--pb-success)"}

  defp group_words(:cms), do: gettext("CMS tools")
  defp group_words(:web), do: gettext("Knowledge and web")
  defp group_words(:outside), do: gettext("Plugins and MCP servers")
  defp group_words(:site), do: gettext("Skills of this site")
  defp group_words(:every), do: gettext("Skills of every site")
  defp group_words(:package), do: gettext("From packages")

  defp empty_words(:tools, ""), do: gettext("This site offers no tool you may use.")
  defp empty_words(:skills, ""), do: gettext("This site has no live skill yet.")
  defp empty_words(_kind, _text), do: gettext("Nothing in the library matches.")
end
