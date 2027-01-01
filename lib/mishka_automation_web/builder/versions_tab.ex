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
    * **Roll back** (not on the live one, nor on one that never was): asks why (`MishkaAutomation.Builder.RollBack`), then
      the version is live again as a new version, with that reason, and becomes the draft, which
      the open editor takes as one undo step; the publish button and the version pill are read
      again, and the table again with the new version on top.

  Above the table, **Compare two versions** (`MishkaAutomation.Builder.CompareVersions`): pick a
  From and a To version, each a searchable list of the workflow's versions (`"v3 · what it
  changed"`, read once when the tab opens and again after each compare and roll back), and the
  tab lists what changed between them, field by field, read-only (`MishkaAutomationWeb.Workflow.Parts.told/1`).
  It starts on the version before the newest and the newest, and keeps the two last compared.
  A From newer than its To is compared in the order picked, and the tab says it reads backwards.

  It is a `:sheet_tab` on `builder:sheet:tabs` (`MishkaAutomation.Hooks.BuilderSheetTabs`).

  ## Telemetry

    * `[:mishka_cms, :automation_builder, :published]` after a roll back from this tab, with the
      measurement `:number` (the version now live) and the metadata `:workflow_id` and `:how`
      (`:roll_back`).
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{CompareVersions, Publishing}
  alias MishkaAutomation.Version
  alias MishkaAutomationWeb.Builder.{Parts, Snapshot}
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Workflow
  alias MishkaAutomationWeb.Workflow.Page
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilderWeb.Live.KindHost
  alias MishkaCmsCoreWeb.Live.Admin.{UrlNames, Windows}
  alias Phoenix.LiveView.JS

  @names [prefix: "bv", filters: [:workflow]]

  @impl true
  def mount(socket), do: {:ok, assign(socket, rolling: nil, round: 0, compared: nil)}

  @impl true
  def update(%{saved: %CompareVersions{} = record}, socket) do
    new_socket =
      socket
      |> assign(:compared, record)
      |> assign(:versions, versions(socket.assigns.ctx.id, socket.assigns.current_user))

    {:ok, new_socket}
  end

  def update(%{saved: record}, socket) do
    new_socket =
      socket
      |> rolled_back(record)
      |> assign(:versions, versions(socket.assigns.ctx.id, socket.assigns.current_user))

    {:ok, new_socket}
  end

  def update(%{rolling: id}, socket), do: {:ok, assign(socket, :rolling, id)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign_new(:url_state, fn -> url_state(assigns.ctx.id) end)
      |> assign_new(:versions, fn -> versions(assigns.ctx.id, assigns.current_user) end)

    {:ok, new_socket}
  end

  # The workflow's versions as the compare's choices, newest first, `{"v3 · note", id}`: the
  # workflow and its versions read once each, only the columns the choices show.
  defp versions(id, actor) do
    with {:ok, workflow} <- Publishing.workflow(id, actor),
         {:ok, found} <-
           Version
           |> Ash.Query.for_read(:for_workflow, %{workflow_id: id})
           |> Ash.Query.select([:id, :number, :note])
           |> Ash.read(actor: actor, tenant: workflow.site_id) do
      Enum.map(found, &{choice(&1), &1.id})
    else
      _refused -> []
    end
  end

  defp choice(%{number: number, note: note}) when is_binary(note) and note != "",
    do: gettext("v{$n} · {$note}", n: number, note: note)

  defp choice(%{number: number}), do: gettext("v{$n}", n: number)

  # The two versions the pickers hold: the ones last compared, so the form keeps what the person
  # picked; before the first compare, the version before the newest and the newest.
  defp compare_defaults(versions, id, compared, myself) do
    {older, newer} = picks(versions, compared)
    %{workflow_id: id, versions: versions, older: older, newer: newer, notify: myself}
  end

  defp picks(_versions, %CompareVersions{older: older, newer: newer}), do: {older, newer}
  defp picks([{_newest, newer}, {_before, older} | _rest], nil), do: {older, newer}
  defp picks(_fewer, nil), do: {nil, nil}

  defp url_state(id),
    do: UrlNames.decode(%{"workflow" => id}, Routes.builder_path(id), Version, @names)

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

  # The restored draft is the workflow's now, under a new stamp: the session takes it as a
  # catch-up (one undo step, which no rule of who writes a script refuses), then its stamp, so
  # the next save descends from it. A session that could not take it keeps its old stamp, and
  # its save is refused until it is reloaded, rather than writing over the restored draft.
  defp redraft(session, user, record) do
    with {:ok, graph, _label} <-
           Snapshot.snapshot(:live, %{id: session.resource_id, actor: user}),
         {:ok, replaced} <-
           DocumentSession.apply_op(
             session.token,
             %{"kind" => "replace", "graph" => graph},
             actor: user,
             params: %{"id" => session.resource_id},
             catch_up: true
           ) do
      DocumentSession.adopt(replaced.token, replaced.document,
        stamp: record.stamp,
        saved_at: record.saved_at
      )
    end
  end

  defp refusal(record, reason) when is_binary(reason),
    do:
      gettext("{$said} The canvas kept your draft: {$reason}", said: record.said, reason: reason)

  defp refusal(record, _reason),
    do: gettext("{$said} The canvas kept your draft.", said: record.said)

  @impl true
  def handle_event("ask_why", %{"id" => id}, socket),
    do: {:noreply, Parts.if_editing(socket, socket.assigns.session.token, &asked_to_roll(&1, id))}

  def handle_event("not_now", _params, socket), do: {:noreply, before_loss(socket, nil)}

  defp asked_to_roll(%{assigns: %{rolling: nil}} = socket, id), do: assign(socket, :rolling, id)
  defp asked_to_roll(socket, id), do: before_loss(socket, id)

  # The question about another version, or none, takes the place of the one a note may be typed in.
  defp before_loss(%{assigns: %{id: tab}} = socket, version_id) do
    Windows.before_loss(socket, gettext("What you typed here is lost."), fn page ->
      send_update(__MODULE__, id: tab, rolling: version_id)
      page
    end)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={"#{@id}-body"} data-role="automation-versions-tab" data-testid="builder-versions-tab">
      <div
        :if={@rolling}
        class="mb-3 rounded-[12px] border border-(--pb-border) bg-(--pb-subtle) p-3"
        data-testid="builder-roll-back-ask"
      >
        <p class="m-0 text-[12.5px] font-bold text-(--pb-ink)">
          {gettext("Roll back to this version?")}
        </p>
        <p class="m-0 mb-1 text-[11.5px] font-medium text-(--pb-text-hint)">
          {gettext("It is published again as a new version, and becomes the draft.")}
        </p>
        <Parts.form_ground>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={"#{@id}-roll-#{@rolling}"}
            resource={MishkaAutomation.Builder.RollBack}
            current_user={@current_user}
            submit={:external}
            notify_dirty
            defaults={
              %{
                token: @session.token,
                workflow_id: @ctx.id,
                version_id: @rolling,
                notify: {__MODULE__, @id}
              }
            }
          />
        </Parts.form_ground>
        <div class="flex justify-end gap-2">
          <button
            type="button"
            phx-click={"#{@id}-body" |> Windows.send_typing() |> JS.push("not_now", target: @myself)}
            data-testid="builder-roll-back-cancel"
            data-pb-cancel
            class="h-8 rounded-[9px] border border-(--pb-border) bg-(--pb-float) px-3 text-[11.5px] font-bold"
          >
            {gettext("Cancel")}
          </button>
          <button
            type="submit"
            form={"#{@id}-roll-#{@rolling}-form"}
            data-testid="builder-roll-back-submit"
            class="h-8 rounded-[9px] bg-(--pb-focus) px-3 text-[11.5px] font-bold text-(--pb-on-signal)"
          >
            {gettext("Roll back")}
          </button>
        </div>
      </div>
      <section
        :if={length(@versions) > 1}
        class="mb-3 rounded-[12px] border border-(--pb-border) bg-(--pb-subtle) p-3"
        data-testid="builder-versions-compare"
      >
        <h4 class="m-0 text-[12.5px] font-bold text-(--pb-ink)">
          {gettext("Compare two versions")}
        </h4>
        <p class="m-0 mb-1 text-[11.5px] font-medium text-(--pb-text-hint)">
          {gettext("What changed from one version to another. Nothing is changed here.")}
        </p>
        <Parts.form_ground>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={"#{@id}-compare"}
            resource={CompareVersions}
            current_user={@current_user}
            submit={:external}
            defaults={compare_defaults(@versions, @ctx.id, @compared, {__MODULE__, @id})}
          />
        </Parts.form_ground>
        <div class="flex justify-end">
          <button
            type="submit"
            form={"#{@id}-compare-form"}
            data-testid="builder-versions-compare-submit"
            class="h-8 rounded-[9px] bg-(--pb-focus) px-3 text-[11.5px] font-bold text-(--pb-on-signal)"
          >
            {gettext("Compare")}
          </button>
        </div>
        <div :if={@compared} class="mt-2" data-testid="builder-versions-compared">
          <p class="m-0 mb-1 text-[11.5px] font-bold text-(--pb-text-2)">
            {gettext("From v{$older} to v{$newer}",
              older: @compared.older_number,
              newer: @compared.newer_number
            )}
          </p>
          <p
            :if={@compared.older_number > @compared.newer_number}
            class="m-0 mb-1 text-[11.5px] font-medium text-(--pb-text-hint)"
            data-testid="builder-versions-backwards"
          >
            {gettext("v{$older} is newer than v{$newer}, so this reads the changes backwards.",
              older: @compared.older_number,
              newer: @compared.newer_number
            )}
          </p>
          <p
            :if={@compared.changes == []}
            class="m-0 text-[12px] font-medium text-(--pb-text-2)"
          >
            {gettext("v{$older} and v{$newer} are the same.",
              older: @compared.older_number,
              newer: @compared.newer_number
            )}
          </p>
          <Workflow.Parts.told
            :if={@compared.changes != []}
            changes={@compared.changes}
            before={"v#{@compared.older_number}"}
            now={"v#{@compared.newer_number}"}
          />
        </div>
      </section>
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id={"#{@id}-table-#{@round}"}
        resource={Version}
        current_user={@current_user}
        url_state={@url_state}
      />
      <p class="mt-3 mb-0 text-[11px] font-medium text-(--pb-text-hint)">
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
        <span class="text-[12.5px] font-bold text-(--pb-ink)">
          {gettext("v{$n}", n: @record.number)}
        </span>
        <span
          :if={@record.live?}
          data-testid="builder-version-live"
          class="flex-none rounded-full bg-(--pb-success-soft-3) px-2 py-0.5 text-[10.5px] font-bold text-(--pb-success)"
        >
          {gettext("Live")}
        </span>
        <span
          :if={@record.candidate}
          data-testid="builder-version-share"
          class="flex-none rounded-full bg-(--pb-hover) px-2 py-0.5 text-[10.5px] font-bold text-(--pb-text-2)"
        >
          {Page.share_word(@record.shares)}
        </span>
      </span>
      <span :if={@record.note} class="text-[11.5px] font-medium break-words text-(--pb-text-2)">
        {@record.note}
      </span>
      <span class="text-[11px] font-medium text-(--pb-text-hint)">
        {WorkflowParts.published_by_name(@record)} · {WorkflowParts.ago(@record.published_at)}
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

  @doc "Roll back, on every version that was live but is not: the tab asks why first."
  def roll_back_button(record) do
    assigns = %{record: record}

    ~H"""
    <button
      :if={not @record.live? and not @record.candidate}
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
      "h-7 rounded-[8px] border border-(--pb-border) bg-(--pb-float) px-2.5 text-[11px] font-bold text-(--pb-text-2) hover:bg-(--pb-hover)"
end
