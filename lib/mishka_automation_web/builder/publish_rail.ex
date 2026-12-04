# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.PublishRail do
  @moduledoc """
  The Publish tab of the workflow builder's rail (#33): what stands between the draft and its
  next version, and the button that publishes it.

    * **Before you publish v{n}**: the checks of the draft as it stands, each a row with a green or
      amber dot, from the draft's real problems (`MishkaAutomationWeb.Builder.Document.problems/2`);
    * whether a run is in flight, which finishes on the old version;
    * **Publish v{n}**: the same press as the top bar's publish button (the builder's
      `stage_publish`), which asks what changed and makes the draft the next version. Someone who
      may not publish (`MishkaAutomation.Builder.Publishing.may_publish?/1`, a project editor)
      sees the checks with no button: a line says a project publisher publishes it, and "Save a
      named draft" (`draft_save_as`) keeps their work instead.

  The versions, with "Look at it", "Use it as the draft" and "Roll back", are a tab of the
  History sheet. The workflow, its versions and its runs in flight are read when the tab opens,
  not on every change of the draft.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.{Run, Version, Workflow}
  alias MishkaAutomationWeb.Builder.Document
  alias MishkaCmsBuilder.Graph

  @impl true
  def mount(socket), do: {:ok, assign(socket, :read, nil)}

  @impl true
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
      may? = Publishing.may_publish?(%{id: id, actor: actor})
      %{id: id, workflow: workflow, versions: versions, running: running, may?: may?}
    else
      _refused -> %{id: id, workflow: nil, versions: [], running: 0, may?: false}
    end
  end

  defp in_flight(id, opts) do
    Run
    |> Ash.Query.filter(workflow_id == ^id and state in [:queued, :running, :waiting])
    |> Ash.count(opts)
  end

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

      <button
        :if={@read.may?}
        type="button"
        phx-click="stage_publish"
        data-testid="publish-submit"
        disabled={@problems != []}
        title={@problems != [] && gettext("Fix what the checks found first.")}
        class="mt-3 inline-flex h-10 w-full items-center justify-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] text-[13px] font-bold text-white disabled:opacity-50"
      >
        {gettext("Publish v%{n}", n: @next)}
      </button>
      <p
        :if={!@read.may?}
        class="mt-3 mb-0 text-[12px] font-semibold text-[#5c5a54]"
        data-testid="publish-not-yours"
      >
        {gettext("A project publisher publishes it. Your changes stay in the draft.")}
      </p>
      <button
        :if={!@read.may?}
        type="button"
        phx-click="draft_save_as"
        data-testid="publish-save-draft"
        class="mt-2 inline-flex h-10 w-full items-center justify-center rounded-[11px] border border-[#ecebe6] bg-white text-[13px] font-bold text-[#3a382f] hover:bg-[#f7f6f3]"
      >
        {gettext("Save a named draft")}
      </button>
      <p class="mt-2 mb-0 text-[11px] font-medium text-[#6f6d68]">
        {gettext(
          "A version is never edited after it is published. Every version is in History, under Versions."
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
