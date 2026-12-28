# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.VersionCards do
  @moduledoc """
  The cards of the Versions tab of a workflow's page (#56), the template of the view `:cards` of
  `MishkaAutomation.Resources.Fragments.VersionTable`: one card a version, the newest first
  (`MishkaAutomationWeb.Workflow.Tabs.Versions.card/1`), then how many of them are shown and
  "Show older versions", which adds the next ones.

  ## Test ids

  `versions-foot`, `versions-older`; the card's own in `MishkaAutomationWeb.Workflow.Tabs.Versions`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaAutomationWeb.Workflow.Tabs.Versions
  alias MishkaCmsCoreWeb.Live.Admin.Panel
  alias Phoenix.LiveView.AsyncResult

  @impl true
  def name, do: :version_cards

  @impl true
  def label, do: gettext("Versions")

  @impl true
  def icon, do: "hero-clock"

  @impl true
  def description, do: gettext("One card a version, the newest first")

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :shown, MapSet.size(assigns.state.shown_ids))

    ~H"""
    <div id={@static.id} class="flex flex-col gap-3">
      <div :if={@failed?}>{render_error(assigns)}</div>
      <div :if={!@failed? and !@state.has_initial_data?}>{render_loading(assigns)}</div>
      <div id={"#{@static.id}-rows"} phx-update="stream" class="flex flex-col gap-3">
        <.render_item
          :for={{id, record} <- @stream}
          id={id}
          record={record}
          static={@static}
          state={@state}
        />
      </div>
      <div :if={@shown > 0} class="flex flex-wrap items-center justify-between gap-2.5">
        <span class="text-xs font-medium text-[#6f6d68]" data-testid="versions-foot">
          {gettext(
            "Showing the newest {$n} of {$total} versions. Every published version is kept.",
            n: @shown,
            total: @state.total_count || @shown
          )}
        </span>
        <div :if={@state.has_more?} data-testid="versions-older">
          <Helpers.load_more
            static={@static}
            state={@state}
            myself={@myself}
            label={gettext("Show older versions")}
            class="mk-b2 inline-flex h-9 cursor-pointer items-center justify-center gap-[7px] rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f] no-underline"
          />
        </div>
      </div>
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    ~H"""
    <div id={@id}><Versions.card version={@record} user={@state.current_user} /></div>
    """
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <Panel.panel async={AsyncResult.loading()} key={:versions}>{nil}</Panel.panel>
    """
  end
end
