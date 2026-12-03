# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.DraftsTab do
  @moduledoc """
  The Drafts tab of the workflow builder's History sheet: the workflow's named drafts
  (`MishkaAutomation.WorkflowDraft`), newest first, in their Gervaz table, each with who wrote it
  last and when, and Open, Save as a copy and Delete (asked first). "Save a named draft" on top
  opens the builder's own window (`draft_save_as`, ⌘S).

  It is a `:sheet_tab` on `builder:sheet:tabs` (`MishkaAutomation.Plugins.BuilderSheetTabs`), with
  `config: %{drafts: true}`: the builder saves a named draft through `save/1`, between its
  `builder:draft:before_save` and `builder:draft:after_save` gates, and asks Update it or Save as a
  copy when `save/1` answers that the name is taken. Open is the builder's `snapshot_use` with
  `"draft:<id>"` (`MishkaAutomationWeb.Builder.Snapshot`): the draft takes the working draft's
  place as one undo step.

  The table follows the drafts' broadcasts, which the builder page hands on
  (`MishkaAutomationWeb.Builder.Live.overlay/3`), so a draft saved in another tab shows at once.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Workflow, WorkflowDraft}
  alias MishkaAutomationWeb.Builder.Document
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsBuilderWeb.Live.KindHost
  alias MishkaCmsCoreWeb.Live.Admin.UrlNames
  alias Phoenix.LiveView.JS

  @names [prefix: "wd", filters: [:workflow]]

  @doc """
  Saves the builder's draft as the named draft `name` (the drafts tab's `run`): over the draft
  `replace` when it is given, else as a new one, or `{:clash, …}` when the workflow already has a
  draft of that name.
  """
  @spec save(map()) :: {:ok, map()} | {:clash, map()} | {:error, String.t()}
  def save(%{name: name, replace: replace, document: document, ctx: %{id: id, actor: actor}}) do
    draft = Document.to_draft(document)

    with {:ok, workflow} <- workflow(id, actor),
         opts = [actor: actor, tenant: workflow.site_id],
         {:ok, saved} <- written(workflow, {name, replace}, draft, opts) do
      {:ok, %{id: saved.id, name: saved.name}}
    end
  end

  defp workflow(id, actor) do
    case Ash.get(Workflow, id, action: :read_any, actor: actor) do
      {:ok, workflow} -> {:ok, workflow}
      {:error, _refused} -> {:error, gettext("This workflow could not be read.")}
    end
  end

  defp written(_workflow, {_name, replace}, draft, opts) when is_binary(replace) do
    case Ash.get(WorkflowDraft, replace, opts) do
      {:ok, named} -> named |> MishkaAutomation.replace_named_draft(draft, opts) |> said()
      {:error, error} -> said({:error, error})
    end
  end

  defp written(workflow, {name, nil}, draft, opts) do
    with {:ok, drafts} <- MishkaAutomation.named_drafts(workflow.id, opts) do
      case Enum.find(drafts, &(&1.name == name)) do
        %WorkflowDraft{} = taken ->
          {:clash, %{id: taken.id, name: taken.name}}

        nil ->
          %{workflow_id: workflow.id, name: name, draft: draft}
          |> MishkaAutomation.save_draft_as(opts)
          |> said()
      end
    end
  end

  defp said({:ok, saved}), do: {:ok, saved}

  defp said({:error, error}),
    do: {:error, MishkaGervaz.Errors.format_flash_message(error, WorkflowDraft)}

  @impl true
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign_new(:url_state, fn -> url_state(assigns.ctx.id) end)

    {:ok, new_socket}
  end

  defp url_state(id) do
    UrlNames.decode(%{"workflow" => id}, Routes.builder_path(id), WorkflowDraft, @names)
  end

  @impl true
  def handle_event("fork", %{"id" => id}, socket) do
    %{ctx: %{actor: actor, id: workflow_id}} = socket.assigns

    outcome =
      with {:ok, workflow} <- workflow(workflow_id, actor) do
        MishkaAutomation.fork_draft(id, actor: actor, tenant: workflow.site_id)
      end

    case outcome do
      {:ok, copy} ->
        KindHost.flash(
          :info,
          gettext(~s(Saved a copy as "%{name}".), name: copy.name)
        )

      {:error, error} ->
        KindHost.flash(
          :error,
          MishkaGervaz.Errors.format_flash_message(error, WorkflowDraft)
        )
    end

    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={"#{@id}-body"} data-role="automation-drafts-tab" data-testid="builder-drafts-tab">
      <div class="mb-3 flex items-center gap-2">
        <p class="m-0 min-w-0 flex-1 text-[12px] font-medium text-[#6f6d68]">
          {gettext("Named drafts keep the canvas as it was. A workflow keeps 20.")}
        </p>
        <button
          :if={@editable?}
          type="button"
          phx-click="draft_save_as"
          data-testid="builder-drafts-save"
          class="h-8 flex-none rounded-[9px] bg-[#17161a] px-3 text-[11.5px] font-bold text-white hover:bg-[#2e2c33]"
        >
          {gettext("Save a named draft")}
        </button>
      </div>
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id={"#{@id}-table"}
        resource={WorkflowDraft}
        current_user={@current_user}
        url_state={@url_state}
      />
    </div>
    """
  end

  @doc "A draft's row: its name, then who wrote it last and when."
  def name_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="flex min-w-0 flex-col" data-testid="builder-draft-row">
      <span class="truncate text-[12.5px] font-bold text-[#17161a]">{@record.name}</span>
      <span class="text-[11px] font-medium text-[#6f6d68]">
        {WorkflowParts.email(@record.made_by)} · {WorkflowParts.ago(@record.updated_at)}
      </span>
    </span>
    """
  end

  @doc "Open: the draft takes the working draft's place, as one undo step."
  def open_button(record) do
    assigns = %{record: record}

    ~H"""
    <button
      type="button"
      phx-click="snapshot_use"
      phx-value-ref={"draft:" <> @record.id}
      data-testid="builder-draft-open"
      class="h-7 rounded-[8px] border border-[#ecebe6] bg-white px-2.5 text-[11px] font-bold text-[#3a382f] hover:bg-[#f7f6f3]"
    >
      {gettext("Open")}
    </button>
    """
  end

  @doc "Save as a copy: the same draft under the next free \"<name> copy\"."
  def copy_button(record) do
    assigns = %{record: record}

    ~H"""
    <button
      type="button"
      phx-click={
        JS.push("fork", value: %{id: @record.id}, target: "[data-role=automation-drafts-tab]")
      }
      data-testid="builder-draft-copy"
      title={gettext("Save as a copy")}
      class="h-7 rounded-[8px] border border-[#ecebe6] bg-white px-2.5 text-[11px] font-bold text-[#3a382f] hover:bg-[#f7f6f3]"
    >
      {gettext("Copy")}
    </button>
    """
  end
end
