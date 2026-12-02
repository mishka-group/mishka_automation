# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.GroupRail do
  @moduledoc """
  The Group tab of the workflow builder's rail (#33, G10), opened when a group is chosen.

  Its head names the group and its steps, with Rename and Remove the group (asked first; a group
  with steps is not removed). Then how its steps run and its rules for the whole group
  (`MishkaAutomation.Builder.GroupSetup`, saved as you type, every choice from the group-rule
  plugins), what an empty rule takes from the workflow and the app
  (`MishkaAutomation.Workflow.GroupRules.resolve/3`), and the pipes that leave it: each one's
  condition, the group it goes to, and a loop's cap, which is changed here within the app's
  ceiling. "+ Add a condition and a pipe" and "+ Add a loop" open their forms on this group.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Builder.Parts

  alias MishkaAutomation.{Defaults, Plugins}
  alias MishkaAutomation.Workflow.GroupRules
  alias MishkaAutomationWeb.Builder.FormWindow
  alias MishkaCmsBuilder.{DocumentSession, Graph}

  @impl true
  def mount(socket), do: {:ok, assign(socket, form: nil, removing?: false, kept: nil)}

  @impl true
  def update(%{form: nil}, socket), do: {:ok, assign(socket, :form, nil)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign(:group, chosen(assigns.session))
      |> keep_defaults()

    {:ok, new_socket}
  end

  defp chosen(%{selection: {:container, id}, document: graph}) do
    case Graph.get(graph, id) do
      %Graph.Container{} = container -> container
      _gone -> nil
    end
  end

  defp chosen(_session), do: nil

  defp keep_defaults(%{assigns: %{group: nil}} = socket), do: assign(socket, :kept, nil)
  defp keep_defaults(%{assigns: %{group: %{id: id}, kept: %{subject: id}}} = socket), do: socket

  defp keep_defaults(%{assigns: %{group: group, session: session, current_user: user}} = socket) do
    data = group.data || %{}
    rules = data["rules"] || %{}
    retry = rules["retry"] || %{}

    defaults =
      %{
        token: session.token,
        actor: user,
        workflow_id: session.resource_id,
        subject: group.id,
        mode: data["mode"] || "in_order",
        parent: group.parent,
        parents: parents(session.document, group),
        items: rules["items"],
        on_failure: rules["on_failure"],
        join: rules["join"],
        count: rules["count"],
        retry_times: retry["times"],
        retry_then: retry["then"],
        max_parallel: rules["max_parallel"],
        max_items: rules["max_items"],
        time_limit_seconds: rules["time_limit_seconds"]
      }

    assign(socket, :kept, defaults)
  end

  # The groups this one may go inside: any but itself and the groups inside it.
  defp parents(graph, group) do
    for other <- graph.containers,
        other.id != group.id,
        not inside?(graph, other, group.id),
        do: {other.label, other.id}
  end

  defp inside?(_graph, %{parent: nil}, _id), do: false
  defp inside?(_graph, %{parent: id}, id), do: true
  defp inside?(graph, %{parent: parent}, id), do: inside?(graph, Graph.get(graph, parent), id)
  defp inside?(_graph, _gone, _id), do: false

  @forms %{"rename_group" => :rename_group, "add_pipe" => :add_pipe, "add_loop" => :add_loop}

  @impl true
  def handle_event("open", %{"form" => form}, socket)
      when form in ~w(rename_group add_pipe add_loop),
      do: {:noreply, assign(socket, :form, Map.fetch!(@forms, form))}

  def handle_event("close_form", _params, socket), do: {:noreply, assign(socket, :form, nil)}

  def handle_event("ask_remove", _params, socket),
    do: {:noreply, assign(socket, :removing?, true)}

  def handle_event("keep", _params, socket), do: {:noreply, assign(socket, :removing?, false)}

  def handle_event("remove", _params, %{assigns: %{group: group}} = socket) do
    new_socket =
      socket
      |> apply_op(
        %{"kind" => "remove_container", "id" => group.id},
        gettext("The group was removed.")
      )
      |> assign(:removing?, false)

    {:noreply, new_socket}
  end

  def handle_event("remove_pipe", %{"id" => id}, socket),
    do:
      {:noreply,
       apply_op(socket, %{"kind" => "remove_edge", "id" => id}, gettext("The pipe was removed."))}

  def handle_event("cap", %{"id" => id, "by" => by}, socket) do
    case Graph.get(socket.assigns.session.document, id) do
      %Graph.Edge{max_visits: cap} = edge when is_integer(cap) ->
        next = cap + String.to_integer(by)
        {:noreply, recap(socket, edge, next)}

      _other ->
        {:noreply, socket}
    end
  end

  defp recap(socket, edge, cap) do
    case cap >= 1 and cap <= ceiling() do
      true ->
        name = (edge.data || %{})["name"]

        label =
          MishkaAutomationWeb.Builder.Document.pipe_label(%{"label" => name, "max_visits" => cap})

        op = %{
          "kind" => "set_edge",
          "id" => edge.id,
          "item" => %{"max_visits" => cap, "label" => label}
        }

        apply_op(socket, op, nil)

      false ->
        Parts.say(socket, :info, gettext("A loop goes round 1 to %{max} times.", max: ceiling()))
    end
  end

  defp ceiling do
    %{loops: %{max: max}, ceilings: %{loops: hard}} = Defaults.get()
    min(max, hard)
  end

  defp apply_op(%{assigns: %{session: session}} = socket, op, said) do
    case DocumentSession.apply_op(session.token, op,
           actor: socket.assigns.current_user,
           params: %{"id" => session.resource_id}
         ) do
      {:ok, _session} when is_binary(said) -> Parts.say(socket, :info, said)
      {:ok, _session} -> socket
      {:error, reason} when is_binary(reason) -> Parts.say(socket, :error, reason)
      {:error, _reason} -> Parts.say(socket, :error, gettext("That change could not be made."))
    end
  end

  @impl true
  def render(%{group: nil} = assigns) do
    ~H"""
    <div id={@id} class="p-4 text-[12.5px] font-medium text-[#6f6d68]" data-testid="group-rail-empty">
      {gettext("Choose a group on the canvas by its title.")}
    </div>
    """
  end

  def render(assigns) do
    graph = assigns.session.document
    steps = Graph.nodes_of(graph, assigns.group.id)

    assigns =
      assign(assigns,
        steps: steps,
        pipes: pipes(graph, assigns.group.id),
        inherited: inherited(assigns.session)
      )

    ~H"""
    <div id={@id} data-testid="group-rail" class="flex flex-col">
      <div class="border-b border-[#f0efea] px-4 py-3.5">
        <h3 class="m-0 truncate text-[14px] font-bold text-[#17161a]" data-testid="group-rail-name">
          {gettext(~s(Group "%{name}"), name: @group.label)}
        </h3>
        <p class="m-0 text-[11.5px] font-semibold text-[#6f6d68]">
          {ngettext(
            "1 step · a group is one stage of the pipeline",
            "%{count} steps · a group is one stage of the pipeline",
            length(@steps)
          )}
        </p>
        <div class="mt-2 flex flex-wrap gap-1.5">
          <Parts.small id="group-rename" click="open" value="rename_group" target={@myself}>
            {gettext("Rename")}
          </Parts.small>
          <Parts.small id="group-remove" click="ask_remove" target={@myself} danger>
            {gettext("Remove the group")}
          </Parts.small>
        </div>
      </div>

      <div
        :if={@removing?}
        data-testid="group-remove-ask"
        class="m-3 rounded-[12px] border p-3 [&_p]:m-0 border-[#f0d5dc] bg-[#fbeef1]"
      >
        <p :if={@steps != []} class="text-[12px] font-semibold text-[#8a5a00]">
          {ngettext(
            "Move its step to another group first. A group with steps cannot be removed.",
            "Move its %{count} steps to another group first. A group with steps cannot be removed.",
            length(@steps)
          )}
        </p>
        <div :if={@steps == []}>
          <p class="text-[12.5px] font-bold text-[#a23a52]">
            {gettext(~s(Remove the group "%{name}"?), name: @group.label)}
          </p>
          <p class="mt-1 text-[11.5px] font-medium text-[#7a3a48]">
            {gettext("The group and its pipes leave the draft.")}
          </p>
        </div>
        <div class="mt-2.5 flex justify-end gap-2">
          <Parts.small id="group-remove-keep" click="keep" target={@myself}>
            {gettext("Keep it")}
          </Parts.small>
          <Parts.small
            :if={@steps == []}
            id="group-remove-confirm"
            click="remove"
            target={@myself}
            danger
          >
            {gettext("Remove it")}
          </Parts.small>
        </div>
      </div>

      <div class="px-4 py-3" data-testid="group-setup">
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={"group-setup-#{@group.id}"}
          resource={MishkaAutomation.Builder.GroupSetup}
          current_user={@current_user}
          submit={:external}
          defaults={@kept}
        />
        <p class="mt-1 text-[11px] font-medium text-[#6f6d68]" data-testid="group-inherited">
          {gettext("Left empty, a rule takes the workflow's or the app's: %{rules}.",
            rules: @inherited
          )}
        </p>
      </div>

      <div class="border-t border-[#f0efea] px-4 py-3" data-testid="group-pipes">
        <h4 class="m-0 mb-2 text-[12px] font-bold text-[#17161a]">
          {gettext("When this group finishes, send the result to")}
        </h4>
        <p :if={@pipes == []} class="m-0 text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("Nothing yet: the run ends after this group.")}
        </p>
        <div
          :for={pipe <- @pipes}
          id={"group-pipe-#{pipe.id}"}
          data-testid="group-pipe"
          class="mb-2 rounded-[11px] border border-[#ecebe6] bg-white px-3 py-2"
        >
          <div class="flex items-center gap-2">
            <span class={["rounded-full px-2 py-0.5 text-[10.5px] font-bold", pill(pipe.tone)]}>
              {pipe.pill}
            </span>
            <span class="min-w-0 flex-1 truncate text-[12px] font-bold text-[#17161a]">
              → {pipe.to}
            </span>
            <button
              type="button"
              phx-click="remove_pipe"
              phx-value-id={pipe.id}
              phx-target={@myself}
              aria-label={gettext("Remove this pipe")}
              class="text-[11px] font-bold text-[#a23a52]"
            >
              {gettext("Remove")}
            </button>
          </div>
          <p class="m-0 mt-1 font-['JetBrains_Mono',monospace] text-[10.5px] text-[#5c5a54]">
            {pipe.rule}
          </p>
          <div
            :if={pipe.cap}
            class="mt-1.5 flex items-center gap-2 text-[11px] font-semibold text-[#5c5a54]"
          >
            {gettext("At most")}
            <button
              type="button"
              phx-click="cap"
              phx-value-id={pipe.id}
              phx-value-by="-1"
              phx-target={@myself}
              aria-label={gettext("Fewer rounds")}
              class="size-6 rounded-md border border-[#ecebe6]"
            >−</button>
            <span data-testid="group-pipe-cap">{pipe.cap}</span>
            <button
              type="button"
              phx-click="cap"
              phx-value-id={pipe.id}
              phx-value-by="1"
              phx-target={@myself}
              aria-label={gettext("More rounds")}
              class="size-6 rounded-md border border-[#ecebe6]"
            >+</button>
            {gettext("rounds")}
          </div>
        </div>
        <div class="mt-1 flex flex-wrap gap-1.5">
          <Parts.small id="group-add-pipe" click="open" value="add_pipe" target={@myself}>
            {gettext("+ Add a condition and a pipe")}
          </Parts.small>
          <Parts.small id="group-add-loop" click="open" value="add_loop" target={@myself}>
            {gettext("+ Add a loop")}
          </Parts.small>
        </div>
      </div>

      <.live_component
        :if={@form}
        module={FormWindow}
        id={"#{@id}-form"}
        form={@form}
        subject={@group.id}
        session={@session}
        current_user={@current_user}
        close={{__MODULE__, @id}}
      />
    </div>
    """
  end

  # The pipes that leave the group, as the cards draw them.
  defp pipes(graph, id) do
    names = Map.new(graph.containers, &{&1.id, &1.label})

    for edge <- Graph.edges_from(graph, id) do
      data = edge.data || %{}

      %{
        id: edge.id,
        tone: edge.tone,
        to: names[edge.to] || edge.to,
        pill: pill_words(edge, data),
        rule: rule(data["condition"], edge.max_visits),
        cap: edge.max_visits
      }
    end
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

  defp pill(:ok), do: "bg-[#edf7f1] text-[#177a53]"
  defp pill(:no), do: "bg-[#fbeef1] text-[#a23a52]"
  defp pill(:loop), do: "bg-[#fdf3dc] text-[#8a5a00]"
  defp pill(_plain), do: "bg-[#f2f1ec] text-[#5c5a54]"

  # What the group's empty rules take, in words: the resolved value of each, named by its plugin.
  defp inherited(session) do
    limits = get_in(session.document.meta || %{}, ["draft", "limits"]) || %{}
    resolved = GroupRules.resolve(%{rules: %{}}, atomized(limits), Defaults.get())

    [
      {gettext("if a step fails"), label(:failure_rules, resolved["on_failure"])},
      {gettext("done when"), label(:join_rules, resolved["join"])},
      {gettext("at most at once"), resolved["max_parallel"]},
      {gettext("retry"), get_in(resolved, ["retry", "times"])},
      {gettext("then"), label(:fallbacks, get_in(resolved, ["retry", "then"]))}
    ]
    |> Enum.reject(fn {_name, value} -> is_nil(value) end)
    |> Enum.map_join(", ", fn {name, value} -> "#{name} #{value}" end)
  end

  defp atomized(limits) do
    Map.new(limits, fn
      {"max_parallel", value} -> {:max_parallel, value}
      {"max_items", value} -> {:max_items, value}
      {"group_defaults", value} -> {:group_defaults, value}
      {key, value} -> {key, value}
    end)
  end

  defp label(kind, key) when is_binary(key) do
    case Plugins.fetch(kind, key) do
      {:ok, module} -> String.downcase(module.label())
      :error -> key
    end
  end

  defp label(_kind, _key), do: nil
end
