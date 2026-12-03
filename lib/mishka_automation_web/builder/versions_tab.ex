# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.VersionsTab do
  @moduledoc """
  The Versions tab of the workflow builder's History sheet: the workflow's published versions
  (`MishkaAutomation.Version`), newest first, in their Gervaz table
  (`MishkaAutomation.Resources.Fragments.VersionTable`): number, what changed, who and when, the
  Live chip, and three ways to use one.

    * **Look at it** ("Look"): the builder draws the version on the canvas read-only under a bar
      (`snapshot_look` `"version:<id>"`, `MishkaAutomationWeb.Builder.Snapshot`);
    * **Use it as the draft** ("Use"): its picture takes the working draft's place, one undo step
      (`snapshot_use`);
    * **Roll back** (not on the live one): asks why (`MishkaAutomation.Builder.RollBack`), then
      the version is live again as a new version, with that reason, and becomes the draft, which
      the open editor takes as one undo step.

  It is a `:sheet_tab` on `builder:sheet:tabs` (`MishkaAutomation.Plugins.BuilderSheetTabs`).

  ## Telemetry

    * `[:mishka_cms, :automation_builder, :published]` after a roll back from this tab, with the
      measurement `:number` (the version now live) and the metadata `:workflow_id` and `:how`
      (`:roll_back`).
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Version
  alias MishkaAutomationWeb.Builder.{Parts, Snapshot}
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilderWeb.Live.KindHost
  alias MishkaCmsCoreWeb.Live.Admin.UrlNames
  alias Phoenix.LiveView.JS

  @names [prefix: "bv", filters: [:workflow]]

  @impl true
  def mount(socket), do: {:ok, assign(socket, rolling: nil, round: 0)}

  @impl true
  def update(%{saved: record}, socket), do: {:ok, rolled_back(socket, record)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign_new(:url_state, fn -> url_state(assigns.ctx.id) end)

    {:ok, new_socket}
  end

  defp url_state(id),
    do: UrlNames.decode(%{"workflow" => id}, Routes.builder_path(id), Version, @names)

  # The old version is live again and is the draft: the open editor takes it as one undo step,
  # the publish button and the version pill are read again, and the table is read again with
  # the new version on top.
  defp rolled_back(%{assigns: %{session: session, current_user: user}} = socket, record) do
    :telemetry.execute(
      [:mishka_cms, :automation_builder, :published],
      %{number: record.number},
      %{workflow_id: session.resource_id, how: :roll_back}
    )

    case redraft(session, user, record) do
      {:ok, _session} -> Parts.say(socket, :info, record.said)
      {:error, reason} -> Parts.say(socket, :error, refusal(record, reason))
    end

    KindHost.refresh_stage()
    assign(socket, rolling: nil, round: socket.assigns.round + 1)
  end

  # The version rolled back to is the live one now, and the workflow's draft.
  defp redraft(session, user, _record) do
    with {:ok, graph, _label} <-
           Snapshot.snapshot(:live, %{id: session.resource_id, actor: user}) do
      DocumentSession.apply_op(
        session.token,
        %{"kind" => "replace", "graph" => graph},
        actor: user,
        params: %{"id" => session.resource_id}
      )
    end
  end

  defp refusal(record, reason) when is_binary(reason),
    do:
      gettext("%{said} The canvas kept your draft: %{reason}", said: record.said, reason: reason)

  defp refusal(record, _reason),
    do: gettext("%{said} The canvas kept your draft.", said: record.said)

  @impl true
  def handle_event("ask_why", %{"id" => id}, socket),
    do: {:noreply, assign(socket, :rolling, id)}

  def handle_event("not_now", _params, socket), do: {:noreply, assign(socket, :rolling, nil)}

  @impl true
  def render(assigns) do
    ~H"""
    <div id={"#{@id}-body"} data-role="automation-versions-tab" data-testid="builder-versions-tab">
      <div
        :if={@rolling}
        class="mb-3 rounded-[12px] border border-[#ecebe6] bg-[#faf9f6] p-3"
        data-testid="builder-roll-back-ask"
      >
        <p class="m-0 text-[12.5px] font-bold text-[#17161a]">
          {gettext("Roll back to this version?")}
        </p>
        <p class="m-0 mb-1 text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("It is published again as a new version, and becomes the draft.")}
        </p>
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={"#{@id}-roll-#{@rolling}"}
          resource={MishkaAutomation.Builder.RollBack}
          current_user={@current_user}
          submit={:external}
          defaults={%{workflow_id: @ctx.id, version_id: @rolling, notify: {__MODULE__, @id}}}
        />
        <div class="flex justify-end gap-2">
          <button
            type="button"
            phx-click="not_now"
            phx-target={@myself}
            class="h-8 rounded-[9px] border border-[#ecebe6] bg-white px-3 text-[11.5px] font-bold"
          >
            {gettext("Cancel")}
          </button>
          <button
            type="submit"
            form={"#{@id}-roll-#{@rolling}-form"}
            data-testid="builder-roll-back-submit"
            class="h-8 rounded-[9px] bg-[#4f4bcc] px-3 text-[11.5px] font-bold text-white"
          >
            {gettext("Roll back")}
          </button>
        </div>
      </div>
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id={"#{@id}-table-#{@round}"}
        resource={Version}
        current_user={@current_user}
        url_state={@url_state}
      />
      <p class="mt-3 mb-0 text-[11px] font-medium text-[#6f6d68]">
        {gettext(
          "A version is never edited after it is published. Rolling back publishes the old one again as a new version."
        )}
      </p>
    </div>
    """
  end

  @doc "A version's row: its number and what changed, who and when, and Live on the live one."
  def version_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="flex min-w-0 flex-col" data-testid="builder-version-row">
      <span class="flex items-center gap-1.5">
        <span class="text-[12.5px] font-bold text-[#17161a]">
          {gettext("v%{n}", n: @record.number)}
        </span>
        <span
          :if={@record.live?}
          data-testid="builder-version-live"
          class="flex-none rounded-full bg-[#edf7f1] px-2 py-0.5 text-[10.5px] font-bold text-[#177a53]"
        >
          {gettext("Live")}
        </span>
      </span>
      <span :if={@record.note} class="text-[11.5px] font-medium break-words text-[#3a382f]">
        {@record.note}
      </span>
      <span class="text-[11px] font-medium text-[#6f6d68]">
        {WorkflowParts.email(@record.published_by)} · {WorkflowParts.ago(@record.published_at)}
      </span>
    </span>
    """
  end

  @doc "Look at it: the version drawn on the canvas, read-only."
  def look_button(record) do
    assigns = %{record: record}

    ~H"""
    <button
      type="button"
      phx-click="snapshot_look"
      phx-value-ref={"version:" <> @record.id}
      data-testid="builder-version-look"
      title={gettext("Look at it")}
      class={button()}
    >
      {gettext("Look")}
    </button>
    """
  end

  @doc "Use it as the draft: its picture takes the working draft's place, one undo step."
  def use_button(record) do
    assigns = %{record: record}

    ~H"""
    <button
      type="button"
      phx-click="snapshot_use"
      phx-value-ref={"version:" <> @record.id}
      data-testid="builder-version-use"
      title={gettext("Use it as the draft")}
      class={button()}
    >
      {gettext("Use")}
    </button>
    """
  end

  @doc "Roll back, on every version but the live one: the tab asks why first."
  def roll_back_button(record) do
    assigns = %{record: record}

    ~H"""
    <button
      :if={not @record.live?}
      type="button"
      phx-click={
        JS.push("ask_why", value: %{id: @record.id}, target: "[data-role=automation-versions-tab]")
      }
      data-testid="builder-version-roll-back"
      class={button()}
    >
      {gettext("Roll back")}
    </button>
    """
  end

  defp button,
    do:
      "h-7 rounded-[8px] border border-[#ecebe6] bg-white px-2.5 text-[11px] font-bold text-[#3a382f] hover:bg-[#f7f6f3]"
end
