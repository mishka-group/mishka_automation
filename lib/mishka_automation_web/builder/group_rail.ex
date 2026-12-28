# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.GroupRail do
  @moduledoc """
  The Group tab of the workflow builder's rail (#33, G10), opened when a group is chosen.

  The Inspector's head names the group; the tab says how many steps it holds at any depth, and how
  many groups inside it, with Rename and Remove the group (asked first; for a group holding a step or
  another group, or a start's trigger, the button is disabled with the reason under it,
  `MishkaAutomationWeb.Builder.Document.removable/2`). Then how its
  steps run and its rules for the whole group (`MishkaAutomation.Builder.GroupSetup`, saved as you type, every choice from the group-rule
  plugins; a Lua Done when expression with the help of what it reads,
  `MishkaAutomationWeb.Builder.ScriptHelp`) with its free note, the rules it sets in words
  (`rule_words/1`), what an empty rule takes from the workflow and the app
  (`MishkaAutomation.Workflow.GroupRules.resolve/3`), and the pipes that leave it: each one's
  condition, the group it goes to, and a loop's cap, which is changed here within the app's
  ceiling. "+ Add a condition and a pipe" and "+ Add a loop" open their forms on this group.

  The form keeps what it was started with while its own changes are typed and saved. A group
  nested or taken out elsewhere (a drag on the canvas, undo) starts it again on the live document,
  so "Inside group" names the group it is in now, and so does another snapshot on the canvas
  (`MishkaAutomationWeb.Builder.Snapshot.looked/1`), so "Look at it" shows that version's rules,
  and a change of its rules from anywhere but the form (the code drawer, undo and redo, a step of
  the History; `MishkaAutomation.Builder.Typed.edited/3`), so the form shows them as they are.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Builder.Parts

  alias MishkaAutomation.Builder.{GroupSetup, Typed}
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Workflow.{GroupRules, RunsOn}
  alias MishkaAutomationWeb.Builder.{Document, FormWindow, Live, PipeRail, Snapshot}
  alias MishkaCmsBuilder.Graph

  @impl true
  def mount(socket), do: {:ok, assign(socket, form: nil, removing?: false, kept: nil)}

  @impl true
  def update(%{form: nil}, socket), do: {:ok, assign(socket, :form, nil)}

  def update(%{reopen: true}, socket),
    do: {:ok, Parts.reopened(socket, &keep_defaults/2)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign(:group, chosen(assigns.session))
      |> keep_defaults()
      |> Parts.close_when_watching(form: nil, removing?: false)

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

  defp keep_defaults(
         %{assigns: %{group: %{id: id} = group, kept: %{part_id: id} = kept, session: session}} =
           socket
       ) do
    placed? =
      kept.parent == group.parent and kept.parents == parents(session.document, group) and
        kept.looked == Snapshot.looked(session) and kept.around == around(session, group) and
        kept.workflow_level == Live.level(socket.assigns)

    case {placed?, Typed.edited(session, kept.mark, group.data)} do
      {true, :same} ->
        socket

      {true, :typed} ->
        assign(socket, :kept, %{kept | mark: Typed.mark(group.data)})

      {false, edited} when edited != :moved ->
        socket |> assign(:kept, nil) |> keep_defaults(kept.round)

      {_placed?, :moved} ->
        socket |> assign(:kept, nil) |> keep_defaults(kept.round + 1)
    end
  end

  defp keep_defaults(socket), do: keep_defaults(socket, 0)

  defp keep_defaults(
         %{assigns: %{group: group, session: session, current_user: user}} = socket,
         round
       ) do
    data = group.data || %{}
    rules = data["rules"] || %{}
    retry = rules["retry"] || %{}

    defaults =
      %{
        token: session.token,
        actor: user,
        script_writer?: ScriptWriter.writer?(user),
        workflow_id: session.resource_id,
        part_id: group.id,
        opened: Typed.opening(),
        reopens: {__MODULE__, socket.assigns.id},
        mark: Typed.mark(group.data),
        round: round,
        mode: data["mode"] || "in_order",
        parent: group.parent,
        parents: parents(session.document, group),
        looked: Snapshot.looked(session),
        items: rules["items"],
        times: rules["times"],
        on_failure: rules["on_failure"],
        join: rules["join"],
        count: rules["count"],
        join_expression: get_in(rules, ["join_options", "expression"]),
        language:
          MishkaAutomation.ScriptLanguages.key(get_in(rules, ["join_options", "language"])),
        languages:
          MishkaAutomation.ScriptLanguages.offered(
            (session.meta || %{})[:site_id] || session.site_id,
            user,
            get_in(rules, ["join_options", "language"])
          ),
        retry_times: retry["times"],
        retry_then: retry["then"],
        inherited: inherited_keys(session),
        max_parallel: rules["max_parallel"],
        max_items: rules["max_items"],
        time_limit_seconds: rules["time_limit_seconds"],
        note: data["note"],
        level: data["level"],
        budget: data["budget"],
        workflow_level: Live.level(socket.assigns)
      }

    assign(socket, :kept, Map.merge(defaults, runs_on(session, group, data["runs_on"])))
  end

  # What "Runs on" opens with, and what the picker of machines and the empty choice read.
  # With no group around that says something, "The server" is the empty choice.
  defp runs_on(session, group, runs_on) do
    around = around(session, group)
    unsaid? = is_nil(around) and runs_on == RunsOn.model()

    %{
      site_id: (session.meta || %{})[:site_id] || session.site_id,
      runs_on: GroupSetup.who(if(not unsaid?, do: runs_on)),
      machine: GroupSetup.machine(runs_on),
      around: around
    }
  end

  defp around(session, group), do: Document.runs_on(session.document, group.parent)

  defp held_words(%{steps: steps, groups: 0}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 step · a group is one stage of the pipeline}}\n* {{{$count} steps · a group is one stage of the pipeline}}",
        count: steps
      )

  defp held_words(%{steps: steps, groups: groups}),
    do:
      gettext("{$groups} · {$steps} · a group is one stage of the pipeline",
        groups:
          gettext(
            ".input {$count :number}\n.match $count\none {{1 group}}\n* {{{$count} groups}}",
            count: groups
          ),
        steps:
          gettext(".input {$count :number}\n.match $count\none {{1 step}}\n* {{{$count} steps}}",
            count: steps
          )
      )

  defp group_form_id(id, 0), do: "group-setup-#{id}"
  defp group_form_id(id, round), do: "group-setup-#{id}-r#{round}"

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

  @forms %{"add_pipe" => :add_pipe, "add_loop" => :add_loop}

  @impl true
  def handle_event("open", %{"form" => form}, socket)
      when form in ~w(add_pipe add_loop),
      do: {:noreply, if_editing(socket, &assign(&1, :form, Map.fetch!(@forms, form)))}

  def handle_event("rename", _params, socket),
    do: {:noreply, if_editing(socket, &Function.identity/1)}

  def handle_event("close_form", _params, socket), do: {:noreply, assign(socket, :form, nil)}

  def handle_event("ask_remove", _params, socket),
    do: {:noreply, if_editing(socket, &assign(&1, :removing?, true))}

  def handle_event("keep", _params, socket), do: {:noreply, assign(socket, :removing?, false)}

  def handle_event("remove", _params, %{assigns: %{group: group}} = socket) do
    new_socket =
      socket
      |> Parts.apply_op(
        %{"kind" => "remove_container", "id" => group.id},
        gettext("The group was removed.")
      )
      |> assign(:removing?, false)

    {:noreply, new_socket}
  end

  def handle_event(event, params, socket) when event in ~w(remove_pipe cap),
    do: {:noreply, PipeRail.edit(socket, event, params)}

  defp if_editing(%{assigns: %{session: session}} = socket, change),
    do: Parts.if_editing(socket, session.token, change)

  @impl true
  def render(%{group: nil} = assigns) do
    ~H"""
    <div
      id={@id}
      class="p-4 text-[12.5px] font-medium text-(--pb-text-hint)"
      data-testid="group-rail-empty"
    >
      {gettext("Choose a group on the canvas by its title.")}
    </div>
    """
  end

  def render(assigns) do
    graph = assigns.session.document

    assigns =
      assign(assigns,
        held: Document.held(graph, assigns.group.id),
        removable: Document.removable(graph, assigns.group.id),
        pipes: pipes(graph, assigns.group.id),
        inherited: inherited(assigns.session),
        own: rule_words((assigns.group.data || %{})["rules"])
      )

    ~H"""
    <div id={@id} data-testid="group-rail" class="flex flex-col">
      <div class="border-b border-(--pb-divider) px-4 py-3">
        <p class="m-0 text-[11.5px] font-semibold text-(--pb-text-hint)">
          {held_words(@held)}
        </p>
        <div class="mt-2 flex flex-wrap gap-1.5">
          <Parts.small
            id="group-rename"
            click={Parts.rename(assigns[:editable?] != false)}
            target={@myself}
          >
            {gettext("Rename")}
          </Parts.small>
          <Parts.small
            id="group-remove"
            click="ask_remove"
            target={@myself}
            danger
            disabled={@removable != :ok}
            aria-describedby={@removable != :ok && "group-remove-refused"}
          >
            {gettext("Remove the group")}
          </Parts.small>
        </div>
        <p
          :if={@removable != :ok}
          id="group-remove-refused"
          data-testid="group-remove-refused"
          class="mt-1.5 mb-0 text-[11px] font-semibold text-(--pb-warning-6)"
        >
          {elem(@removable, 1)}
        </p>
      </div>

      <div
        :if={@removing? and @removable == :ok}
        data-testid="group-remove-ask"
        class="m-3 rounded-[12px] border p-3 [&_p]:m-0 border-(--pb-danger-line) bg-(--pb-danger-soft-6)"
      >
        <div>
          <p class="text-[12.5px] font-bold text-(--pb-danger)">
            {gettext("Remove the group \"{$name}\"?", name: @group.label)}
          </p>
          <p class="mt-1 text-[11.5px] font-medium text-(--pb-danger-6)">
            {gettext("The group and its pipes leave the draft.")}
          </p>
        </div>
        <div class="mt-2.5 flex justify-end gap-2">
          <Parts.small id="group-remove-keep" click="keep" target={@myself}>
            {gettext("Keep it")}
          </Parts.small>
          <Parts.small
            id="group-remove-confirm"
            click="remove"
            target={@myself}
            danger
          >
            {gettext("Remove it")}
          </Parts.small>
        </div>
      </div>

      <div class="px-4 py-3 [&_form>div>div+div]:mt-4" data-testid="group-setup">
        <Parts.base form={group_form_id(@group.id, @kept.round)} defaults={@kept} mark={@kept.mark} />
        <Parts.form_ground>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={group_form_id(@group.id, @kept.round)}
            resource={MishkaAutomation.Builder.GroupSetup}
            current_user={@current_user}
            submit={:external}
            defaults={@kept}
          />
        </Parts.form_ground>
        <.live_component
          :if={get_in(@group.data || %{}, ["rules", "join"]) == "script"}
          module={MishkaAutomationWeb.Builder.ScriptHelp}
          id={"script-help-group-#{@group.id}"}
          place={:expression}
          site_id={(@session.meta || %{})[:site_id] || @session.site_id}
          current_user={@current_user}
        />
        <p
          :if={@own != ""}
          class="mt-1 mb-0 text-[11px] font-semibold text-(--pb-text-3)"
          data-testid="group-own-rules"
        >
          {gettext("Its own rules: {$rules}.", rules: @own)}
        </p>
        <p class="mt-1 text-[11px] font-medium text-(--pb-text-hint)" data-testid="group-inherited">
          {gettext("Left empty, a rule takes the workflow's or the app's: {$rules}.",
            rules: @inherited
          )}
        </p>
      </div>

      <div class="border-t border-(--pb-divider) px-4 py-3" data-testid="group-pipes">
        <h4 class="m-0 mb-2 text-[12px] font-bold text-(--pb-ink)">
          {gettext("When this group finishes, send the result to")}
        </h4>
        <p :if={@pipes == []} class="m-0 text-[11.5px] font-medium text-(--pb-text-hint)">
          {gettext("Nothing yet: the run ends after this group.")}
        </p>
        <PipeRail.card :for={pipe <- @pipes} pipe={pipe} target={@myself} />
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
  defp pipes(graph, id), do: Enum.map(Graph.edges_from(graph, id), &PipeRail.describe(graph, &1))

  # What the group's empty rules take, in words: the resolved value of each, named by its plugin.
  defp inherited(session), do: session |> resolved() |> rule_words()

  # The failure rule and the fallback an empty choice takes, by plugin kind, for the form's notes.
  defp inherited_keys(session) do
    resolved = resolved(session)
    %{failure_rules: resolved["on_failure"], fallbacks: get_in(resolved, ["retry", "then"])}
  end

  defp resolved(session) do
    limits = get_in(session.document.meta || %{}, ["draft", "limits"]) || %{}
    GroupRules.resolve(%{rules: %{}}, atomized(limits), Defaults.get())
  end

  @doc """
  A group's rules in words, as the Group tab and the group's badge on the canvas say them: what a
  failed step does, when it is done, how many at once, its retries and what then, each named by
  its plugin's label; a rule it leaves empty is left out, and none gives `""`.
  """
  @spec rule_words(map() | nil) :: String.t()
  def rule_words(rules) when is_map(rules) do
    [
      {gettext("if a step fails"), label(:failure_rules, rules["on_failure"])},
      {gettext("done when"), label(:join_rules, rules["join"])},
      {gettext("at most at once"), rules["max_parallel"]},
      {gettext("retry"), get_in(rules, ["retry", "times"])},
      {gettext("then"), label(:fallbacks, get_in(rules, ["retry", "then"]))}
    ]
    |> Enum.reject(fn {_name, value} -> is_nil(value) end)
    |> Enum.map_join(", ", fn {name, value} -> "#{name} #{value}" end)
  end

  def rule_words(_rules), do: ""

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
      {:ok, module} -> String.downcase(module.info().label)
      :error -> key
    end
  end

  defp label(_kind, _key), do: nil
end
