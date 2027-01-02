# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Nodes do
  @moduledoc """
  How the workflow builder draws its parts on the builder's graph canvas (#33), named in
  `MishkaAutomationWeb.Builder.WorkflowKind`'s `graph` section. The canvas draws the card, the
  drag and the selection; these draw what is inside:

    * `step/1`: a step's icon tile in its family's colour, its name, its small line and its status
      dot (grey until a run is shown over it), and for a step with outcomes of its own (a Classify
      step's labels) a title that says where they go; the trigger (`MishkaAutomationWeb.Builder.TriggerPart`)
      the same, in the Triggers colour, with what it starts on as its line. A line is read from the
      node's data each time it is drawn (`MishkaAutomationWeb.Builder.Library.line/2`), so it follows
      what the Step tab saves;
    * `group/1`: a group's grip (on a group placed on the canvas, the one that drags), its name, the badge of its mode with its rules in words, and its dashed note;
    * `pipe_label/1`: the words on a pipe after its kind's mark (`label_text/1`, its name or its
      kind's badge, which the builder's router and layout also read to make room for the pill,
      `MishkaCmsBuilder.Graph.Scene.options/1`), or a quiet "Always" on a chosen pipe with none;
    * `rule_text/1`: the rule those words leave out, which the builder's Layers row shows under
      them (`MishkaCmsBuilderWeb.Live.KindTree`).
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{PipeKind, Plugins, Shapes}
  alias MishkaAutomation.PipeKind.Meet
  alias MishkaAutomation.Workflow.Called
  alias MishkaAutomationWeb.Builder.{Document, GroupRail, Library, PipeRail, TriggerPart}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Design.Icons
  alias MishkaCmsCore.Localized

  attr(:node, :map, required: true)
  attr(:selected?, :boolean, default: false)
  attr(:overlay, :map, default: %{})
  attr(:tree?, :boolean, default: false)

  @doc """
  A step: its tile, its name, its small line (a step whose type no installed extension runs says
  "Missing step type: {type}" on a warning tile, with `data-missing`), and its dot. The dot shows only while a run is
  drawn over the canvas, so a card with no run carries only the builder's problem marker. On a
  Layers row (`tree?`) the dot is left out: the row draws its own run dot beside it. What it shows is held as `face`, never
  written back over `node`: the canvas hands `node` with its earlier value as the change to compare
  against, and that value's line is the stored one, so a face put in its place would look unchanged
  when it comes back to that line (an undo) and stay as it was drawn.
  """
  def step(assigns) do
    face = assigns.node |> face(assigns.overlay[:answerers] || []) |> naming(assigns.overlay)
    {tile, ink} = Library.colours(face.tone || "action")

    assigns =
      assign(assigns,
        face: face,
        tile: tile,
        ink: ink,
        dot: dot(assigns.overlay, assigns.node.id),
        missing?: missing?(assigns.node),
        ways: ways(assigns.node),
        ran?: match?(%{shown?: true, run: %{}}, assigns.overlay)
      )

    ~H"""
    <span
      data-testid="automation-step"
      data-step={@face.id}
      data-missing={@missing?}
      title={@ways}
      class={[
        "-mx-[5px] flex min-w-0 items-center gap-[9px] rounded-[9px]",
        @selected? && "bg-(--pb-focus-soft-4)"
      ]}
    >
      <span
        class="grid size-7 flex-none place-items-center rounded-lg"
        style={"background:#{@tile};color:#{@ink}"}
      >
        <Components.glyph name={@face.icon || "bolt"} size={15} stroke="1.7" />
      </span>
      <span class="block min-w-0 flex-1">
        <span class="block truncate text-[12.5px] font-bold text-(--pb-ink)">{@face.label}</span>
        <span
          :if={@face.line}
          title={@face.line}
          class="block truncate text-[10.5px] font-semibold text-(--pb-text-hint)"
        >
          {@face.line}
        </span>
      </span>
      <span
        :if={!@tree? and @ran?}
        data-testid="automation-step-dot"
        data-state={@dot.state}
        class={["size-2 flex-none rounded-full", @dot.class]}
      />
    </span>
    """
  end

  # Where the answers of a step with outcomes of its own go, and how one is sent elsewhere.
  defp ways(%{type: type, data: data}) when is_binary(type) and type != "trigger" do
    case Library.answers(%{"type" => type, "settings" => (data || %{})["settings"]}) do
      [] ->
        nil

      answers ->
        gettext(
          "The next step of this group runs after each of these answers: {$answers}. To send one elsewhere, make this step the last one of its group and draw a pipe for that answer.",
          answers: answers |> Enum.map(&PipeKind.name/1) |> Localized.list()
        )
    end
  end

  defp ways(_node), do: nil

  # The card of a step that runs another workflow says which (`MishkaAutomationWeb.Builder.Live`).
  defp naming(face, %{called: names}) do
    case names[Called.of_node(face)] do
      nil -> face
      name -> %{face | line: gettext("runs \"{$name}\"", name: name)}
    end
  end

  defp naming(face, _no_names), do: face

  defp missing?(%{type: "trigger"}), do: false
  defp missing?(%{type: type}) when is_binary(type), do: not Library.installed?(type)
  defp missing?(_node), do: false

  @doc """
  `node` with the icon, the tone and the small line it is drawn with, read from its data: those it
  holds are of the time it was made, so whoever tells of a node without drawing it, such as an
  agent's `read_graph`, asks here. A trigger's follow the trigger it holds, which the library sets
  with ops on its data (`MishkaAutomationWeb.Builder.TriggerPart`). `people` are those the workflow
  names to answer its cards (`MishkaAutomationWeb.Builder.Document.answerers/1`).
  """
  @spec face(map(), [String.t()]) :: map()
  def face(node, people \\ [])

  def face(%{type: "trigger"} = node, _people) do
    trigger = TriggerPart.of_node(node)

    %{
      node
      | icon: TriggerPart.icon(trigger["type"]),
        line: TriggerPart.line(trigger),
        tone: "trigger"
    }
  end

  # A step's line follows its name and its data too, so it changes as its Setup and Guard are typed.
  def face(%{type: type, data: data} = node, people) when is_binary(type) do
    data = data || %{}

    step = %{
      "type" => type,
      "name" => Map.get(node, :label),
      "settings" => data["settings"],
      "retry" => data["retry"]
    }

    face = %{node | line: Library.line(step, people)}

    case Library.installed?(type) do
      true -> face
      false -> %{face | icon: "warn", tone: "human"}
    end
  end

  def face(node, _people), do: node

  # The dot of a step: grey until a run is drawn over the canvas (`MishkaAutomationWeb.Builder.Live`).
  defp dot(%{shown?: true, steps: steps}, id) when is_map_key(steps, id), do: dot_of(steps[id])
  defp dot(_overlay, _id), do: dot_of(:not_reached)

  @doc false
  @spec dot_of(atom()) :: %{state: atom(), class: String.t()}
  def dot_of(:done), do: %{state: :done, class: "bg-(--pb-success-solid)"}
  def dot_of(:running), do: %{state: :running, class: "bg-(--pb-focus-from) animate-pulse"}
  def dot_of(:waiting), do: %{state: :waiting, class: "bg-(--pb-warning-solid-3) animate-pulse"}
  def dot_of(:failed), do: %{state: :failed, class: "bg-(--pb-danger-solid-2)"}
  def dot_of(_state), do: %{state: :not_reached, class: "bg-(--pb-handle)"}

  attr(:container, :map, required: true)
  attr(:inside, :string, default: nil, doc: "the name of the group it sits inside, if any")
  attr(:selected?, :boolean, default: false)

  @doc """
  A group's header: the grip, the name and the badge of its mode (the builder draws where lines
  meet, `MishkaAutomationWeb.Builder.Document.marks/2`). The badge's title and accessible name say
  what the mode does (its `summary`), for a group inside another that it runs as one step
  of that group, and the rules it sets (`MishkaAutomationWeb.Builder.GroupRail.rule_words/1`).
  A group's free note (the draft's group `note`, set in the Group tab) is drawn as the dashed
  note at the foot of the card, over the canvas's "Drop a step here", read from the group's data
  each time it is drawn so it follows what is typed; it takes no pointer, so a drop still lands.
  """
  def group(assigns) do
    data = assigns.container.data || %{}
    mode = Map.get(data, "mode", "in_order")
    badge = Document.mode_label(mode)
    hint = mode_hint(mode, assigns.inside, GroupRail.rule_words(data["rules"]))

    assigns =
      assign(assigns,
        badge: badge,
        hint: hint,
        named: badge_name(badge, hint),
        note: data["note"]
      )

    ~H"""
    <span class="flex min-w-0 flex-1 items-center gap-2" data-testid="automation-group">
      <svg
        :if={is_nil(Map.get(@container, :parent))}
        data-testid="group-grip"
        width="12"
        height="12"
        viewBox="0 0 24 24"
        aria-hidden="true"
        class="flex-none fill-(--pb-text-muted-3)"
      >
        <path d="M8 5h2v2H8zM14 5h2v2h-2zM8 11h2v2H8zM14 11h2v2h-2zM8 17h2v2H8zM14 17h2v2h-2z" />
      </svg>
      <span class="min-w-0 flex-1 truncate font-['Space_Grotesk',sans-serif] text-[14px] font-semibold text-(--pb-ink)">
        {@container.label}
      </span>
      <span
        data-testid="group-mode"
        title={@hint}
        aria-label={@named}
        class="flex-none whitespace-nowrap rounded-md border border-(--pb-border) bg-(--pb-float) px-[7px] py-0.5 text-[10px] font-bold text-(--pb-text-3)"
      >
        {@badge}
      </span>
      <span
        :if={@note}
        data-testid="group-note"
        title={@note}
        class="pointer-events-none absolute inset-x-[10px] bottom-[10px] grid h-[38px] place-items-center truncate rounded-[10px] border border-dashed border-(--pb-border-dashed) bg-(--pb-float) px-2 text-[11px] font-medium text-(--pb-text-3)"
      >
        {@note}
      </span>
    </span>
    """
  end

  # What the mode does, and for a group inside another, whose step it is.
  defp mode_hint(mode, inside, rules) do
    summary =
      case Plugins.fetch(:group_modes, mode) do
        {:ok, module} -> module.info().summary
        :error -> nil
      end

    [
      summary,
      inside && gettext("Runs as one step of {$group}.", group: inside),
      rules != "" && gettext("Its rules: {$rules}.", rules: rules)
    ]
    |> Enum.reject(&(&1 in [nil, false]))
    |> Enum.join(" ")
  end

  defp badge_name(badge, ""), do: badge
  defp badge_name(badge, hint), do: "#{badge}: #{hint}"

  attr(:edge, :map, required: true)
  attr(:selected?, :boolean, default: false)

  @doc """
  The words on a pipe (`label_text/1`) after its mark: the diamond, or for a loop and an
  extension's kind the kind's icon. A chosen pipe with no words, the one plain pipe out of its
  group, shows a quiet "Always", so its badge is there to press (the builder draws the caret after
  it). Beside a condition or an answer it says "Otherwise", chosen or not (`label_text/2`).
  """
  def pipe_label(assigns) do
    kind = (Map.get(assigns.edge, :data) || %{})["kind"] || "always"
    text = label_text(assigns.edge, assigns[:siblings] || [])

    assigns =
      assign(assigns,
        text: text,
        title: full_words(assigns.edge, text),
        ghost?: text in [nil, ""] and assigns.selected?,
        icon: kind_icon(kind)
      )

    ~H"""
    <span :if={@ghost?} data-testid="pipe-ghost" class="opacity-70">{gettext("Always")}</span>
    <span
      :if={not @ghost?}
      class="inline-flex items-center gap-1.5"
      data-testid="pipe-words"
      title={@title}
    >
      <Components.glyph :if={@icon} name={@icon} size={11} stroke="2.2" />
      <svg
        :if={is_nil(@icon)}
        width="11"
        height="11"
        viewBox="0 0 24 24"
        aria-hidden="true"
        class="fill-none stroke-current [stroke-linecap:round] [stroke-linejoin:round] [stroke-width:2.2]"
      >
        <path d="M12 3l9 9-9 9-9-9z" />
      </svg>
      {@text}
    </span>
    """
  end

  # Beside condition lines out of its group (`siblings`, the lines leaving it, which the builder
  # hands the badge), or a line of one label of its last step, the plain line reads "Otherwise", and
  # each condition line its place, the order a run tries them in: "2. Rejected". Read as the badge
  # draws, so it never goes stale.
  defp in_paths(text, kind, %{siblings: [_ | _] = siblings, edge: edge}) do
    %{before: before, after: later} = Document.paths(%{edges: siblings}, edge)

    case {kind, before + later, text} do
      {"always", beside, words} when words in [nil, ""] ->
        if beside > 0 or Enum.any?(siblings, &of_a_label?/1),
          do: gettext("Otherwise"),
          else: words

      {"condition", 0, text} ->
        text

      {"condition", _some, words} when is_binary(words) ->
        PipeKind.fit("#{before + 1}. #{words}")

      {_kind, _count, text} ->
        text
    end
  end

  defp in_paths(text, _kind, _assigns), do: text

  defp of_a_label?(%{on: on} = edge),
    do: is_binary(on) and (Map.get(edge, :data) || %{})["kind"] == "success"

  # A meet's whole words ("Joins <group>") when its badge cut them, for the badge's title.
  defp full_words(edge, text) do
    case (Map.get(edge, :data) || %{})["target"] do
      target when is_binary(target) and target != "" ->
        full = Meet.words(target)
        if full != text, do: full

      _none ->
        nil
    end
  end

  @diamond ~w(always condition success failure)

  defp kind_icon(kind) when kind in @diamond, do: nil

  defp kind_icon(kind) do
    with {:ok, module} <- Plugins.fetch(:pipe_kinds, kind),
         icon when is_binary(icon) <- module.info().icon,
         path when is_binary(path) <- Icons.path(icon) do
      icon
    else
      _none -> nil
    end
  end

  @doc """
  The words `pipe_label/1` draws on `edge`: a loop's name and its cap ("Redo, max 3", or "Go back,
  max 3" when it has no name), read from the edge each time so the cap always shows; any other
  pipe's label.
  """
  @spec label_text(map()) :: String.t() | nil
  def label_text(%{max_visits: cap} = edge) when is_integer(cap) do
    data = Map.get(edge, :data) || %{}

    case data["name"] do
      name when is_binary(name) and name != "" ->
        Document.pipe_label(%{
          "label" => name,
          "max_visits" => cap,
          "at_cap" => data["at_cap"]
        })

      _unnamed ->
        Map.get(edge, :label) ||
          Document.pipe_label(%{"max_visits" => cap, "at_cap" => data["at_cap"]})
    end
  end

  def label_text(edge), do: Map.get(edge, :label)

  @doc """
  The words `pipe_label/1` draws on `edge` among `siblings`, the pipes that leave its group: the
  builder asks whether a pipe with no label of its own has some, as the "Otherwise" beside a
  condition or an answer of its last step does, and draws its badge then.
  """
  @spec label_text(map(), [map()]) :: String.t() | nil
  def label_text(edge, siblings) do
    kind = (Map.get(edge, :data) || %{})["kind"] || "always"
    edge |> label_text() |> in_paths(kind, %{siblings: siblings, edge: edge})
  end

  @doc """
  The rule a pipe's words (`label_text/1`) leave out: a Lua loop's "while: <expression>" and a
  named condition's rule (`MishkaAutomationWeb.Builder.PipeRail.rule_words/1`). `nil` when the
  words already are the rule, as an unnamed condition's badge is, or when the pipe has none.
  """
  @spec rule_text(map()) :: String.t() | nil
  def rule_text(edge) do
    rule =
      (Map.get(edge, :data) || %{})
      |> Shapes.to_data()
      |> PipeRail.rule_words()

    left_out(rule, label_text(edge))
  end

  defp left_out(nil, _words), do: nil

  defp left_out(rule, words) do
    case PipeKind.fit(rule) == words do
      true -> nil
      false -> rule
    end
  end
end
