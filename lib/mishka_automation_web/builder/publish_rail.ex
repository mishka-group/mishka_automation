# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.PublishRail do
  @moduledoc """
  The Publish tab of the workflow builder's rail (#33), and the Versions drawer of its top bar.

    * **Before you publish v{n}**: the checks of the draft as it stands, each a row with a green or
      amber dot, from the draft's real problems (`MishkaAutomationWeb.Builder.Document.problems/2`);
    * whether a run is in flight, which finishes on the old version;
    * the Publish form (`MishkaAutomation.Builder.Publish`): what changed, then the draft becomes
      the next version;
    * **Versions**: the draft, then every published version, newest first, the live one marked,
      the others with Roll back, which asks why (`MishkaAutomation.Builder.RollBack`) and makes the
      old one live again as a new version and the draft.

  The workflow, its versions and its runs in flight are read when the tab opens and after a
  publish or a roll back, three reads, not on every change of the draft.

  ## Telemetry

    * `[:mishka_cms, :automation_builder, :published]` after a publish or a roll back from the
      builder, with the measurement `:number` (the version now live) and the metadata
      `:workflow_id` and `:how` (`:publish` or `:roll_back`).
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Run, Version, Workflow}
  alias MishkaAutomationWeb.Builder.{Document, Parts}
  alias MishkaCmsBuilder.{DocumentSession, Graph}
  alias MishkaCmsBuilder.Graph.Layout
  alias MishkaGervaz.UIAdapters.Tailwind

  @impl true
  def mount(socket), do: {:ok, assign(socket, read: nil, rolling: nil)}

  @impl true
  def update(%{saved: record}, socket), do: {:ok, after_publish(socket, record)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> read_once()

    {:ok, new_socket}
  end

  defp read_once(%{assigns: %{read: %{id: id}, session: %{resource_id: id}}} = socket), do: socket
  defp read_once(socket), do: assign(socket, :read, read(socket.assigns))

  defp read(%{session: session, current_user: actor}) do
    id = session.resource_id

    with {:ok, workflow} <-
           Ash.get(Workflow, id, action: :read_any, actor: actor, load: [:live_version]),
         opts = [actor: actor, tenant: workflow.site_id],
         {:ok, versions} <- MishkaAutomation.list_versions(id, opts),
         {:ok, running} <- in_flight(id, opts) do
      %{id: id, workflow: workflow, versions: versions, running: running}
    else
      _refused -> %{id: id, workflow: nil, versions: [], running: 0}
    end
  end

  defp in_flight(id, opts) do
    Run
    |> Ash.Query.filter(workflow_id == ^id and state in [:queued, :running, :waiting])
    |> Ash.count(opts)
  end

  defp after_publish(%{assigns: %{session: session}} = socket, record) do
    how = if match?(%MishkaAutomation.Builder.RollBack{}, record), do: :roll_back, else: :publish

    :telemetry.execute(
      [:mishka_cms, :automation_builder, :published],
      %{number: record.number},
      %{
        workflow_id: session.resource_id,
        how: how
      }
    )

    socket
    |> redraft(how, record)
    |> Parts.say(:info, record.said)
    |> assign(read: read(socket.assigns), rolling: nil)
  end

  # A roll back makes the old version the draft: the open editor takes it, as one undo step.
  defp redraft(%{assigns: %{session: session, current_user: user}} = socket, :roll_back, record) do
    {:ok, graph} =
      %{draft: record.draft, max_run_seconds: run_limit(socket.assigns)}
      |> Document.with_run_limit()
      |> Document.to_graph()
      |> Graph.builder()

    DocumentSession.apply_op(
      session.token,
      %{"kind" => "replace", "graph" => Graph.dump(Layout.tidy(graph))},
      actor: user,
      params: %{"id" => session.resource_id}
    )

    socket
  end

  defp redraft(socket, :publish, _record), do: socket

  # A roll back changes the steps, not the workflow's own run limit (kept on the workflow).
  defp run_limit(%{read: %{workflow: %{max_run_seconds: seconds}}}), do: seconds
  defp run_limit(_assigns), do: nil

  @impl true
  def handle_event("roll_back", %{"id" => id}, socket),
    do: {:noreply, assign(socket, :rolling, id)}

  def handle_event("keep", _params, socket), do: {:noreply, assign(socket, :rolling, nil)}

  @impl true
  def render(%{read: %{workflow: nil}} = assigns) do
    ~H"""
    <div id={@id} class="p-4 text-[12.5px] font-medium text-[#6f6d68]">
      {gettext("This workflow could not be read.")}
    </div>
    """
  end

  def render(assigns) do
    %{workflow: workflow, versions: versions} = assigns.read
    live = workflow.live_version && workflow.live_version.number
    next = next_number(versions)
    problems = Document.problems(assigns.session.document, %{})

    assigns =
      assign(assigns,
        live: live,
        next: next,
        live_id: workflow.live_version_id,
        checks: checks(assigns.session.document, problems),
        problems: problems
      )

    ~H"""
    <div id={@id} data-testid="publish-rail" class="flex flex-col px-4 py-3.5">
      <h3 class="m-0 text-[14px] font-bold text-[#17161a]" data-testid="publish-title">
        {gettext("Before you publish v%{n}", n: @next)}
      </h3>
      <ul class="m-0 mt-2.5 list-none space-y-1.5 p-0">
        <li
          :for={check <- @checks}
          data-testid="publish-check"
          data-ok={to_string(check.ok?)}
          class={[
            "flex items-start gap-2 rounded-[10px] border px-2.5 py-2",
            (check.ok? && "border-[#ecebe6] bg-white") || "border-[#f0e1b8] bg-[#fdf8ea]"
          ]}
        >
          <span class={[
            "mt-1 size-2 flex-none rounded-full",
            (check.ok? && "bg-[#1f9d6b]") || "bg-[#e0a23a]"
          ]} />
          <span class="min-w-0">
            <span class="block text-[12px] font-bold text-[#17161a]">{check.title}</span>
            <span class="block text-[11px] font-medium text-[#6f6d68]">{check.sub}</span>
          </span>
        </li>
      </ul>
      <p
        class="mt-2.5 mb-0 rounded-[10px] bg-[#f2f1ec] px-2.5 py-2 text-[11.5px] font-semibold text-[#5c5a54]"
        data-testid="publish-flight"
      >
        {flight(@read.running, @live, @next)}
      </p>

      <div class="mt-3" data-testid="publish-form">
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={"#{@id}-publish"}
          resource={MishkaAutomation.Builder.Publish}
          current_user={@current_user}
          submit={:external}
          defaults={%{workflow_id: @read.id, notify: {__MODULE__, @id}}}
        />
        <button
          type="submit"
          form={"#{@id}-publish-form"}
          data-testid="publish-submit"
          disabled={@problems != []}
          title={@problems != [] && gettext("Fix what the checks found first.")}
          class={[
            "mt-1 inline-flex h-10 w-full items-center justify-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] text-[13px] font-bold text-white disabled:opacity-50",
            Tailwind.working_class()
          ]}
        >
          {gettext("Publish v%{n}", n: @next)}
        </button>
      </div>

      <h4 class="mt-5 mb-2 text-[12px] font-bold text-[#17161a]">{gettext("Versions")}</h4>
      <div
        class="flex items-center gap-2 rounded-[10px] border border-[#f0e1b8] bg-[#fdf8ea] px-2.5 py-2"
        data-testid="version-draft"
      >
        <span class="min-w-0 flex-1">
          <span class="block text-[12px] font-bold">{gettext("v%{n}", n: @next)}</span>
          <span class="block text-[11px] font-medium text-[#6f6d68]">
            {gettext("Draft · saved after each change. Not live yet.")}
          </span>
        </span>
        <span class="rounded-full bg-[#fdf3dc] px-2 py-0.5 text-[10.5px] font-bold text-[#8a5a00]">
          {gettext("Draft")}
        </span>
      </div>
      <div
        :for={version <- @read.versions}
        id={"version-#{version.id}"}
        data-testid="version-row"
        class="mt-1.5 rounded-[10px] border border-[#ecebe6] bg-white px-2.5 py-2"
      >
        <div class="flex items-center gap-2">
          <span class="min-w-0 flex-1">
            <span class="block truncate text-[12px] font-bold">
              {gettext("v%{n}", n: version.number)}{version.note && " · " <> version.note}
            </span>
            <span class="block text-[11px] font-medium text-[#6f6d68]">
              {Calendar.strftime(version.published_at, "%d %b %Y, %H:%M")}
            </span>
          </span>
          <span
            :if={version.id == @live_id}
            class="rounded-full bg-[#edf7f1] px-2 py-0.5 text-[10.5px] font-bold text-[#177a53]"
          >
            {gettext("Live")}
          </span>
          <button
            :if={version.id != @live_id}
            type="button"
            phx-click="roll_back"
            phx-value-id={version.id}
            phx-target={@myself}
            data-testid="version-roll-back"
            class="h-7 rounded-[8px] border border-[#ecebe6] px-2.5 text-[11px] font-bold text-[#3a382f]"
          >
            {gettext("Roll back")}
          </button>
        </div>
        <div
          :if={@rolling == version.id}
          class="mt-2 border-t border-[#f0efea] pt-2"
          data-testid="roll-back-ask"
        >
          <p class="m-0 text-[12px] font-bold">{gettext("Roll back to v%{n}?", n: version.number)}</p>
          <p class="m-0 mb-1 text-[11px] font-medium text-[#6f6d68]">
            {gettext("The old version is published again as a new version.")}
          </p>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={"#{@id}-roll-#{version.id}"}
            resource={MishkaAutomation.Builder.RollBack}
            current_user={@current_user}
            submit={:external}
            defaults={%{workflow_id: @read.id, version_id: version.id, notify: {__MODULE__, @id}}}
          />
          <div class="flex justify-end gap-2">
            <button
              type="button"
              phx-click="keep"
              phx-target={@myself}
              class="h-8 rounded-[9px] border border-[#ecebe6] px-3 text-[11.5px] font-bold"
            >
              {gettext("Cancel")}
            </button>
            <button
              type="submit"
              form={"#{@id}-roll-#{version.id}-form"}
              data-testid="roll-back-submit"
              class="h-8 rounded-[9px] bg-[#4f4bcc] px-3 text-[11.5px] font-bold text-white"
            >
              {gettext("Roll back")}
            </button>
          </div>
        </div>
      </div>
      <p class="mt-3 text-[11px] font-medium text-[#6f6d68]">
        {gettext(
          "A version is never edited after it is published. Rolling back publishes the old one again as a new version."
        )}
      </p>
    </div>
    """
  end

  defp next_number([%Version{number: n} | _rest]), do: n + 1
  defp next_number([]), do: 1

  defp flight(0, _live, next),
    do: gettext("No run is in flight. New runs use v%{n} at once.", n: next)

  defp flight(running, live, next),
    do:
      ngettext(
        "One run is in flight. It finishes on v%{live}. New runs use v%{next}.",
        "%{count} runs are in flight. They finish on v%{live}. New runs use v%{next}.",
        running,
        live: live || 0,
        next: next
      )

  @doc """
  #33's checks of a draft, each `%{title, sub, ok?}`, from the graph and its problems: every step
  has what it needs, every group has a way out, every loop has a cap, and no outside action goes
  without a person.
  """
  @spec checks(Graph.t(), [map()]) :: [map()]
  def checks(graph, problems) do
    loops = Enum.filter(graph.edges, &(&1.tone == :loop))
    outside = outside_steps(graph)

    [
      %{
        title: gettext("Every step has what it needs"),
        sub: summary(problems, gettext("Settings, connections and inputs are set.")),
        ok?: problems == []
      },
      %{
        title: gettext("Every group has a way out"),
        sub: gettext("A group with no pipe is where a run ends."),
        ok?: graph.containers != []
      },
      %{
        title: gettext("Every loop has a cap"),
        sub: loops_sub(loops),
        ok?: Enum.all?(loops, &is_integer(&1.max_visits))
      },
      %{
        title: gettext("No outside action without a person"),
        sub: outside_sub(outside, graph),
        ok?: outside == [] or Enum.any?(graph.nodes, &person?/1)
      }
    ]
  end

  defp summary([], fine), do: fine
  defp summary([first | _rest], _fine), do: first.message

  defp loops_sub([]), do: gettext("There is no loop.")

  defp loops_sub(loops),
    do: Enum.map_join(loops, ", ", &gettext("at most %{n} rounds", n: &1.max_visits || "?"))

  defp outside_sub([], _graph), do: gettext("No step reaches outside.")

  defp outside_sub(outside, graph) do
    case Enum.any?(graph.nodes, &person?/1) do
      true ->
        gettext("%{steps} sit behind a person's answer.",
          steps: Enum.map_join(outside, ", ", & &1.label)
        )

      false ->
        gettext("%{steps} reach outside with nobody asked.",
          steps: Enum.map_join(outside, ", ", & &1.label)
        )
    end
  end

  defp outside_steps(graph),
    do: Enum.filter(graph.nodes, &(effect(&1.type) in [:outside, :permanent]))

  defp person?(node), do: kind(node.type) == :human

  defp effect(type), do: info(type, :effect)
  defp kind(type), do: info(type, :kind)

  defp info(type, key) do
    case MishkaAutomation.StepTypes.fetch(type) do
      {:ok, module} -> Map.get(module.__step_type__(), key)
      :error -> nil
    end
  end
end
