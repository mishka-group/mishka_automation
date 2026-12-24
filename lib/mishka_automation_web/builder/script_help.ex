# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.ScriptHelp do
  @moduledoc """
  The help under a Lua script's code, a group's Lua Done when expression and a Lua loop's
  expression in the Builder (#94):
  what the script may call (`MishkaAutomation.Script.Help`), searched as you type
  (`MishkaAutomation.Builder.ScriptHelpSearch`) and paged, `MishkaAutomation.Script.Help.per_page/0`
  a page. Pressing an entry shows its page; Back returns to the list where it was.

  It is closed at first and reads nothing: the list is read when the panel is first opened
  (`Phoenix.LiveView.JS` shows the panel and asks for it), and closing it is the browser's alone.
  Reading the help needs nothing more than the rail: a person without the script permission
  reads it too.

  Attributes: `id`, `place` (`:script`, `:expression` or `:loop`), `site_id`, `current_user`.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Script.Help
  alias MishkaAutomationWeb.Builder.Parts
  alias Phoenix.LiveView.JS

  @impl true
  def mount(socket),
    do: {:ok, assign(socket, entries: nil, query: "", page: 1, chosen: nil)}

  @impl true
  def update(%{query: query}, socket),
    do: {:ok, assign(socket, query: query, page: 1, chosen: nil)}

  def update(assigns, socket), do: {:ok, assign(socket, assigns)}

  @impl true
  def handle_event("open", _params, %{assigns: %{entries: nil}} = socket) do
    entries = Help.entries(socket.assigns.place, socket.assigns.site_id)
    {:noreply, assign(socket, :entries, entries)}
  end

  def handle_event("open", _params, socket), do: {:noreply, socket}

  def handle_event("show", %{"entry" => id}, socket) do
    chosen = Enum.find(socket.assigns.entries || [], &(&1.id == id))
    {:noreply, assign(socket, :chosen, chosen)}
  end

  def handle_event("back", _params, socket), do: {:noreply, assign(socket, :chosen, nil)}

  def handle_event("page", %{"to" => to}, socket) do
    page =
      case Integer.parse(to) do
        {page, ""} -> page
        _not_a_page -> socket.assigns.page
      end

    {:noreply, assign(socket, :page, page)}
  end

  @impl true
  def render(assigns) do
    listed =
      case assigns.entries do
        nil -> nil
        entries -> entries |> Help.search(assigns.query) |> Help.page(assigns.page)
      end

    assigns = assign(assigns, listed: listed, doc: assigns.chosen && Help.doc(assigns.chosen))

    ~H"""
    <div id={@id} data-testid="script-help" class="mt-3">
      <Parts.small
        id={"#{@id}-open"}
        click={
          JS.push("open", target: @myself)
          |> JS.show(to: "##{@id}-panel")
          |> JS.hide(to: "##{@id}-open")
        }
      >
        {open_words(@place)}
      </Parts.small>

      <div
        id={"#{@id}-panel"}
        data-testid="script-help-panel"
        class="hidden rounded-[12px] border border-(--pb-border) bg-(--pb-float) p-3"
      >
        <div class="mb-2 flex items-center justify-between gap-2">
          <p class="m-0 text-[12px] font-bold text-(--pb-ink)">{open_words(@place)}</p>
          <Parts.small
            id={"#{@id}-close"}
            click={JS.hide(to: "##{@id}-panel") |> JS.show(to: "##{@id}-open")}
          >
            {gettext("Close")}
          </Parts.small>
        </div>

        <Parts.form_ground :if={@listed}>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={"#{@id}-search"}
            resource={MishkaAutomation.Builder.ScriptHelpSearch}
            current_user={@current_user}
            submit={:external}
            defaults={%{notify: {__MODULE__, @id}}}
          />
        </Parts.form_ground>

        <div :if={@chosen} data-testid="script-help-doc" class="mt-2">
          <Parts.small id={"#{@id}-back"} click="back" target={@myself}>
            {gettext("Back to the list")}
          </Parts.small>
          <pre class="mt-2 max-h-80 overflow-auto whitespace-pre-wrap rounded-[8px] bg-(--pb-subtle) p-2.5 font-mono text-[11px] text-(--pb-text-2)">{@doc}</pre>
        </div>

        <div :if={@listed && is_nil(@chosen)} class="mt-2">
          <p
            :if={@listed.entries == []}
            data-testid="script-help-none"
            class="m-0 text-[11.5px] font-medium text-(--pb-text-hint)"
          >
            {gettext("Nothing in the help matches what you typed.")}
          </p>
          <ul class="m-0 flex list-none flex-col gap-1 p-0">
            <li :for={entry <- @listed.entries}>
              <button
                type="button"
                data-testid="script-help-entry"
                data-entry={entry.id}
                phx-click="show"
                phx-value-entry={entry.id}
                phx-target={@myself}
                class="w-full rounded-[8px] border border-(--pb-border) bg-(--pb-float) px-2.5 py-1.5 text-left hover:bg-(--pb-subtle)"
              >
                <span class="block font-mono text-[11.5px] font-bold text-(--pb-ink)">
                  {entry.name}
                  <span class="ml-1 font-sans text-[10.5px] font-semibold text-(--pb-text-hint)">
                    {kind_words(entry.kind)}
                  </span>
                </span>
                <span
                  :if={entry.summary}
                  class="block text-[11px] font-medium text-(--pb-text-3)"
                >
                  {entry.summary}
                </span>
              </button>
            </li>
          </ul>
          <div :if={@listed.pages > 1} class="mt-2 flex items-center gap-2">
            <Parts.small
              id={"#{@id}-previous"}
              click="page"
              target={@myself}
              disabled={@listed.page == 1}
              phx-value-to={@listed.page - 1}
            >
              {gettext("Previous")}
            </Parts.small>
            <span class="text-[11px] font-semibold text-(--pb-text-hint)">
              {gettext("Page {$page} of {$pages}", page: @listed.page, pages: @listed.pages)}
            </span>
            <Parts.small
              id={"#{@id}-next"}
              click="page"
              target={@myself}
              disabled={@listed.page == @listed.pages}
              phx-value-to={@listed.page + 1}
            >
              {gettext("Next")}
            </Parts.small>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp open_words(:script), do: gettext("What a script may call")

  defp open_words(place) when place in [:expression, :loop],
    do: gettext("What the expression reads")

  defp kind_words(:function), do: gettext("function")
  defp kind_words(:action), do: gettext("action")
  defp kind_words(:record), do: gettext("record type")
  defp kind_words(:value), do: gettext("count")
  defp kind_words(:data), do: gettext("data")
end
