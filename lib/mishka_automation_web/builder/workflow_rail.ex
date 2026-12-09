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
  as on One workflow's Settings tab, read once when the tab opens); and how the canvas is used. Choosing a step, a group or a pipe opens its own tab in this one's place.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomationWeb.Builder.{Parts, StepRail, TriggerPart}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Template.Origin

  @impl true
  def update(%{saved: record}, socket) do
    new_socket =
      socket
      |> Parts.say(:info, record.said)
      |> assign(:tell_owner, record.tell_owner)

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
      |> assign_new(:tell_owner, fn -> tell_owner(session, assigns[:current_user]) end)

    {:ok, new_socket}
  end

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
    do: gettext("Your site stops runs after %{time}, so runs end then.", time: words)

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
          {ngettext("1 group", "%{count} groups", @counts.groups)} · {ngettext(
            "1 step",
            "%{count} steps",
            @counts.steps
          )} · {ngettext("1 pipe", "%{count} pipes", @counts.pipes)}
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
                    {(start.main? && gettext("%{start} · main", start: start.name)) || start.name}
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
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id="workflow-tell-owner"
            resource={MishkaAutomation.Builder.TellOwner}
            current_user={@current_user}
            submit={:external}
            defaults={
              %{
                workflow_id: @session.resource_id,
                tell_owner: to_string(@tell_owner),
                notify: {__MODULE__, @id}
              }
            }
          />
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
