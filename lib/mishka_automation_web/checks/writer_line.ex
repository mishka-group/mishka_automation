# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.WriterLine do
  @moduledoc """
  The line of the lesson writer on Checks and learning (#423): which model writes lessons, what it spent this month and
  what it may spend (`MishkaAutomation.Learning.Writer.line/1`), or why none is written, with the way to change it for who
  opens the settings. It stands above the lessons and under what the checks cost.

  It is given the page's `context`. One read, off the first paint. A master on All sites reads a line a site, by name,
  five at a time, in two reads however many they are.

  ## Test ids

  `<id>` with each `checks-writer-line` (`data-state`), `checks-writer-set` and `checks-writer-more`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [unmark: 1]

  alias MishkaAutomation.Learning.Writer
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.States.SiteState

  @at_once 5

  @impl true
  def mount(socket),
    do: {:ok, assign(socket, lines: [], more?: false, of: :none, shown: @at_once)}

  @impl true
  def update(%{context: %{actor: actor, site_id: site_id}} = assigns, socket) do
    new_socket =
      assign(socket, id: assigns.id, may?: SidebarMenu.opens?(actor, "automation.settings"))

    case {connected?(new_socket), new_socket.assigns.of} do
      {true, of} when of != site_id -> {:ok, new_socket |> assign(:of, site_id) |> read()}
      _read_or_not_yet -> {:ok, new_socket}
    end
  end

  defp read(%{assigns: %{of: of, shown: shown}} = socket),
    do: MishkaGervaz.Messages.start_async(socket, :lines, fn -> {of, lines(of, shown)} end)

  defp lines(nil, shown) do
    sites = Localized.sort_by(SiteState.get_active_sites(), & &1.name)

    near = Enum.take(sites, shown)
    lines = near |> Enum.map(& &1.id) |> Writer.lines()
    %{lines: for(site <- near, do: {site.name, lines[site.id]}), more?: length(sites) > shown}
  end

  defp lines(site_id, _shown), do: %{lines: [{nil, Writer.line(site_id)}], more?: false}

  @impl true
  def handle_async(:lines, {:ok, {of, read}}, %{assigns: %{of: of}} = socket),
    do: {:noreply, assign(socket, read)}

  # Another site was picked while it was read, or it could not be: the page says everything else.
  def handle_async(:lines, _other, socket), do: {:noreply, socket}

  @impl true
  def handle_event("more", _params, socket),
    do: {:noreply, socket |> update(:shown, &(&1 + @at_once)) |> read()}

  @impl true
  def render(assigns) do
    ~H"""
    <div
      id={@id}
      class="mt-2.5 flex flex-col gap-1 text-[12px] font-medium leading-[1.55] text-[#6f6d68]"
      data-testid={@id}
    >
      <p
        :for={{site, line} <- @lines}
        class="m-0"
        data-testid="checks-writer-line"
        data-state={state(line)}
      >
        <b :if={site} class="font-bold text-[#3a382f]">{site}:</b>
        {says(line)}
        <.link
          :if={@may?}
          navigate={Routes.settings_path(if state(line) == :none, do: "models", else: "limits")}
          class="font-bold text-[#4f4bcc] no-underline hover:underline"
          data-testid="checks-writer-set"
        >
          {if state(line) == :none, do: gettext("Set a model"), else: gettext("Change its limit")}
        </.link>
      </p>
      <Components.action_button
        :if={@more?}
        class="self-start"
        phx-click="more"
        phx-target={@myself}
        data-testid="checks-writer-more"
      >
        {gettext("Show more sites")}
      </Components.action_button>
    </div>
    """
  end

  defp state(line) do
    cond do
      Writer.held(line) -> :held
      is_nil(line.model) -> :none
      true -> :writes
    end
  end

  defp says(line), do: says(state(line), line)

  defp says(:held, line), do: unmark(Writer.held(line))

  defp says(:none, _line),
    do:
      gettext(
        "No model writes lessons here: a check that was repaired twice is proposed in its own words."
      )

  defp says(:writes, line),
    do:
      gettext(
        "Lessons are written by {$model}. This month it spent {$spent} of the {$limit} it may.",
        model: line.model,
        spent: Words.cost(line.spent, 0),
        limit: Words.cost(line.limit, 0)
      )
end
