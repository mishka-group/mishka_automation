# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Picks do
  @moduledoc """
  The tools or the skills of a step, a mishka_gervaz field type (`:tools` of
  `MishkaAutomation.AI.Builder.ToolsSetup`, `:skills` of `MishkaAutomation.AI.Builder.SkillsSetup`)
  drawn as the board Editor draws them: a card for each one picked, and "+ Add a tool" or "+ Add a
  skill", which opens a list to search, ten a page.

  Its field type draws a live component of the same module, which reads the shelf once
  (`MishkaAutomation.Builder.Shelf.read/4`, not waited for: the cards show their names at once);
  a search, a page and a press read nothing. A press puts the new value into the form
  (`MishkaGervaz.Form.Web.Live.put_values/2`), which saves it.

  A tool's card says whether it runs alone, asks a person first or is never called. The answer is
  the step's own, until a rule of the site decides for every agent (`held`): then the rule's answer
  is lit and the others cannot be picked. **Never** takes the tool off the step: a tool that is not
  on it is never offered to the model. One the site no longer offers says so and can be removed, and
  one the workflow's owner may not use says that a run acting as them goes on without it.

  A Coding agent step (`MishkaAutomation.Coding.Step.SessionSetup`) and "New task"
  (`MishkaAutomation.Coding.Tasks.TaskForm`) pick skills with it too. They say `extra %{reader: :agent}` in the
  field's `ui`, and the words then speak of an agent that gets the skills with its task. The form's own site and
  project count (`MishkaAutomationWeb.FormState.site_id/1`): when one changes, the shelf is read again.

  ## Test ids

  `ai-pick-card` (`data-name`), `ai-pick-drop`, `ai-pick-way` (`data-way`, `aria-checked`),
  `ai-pick-held`, `ai-pick-kept`, `ai-pick-off`, `ai-pick-owner`, `ai-pick-tokens`, `ai-pick-gone`, `ai-pick-add`, `ai-pick-panel`, `ai-pick-search`, `ai-pick-row`
  (`data-name`, `aria-checked`), `ai-pick-back`, `ai-pick-next`, `ai-pick-page`, `ai-pick-empty`,
  `ai-pick-none`, `ai-pick-loading`, `ai-pick-failed`.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  alias MishkaAutomation.Builder.Shelf
  alias MishkaAutomationWeb.FormState
  alias MishkaCmsBuilderWeb.Live.Shell
  alias MishkaCmsCore.Localized
  alias MishkaGervaz.Form.Web.Live
  alias MishkaGervaz.Messages

  @page 10
  @most %{tools: 40, skills: 20}

  ## The field type

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def render(%{state: state} = assigns, %{name: kind} = field) do
    defaults = state.defaults || %{}

    assigns =
      assign(assigns,
        kind: kind,
        value: value(assigns[:value], defaults[kind]),
        reader: reader(field),
        site_id: FormState.site_id(state),
        viewer: defaults[:actor] || Map.get(state, :current_user),
        level: defaults[:level],
        about: about(state, defaults),
        editor?: editor?(defaults),
        open?: defaults[:adding?] == true,
        form_id: assigns.static.id
      )

    ~H"""
    <div data-role="automation-own-label">
      <.colours editor?={@editor?}>
        <.live_component
          module={__MODULE__}
          id={"#{@form_id}-#{@kind}"}
          kind={@kind}
          form_id={@form_id}
          value={@value}
          site_id={@site_id}
          viewer={@viewer}
          level={@level}
          about={@about}
          reader={@reader}
          start_open?={@open?}
          disabled={@disabled}
        />
      </.colours>
    </div>
    """
  end

  # The editor's page holds the `--pb-*` colours; a form of another page brings them along.
  defp colours(%{editor?: true} = assigns), do: ~H"{render_slot(@inner_block)}"

  defp colours(assigns),
    do: ~H"<Shell.theme dark={:filter}>{render_slot(@inner_block)}</Shell.theme>"

  # The editor's own forms say who opened them.
  defp editor?(defaults), do: is_map_key(defaults, :actor)

  defp reader(%{ui: %{extra: %{reader: :agent}}}), do: :agent
  defp reader(_field), do: :model

  # What `Shelf.read/4` asks: the workflow of a step, or the project of a task that has none.
  defp about(state, defaults) do
    if editor?(defaults),
      do: [workflow_id: defaults[:workflow_id]],
      else: [project_id: project(FormState.value(state, :project_id, nil))]
  end

  defp project(none) when none in [nil, ""], do: nil
  defp project(id), do: id

  @doc "The most tools or skills a step takes."
  @spec most(:tools | :skills) :: pos_integer()
  def most(kind), do: Map.fetch!(@most, kind)

  defp value(%{} = value, _default), do: value
  defp value(_none, default), do: default || %{}

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def parse_params(value, _config), do: value

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def default_ui, do: %{type: :ai_picks}

  ## The live component

  @impl Phoenix.LiveComponent
  def mount(socket),
    do: {:ok, assign(socket, q: "", page: 1, shelf: :loading, open?: nil, read_for: nil)}

  @impl Phoenix.LiveComponent
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.drop(assigns, [:start_open?]))
      |> update(:open?, &if(is_nil(&1), do: assigns.start_open?, else: &1))
      |> moved({assigns.site_id, assigns.about})
      |> read()

    {:ok, new_socket}
  end

  defp moved(%{assigns: %{read_for: same}} = socket, same), do: socket
  defp moved(socket, to), do: assign(socket, read_for: to, shelf: :loading, page: 1)

  defp read(%{assigns: %{shelf: :loading, site_id: site_id} = assigns} = socket)
       when is_binary(site_id) do
    %{kind: kind, viewer: viewer, about: about} = assigns

    socket
    |> assign(:shelf, :reading)
    |> Messages.start_async(:shelf, fn ->
      Shelf.read(kind, site_id, viewer, about)
    end)
  end

  defp read(%{assigns: %{shelf: :loading}} = socket), do: assign(socket, :shelf, [])
  defp read(socket), do: socket

  @doc "What a read of a shelf answered, kept: the shelf, or that it failed."
  @spec shelved(Phoenix.LiveView.Socket.t(), {:ok, list()} | {:exit, term()}) ::
          Phoenix.LiveView.Socket.t()
  def shelved(socket, {:ok, shelf}), do: assign(socket, :shelf, shelf)
  def shelved(socket, {:exit, _reason}), do: assign(socket, :shelf, :failed)

  @doc "The shelf turned to the page `to`, as the browser sends it."
  @spec turned(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def turned(socket, to) do
    case Integer.parse(to) do
      {page, ""} when page > 0 -> assign(socket, :page, page)
      _made_up -> socket
    end
  end

  @impl Phoenix.LiveComponent
  def handle_async(:shelf, result, socket), do: {:noreply, shelved(socket, result)}

  @impl Phoenix.LiveComponent
  def handle_event("again", _params, socket),
    do: {:noreply, socket |> assign(:shelf, :loading) |> read()}

  def handle_event("open", _params, socket),
    do: {:noreply, assign(socket, open?: not socket.assigns.open?, q: "", page: 1)}

  def handle_event("search", %{"picks_q" => text}, socket),
    do: {:noreply, assign(socket, q: String.slice(text, 0, 100), page: 1)}

  def handle_event("page", %{"to" => to}, socket), do: {:noreply, turned(socket, to)}

  def handle_event(_change, _params, %{assigns: %{disabled: true}} = socket),
    do: {:noreply, socket}

  def handle_event("toggle", %{"name" => name}, socket) do
    case name in picked(socket.assigns) do
      true -> {:noreply, drop(socket, name)}
      false -> {:noreply, add(socket, name)}
    end
  end

  def handle_event("drop", %{"name" => name}, socket), do: {:noreply, drop(socket, name)}

  def handle_event("way", %{"name" => name, "way" => "never"}, socket),
    do: {:noreply, drop(socket, name)}

  def handle_event("way", %{"name" => name, "way" => way}, socket) when way in ["alone", "ask"] do
    %{value: value} = socket.assigns
    ask = List.delete(value["ask"] || [], name)
    ask = if way == "ask", do: ask ++ [name], else: ask

    case name in picked(socket.assigns) do
      true -> {:noreply, put(socket, Map.put(value, "ask", ask))}
      false -> {:noreply, socket}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # Only what the shelf offers may be added, up to the most a step takes.
  defp add(%{assigns: %{kind: kind, value: value, shelf: shelf}} = socket, name) do
    picked = picked(socket.assigns)
    entry = entry(shelf, name)

    case entry && not Shelf.shut?(entry) && length(picked) < @most[kind] do
      true ->
        value
        |> Map.put(to_string(kind), picked ++ [name])
        |> asking(kind, entry)
        |> then(&put(socket, &1))

      _not_offered_or_full ->
        socket
    end
  end

  defp asking(value, :tools, %{name: name} = entry) do
    case Shelf.asks_first?(entry) do
      true -> Map.update(value, "ask", [name], &Enum.uniq(&1 ++ [name]))
      false -> value
    end
  end

  defp asking(value, _skills, _entry), do: value

  defp drop(%{assigns: %{kind: kind, value: value}} = socket, name) do
    value
    |> Map.put(to_string(kind), List.delete(picked(socket.assigns), name))
    |> Map.update("ask", [], &List.delete(&1, name))
    |> then(&put(socket, &1))
  end

  defp put(%{assigns: %{kind: kind, form_id: form_id}} = socket, value) do
    Live.put_values(form_id, %{kind => value})
    assign(socket, :value, value)
  end

  defp picked(%{kind: kind, value: value}), do: List.wrap(value[to_string(kind)])

  defp entry(shelf, name) when is_list(shelf), do: Enum.find(shelf, &(&1.name == name))
  defp entry(_not_read, _name), do: nil

  @impl Phoenix.LiveComponent
  def render(assigns) do
    picked = picked(assigns)
    shelf = if is_list(assigns.shelf), do: assigns.shelf, else: []
    found = Shelf.found(shelf, assigns.q)
    pages = max(div(length(found) + @page - 1, @page), 1)
    page = min(assigns.page, pages)

    assigns =
      assign(assigns,
        picked: picked,
        cards: Enum.map(picked, &{&1, entry(shelf, &1)}),
        shown: found |> Enum.drop((page - 1) * @page) |> Enum.take(@page),
        pages: pages,
        shown_page: page,
        read?: is_list(assigns.shelf),
        full?: length(picked) >= @most[assigns.kind],
        most: @most[assigns.kind]
      )

    ~H"""
    <div id={@id} class="flex flex-col gap-2" data-testid={"ai-picks-#{@kind}"}>
      <div class="flex items-start justify-between gap-2.5">
        <p class="m-0 text-[12px] font-medium text-(--pb-text-hint)">{hint(@kind, @reader)}</p>
        <button
          :if={not @disabled}
          type="button"
          phx-click="open"
          phx-target={@myself}
          aria-expanded={to_string(@open?)}
          aria-controls={@id <> "-panel"}
          class="h-[30px] flex-none whitespace-nowrap rounded-[9px] border-0 bg-(--pb-focus) px-[11px] text-[11.5px] font-bold text-(--pb-on-signal)"
          data-testid="ai-pick-add"
        >
          {add_words(@kind, @open?)}
        </button>
      </div>

      <div
        :if={@open? and not @disabled}
        id={@id <> "-panel"}
        class="overflow-hidden rounded-[11px] border border-dashed border-(--pb-focus-line-5) bg-(--pb-focus-soft)"
        data-testid="ai-pick-panel"
      >
        <p class="m-0 px-[11px] py-[9px] text-[11.5px] font-semibold text-(--pb-focus)">
          {pick_words(@kind, @reader)}
        </p>
        <div class="border-t border-(--pb-divider) bg-(--pb-float) p-2">
          <label class="sr-only" for={@id <> "-q"}>{search_words(@kind)}</label>
          <input
            type="search"
            id={@id <> "-q"}
            name="picks_q"
            value={@q}
            autocomplete="off"
            placeholder={search_words(@kind)}
            phx-change="search"
            phx-target={@myself}
            phx-debounce="200"
            class="box-border h-9 w-full rounded-[9px] border border-(--pb-border) bg-(--pb-float) px-3 text-[12px] font-medium text-(--pb-ink) outline-none focus:border-(--pb-focus)"
            data-testid="ai-pick-search"
          />
        </div>
        <div :if={@shelf == :reading} class="bg-(--pb-float) p-3" data-testid="ai-pick-loading">
          <span
            :for={_row <- 1..3}
            class="mb-2 block h-8 animate-pulse rounded-[8px] bg-(--pb-subtle)"
          ></span>
        </div>
        <p
          :if={@shelf == :failed}
          role="alert"
          class="m-0 bg-(--pb-float) p-3 text-[12px] font-semibold text-(--pb-danger)"
          data-testid="ai-pick-failed"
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
          :if={@read? and @shown == []}
          class="m-0 bg-(--pb-float) px-3 py-4 text-center text-[12px] font-medium text-(--pb-text-hint)"
          data-testid="ai-pick-empty"
        >
          {empty_words(@kind, @q)}
        </p>
        <div role="group" aria-label={search_words(@kind)} class="bg-(--pb-float)">
          <button
            :for={entry <- @shown}
            :key={entry.name}
            id={row_id(@id, entry.name)}
            type="button"
            role="checkbox"
            aria-checked={to_string(entry.name in @picked)}
            disabled={
              (@full? and entry.name not in @picked) or
                (Shelf.shut?(entry) and entry.name not in @picked)
            }
            phx-click="toggle"
            phx-value-name={entry.name}
            phx-target={@myself}
            title={entry.sub}
            class="flex w-full min-w-0 cursor-pointer items-start gap-2 border-0 border-t border-(--pb-divider) bg-transparent px-[11px] py-2 text-left enabled:hover:bg-(--pb-subtle) disabled:cursor-not-allowed disabled:opacity-55"
            data-testid="ai-pick-row"
            data-name={entry.name}
          >
            <span
              aria-hidden="true"
              class={[
                "mt-0.5 grid size-4 flex-none place-items-center rounded-[5px] border text-[10px] font-bold",
                (entry.name in @picked && "border-(--pb-focus) bg-(--pb-focus) text-(--pb-on-signal)") ||
                  "border-(--pb-border-hover) bg-(--pb-float)"
              ]}
            >
              {(entry.name in @picked && "✓") || ""}
            </span>
            <span class="min-w-0 flex-1">
              <span class="block break-words font-mono text-[11.5px] font-semibold text-(--pb-ink)">
                {entry.name}
              </span>
              <span
                :if={entry.sub}
                class="line-clamp-2 text-[11px] font-medium text-(--pb-text-hint)"
              >
                {entry.sub}
              </span>
              <.size :if={entry.tokens} entry={entry} reader={@reader} />
              <span
                :if={Shelf.shut?(entry)}
                class="block text-[11px] font-semibold text-(--pb-warning-6)"
              >
                {held_words(entry.held)}
              </span>
            </span>
            <.risk :if={entry.risk} entry={entry} />
            <span
              :if={is_nil(entry.risk) and entry.source}
              class="flex-none text-[10.5px] font-semibold text-(--pb-text-hint)"
            >
              {entry.source}
            </span>
          </button>
        </div>
        <div
          :if={@pages > 1}
          class="flex items-center justify-between gap-2 border-t border-(--pb-divider) bg-(--pb-float) px-[11px] py-2 text-[11px] font-semibold text-(--pb-text-3)"
        >
          <.turn to={@shown_page - 1} off={@shown_page <= 1} myself={@myself} testid="ai-pick-back">
            {gettext("Back")}
          </.turn>
          <span data-testid="ai-pick-page">
            {gettext("Page {$page} of {$pages}", page: @shown_page, pages: @pages)}
          </span>
          <.turn
            to={@shown_page + 1}
            off={@shown_page >= @pages}
            myself={@myself}
            testid="ai-pick-next"
          >
            {gettext("Next")}
          </.turn>
        </div>
        <p
          :if={@full?}
          class="m-0 border-t border-(--pb-divider) bg-(--pb-float) px-[11px] py-2 text-[11px] font-semibold text-(--pb-warning-6)"
          data-testid="ai-pick-full"
        >
          {gettext("At most {$most}. Remove one to add another.", most: @most)}
        </p>
      </div>

      <p
        :if={@picked == []}
        class="m-0 rounded-[11px] border border-(--pb-border) bg-(--pb-float) px-3 py-3 text-center text-[12px] font-medium text-(--pb-text-hint)"
        data-testid="ai-pick-none"
      >
        {none_words(@kind)}
      </p>

      <div
        :for={{name, entry} <- @cards}
        :key={name}
        id={row_id(@id <> "-card", name)}
        class="rounded-[12px] border border-(--pb-border) bg-(--pb-float) px-[11px] py-2.5"
        data-testid="ai-pick-card"
        data-name={name}
      >
        <div class="flex items-center gap-2.5">
          <div class="min-w-0 flex-1">
            <div class="break-words font-mono text-[11.5px] font-semibold text-(--pb-ink)">
              {name}
            </div>
            <div
              :if={entry && entry.sub}
              class="line-clamp-2 text-[11px] font-medium text-(--pb-text-hint)"
            >
              {entry.sub}
            </div>
            <.size :if={entry && entry.tokens} entry={entry} reader={@reader} />
            <div
              :if={@read? and is_nil(entry)}
              class="text-[11px] font-semibold text-(--pb-danger)"
              data-testid="ai-pick-gone"
            >
              {gone_words(@kind, @reader)}
            </div>
          </div>
          <.risk :if={entry && entry.risk} entry={entry} />
          <button
            :if={not @disabled}
            type="button"
            phx-click="drop"
            phx-value-name={name}
            phx-target={@myself}
            aria-label={drop_words(@kind)}
            title={drop_words(@kind)}
            class="grid size-6 flex-none place-items-center rounded-[7px] border border-(--pb-border) bg-(--pb-float) p-0 text-(--pb-text-hint) hover:bg-(--pb-subtle)"
            data-testid="ai-pick-drop"
          >
            <svg
              width="11"
              height="11"
              viewBox="0 0 24 24"
              aria-hidden="true"
              fill="none"
              stroke="currentColor"
              stroke-width="2.4"
              stroke-linecap="round"
            >
              <path d="M6 6l12 12M18 6L6 18" />
            </svg>
          </button>
        </div>
        <.ways
          :if={@kind == :tools}
          name={name}
          held={entry && entry.held}
          asks?={name in List.wrap(@value["ask"])}
          disabled={@disabled}
          myself={@myself}
        />
        <p
          :if={entry && entry.held == :kept}
          class="m-0 mt-1.5 text-[11px] font-semibold text-(--pb-warning-6)"
          data-testid="ai-pick-kept"
        >
          {held_words(:kept)}
        </p>
        <p
          :if={entry && entry.held == :off}
          class="m-0 mt-1.5 text-[11px] font-semibold text-(--pb-warning-6)"
          data-testid="ai-pick-off"
        >
          {off_words(@reader)}
        </p>
        <p
          :if={entry && not entry.owner?}
          class="m-0 mt-1.5 text-[11px] font-semibold text-(--pb-warning-6)"
          data-testid="ai-pick-owner"
        >
          {gettext(
            "The workflow's owner may not use it. A run that acts as the owner goes on without it; a run another person starts has that person's rights."
          )}
        </p>
      </div>

      <p
        :if={@kind == :tools}
        class="m-0 rounded-[11px] border border-(--pb-warning-line) bg-(--pb-warning-soft-5) px-3 py-2.5 text-[12px] font-medium text-(--pb-warning-6)"
        data-testid="ai-pick-level"
      >
        {level_words(@level)}
      </p>
    </div>
    """
  end

  attr(:entry, :map, required: true)
  attr(:reader, :atom, required: true)

  # What a skill adds to each call or to a task, and what it may add when its files are asked for.
  defp size(%{reader: :agent} = assigns) do
    ~H"""
    <span class="block text-[11px] font-semibold text-(--pb-text-3)" data-testid="ai-pick-tokens">
      {gettext("+ {$n} tokens with the task", n: Localized.number(@entry.tokens))}
      <span :if={@entry.more > 0} class="font-medium text-(--pb-text-hint)">
        {gettext("up to {$n} more when the agent reads its files", n: Localized.number(@entry.more))}
      </span>
    </span>
    """
  end

  defp size(assigns) do
    ~H"""
    <span class="block text-[11px] font-semibold text-(--pb-text-3)" data-testid="ai-pick-tokens">
      {gettext("+ {$n} tokens in every call", n: Localized.number(@entry.tokens))}
      <span :if={@entry.more > 0} class="font-medium text-(--pb-text-hint)">
        {gettext("up to {$n} more when the model asks for its files",
          n: Localized.number(@entry.more)
        )}
      </span>
    </span>
    """
  end

  attr(:entry, :map, required: true)

  defp risk(assigns) do
    ~H"""
    <span class={[
      "flex-none whitespace-nowrap rounded-full px-[9px] py-[3px] text-[10.5px] font-bold",
      @entry.risk |> MishkaAutomationWeb.Library.Page.risk_pill() |> elem(1)
    ]}>
      {Shelf.risk(@entry)}
    </span>
    """
  end

  attr(:to, :integer, required: true)
  attr(:off, :boolean, required: true)
  attr(:myself, :any, required: true)
  attr(:testid, :string, required: true)
  slot(:inner_block, required: true)

  @doc "A button that turns to another page of a list (`page`, `%{\"to\" => page}`)."
  def turn(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="page"
      phx-value-to={@to}
      phx-target={@myself}
      disabled={@off}
      class="h-7 rounded-[8px] border border-(--pb-border) bg-(--pb-float) px-2.5 text-[11px] font-bold text-(--pb-text-2) disabled:cursor-default disabled:opacity-50"
      data-testid={@testid}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  attr(:name, :string, required: true)
  attr(:held, :atom, default: nil)
  attr(:asks?, :boolean, required: true)
  attr(:disabled, :boolean, required: true)
  attr(:myself, :any, required: true)

  defp ways(assigns) do
    assigns =
      assign(assigns,
        lit: lit(assigns.held, assigns.asks?),
        ways: [
          {"alone", gettext("Runs alone")},
          {"ask", gettext("Asks first")},
          {"never", gettext("Never")}
        ]
      )

    ~H"""
    <div
      role="radiogroup"
      aria-label={gettext("What {$tool} may do", tool: @name)}
      class="mt-[9px] flex gap-[3px] rounded-[10px] border border-(--pb-border) bg-(--pb-subtle) p-[3px]"
    >
      <button
        :for={{way, label} <- @ways}
        type="button"
        role="radio"
        aria-checked={to_string(way == @lit)}
        disabled={@disabled or (not is_nil(@held) and way != "never")}
        phx-click="way"
        phx-value-name={@name}
        phx-value-way={way}
        phx-target={@myself}
        title={way == "never" && gettext("Takes it off the step, so its model never sees it")}
        class={[
          "h-[26px] min-w-0 flex-1 rounded-[7px] border-0 text-[11px] font-bold disabled:cursor-not-allowed",
          (way == @lit && "bg-(--pb-float) text-(--pb-ink) shadow-sm") ||
            "bg-transparent text-(--pb-text-hint)"
        ]}
        data-testid="ai-pick-way"
        data-way={way}
      >
        {label}
      </button>
    </div>
    <p
      :if={@held}
      class="m-0 mt-1.5 text-[11px] font-semibold text-(--pb-warning-6)"
      data-testid="ai-pick-held"
    >
      {held_words(@held)}
    </p>
    """
  end

  defp lit(held, _asks?) when held in [:never, :person, :blocked], do: "never"
  defp lit(:ask, _asks?), do: "ask"
  defp lit(_open, true), do: "ask"
  defp lit(_open, false), do: "alone"

  defp row_id(id, name), do: id <> "-" <> Base.url_encode64(name, padding: false)

  ## Its words

  defp hint(:skills, :agent),
    do:
      gettext(
        "The rules of this site its agent follows, whichever agent takes the task. Each SKILL.md goes with the task. The agent reads the other files when the instructions point to them."
      )

  defp hint(:tools, _reader),
    do:
      gettext(
        "What this step may call, and whether it asks a person first. A call runs with the permissions of the person who started the run, or of the workflow's owner when nobody did."
      )

  defp hint(:skills, _model),
    do:
      gettext(
        "Reusable instructions. A skill's SKILL.md goes with every call of this step and costs its tokens each time. Its other files are sent only when the model asks for one."
      )

  defp add_words(_kind, true), do: gettext("Close the list")
  defp add_words(:tools, false), do: gettext("+ Add a tool")
  defp add_words(:skills, false), do: gettext("+ Add a skill")

  defp pick_words(:skills, :agent),
    do: gettext("Pick a skill in the list. The agent then gets its instructions with the task.")

  defp pick_words(:tools, _reader),
    do:
      gettext(
        "Pick a tool in the list. It is added below, and then you choose what it may do alone."
      )

  defp pick_words(:skills, _model),
    do:
      gettext("Pick a skill in the list. Its instructions then go with every call of this step.")

  defp search_words(:tools), do: gettext("Search the tools by name or by what they do")
  defp search_words(:skills), do: gettext("Search the skills by name or by when they apply")

  defp empty_words(:tools, ""), do: gettext("This site offers no tool you may use.")
  defp empty_words(:skills, ""), do: gettext("This site has no live skill yet.")
  defp empty_words(_kind, text), do: gettext("Nothing matches \"{$text}\".", text: text)

  defp none_words(:tools), do: gettext("No tool yet: its model only writes.")
  defp none_words(:skills), do: gettext("No skill yet.")

  defp drop_words(:tools), do: gettext("Remove this tool from the step")
  defp drop_words(:skills), do: gettext("Remove this skill")

  defp gone_words(:skills, :agent),
    do: gettext("This site has no live skill of this name, so no agent gets the task.")

  defp gone_words(:tools, _reader),
    do: gettext("This site does not offer it now, so the model never sees it.")

  defp gone_words(:skills, _model),
    do: gettext("This site has no live skill of this name, so the step fails.")

  # What a run does with a skill on the step that was turned off since.
  defp off_words(:agent),
    do:
      gettext(
        "Turned off in the Library: the agent gets the task without these rules until somebody turns it on again."
      )

  defp off_words(_model),
    do:
      gettext(
        "Turned off in the Library: the step goes on without these rules until somebody turns it on again."
      )

  @doc "What a rule of the site decides for a tool whatever its step asks, or why a skill cannot be picked, in words."
  @spec held_words(:blocked | :never | :person | :ask | :kept | :off) :: String.t()
  def held_words(:blocked),
    do:
      gettext(
        "Blocked by a rule: this site never allows a workflow to use it, so the step's model never sees it."
      )

  def held_words(:kept),
    do: gettext("Kept for other workflows: \"Who may use it\" on its page says which.")

  def held_words(:off),
    do:
      gettext(
        "Turned off in the Library: no run gets its rules until somebody turns it on again."
      )

  def held_words(:never), do: gettext("A rule of this site keeps it from every agent.")
  def held_words(:person), do: gettext("A rule of this site keeps it for a person.")
  def held_words(:ask), do: gettext("A rule of this site asks a person at every call.")

  defp level_words(4),
    do: gettext("At level 4 a tool does what is set here. A rule of the site always holds.")

  defp level_words(3),
    do:
      gettext(
        "At level 3 an outside action, or one that cannot be taken back, asks first today, as at level 2."
      )

  defp level_words(1), do: gettext("At level 1 every tool asks first, whatever is set here.")

  defp level_words(level),
    do:
      gettext(
        "At level {$level} an outside action, or one that cannot be taken back, always asks first, whatever is set here.",
        level: level || 2
      )
end
