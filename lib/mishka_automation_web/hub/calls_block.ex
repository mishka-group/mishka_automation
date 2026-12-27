# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.CallsBlock do
  @moduledoc """
  The calls of one server or one client of the MCP hub, as they pass (#66, #67, design boards
  Server and Client): the hub's call log (`MishkaAutomation.HubCall`'s live table, drawn by
  `MishkaAutomationWeb.Templates.HubCallTable`) kept to `keep`, with All, Answered, Asked a person
  and Refused or failed over it, each with its count.

      <.live_component
        module={MishkaAutomationWeb.Hub.CallsBlock}
        id="hub-client-calls"
        actor={@context.actor}
        keep={%{client: @record.id}}
      />

  `keep` is the table's fixed filters (`t:MishkaAutomation.Hub.Page.Facts.kept_calls/0`), and the
  counts are read through the same read (`Facts.call_counts/3`), once after the tab opens. The page
  sends `reread: true` when the hub changed, and the counts are read again; the rows are the
  table's own, which follows its broadcasts. A page that draws it opens the pressed call
  (`hub_call_open`) with `MishkaAutomationWeb.Hub.Calls`.

  ## Test ids

  `<id>`, `<id>-view` and in it `<id>-view-<all|ok|asked|not_done>`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.HubCall
  alias MishkaAutomation.SiteClock
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Hub.Cells
  alias MishkaAutomationWeb.Templates.HubCallTable

  @views ~w(all ok asked not_done)

  @impl true
  def mount(socket), do: {:ok, assign(socket, view: "all", sub: nil)}

  @impl true
  def update(%{reread: true}, socket), do: {:ok, count(socket)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :actor, :keep, :sub]))
      |> count_once()

    {:ok, new_socket}
  end

  defp count_once(%{assigns: %{counts: _read}} = socket), do: socket
  defp count_once(socket), do: count(socket)

  defp count(%{assigns: %{actor: actor, keep: keep}} = socket) do
    MishkaGervaz.Messages.assign_async(socket, :counts, fn ->
      with {:ok, counts} <- Facts.call_counts(actor, actor.site_id, keep),
           do: {:ok, %{counts: counts}}
    end)
  end

  @impl true
  def handle_event("view", %{"view" => view}, socket) when view in @views,
    do: {:noreply, assign(socket, :view, view)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:options, options(assigns.counts))
      |> assign(:fixed, fixed(assigns.keep, assigns.view))
      |> assign(resource: HubCall, template: HubCallTable)

    ~H"""
    <div id={@id} class="min-w-0">
      <Components.block
        title={gettext("Calls, as they pass")}
        sub={
          @sub ||
            gettext(
              "New calls come in at the top. Press one to see what was sent and what came back."
            )
        }
        testid={@id}
      >
        <:actions>
          <Components.segmented
            options={@options}
            value={@view}
            event="view"
            param="view"
            target={@myself}
            label={gettext("How it ended")}
            testid={@id <> "-view"}
          />
        </:actions>
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={@id <> "-table-" <> @view}
          resource={@resource}
          current_user={@actor}
          template={@template}
          fixed_filters={@fixed}
        />
        <p class="m-0 border-t border-[#f0efea] px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            "Kept {$days} days. Each line has who called, short identifiers of what was asked and how it ended, never a body or a secret.",
            days: HubCall.keep_days()
          )}
          <span data-testid={@id <> "-zone"}>
            {gettext("Times are in {$zone}.",
              zone: SiteClock.zone_name(Cells.zone(%{current_user: @actor}))
            )}
          </span>
        </p>
      </Components.block>
    </div>
    """
  end

  defp fixed(keep, "all"), do: keep
  defp fixed(keep, view), do: Map.put(keep, :outcome, view)

  defp options(counts) do
    [
      {"all", gettext("All")},
      {"ok", gettext("Answered")},
      {"asked", gettext("Asked a person")},
      {"not_done", gettext("Refused or failed")}
    ]
    |> Enum.map(fn {view, label} ->
      %{value: view, label: label, count: counts.result && counts.result[view]}
    end)
  end
end
