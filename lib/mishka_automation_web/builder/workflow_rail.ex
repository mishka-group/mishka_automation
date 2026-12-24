# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.WorkflowRail do
  @moduledoc """
  The Workflow tab of the workflow builder's rail (#33): what the rail shows while nothing is
  chosen on the canvas. It lists the workflow's starts, the main one first, each with its start
  group's name and how it starts, and a press that chooses its trigger to set it up; how long one
  run may take (the workflow's own limit while it is shorter than the site's, else the site's,
  with why); for a workflow made from a template, "Made from <template>" with a link to it in the
  gallery (`MishkaAutomationWeb.Template.Origin`); "Tell the owner", how its owner hears of failed
  and held runs (`MishkaAutomation.Builder.TellOwner`, the workflow's own setting, saved at once
  as on One workflow's Settings tab, read once when the tab opens); "What a run starts with", the
  workflow's inputs (`MishkaAutomation.Builder.WorkflowInputs`), saved as you type, with a press
  that moves a field up or down (one undo step each); "Knowledge", the memories its Knowledge
  steps read and the one they write (`MishkaAutomation.Builder.WorkflowKnowledge`, the memories
  the person may read read once when the tab opens); and how the canvas is used. Choosing a step,
  a group or a pipe opens its own tab in this one's place.

  The inputs and Knowledge forms keep what is being typed while the shape changes from its own typing; when the
  shape changes from anywhere else (the Code view, undo and redo, a move, a step of the History)
  or the canvas shows another snapshot, it opens again on the shape as it is now
  (`MishkaAutomation.Builder.Typed.edited/3`).
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{
    KnowledgeSetup,
    Publishing,
    Typed,
    WorkflowInputs,
    WorkflowKnowledge
  }

  alias MishkaAutomationWeb.Builder.{Parts, Snapshot, StepRail, TriggerPart}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Template.Origin
  alias MishkaCmsBuilder.DocumentSession

  @impl true
  def update(%{saved: record}, socket) do
    new_socket =
      socket
      |> Parts.say(:info, record.said)
      |> assign(:tell_owner, record.tell_owner)

    {:ok, new_socket}
  end

  def update(%{reopen: true}, socket) do
    %{session: session, inputs: inputs, knowledge: knowledge} = socket.assigns

    new_socket =
      socket
      |> assign(:inputs, %{inputs | looked: :reopened})
      |> assign(:knowledge, %{knowledge | looked: :reopened})
      |> keep_inputs(session)
      |> keep_knowledge(session)

    {:ok, new_socket}
  end

  def update(assigns, socket) do
    session = assigns.session
    nodes = TriggerPart.ordered(session.document.nodes)
    main = Enum.find(nodes, &TriggerPart.main?/1)

    new_socket =
      socket
      |> assign(assigns)
      |> assign(:starts, Enum.map(nodes, &start(&1, session.document)))
      |> assign(:limit, limit(main && TriggerPart.run_limit(main), session))
      |> assign(:counts, counts(session.document))
      |> assign(:origin, origin(assigns))
      |> told(assigns[:overlay])
      |> assign_new(:tell_owner, fn -> tell_owner(session, assigns[:current_user]) end)
      |> keep_inputs(session)
      |> assign_new(:memories, fn ->
        KnowledgeSetup.choices(knowledge_context(session, assigns))
      end)
      |> assign_new(:writable, fn ->
        KnowledgeSetup.writable_choices(knowledge_context(session, assigns))
      end)
      |> keep_knowledge(session)

    {:ok, new_socket}
  end

  # The inputs form opens again, under a new id, when the shape changed from anywhere but its own
  # typing, or when the canvas shows another snapshot.
  defp keep_inputs(socket, session) do
    inputs = WorkflowInputs.of(session.document)
    looked = Snapshot.looked(session)

    case socket.assigns[:inputs] do
      %{looked: ^looked, mark: mark, round: round} = kept ->
        case Typed.edited(session, mark, inputs) do
          :same ->
            socket

          :typed ->
            assign(socket, :inputs, %{kept | mark: Typed.mark(inputs), fields: fields(inputs)})

          :moved ->
            assign(socket, :inputs, opened(inputs, looked, round + 1))
        end

      %{round: round} ->
        assign(socket, :inputs, opened(inputs, looked, round + 1))

      nil ->
        assign(socket, :inputs, opened(inputs, looked, 0))
    end
  end

  # The Knowledge form opens again as the inputs form does.
  defp keep_knowledge(socket, session) do
    knowledge = WorkflowKnowledge.of(session.document)
    looked = Snapshot.looked(session)

    case socket.assigns[:knowledge] do
      %{looked: ^looked, mark: mark, round: round} = kept ->
        case Typed.edited(session, mark, knowledge) do
          :same -> socket
          :typed -> assign(socket, :knowledge, %{kept | mark: Typed.mark(knowledge)})
          :moved -> assign(socket, :knowledge, knowing(knowledge, looked, round + 1))
        end

      %{round: round} ->
        assign(socket, :knowledge, knowing(knowledge, looked, round + 1))

      nil ->
        assign(socket, :knowledge, knowing(knowledge, looked, 0))
    end
  end

  defp knowing(knowledge, looked, round),
    do: %{
      looked: looked,
      mark: Typed.mark(knowledge),
      round: round,
      chosen: knowledge,
      opened: Typed.opening()
    }

  defp knowledge_context(session, assigns),
    do: %{
      site_id: (session.meta || %{})[:site_id] || session.site_id,
      actor: assigns[:current_user]
    }

  defp knowledge_defaults(assigns) do
    session = assigns.session

    %{
      token: session.token,
      actor: assigns[:current_user],
      workflow_id: session.resource_id,
      site_id: (session.meta || %{})[:site_id] || session.site_id,
      part_id: "knowledge",
      looked: assigns.knowledge.looked,
      opened: assigns.knowledge.opened,
      reopens: {__MODULE__, assigns.id},
      memories: assigns.memories,
      writable: assigns.writable,
      reads: assigns.knowledge.chosen["reads"],
      writes: assigns.knowledge.chosen["writes"]
    }
  end

  defp opened(inputs, looked, round),
    do: %{
      looked: looked,
      mark: Typed.mark(inputs),
      round: round,
      rows: WorkflowInputs.rows(inputs),
      fields: fields(inputs),
      opened: Typed.opening()
    }

  defp fields(inputs), do: Enum.map(WorkflowInputs.fields(inputs), & &1["name"])

  defp inputs_defaults(assigns) do
    session = assigns.session

    %{
      token: session.token,
      actor: assigns[:current_user],
      workflow_id: session.resource_id,
      site_id: (session.meta || %{})[:site_id] || session.site_id,
      part_id: "inputs",
      looked: assigns.inputs.looked,
      opened: assigns.inputs.opened,
      reopens: {__MODULE__, assigns.id},
      fields: assigns.inputs.rows
    }
  end

  @impl true
  def handle_event("move_input", %{"at" => at, "by" => by}, socket) do
    %{session: %{token: token, resource_id: id}} = socket.assigns

    with {at, ""} <- Integer.parse(at),
         by when by in ["-1", "1"] <- by,
         {:ok, %{document: document}} <- DocumentSession.fetch(token),
         moved = WorkflowInputs.moved(WorkflowInputs.of(document), at, String.to_integer(by)),
         [_ | _] = ops <- WorkflowInputs.op(document, moved),
         {:error, sentence} when is_binary(sentence) <-
           DocumentSession.apply_ops(token, ops, gettext("Moved an input"),
             actor: socket.assigns[:current_user],
             params: %{"id" => id}
           ) do
      {:noreply, Parts.say(socket, :error, sentence)}
    else
      _moved_or_nothing_to_move -> {:noreply, socket}
    end
  end

  # A choice saved in another page comes with the workflow's row (the overlay's `tell_owner`,
  # `MishkaAutomationWeb.Builder.Document.overlay/3`), and the form starts over on it.
  defp told(%{assigns: %{tell_owner: was}} = socket, %{tell_owner: now}) when was != now do
    new_socket = assign(socket, :tell_owner, now)

    send_update(MishkaGervaz.Form.Web.Live,
      id: "workflow-tell-owner",
      reset: true,
      defaults: tell_owner_defaults(new_socket.assigns)
    )

    new_socket
  end

  defp told(socket, _overlay), do: socket

  defp tell_owner_defaults(%{session: session, tell_owner: tell_owner, id: id}),
    do: %{
      token: session.token,
      workflow_id: session.resource_id,
      tell_owner: to_string(tell_owner),
      notify: {__MODULE__, id}
    }

  # How its owner hears of failures and held runs: the workflow's own setting, read once.
  defp tell_owner(%{resource_id: id}, actor) when is_binary(id) do
    case Publishing.workflow(id, actor) do
      {:ok, workflow} -> workflow.tell_owner
      {:error, _unread} -> nil
    end
  end

  defp tell_owner(_session, _actor), do: nil

  defp origin(%{session: %{meta: %{template_key: key} = meta} = session} = assigns)
       when is_binary(key) do
    metadata = get_in(session.document.meta, ["draft", "metadata"])
    context = %{actor: assigns[:current_user], site_id: meta[:site_id] || session.site_id}
    Origin.read(key, metadata, context)
  end

  defp origin(_assigns), do: nil

  defp start(node, document) do
    %{
      id: node.id,
      name: TriggerPart.start_name(document, node),
      trigger: TriggerPart.of_node(node),
      main?: TriggerPart.main?(node)
    }
  end

  # The limit a run keeps: the workflow's own while it is shorter, else the site's, which then
  # says why (`MishkaAutomation.Settings.Defaults.run_limit/2`).
  defp limit(own, session) do
    site_id = (session.meta || %{})[:site_id] || session.site_id
    site = MishkaAutomation.Settings.Defaults.get(site_id).runs.max_seconds

    case {own, site} do
      {nil, site} ->
        %{words: StepRail.duration(site), held: :site}

      {own, site} when site > 0 and (own == 0 or own > site) ->
        %{words: StepRail.duration(site), held: :capped}

      {own, _site} ->
        %{words: StepRail.duration(own), held: :own}
    end
  end

  defp limit_note(%{held: :own}),
    do: gettext("This workflow's own limit. Change it where the main trigger is set up.")

  defp limit_note(%{held: :site}),
    do: gettext("The site's limit. Give this workflow its own where the main trigger is set up.")

  defp limit_note(%{held: :capped, words: words}),
    do: gettext("Your site stops runs after {$time}, so runs end then.", time: words)

  defp counts(graph) do
    %{
      groups: length(graph.containers),
      steps: Enum.count(graph.nodes, &(not TriggerPart.trigger?(&1))),
      pipes: length(graph.edges)
    }
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} data-testid="workflow-rail" class="flex flex-col">
      <div class="border-b border-(--pb-divider) px-4 py-3">
        <p
          class="m-0 text-[11.5px] font-semibold text-(--pb-text-hint)"
          data-testid="workflow-rail-counts"
        >
          {gettext(".input {$count :number}\n.match $count\none {{1 group}}\n* {{{$count} groups}}",
            count: @counts.groups
          )} · {gettext(
            ".input {$count :number}\n.match $count\none {{1 step}}\n* {{{$count} steps}}",
            count: @counts.steps
          )} · {gettext(
            ".input {$count :number}\n.match $count\none {{1 pipe}}\n* {{{$count} pipes}}",
            count: @counts.pipes
          )}
        </p>
      </div>

      <div class="flex flex-col gap-4 px-4 py-4">
        <Origin.line origin={@origin} testid="workflow-rail-made-from" />
        <section>
          <h4 class="m-0 mb-2 text-[11px] font-bold uppercase tracking-[0.04em] text-(--pb-text-muted-3)">
            {gettext("Starts")}
          </h4>
          <ul class="m-0 flex list-none flex-col gap-1.5 p-0" data-testid="workflow-rail-starts">
            <li :for={start <- @starts} data-start={start.id}>
              <button
                type="button"
                data-testid="workflow-rail-trigger"
                phx-click="select"
                phx-value-type="node"
                phx-value-id={start.id}
                class="flex w-full items-center gap-[9px] rounded-[11px] border border-(--pb-border) bg-(--pb-float) px-3 py-2.5 text-left hover:bg-(--pb-subtle) focus-visible:outline-2 focus-visible:outline-(--pb-focus-from)"
              >
                <span class="grid size-7 flex-none place-items-center rounded-lg bg-(--pb-focus-soft-6) text-(--pb-focus-ink-2)">
                  <Components.glyph
                    name={TriggerPart.icon(start.trigger["type"])}
                    size={15}
                    stroke="1.7"
                  />
                </span>
                <span class="block min-w-0 flex-1">
                  <span
                    class="block truncate text-[10.5px] font-bold text-(--pb-text-muted-3)"
                    data-testid="workflow-rail-start-name"
                  >
                    {(start.main? && gettext("{$start} · main", start: start.name)) || start.name}
                  </span>
                  <span class="block truncate text-[12.5px] font-bold text-(--pb-ink)">
                    {TriggerPart.label(start.trigger["type"])}
                  </span>
                  <span class="block truncate text-[10.5px] font-semibold text-(--pb-text-hint)">
                    {TriggerPart.line(start.trigger)}
                  </span>
                </span>
                <span
                  data-testid="workflow-rail-trigger-action"
                  class="flex-none text-[11px] font-bold text-(--pb-focus-ink-2)"
                >
                  {(TriggerPart.set_up?(start.trigger) && gettext("Edit")) || gettext("Set it up")}
                </span>
              </button>
            </li>
          </ul>
        </section>

        <section>
          <h4 class="m-0 mb-2 text-[11px] font-bold uppercase tracking-[0.04em] text-(--pb-text-muted-3)">
            {gettext("One run may take")}
          </h4>
          <p class="m-0 text-[12.5px] font-semibold text-(--pb-ink)" data-testid="workflow-rail-limit">
            {@limit.words}
          </p>
          <p
            class="m-0 mt-1 text-[11.5px] font-medium leading-[1.45] text-(--pb-text-hint)"
            data-testid="workflow-rail-limit-note"
          >
            {limit_note(@limit)}
          </p>
        </section>

        <section :if={@tell_owner} data-testid="workflow-rail-tell-owner">
          <Parts.form_ground>
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id="workflow-tell-owner"
              resource={MishkaAutomation.Builder.TellOwner}
              current_user={@current_user}
              submit={:external}
              defaults={tell_owner_defaults(assigns)}
            />
          </Parts.form_ground>
          <div class="flex justify-end">
            <button
              type="submit"
              form="workflow-tell-owner-form"
              data-testid="workflow-rail-tell-owner-save"
              class="h-8 rounded-[9px] border border-(--pb-border) bg-(--pb-float) px-3 text-[11.5px] font-bold text-(--pb-text-2) hover:bg-(--pb-subtle)"
            >
              {gettext("Save")}
            </button>
          </div>
        </section>

        <section data-testid="workflow-rail-inputs">
          <Parts.base
            form={StepRail.form_id("workflow-inputs", "draft", @inputs.looked, @inputs.round)}
            defaults={@inputs}
            mark={@inputs.mark}
          />
          <Parts.form_ground>
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={StepRail.form_id("workflow-inputs", "draft", @inputs.looked, @inputs.round)}
              resource={WorkflowInputs}
              current_user={assigns[:current_user]}
              submit={:external}
              defaults={inputs_defaults(assigns)}
            />
          </Parts.form_ground>
          <ol
            :if={length(@inputs.fields) > 1 and is_nil(@inputs.looked)}
            class="m-0 mt-2 flex list-none flex-col gap-1 p-0"
            data-testid="workflow-rail-inputs-order"
          >
            <li
              :for={{name, at} <- Enum.with_index(@inputs.fields)}
              class="flex items-center gap-2 text-[11.5px] font-semibold text-(--pb-text-2)"
              data-input={name}
            >
              <span class="min-w-0 flex-1 truncate">{name}</span>
              <button
                type="button"
                data-testid="workflow-rail-input-up"
                disabled={at == 0}
                phx-click="move_input"
                phx-value-at={at}
                phx-value-by="-1"
                phx-target={@myself}
                aria-label={gettext("Move {$name} up", name: name)}
                class="h-6 rounded-md border border-(--pb-border) bg-(--pb-float) px-2 text-[11px] font-bold hover:bg-(--pb-subtle) disabled:opacity-40"
              >
                ↑
              </button>
              <button
                type="button"
                data-testid="workflow-rail-input-down"
                disabled={at == length(@inputs.fields) - 1}
                phx-click="move_input"
                phx-value-at={at}
                phx-value-by="1"
                phx-target={@myself}
                aria-label={gettext("Move {$name} down", name: name)}
                class="h-6 rounded-md border border-(--pb-border) bg-(--pb-float) px-2 text-[11px] font-bold hover:bg-(--pb-subtle) disabled:opacity-40"
              >
                ↓
              </button>
            </li>
          </ol>
        </section>

        <section data-testid="workflow-rail-knowledge">
          <h4 class="m-0 mb-2 text-[11px] font-bold uppercase tracking-[0.04em] text-(--pb-text-muted-3)">
            {gettext("Knowledge")}
          </h4>
          <Parts.base
            form={
              StepRail.form_id("workflow-knowledge", "draft", @knowledge.looked, @knowledge.round)
            }
            defaults={@knowledge}
            mark={@knowledge.mark}
          />
          <Parts.form_ground>
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={
                StepRail.form_id("workflow-knowledge", "draft", @knowledge.looked, @knowledge.round)
              }
              resource={WorkflowKnowledge}
              current_user={assigns[:current_user]}
              submit={:external}
              defaults={knowledge_defaults(assigns)}
            />
          </Parts.form_ground>
        </section>

        <ul class="m-0 flex list-none flex-col gap-2 p-0 text-[11.5px] font-medium leading-[1.45] text-(--pb-text-3)">
          <li data-testid="workflow-rail-hint">
            {gettext("Drag a group by its title. Drop steps from the library into a group.")}
          </li>
          <li data-testid="workflow-rail-hint">
            {gettext(
              "Draw a pipe from a group's side to the next group. Press a step, a group or a pipe to set it up here."
            )}
          </li>
        </ul>
      </div>
    </div>
    """
  end
end
