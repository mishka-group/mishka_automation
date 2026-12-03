# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.PipeRail do
  @moduledoc """
  The Pipe tab of the workflow builder's rail (#33), opened when a pipe is chosen on the canvas
  (its line or its label), the way a step opens the Step tab and a group the Group tab. The
  address names it (`?pipe=<id>`, `MishkaAutomationWeb.Builder.WorkflowKind`'s
  `selection_params`).

  Its head says which group the pipe leaves and which it goes to, each one choosable. Then the
  pipe's card, the same one the Group tab lists for every pipe that leaves a group (`card/1`): its
  name, its condition, a loop's cap, changed here within the app's ceiling, and Remove. Each
  change is one step of the editor's undo history (`MishkaAutomationWeb.Builder.Parts.apply_op/3`).
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.PipeRule
  alias MishkaAutomation.{Defaults, Shapes}
  alias MishkaAutomationWeb.Builder.{Document, Parts}
  alias MishkaCmsBuilder.Graph

  @impl true
  def update(assigns, socket) do
    graph = assigns.session.document

    new_socket =
      socket
      |> assign(assigns)
      |> assign(:pipe, chosen(assigns.session))
      |> assign(:names, Map.new(graph.containers, &{&1.id, &1.label}))
      |> keep_rule()

    {:ok, new_socket}
  end

  defp chosen(%{selection: {:edge, id}, document: graph}) do
    case Graph.get(graph, id) do
      %Graph.Edge{} = edge -> describe(graph, edge)
      _gone -> nil
    end
  end

  defp chosen(_session), do: nil

  # The rule's form keeps its first line while the same pipe is chosen, so a save that comes back
  # from the session does not start it over under the person typing.
  defp keep_rule(%{assigns: %{pipe: nil}} = socket), do: assign(socket, :rule, nil)
  defp keep_rule(%{assigns: %{pipe: %{id: id}, rule: %{subject: id}}} = socket), do: socket

  defp keep_rule(%{assigns: %{pipe: pipe, session: session} = assigns} = socket) do
    assign(socket, :rule, %{
      token: session.token,
      actor: assigns[:current_user],
      workflow_id: session.resource_id,
      subject: pipe.id,
      rule: PipeRule.text(pipe.condition)
    })
  end

  @impl true
  def handle_event(event, params, socket), do: {:noreply, edit(socket, event, params)}

  @doc """
  Handles the events of a pipe's card for whichever rail tab draws it: `"remove_pipe"` and
  `"cap"` (`by` `"1"` or `"-1"`), each one op through the editor's session.
  """
  @spec edit(Phoenix.LiveView.Socket.t(), String.t(), map()) :: Phoenix.LiveView.Socket.t()
  def edit(socket, "remove_pipe", %{"id" => id}),
    do:
      Parts.apply_op(
        socket,
        %{"kind" => "remove_edge", "id" => id},
        gettext("The pipe was removed.")
      )

  def edit(socket, "cap", %{"id" => id, "by" => by}) do
    case Graph.get(socket.assigns.session.document, id) do
      %Graph.Edge{max_visits: cap} = edge when is_integer(cap) ->
        recap(socket, edge, cap + String.to_integer(by))

      _other ->
        socket
    end
  end

  def edit(socket, _event, _params), do: socket

  defp recap(socket, edge, cap) do
    case cap >= 1 and cap <= ceiling() do
      true ->
        name = (edge.data || %{})["name"]
        label = Document.pipe_label(%{"label" => name, "max_visits" => cap})

        op = %{
          "kind" => "set_edge",
          "id" => edge.id,
          "item" => %{"max_visits" => cap, "label" => label}
        }

        Parts.apply_op(socket, op, nil)

      false ->
        Parts.say(socket, :info, gettext("A loop goes round 1 to %{max} times.", max: ceiling()))
    end
  end

  defp ceiling do
    %{loops: %{max: max}, ceilings: %{loops: hard}} = Defaults.get()
    min(max, hard)
  end

  @impl true
  def render(%{pipe: nil} = assigns) do
    ~H"""
    <div id={@id} class="p-4 text-[12.5px] font-medium text-[#6f6d68]" data-testid="pipe-rail-empty">
      {gettext("Choose a pipe on the canvas by its line or its label.")}
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div id={@id} data-testid="pipe-rail" class="flex flex-col">
      <div class="border-b border-[#f0efea] px-4 py-3.5">
        <h3 class="m-0 truncate text-[14px] font-bold text-[#17161a]" data-testid="pipe-rail-name">
          {gettext(~s(Pipe from "%{from}" to "%{to}"),
            from: @names[@pipe.from] || @pipe.from,
            to: @names[@pipe.to] || @pipe.to
          )}
        </h3>
        <p class="m-0 text-[11.5px] font-semibold text-[#6f6d68]">
          {gettext("A pipe carries the result to the next group.")}
        </p>
        <div class="mt-2 flex flex-wrap gap-1.5">
          <button
            :for={{id, testid} <- [{@pipe.from, "pipe-rail-from"}, {@pipe.to, "pipe-rail-to"}]}
            type="button"
            data-testid={testid}
            phx-click="select"
            phx-value-type="container"
            phx-value-id={id}
            class="h-7 rounded-[8px] border border-[#ecebe6] bg-white px-2.5 text-[11px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
          >
            {gettext(~s(Open "%{group}"), group: @names[id] || id)}
          </button>
        </div>
      </div>

      <div class="px-4 py-3">
        <.card pipe={@pipe} target={@myself} />
      </div>

      <div class="border-t border-[#f0efea] px-4 py-3" data-testid="pipe-rule">
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={"pipe-rule-#{@pipe.id}"}
          resource={PipeRule}
          current_user={@current_user}
          submit={:external}
          defaults={@rule}
        />
      </div>
    </div>
    """
  end

  @doc """
  What a pipe's card shows: its id, tone, the group it goes to (`to`, by name), the words on its
  pill, its rule in words and a loop's cap; `from` is the group it leaves, by id.
  """
  @spec describe(Graph.t(), Graph.Edge.t()) :: map()
  def describe(graph, edge) do
    data = Shapes.to_data(edge.data || %{})
    names = Map.new(graph.containers, &{&1.id, &1.label})

    %{
      id: edge.id,
      from: edge.from,
      to: edge.to,
      tone: edge.tone,
      to_name: names[edge.to] || edge.to,
      pill: pill_words(edge, data),
      rule: rule(data["condition"], edge.max_visits),
      condition: data["condition"],
      cap: edge.max_visits
    }
  end

  defp pill_words(%{tone: :loop}, %{"name" => name}) when is_binary(name),
    do: gettext("%{name} (loop)", name: name)

  defp pill_words(_edge, %{"name" => name}) when is_binary(name), do: name
  defp pill_words(_edge, _data), do: gettext("Always")

  defp rule(%{"value" => value, "is" => "empty"}, cap), do: with_cap("#{value} is empty", cap)

  defp rule(%{"value" => value, "is" => is} = condition, cap),
    do: with_cap(~s(#{value} #{operator(is)} "#{condition["compared_with"]}"), cap)

  defp rule(_none, cap), do: with_cap(gettext("no condition: every result goes on"), cap)

  defp with_cap(text, nil), do: text

  defp with_cap(text, cap),
    do:
      text <>
        " · " <> gettext("goes back, at most %{cap} visits, then takes the other pipe", cap: cap)

  defp operator("eq"), do: "=="
  defp operator("neq"), do: "!="
  defp operator("lt"), do: "<"
  defp operator("gt"), do: ">"
  defp operator(other), do: other

  attr(:pipe, :map, required: true, doc: "a pipe as `describe/2` gives it")
  attr(:target, :any, required: true, doc: "the rail tab its buttons talk to")

  @doc "A pipe's card: its pill, where it goes, its rule, a loop's cap and Remove."
  def card(assigns) do
    ~H"""
    <div
      id={"group-pipe-#{@pipe.id}"}
      data-testid="group-pipe"
      class="mb-2 rounded-[11px] border border-[#ecebe6] bg-white px-3 py-2"
    >
      <div class="flex items-center gap-2">
        <span class={["rounded-full px-2 py-0.5 text-[10.5px] font-bold", pill(@pipe.tone)]}>
          {@pipe.pill}
        </span>
        <span class="min-w-0 flex-1 truncate text-[12px] font-bold text-[#17161a]">
          → {@pipe.to_name}
        </span>
        <button
          type="button"
          phx-click="remove_pipe"
          phx-value-id={@pipe.id}
          phx-target={@target}
          aria-label={gettext("Remove this pipe")}
          class="text-[11px] font-bold text-[#a23a52]"
        >
          {gettext("Remove")}
        </button>
      </div>
      <p class="m-0 mt-1 font-['JetBrains_Mono',monospace] text-[10.5px] text-[#5c5a54]">
        {@pipe.rule}
      </p>
      <div
        :if={@pipe.cap}
        class="mt-1.5 flex items-center gap-2 text-[11px] font-semibold text-[#5c5a54]"
      >
        {gettext("At most")}
        <button
          type="button"
          phx-click="cap"
          phx-value-id={@pipe.id}
          phx-value-by="-1"
          phx-target={@target}
          aria-label={gettext("Fewer rounds")}
          class="size-6 rounded-md border border-[#ecebe6]"
        >−</button>
        <span data-testid="group-pipe-cap">{@pipe.cap}</span>
        <button
          type="button"
          phx-click="cap"
          phx-value-id={@pipe.id}
          phx-value-by="1"
          phx-target={@target}
          aria-label={gettext("More rounds")}
          class="size-6 rounded-md border border-[#ecebe6]"
        >+</button>
        {gettext("rounds")}
      </div>
    </div>
    """
  end

  defp pill(:ok), do: "bg-[#edf7f1] text-[#177a53]"
  defp pill(:no), do: "bg-[#fbeef1] text-[#a23a52]"
  defp pill(:loop), do: "bg-[#fdf3dc] text-[#8a5a00]"
  defp pill(_plain), do: "bg-[#f2f1ec] text-[#5c5a54]"
end
