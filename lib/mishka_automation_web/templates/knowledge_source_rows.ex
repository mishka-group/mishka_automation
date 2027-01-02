# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.KnowledgeSourceRows do
  @moduledoc """
  Capture's "Sources that capture by themselves" (#238, board Knowledge), the template of
  `MishkaAutomation.KnowledgeSource`'s `:knowledge_sources` table: one row a source, with its
  tile, its name, when it is read and what its last run kept ("Read every night at 03:00 · 3
  kept on the last run", "Off · read every hour"), and its switch. A press of the row sends the
  page `knowledge_source` with its `id` (the drawer); a press of the switch
  `knowledge_source_switch`. A source added slides in.

  ## Test ids

  `knowledge-sources`, `knowledge-source-row` (with `data-kind`, `data-on`, `data-state`),
  `knowledge-source-open`, `knowledge-source-switch`, `knowledge-sources-skeleton`,
  `knowledge-sources-empty`, `knowledge-sources-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Knowledge.SourceForm
  alias MishkaAutomation.SiteClock
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Helpers, as: WebHelpers
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @impl true
  def name, do: :knowledge_sources

  @impl true
  def label, do: gettext("Sources that capture by themselves")

  @impl true
  def icon, do: "hero-link"

  @impl true
  def description, do: gettext("The site's crawls, feeds and folders, one row each")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assign(assigns, :loading?, state.loading == :loading and state.loading_type != :more)

    ~H"""
    <div id={@static.id} data-testid="knowledge-sources">
      <div
        :if={@loading?}
        class="mk-late flex flex-col gap-[7px]"
        data-testid="knowledge-sources-skeleton"
      >
        <span :for={_ <- 1..2} class="mk-skel h-[48px] rounded-xl"></span>
      </div>
      <div :if={@failed?}>{render_error(assigns)}</div>
      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["flex flex-col gap-[7px]", @loading? && "mk-stale"]}
      >
        <.render_item
          :for={{id, record} <- @stream}
          id={id}
          record={record}
          static={@static}
          state={@state}
        />
      </div>
      <div
        :if={@empty? and !@failed? and !@loading?}
        class="rounded-xl border border-dashed border-[#dcdbf5] bg-white px-3 py-3 text-center text-xs font-semibold text-[#6f6d68]"
        data-testid="knowledge-sources-empty"
      >
        {gettext(
          "No source captures by itself yet. A site to crawl, a feed or a folder of files brings notes in on its own."
        )}
      </div>
      <div
        :if={@state.has_more?}
        class="mt-2 flex justify-center"
        data-testid="knowledge-sources-more"
      >
        <Helpers.load_more static={@static} state={@state} myself={@myself} />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    source = assigns.record

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(source))
      |> assign(:site, WebHelpers.row_site(source, assigns.state))
      |> assign(:icon, icon(source.kind))
      |> assign(:sub, sub(source))

    ~H"""
    <div
      id={@id}
      class={[
        "flex items-center gap-2.5 rounded-xl border border-[#e4e2f7] bg-white px-3 py-[9px]",
        @new? && "[animation:mk-new_2.4s_ease-out]"
      ]}
      data-testid="knowledge-source-row"
      data-kind={@record.kind}
      data-on={to_string(@record.on)}
      data-state={@record.state}
    >
      <button
        type="button"
        phx-click="knowledge_source"
        phx-value-id={@record.id}
        class="mk-row flex min-w-0 flex-auto cursor-pointer items-center gap-2.5 rounded-lg border-0 bg-transparent p-0 text-left"
        data-testid="knowledge-source-open"
      >
        <span class="flex size-7 flex-none items-center justify-center rounded-lg bg-[#eef1fb] text-[#3d55b8]">
          <Components.glyph name={@icon} size={14} />
        </span>
        <span class="min-w-0 flex-auto">
          <span class="block truncate text-[12.5px] font-bold text-[#17161a]">{@record.name}</span>
          <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">{@sub}</span>
          <span :if={@site} class="block truncate">
            <Components.site_label name={@site} testid="knowledge-source-site" />
          </span>
        </span>
      </button>
      <Frame.switch
        on={@record.on}
        label={gettext("Turn this source on or off")}
        phx-click="knowledge_source_switch"
        phx-value-id={@record.id}
        data-testid="knowledge-source-switch"
      />
    </div>
    """
  end

  @doc "The glyph of a source's kind: a globe for a crawl and a feed, a folder for a folder."
  @spec icon(String.t()) :: String.t()
  def icon("folder"), do: "folder"
  def icon(_kind), do: "globe"

  @doc """
  What a row says under the name: when it is read and what its last run did, or that it is off.
  """
  @spec sub(map()) :: String.t()
  def sub(%{on: false} = source),
    do: gettext("Off · {$when}", when: String.downcase(schedule(source)))

  def sub(%{state: :running} = source),
    do: gettext("{$when} · reading now", when: schedule(source))

  def sub(source), do: schedule(source) <> " · " <> last(source)

  defp schedule(%{kind: "folder"}), do: gettext("Files of the folder")
  defp schedule(%{every: every}), do: SourceForm.every_text(every)

  defp last(%{last_run_at: nil}), do: gettext("nothing kept yet")

  defp last(%{last_run: %{"tries" => _tries}, next_run_at: %DateTime{} = at} = source),
    do:
      gettext("could not be read, tries again at {$time}",
        time: SiteClock.text(at, "%H:%M", source)
      )

  defp last(%{last_run: %{"sentence" => sentence}}) when is_binary(sentence), do: sentence

  defp last(%{last_run: %{} = run}) do
    kept = Map.get(run, "kept", 0) + Map.get(run, "changed", 0)

    left_out = run |> Map.get("left_out", %{}) |> Map.values() |> Enum.sum()

    [
      kept_text(kept, Map.get(run, "waiting", 0)),
      left_out > 0 && gettext("{$count} left out", count: left_out)
    ]
    |> Enum.filter(& &1)
    |> Enum.join(", ")
  end

  defp last(_source), do: gettext("nothing kept yet")

  defp kept_text(0, 0), do: gettext("nothing new on the last run")

  defp kept_text(kept, 0),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 kept on the last run}}\n* {{{$count} kept on the last run}}",
        count: kept
      )

  defp kept_text(kept, waiting),
    do: gettext("{$kept} kept, {$waiting} wait for tomorrow", kept: kept, waiting: waiting)

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-[7px]" data-testid="knowledge-sources-skeleton">
      <span :for={_ <- 1..2} class="mk-skel h-[48px] rounded-xl"></span>
    </div>
    """
  end
end
