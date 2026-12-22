# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.DraftsTab do
  @moduledoc """
  The Drafts tab of the workflow builder's History sheet: the workflow's named drafts
  (`MishkaAutomation.WorkflowDraft`), newest first, in their Gervaz table, each with who wrote it
  last and when, and Open, Save as a copy and Delete (asked first). "Save a named draft" on top
  opens the builder's own window (`draft_save_as`, ⌘S).

  It is a `:sheet_tab` on `builder:sheet:tabs` (`MishkaAutomation.Hooks.BuilderSheetTabs`), with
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

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.{Scope, WorkflowDraft}
  alias MishkaAutomationWeb.Builder.{Document, Parts}
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilderWeb.Live.KindHost
  alias MishkaCmsCoreWeb.Live.Admin.UrlNames
  alias Phoenix.LiveView.JS

  require Ash.Query

  @names [prefix: "wd"]

  @doc """
  Saves the builder's draft as the named draft `name` (the drafts tab's `run`): over the draft
  `replace` when it is given, else as a new one, or `{:clash, …}` when the workflow already has a
  draft of that name.

  `replace` must be one of the open workflow's drafts: any other id, of another workflow of the
  same site too, answers "That draft is gone." and nothing is written. Save as a copy (`fork`)
  is held the same way by `MishkaAutomation.Resources.Changes.ForkDraft`.
  """
  @spec save(map()) :: {:ok, map()} | {:clash, map()} | {:error, String.t()}
  def save(%{name: name, replace: replace, document: document, ctx: %{id: id, actor: actor}}) do
    draft = Document.to_draft(document)

    with {:ok, workflow} <- Publishing.workflow(id, actor),
         opts = [actor: actor, tenant: workflow.site_id],
         {:ok, saved} <- written(workflow, {name, replace}, draft, opts) do
      {:ok, %{id: saved.id, name: saved.name}}
    end
  end

  defp written(workflow, {_name, replace}, draft, opts) when is_binary(replace) do
    case Ash.get(WorkflowDraft, replace, opts) do
      {:ok, %WorkflowDraft{workflow_id: id} = named} when id == workflow.id ->
        named |> Scope.update(:replace, %{draft: draft}, opts[:actor]) |> said()

      _gone ->
        {:error, gone()}
    end
  end

  defp written(workflow, {name, nil}, draft, opts) do
    with {:ok, drafts} <- MishkaAutomation.named_drafts(workflow.id, opts) do
      case Enum.find(drafts, &(&1.name == name)) do
        %WorkflowDraft{} = taken ->
          {:clash, %{id: taken.id, name: taken.name}}

        nil ->
          WorkflowDraft
          |> Scope.create(
            :save_as,
            %{workflow_id: workflow.id, name: name, draft: draft},
            opts[:actor],
            workflow.site_id
          )
          |> said()
      end
    end
  end

  defp gone, do: gettext("That draft is gone.")

  defp said({:ok, saved}), do: {:ok, saved}

  defp said({:error, error}),
    do: {:error, MishkaGervaz.Errors.extract_error_message(error, WorkflowDraft)}

  @impl true
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign_new(:url_state, fn -> url_state(assigns.ctx.id, assigns.session.token) end)

    {:ok, new_socket}
  end

  @doc """
  The drafts table's url state for the workflow `id`: its address is the builder's, so its
  `path_params` carry the open workflow's `:workflow_id`, which `scoped/2` and `deletable/2` hold
  the table to, and `:session`, the token of the editor's session, by which `deletable/2` knows a
  page that only watches.
  """
  @spec url_state(String.t(), String.t() | nil) :: map()
  def url_state(id, token \\ nil) do
    %{}
    |> UrlNames.decode(Routes.builder_path(id), WorkflowDraft, @names)
    |> Map.update!(:path_params, &Map.put(&1, :session, token))
  end

  @impl true
  def handle_event("fork", %{"id" => id}, %{assigns: %{session: session}} = socket),
    do: {:noreply, Parts.if_editing(socket, session.token, &fork(&1, id))}

  defp fork(socket, id) do
    %{ctx: %{actor: actor, id: workflow_id}} = socket.assigns

    outcome =
      with {:ok, workflow} <- Publishing.workflow(workflow_id, actor) do
        Scope.create(
          WorkflowDraft,
          :fork,
          %{draft_id: id, workflow_id: workflow.id},
          actor,
          workflow.site_id
        )
      end

    case outcome do
      {:ok, copy} ->
        KindHost.flash(
          :info,
          gettext("Saved a copy as \"{$name}\".", name: copy.name)
        )

      {:error, error} ->
        KindHost.flash(:error, MishkaGervaz.Errors.extract_error_message(error, WorkflowDraft))
    end

    socket
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={"#{@id}-body"} data-role="automation-drafts-tab" data-testid="builder-drafts-tab">
      <div class="mb-3 flex items-center gap-2">
        <p class="m-0 min-w-0 flex-1 text-[12px] font-medium text-(--pb-text-hint)">
          {gettext("Named drafts keep the canvas as it was. A workflow keeps 20.")}
        </p>
        <button
          :if={@editable?}
          type="button"
          phx-click="draft_save_as"
          data-testid="builder-drafts-save"
          class="h-8 flex-none rounded-[9px] bg-(--pb-inverse) px-3 text-[11.5px] font-bold text-(--pb-on-inverse) hover:bg-(--pb-inverse-hover)"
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

  @doc """
  The drafts table's `on_load`: only the open workflow's drafts, the `:workflow_id` of the
  builder's address the table was given (never a value the page sends).
  """
  @spec scoped(Ash.Query.t(), map()) :: {:cont, Ash.Query.t()}
  def scoped(query, %{path_params: %{workflow_id: id}}),
    do: {:cont, Ash.Query.set_argument(query, :workflow_id, id)}

  def scoped(query, _state), do: {:cont, Ash.Query.filter(query, false)}

  @doc """
  The drafts table's `before_delete`: only a draft of the open workflow is deleted. Any other id,
  of another workflow of the same site too, answers "That draft is gone." and nothing is deleted.
  Nor is one deleted on a page that may not change the draft, which says why.
  """
  @spec deletable(struct() | nil, map()) :: :ok | {:halt, {:error, String.t()}}
  def deletable(%WorkflowDraft{workflow_id: id}, %{path_params: %{workflow_id: id} = params}) do
    case params[:session] && DocumentSession.locked(params.session) do
      nil -> :ok
      sentence -> kept(sentence)
    end
  end

  def deletable(_draft, _state), do: kept(gone())

  defp kept(sentence) do
    KindHost.flash(:error, sentence)
    {:halt, {:error, sentence}}
  end

  @doc "A draft's row: its name, then who wrote it last and when."
  def name_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="flex min-w-0 flex-col" data-testid="builder-draft-row">
      <span class="truncate text-[12.5px] font-bold text-(--pb-ink)">{@record.name}</span>
      <span class="text-[11px] font-medium text-(--pb-text-hint)">
        {WorkflowParts.person_name(@record.made_by)} · {WorkflowParts.ago(@record.updated_at)}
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
      class="h-7 rounded-[8px] border border-(--pb-border) bg-(--pb-float) px-2.5 text-[11px] font-bold text-(--pb-text-2) hover:bg-(--pb-hover)"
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
      class="h-7 rounded-[8px] border border-(--pb-border) bg-(--pb-float) px-2.5 text-[11px] font-bold text-(--pb-text-2) hover:bg-(--pb-hover)"
    >
      {gettext("Copy")}
    </button>
    """
  end
end
