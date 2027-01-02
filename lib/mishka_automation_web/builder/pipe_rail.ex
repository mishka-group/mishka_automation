# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.PipeRail do
  @moduledoc """
  The Pipe tab of the workflow builder's rail (#33), opened when a pipe is chosen on the canvas
  (its line or its label), the way a step opens the Step tab and a group the Group tab. The
  address names it (`?pipe=<id>`, `MishkaAutomationWeb.Builder.WorkflowKind`'s
  `selection_params`).

  The Inspector's head names the pipe; the tab opens the group it leaves and the one it goes to. Then what
  the pipe is (`MishkaAutomation.Builder.PipeSetup`, a gervaz form): a switch of the kinds it may
  be where it stands (`MishkaAutomationWeb.Builder.Document.pipe_kinds/3`), the kind's own fields
  and the name on the pipe, with what a Lua loop's expression reads under it
  (`MishkaAutomationWeb.Builder.ScriptHelp`); for an `always` or a `condition` pipe the "When" line
  (`MishkaAutomation.Builder.PipeRule`), typing which makes it a condition and clearing which
  makes it always; for a `loop` pipe the same line holds the value it compares to go round again,
  empty to always go back; then Remove. Each change is one step of the editor's undo history.

  The kind's form is drawn again when the pipe's kind, outcome or cap changes (the right press
  menu), and whenever what it shows changes outside it (undo, redo, a step of the History, another
  tab: `round`, as the Step and Group tabs do), so a Lua loop's code box shows the expression as
  it stands; not while the form itself is typed in. The rule's form keeps its first line while the
  same pipe is chosen, so a save that comes back from the session does not start it over under
  the person typing.

  `card/1` is a pipe's card the Group tab lists for every pipe that leaves a group.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{PipeRule, PipeSetup, Typed}
  alias MishkaAutomation.{PipeKind, Plugins, Shapes}
  alias MishkaAutomation.PipeKind.Loop
  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaAutomation.ScriptLanguages
  alias MishkaAutomationWeb.Builder.{Document, Nodes, Parts, WorkflowKind}
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsCore.Builder.Kind.Info

  @impl true
  def update(%{reopen: true}, %{assigns: %{pipe: %{}, rule: rule, kept: kept}} = socket) do
    %{pipe: %{id: id}, session: %{document: document}} = socket.assigns

    new_socket =
      socket
      |> assign(:kept, kept(id, PipeSetup.shown(document, id), kept.round + 1))
      |> keep_rule(rule.round + 1)
      |> setup()

    {:ok, new_socket}
  end

  def update(%{reopen: true}, socket), do: {:ok, socket}

  def update(assigns, socket) do
    graph = assigns.session.document

    new_socket =
      socket
      |> assign(assigns)
      |> assign(:pipe, chosen(assigns.session))
      |> assign(:names, Map.new(graph.containers, &{&1.id, &1.label}))
      |> keep_rule()
      |> keep_round()
      |> setup()
      |> placed()

    {:ok, new_socket}
  end

  defp chosen(%{selection: {:edge, id}, document: graph}) do
    case Graph.get(graph, id) do
      %Graph.Edge{} = edge -> describe(graph, edge)
      _gone -> nil
    end
  end

  defp chosen(_session), do: nil

  # The When line starts over on the condition when it changed from anywhere but its own typing
  # (`Typed.edited/3`). It keeps its id, which a menu press focuses (`PipeRule.field_id/1`).
  defp keep_rule(%{assigns: %{pipe: nil}} = socket), do: assign(socket, :rule, nil)

  defp keep_rule(
         %{assigns: %{pipe: %{id: id}, rule: %{part_id: id} = rule, session: session}} = socket
       ) do
    shown = PipeRule.shown(session.document, id)

    case Typed.edited(session, rule.mark, shown) do
      :same -> socket
      :typed -> assign(socket, :rule, %{rule | mark: Typed.mark(shown)})
      :moved -> socket |> keep_rule(rule.round) |> start_over()
    end
  end

  defp keep_rule(socket), do: keep_rule(socket, 0)

  defp keep_rule(%{assigns: %{pipe: pipe, session: session} = assigns} = socket, round) do
    assign(socket, :rule, %{
      token: session.token,
      actor: assigns[:current_user],
      workflow_id: session.resource_id,
      part_id: pipe.id,
      rule: PipeRule.text(pipe.condition),
      loop?: pipe.kind == "loop",
      starts: Document.start_names(session.document),
      mark: Typed.mark(PipeRule.shown(session.document, pipe.id)),
      round: round,
      opened: Typed.opening(),
      reopens: {__MODULE__, assigns.id}
    })
  end

  defp start_over(%{assigns: %{rule: rule}} = socket) do
    send_update(MishkaGervaz.Form.Web.Live, id: rule_id(rule), reset: true, defaults: rule)
    socket
  end

  # A change of it that was refused opens it under a new id, so the box a person is still in shows
  # what is saved.
  defp rule_id(%{part_id: id, round: 0}), do: "pipe-rule-#{id}"
  defp rule_id(%{part_id: id, round: round}), do: "pipe-rule-#{id}-r#{round}"

  # How many times what the kind's form shows changed outside it (`round`), against the mark of
  # what it showed (`Typed.edited/3`); its own typing keeps it.
  defp keep_round(%{assigns: %{pipe: nil}} = socket), do: assign(socket, :kept, nil)

  defp keep_round(
         %{assigns: %{pipe: %{id: id}, kept: %{part_id: id} = kept, session: session}} = socket
       ) do
    shown = PipeSetup.shown(session.document, id)

    case Typed.edited(session, kept.mark, shown) do
      :same -> socket
      :typed -> assign(socket, :kept, %{kept | mark: Typed.mark(shown)})
      :moved -> assign(socket, :kept, kept(id, shown, kept.round + 1))
    end
  end

  defp keep_round(%{assigns: %{pipe: pipe, session: session}} = socket),
    do: assign(socket, :kept, kept(pipe.id, PipeSetup.shown(session.document, pipe.id), 0))

  defp kept(id, shown, round),
    do: %{part_id: id, mark: Typed.mark(shown), round: round, opened: Typed.opening()}

  # The kind's form: its values and choices, and the id it is drawn under, which follows what the
  # pipe is (not its name) and `round`, so a change from elsewhere draws it again.
  defp setup(%{assigns: %{pipe: nil}} = socket), do: assign(socket, :setup, nil)

  defp setup(%{assigns: %{pipe: pipe, session: session} = assigns} = socket) do
    graph = session.document

    extra = %{
      actor: assigns[:current_user],
      site_id: (session.meta || %{})[:site_id] || session.site_id
    }

    kinds = Document.pipe_kinds(graph, pipe.id, extra)
    infos = Enum.map(kinds, & &1.info())
    ctx = Document.pipe_ctx(graph, pipe.id, extra)
    stored = Document.pipe_of(graph, pipe.id)

    defaults = %{
      token: session.token,
      actor: assigns[:current_user],
      workflow_id: session.resource_id,
      part_id: pipe.id,
      opened: assigns.kept.opened,
      reopens: {__MODULE__, assigns.id},
      kind: stored["kind"],
      on: stored["on"],
      max_visits: stored["max_visits"],
      at_cap: stored["at_cap"] || "pipe",
      keep_rounds: stored["keep_rounds"] == true,
      script: stored["script"],
      language: ScriptLanguages.key(stored["language"]),
      languages:
        ScriptLanguages.offered(extra.site_id, assigns[:current_user], stored["language"]),
      script_writer?: ScriptWriter.writer?(assigns[:current_user]),
      name: stored["label"],
      tone: graph |> Graph.get(pipe.id) |> Map.get(:tone) |> to_string(),
      colour: graph |> Graph.get(pipe.id) |> Map.get(:tone) |> to_string(),
      kinds: Enum.map(infos, &%{label: &1.label, value: &1.key, description: &1.summary}),
      outcomes:
        Map.new(
          kinds,
          &{Plugins.key(&1), worded(PipeKind.outcomes(&1, ctx), ctx)}
        ),
      settings_modules:
        for(info <- infos, info.settings, into: %{}, do: {info.key, info.settings})
    }

    form_id =
      [
        pipe.id,
        stored["kind"],
        stored["on"],
        stored["max_visits"],
        stored["at_cap"],
        stored["keep_rounds"],
        graph |> Graph.get(pipe.id) |> Map.get(:tone) |> to_string() |> String.trim_leading("#")
      ]
      |> Enum.map_join("-", &to_string/1)

    assign(socket, :setup, %{
      defaults: defaults,
      id: "pipe-setup-#{form_id}-r#{assigns.kept.round}",
      kind: stored["kind"]
    })
  end

  # Where a condition line stands in its group's order, the order a run tries them in, for the
  # sentence under When and Move earlier and Move later; nil for any other line, or a condition
  # line alone.
  defp placed(%{assigns: %{pipe: %{kind: "condition"} = pipe, session: session}} = socket) do
    edge = Graph.get(session.document, pipe.id)
    %{before: before, after: later} = Document.paths(session.document, edge)

    place =
      if before + later > 0,
        do: %{at: before + 1, of: before + later + 1, group: socket.assigns.names[pipe.from]}

    assign(socket, :place, place)
  end

  defp placed(socket), do: assign(socket, :place, nil)

  defp worded(outcomes, ctx), do: Enum.map(outcomes, &{PipeKind.words(&1, ctx.labels), &1})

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

  def edit(socket, "move_path", %{"id" => id, "to" => to}) when to in ["earlier", "later"] do
    case Document.move_path(socket.assigns.session.document, id, String.to_existing_atom(to)) do
      {:ops, [op], said} -> Parts.apply_op(socket, op, said)
      _none -> socket
    end
  end

  def edit(socket, "cap", %{"id" => id, "by" => by}) do
    case {Graph.get(socket.assigns.session.document, id), step(by)} do
      {%Graph.Edge{max_visits: cap} = edge, {:ok, by}} when is_integer(cap) ->
        recap(socket, edge, cap + by)

      _other ->
        socket
    end
  end

  def edit(socket, _event, _params), do: socket

  defp step("1"), do: {:ok, 1}
  defp step("-1"), do: {:ok, -1}
  defp step(_by), do: :error

  defp recap(socket, edge, cap) do
    case Loop.capped(cap) do
      :ok ->
        data = edge.data || %{}

        label =
          Document.pipe_label(%{
            "label" => data["name"],
            "max_visits" => cap,
            "at_cap" => data["at_cap"]
          })

        op = %{
          "kind" => "set_edge",
          "id" => edge.id,
          "item" => %{"max_visits" => cap, "label" => label}
        }

        Parts.apply_op(socket, op, nil)

      {:error, sentence} ->
        Parts.say(socket, :info, sentence)
    end
  end

  @impl true
  def render(%{pipe: nil} = assigns) do
    ~H"""
    <div
      id={@id}
      class="p-4 text-[12.5px] font-medium text-(--pb-text-hint)"
      data-testid="pipe-rail-empty"
    >
      {gettext("Choose a pipe on the canvas by its line or its label.")}
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div id={@id} data-testid="pipe-rail" class="flex flex-col">
      <div class="border-b border-(--pb-divider) px-4 py-3">
        <p class="m-0 text-[11.5px] font-semibold text-(--pb-text-hint)">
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
            class="h-7 rounded-[8px] border border-(--pb-border) bg-(--pb-float) px-2.5 text-[11px] font-bold text-(--pb-text-2) hover:bg-(--pb-subtle)"
          >
            {gettext("Open \"{$group}\"", group: @names[id] || id)}
          </button>
        </div>
      </div>

      <div class="px-4 py-3" data-testid="pipe-setup" data-kind={@setup.kind}>
        <Parts.base form={@setup.id} defaults={@setup.defaults} mark={@kept.mark} />
        <Parts.form_ground>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@setup.id}
            resource={PipeSetup}
            current_user={@current_user}
            submit={:external}
            defaults={@setup.defaults}
          />
        </Parts.form_ground>
        <.live_component
          :if={@setup.kind == PipeSetup.script_loop()}
          module={MishkaAutomationWeb.Builder.ScriptHelp}
          id={"script-help-pipe-#{@pipe.id}"}
          place={:loop}
          site_id={(@session.meta || %{})[:site_id] || @session.site_id}
          current_user={@current_user}
        />
      </div>

      <div
        :if={@setup.kind in ["always", "condition", "loop"]}
        class="border-t border-(--pb-divider) px-4 py-3"
        data-testid="pipe-rule"
      >
        <Parts.base form={rule_id(@rule)} defaults={@rule} mark={@rule.mark} />
        <Parts.form_ground>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={rule_id(@rule)}
            resource={PipeRule}
            current_user={@current_user}
            submit={:external}
            defaults={@rule}
          />
        </Parts.form_ground>
      </div>

      <div
        :if={@place}
        class="border-t border-(--pb-divider) px-4 py-3"
        data-testid="pipe-rail-order"
      >
        <p class="m-0 text-[12px] font-medium text-(--pb-text-2)" data-testid="pipe-rail-place">
          {gettext(
            "Checked {$at} of {$of} out of {$group}. The first that holds is taken; Otherwise is taken when none does.",
            at: @place.at,
            of: @place.of,
            group: @place.group
          )}
        </p>
        <div class="mt-2 flex gap-1.5">
          <button
            :for={
              {to, words, off?} <- [
                {"earlier", gettext("Move earlier"), @place.at == 1},
                {"later", gettext("Move later"), @place.at == @place.of}
              ]
            }
            type="button"
            data-testid={"pipe-rail-move-#{to}"}
            phx-click="move_path"
            phx-value-id={@pipe.id}
            phx-value-to={to}
            phx-target={@myself}
            disabled={off?}
            class="h-7 rounded-[8px] border border-(--pb-border) bg-(--pb-float) px-2.5 text-[11px] font-bold text-(--pb-text-2) hover:bg-(--pb-subtle) disabled:opacity-45"
          >
            {words}
          </button>
        </div>
      </div>

      <div class="border-t border-(--pb-divider) px-4 py-3">
        <button
          type="button"
          data-testid="pipe-rail-remove"
          phx-click="remove_pipe"
          phx-value-id={@pipe.id}
          phx-target={@myself}
          class="h-8 rounded-[9px] border border-(--pb-danger-line) bg-(--pb-danger-soft) px-3 text-[12px] font-semibold text-(--pb-danger) hover:bg-(--pb-danger-soft-6)"
        >
          {gettext("Remove the pipe")}
        </button>
      </div>
    </div>
    """
  end

  @doc """
  What a pipe's card shows: its id, tone, the group it goes to (`to`, by name), the words on its
  pill, its rule in words (a Lua loop's "while: <expression>", cut short; a loop's says its cap and
  what the run does after it, `at_cap`) and a loop's cap;
  `from` is the group it leaves, by id. A tone of a pipe kind's own (`MishkaAutomation.PipeKind` `colours`) brings its `colours` for the pill.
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
      colours: own_colours(edge.tone),
      to_name: names[edge.to] || edge.to,
      pill: pill_words(edge, data, Enum.filter(graph.edges, &(&1.from == edge.from))),
      rule: rule(data, edge.max_visits),
      condition: data["condition"],
      kind: data["kind"] || "always",
      cap: edge.max_visits
    }
  end

  defp own_colours(tone) when is_binary(tone),
    do: MishkaCmsBuilderWeb.Live.KindParts.edge_colours(Info.edge_tones(WorkflowKind), tone)

  defp own_colours(_workflow_tone), do: nil

  defp pill_words(%{max_visits: cap}, %{"name" => name}, _siblings)
       when is_integer(cap) and is_binary(name),
       do: gettext("{$name} (loop)", name: name)

  defp pill_words(_edge, %{"name" => name}, _siblings) when is_binary(name), do: name

  defp pill_words(%{label: words}, _data, _siblings) when is_binary(words) and words != "",
    do: words

  # The same words the canvas draws on it.
  defp pill_words(edge, _data, siblings) do
    case Nodes.label_text(edge, siblings) do
      words when words in [nil, ""] -> gettext("Always")
      words -> words
    end
  end

  defp rule(data, cap) do
    words = rule_words(data) || gettext("no condition: every result goes on")

    case cap do
      nil -> words
      cap -> words <> " · " <> capped_words(data["at_cap"], cap)
    end
  end

  @doc """
  A pipe's rule in words, read from its stored data: a Lua loop's "while: <expression>" (the
  expression cut short), a condition's rule, or `nil` for a pipe that has none.
  """
  @spec rule_words(map()) :: String.t() | nil
  def rule_words(%{"script" => script}) when is_binary(script) and script != "",
    do: gettext("while: {$expression}", expression: PipeKind.fit(String.trim(script)))

  def rule_words(%{"condition" => %{"value" => _value} = condition}), do: PipeRule.text(condition)
  def rule_words(_none), do: nil

  defp capped_words("fail", cap),
    do:
      gettext("runs the group at most {$cap} times, the first run counted, then fails the run",
        cap: cap
      )

  defp capped_words(_next_pipe, cap),
    do:
      gettext(
        "runs the group at most {$cap} times, the first run counted, then takes the other pipe",
        cap: cap
      )

  attr(:pipe, :map, required: true, doc: "a pipe as `describe/2` gives it")
  attr(:target, :any, required: true, doc: "the rail tab its buttons talk to")

  @doc "A pipe's card: its pill, where it goes, its rule, a loop's cap and Remove."
  def card(assigns) do
    ~H"""
    <div
      id={"group-pipe-#{@pipe.id}"}
      data-testid="group-pipe"
      class="mb-2 rounded-[11px] border border-(--pb-border) bg-(--pb-float) px-3 py-2"
    >
      <div class="flex items-center gap-2">
        <span
          class={["rounded-full px-2 py-0.5 text-[10.5px] font-bold", pill(@pipe.tone)]}
          style={pill_style(@pipe[:colours])}
          data-testid="group-pipe-pill"
          data-tone={@pipe.tone}
        >
          {@pipe.pill}
        </span>
        <span class="min-w-0 flex-1 truncate text-[12px] font-bold text-(--pb-ink)">
          → {@pipe.to_name}
        </span>
        <button
          type="button"
          phx-click="remove_pipe"
          phx-value-id={@pipe.id}
          phx-target={@target}
          aria-label={gettext("Remove this pipe")}
          class="text-[11px] font-bold text-(--pb-danger)"
        >
          {gettext("Remove")}
        </button>
      </div>
      <p class="m-0 mt-1 font-['JetBrains_Mono',monospace] text-[10.5px] text-(--pb-text-3)">
        {@pipe.rule}
      </p>
      <div
        :if={@pipe.cap}
        class="mt-1.5 flex items-center gap-2 text-[11px] font-semibold text-(--pb-text-3)"
      >
        {gettext("At most")}
        <button
          type="button"
          phx-click="cap"
          phx-value-id={@pipe.id}
          phx-value-by="-1"
          phx-target={@target}
          aria-label={gettext("Fewer rounds")}
          class="size-6 rounded-md border border-(--pb-border)"
        >−</button>
        <span data-testid="group-pipe-cap">{@pipe.cap}</span>
        <button
          type="button"
          phx-click="cap"
          phx-value-id={@pipe.id}
          phx-value-by="1"
          phx-target={@target}
          aria-label={gettext("More rounds")}
          class="size-6 rounded-md border border-(--pb-border)"
        >+</button>
        {gettext("rounds")}
      </div>
    </div>
    """
  end

  defp pill(:ok), do: "bg-(--pb-success-soft-3) text-(--pb-success)"
  defp pill(:no), do: "bg-(--pb-danger-soft-6) text-(--pb-danger)"
  defp pill(:loop), do: "bg-(--pb-warning-soft-5) text-(--pb-warning-6)"
  defp pill(_plain), do: "bg-(--pb-fill) text-(--pb-text-3)"

  defp pill_style(%{fill: fill, ink: ink}), do: "background-color:#{fill}; color:#{ink}"
  defp pill_style(_workflow_tone), do: nil
end
