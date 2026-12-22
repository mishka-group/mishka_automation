# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.PipeMenu do
  @moduledoc """
  The workflow builder's menu on a pipe, on the builder's `builder:context:actions` registry: a
  press on a line, a right press, Enter or Space on a focused line, or a long press on a phone
  opens it, and it opens by itself on a line just drawn, the focus in its first field.

  Its first section, "What is this path?", names the line and colours it:

    * "Name this path" (`pipe_name`, a text field, `config.input: :text`) opens with the line's
      name; Enter saves the typed words as its name, its kind and colour kept. Its chips are the
      quick picks Success, Reject and Otherwise (`quick_picks/1`), each one press that names the
      line and sets its kind and colour together: Success a green success path where the step
      before it has outcomes, else a green condition line; Reject the red failure path, else the
      group's Otherwise line in red while it has none, else a red condition line; Otherwise the
      grey Otherwise line (`MishkaAutomationWeb.Builder.Document.name_path/4`). On a line that
      leaves a step whose outcomes are its own labels (a classify step), a chip for each label no
      other line follows yet comes first, and a press makes the line that label's path.
    * "Colour" (`pipe_colour`, a row of dots, `config.choices_as: :dots`) offers the palette
      (`MishkaAutomation.PipeColour.palette/0`, the loop's amber left out), the line's colour
      checked.
    * "Custom colour…" (`pipe_colour_custom`, `config.input: :colour`) takes any `#rrggbb`
      colour; one close to the loop's amber is kept with a note
      (`MishkaAutomation.PipeColour.near_loop?/1`).

  Both colour items save `MishkaAutomationWeb.Builder.Document.recolour/4`, the change the Pipe
  tab's Colour field saves too. None shows on a loop line or a line that joins another line. A
  line made a condition with nothing in When yet answers
  `{:ops, ops, label, {:inspect, {:edge, id}, field}}`: the builder makes the change and opens
  the Pipe tab with the focus in When (`MishkaAutomation.Builder.PipeRule.field_id/1`).

  Then "Pipe kind" has one item per pipe kind ("Make it the success
  path", "Make it the failure path", "Make it a condition", "Make it Otherwise"), each in its kind's
  colour (`config.tone`, drawn by the builder in the workflow's edge colours) and icon, with the
  pipe's own kind checked; the builder's Edit settings, Add a step here and Remove follow.

  Only the kinds the pipe may be where it stands show
  (`MishkaAutomationWeb.Builder.Document.pipe_kinds/3`, the same rule the Pipe tab offers by): a
  pipe out of a group whose last step has no outcomes is offered no success or failure path. A
  pipe back stays a loop and a pipe that joins another line is made by drawing it across lines
  and stays one, so neither kind has an item of its own (`MishkaAutomation.PipeKind.back?/1`,
  `MishkaAutomation.PipeKind.meets?/1`), and a pipe back shows none of the kinds but "Make it a
  loop", checked. Each item's words are its kind's
  (`MishkaAutomation.PipeKind.make_words/1`), and its `run` makes the pressed pipe that kind as
  one undo step (`MishkaAutomationWeb.Builder.Document.convert/5`), the same change the Pipe tab
  saves, or says the kind's sentence when the pipe cannot be it.

  After them, "Make it a loop" (`pipe_loop`, in the loop's colour) makes a loop over the line in
  one press, with no form: a new pipe from the line's target group back to its source group with
  the "+ Loop" form's defaults ("Redo", at most 3 runs, no condition), the same op the form makes,
  as one undo step, and a toast with Undo and Edit settings, which chooses the new loop and opens
  its settings (`MishkaAutomationWeb.Builder.Document.loop_back/4`). On a loop line it is checked and does
  nothing, the builder's Edit settings and Remove beside it. Where the editor's rules take no loop
  over the line it is off, and a muted row under it says why. When the line is offered no success
  path or no failure path, a muted row that cannot be pressed says why too: "Success and failure
  paths need a step before this line that can succeed or fail."

  The groups a loop may go back to make a submenu ("Make it a loop ›"): `config.choices` is `{MishkaAutomation.Hooks.PipeMenu, :loop_choices}`,
  asked as `config.shown` is (with `action`, `type`, `id`, `document` and `ctx`), and it answers
  `[{group_id, name}]`, the line's source group first, only the groups the editor's rules take a
  loop back to (`MishkaAutomationWeb.Builder.Document.loop_choices/3`). A press on one hands
  `run/1` its id as `choice` (`%{action: "pipe_loop", choice: group_id, ...}`); with no `choice`,
  the loop goes back to the first of them, the line's source group whenever a loop may go there.

  The core's kinds and an extension's on `automation:pipe_kinds` are offered alike: every item's
  `run` is `run/1`, its `config.shown` is `shown?/1` and its `config.checked` is `checked?/1`,
  which read the pressed item's key (`pipe_kind:<key>`) from the `action` the builder hands them.
  The pipe's own, checked kind pressed changes nothing and adds no History row.
  """
  use MishkaInstaller.Event.Hook, event: "builder:context:actions", initial: %{priority: 50}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.PipeRule
  alias MishkaAutomation.{PipeColour, PipeKind, Plugins}
  alias MishkaAutomationWeb.Builder.{Document, Helpers, WorkflowKind}
  alias MishkaCmsBuilderWeb.Live.KindHost
  alias MishkaCmsCore.Builder.Descriptor

  @menu_icons %{"loop" => "refresh", "flow" => "arrow_right"}

  @taken_note gettext_noop("A loop already goes back over this line. Choose it to change it.")
  @refused_note gettext_noop("The editor's rules take no loop over this line.")
  @paths_note gettext_noop(
                "Success and failure paths need a step before this line that can succeed or fail."
              )

  @impl true
  def call(%{actions: actions} = payload),
    do: {:reply, %{payload | actions: actions ++ entries()}}

  def call(payload), do: {:reply, payload}

  @doc """
  The menu's items, one per pipe kind but those for a pipe back (the loop) or across lines (the
  meet), in the kinds' order, under the "Pipe kind" heading and before the builder's own items.
  """
  @spec entries() :: [Descriptor.t()]
  def entries do
    path = path_entries()

    kinds =
      :pipe_kinds
      |> Plugins.all()
      |> Enum.reject(&(PipeKind.back?(&1) or PipeKind.meets?(&1)))
      |> Enum.with_index(length(path) + 1)
      |> Enum.map(fn {kind, index} -> entry(kind, index) end)

    at = length(path) + length(kinds)

    path ++
      kinds ++
      [
        loop_entry(at + 1),
        note_entry("pipe_loop_taken", at + 2, @taken_note),
        note_entry("pipe_loop_refused", at + 3, @refused_note),
        note_entry("pipe_paths_hint", at + 4, @paths_note)
      ]
  end

  # "What is this path?": the line's name with its quick picks, its colour as a row of dots, and a
  # colour of its own, first in the menu, where the focus starts on a line just drawn.
  defp path_entries do
    [
      path_entry("pipe_name", 1, gettext_noop("Name this path"), "text", %{
        input: :text,
        placeholder: gettext_noop("Name this path"),
        choices: {__MODULE__, :quick_picks},
        picked: {__MODULE__, :picked}
      }),
      path_entry("pipe_colour", 2, gettext_noop("Colour"), "drop", %{
        choices_as: :dots,
        choices: {__MODULE__, :colours},
        picked: {__MODULE__, :picked}
      }),
      path_entry("pipe_colour_custom", 3, gettext_noop("Custom colour…"), "drop", %{
        input: :colour,
        picked: {__MODULE__, :picked}
      })
    ]
  end

  defp path_entry(key, priority, label, icon, config) do
    {:ok, entry} =
      Descriptor.builder(%{
        kind: :context_action,
        key: key,
        label: label,
        icon: icon,
        group: gettext_noop("What is this path?"),
        priority: priority,
        run: {__MODULE__, :run},
        config: Map.merge(%{on: [:edge], shown: {__MODULE__, :shown?}}, config),
        editors: [WorkflowKind.key()]
      })

    entry
  end

  defp loop_entry(priority) do
    {:ok, entry} =
      Descriptor.builder(%{
        kind: :context_action,
        key: "pipe_loop",
        label: gettext_noop("Make it a loop"),
        icon: "refresh",
        group: gettext_noop("Pipe kind"),
        priority: priority,
        run: {__MODULE__, :run},
        config: %{
          on: [:edge],
          tone: "loop",
          shown: {__MODULE__, :shown?},
          checked: {__MODULE__, :checked?},
          disabled: {__MODULE__, :disabled?},
          choices: {__MODULE__, :loop_choices}
        },
        editors: [WorkflowKind.key()]
      })

    entry
  end

  # A muted row that cannot be pressed, under the kinds, saying why one is missing or off.
  defp note_entry(key, priority, words) do
    {:ok, entry} =
      Descriptor.builder(%{
        kind: :context_action,
        key: key,
        label: words,
        icon: "info",
        group: gettext_noop("Pipe kind"),
        priority: priority,
        run: {__MODULE__, :run},
        config: %{on: [:edge], disabled: true, shown: {__MODULE__, :shown?}},
        editors: [WorkflowKind.key()]
      })

    entry
  end

  defp entry(kind, index) do
    info = kind.info()

    {:ok, entry} =
      Descriptor.builder(%{
        kind: :context_action,
        key: "pipe_kind:" <> info.key,
        label: PipeKind.make_words(kind),
        icon: Map.get(@menu_icons, info.icon, info.icon),
        group: gettext_noop("Pipe kind"),
        priority: index,
        run: {__MODULE__, :run},
        config: %{
          on: [:edge],
          pipe_kind: info.key,
          tone: info.tone,
          shown: {__MODULE__, :shown?},
          checked: {__MODULE__, :checked?}
        },
        editors: [WorkflowKind.key()]
      })

    entry
  end

  @doc """
  Whether an item shows on the pressed pipe (`action`): a kind's (`pipe_kind:<key>`) when the pipe
  may be that kind where it stands (`MishkaAutomationWeb.Builder.Document.pipe_kinds/3`), its own
  kind among them; "Make it a loop" on every line; the row that says a loop is taken or refused
  when "Make it a loop" is off for that reason; the row about the success and failure paths on a
  line inside a trigger's line that is offered neither or only one of them.
  """
  @spec shown?(map()) :: boolean()
  def shown?(%{action: "pipe_kind:" <> key} = target),
    do: key in Enum.map(kinds_here(target), &Plugins.key/1)

  def shown?(%{action: "pipe_" <> part} = target)
      when part in ["name", "colour", "colour_custom"],
      do:
        target |> kinds_here() |> Enum.any?() and not loop_line?(target) and
          not meet_line?(target)

  def shown?(%{action: "pipe_loop_taken"} = target), do: loop_off(target) == :taken
  def shown?(%{action: "pipe_loop_refused"} = target), do: loop_off(target) == :refused

  def shown?(%{action: "pipe_paths_hint"} = target) do
    kinds = kinds_here(target)
    keys = Enum.map(kinds, &Plugins.key/1)

    kinds != [] and not Enum.any?(kinds, &(PipeKind.back?(&1) or PipeKind.meets?(&1))) and
      not ("success" in keys and "failure" in keys)
  end

  def shown?(_target), do: true

  @doc """
  Whether the pressed pipe is the kind its item names (`action`, `pipe_kind:<key>`) already, or,
  for "Make it a loop" (`pipe_loop`), a loop.
  """
  @spec checked?(map()) :: boolean()
  def checked?(%{action: "pipe_kind:" <> key, type: :edge, id: id, document: %{} = document}),
    do: match?(%{"kind" => ^key}, Document.pipe_of(document, id))

  def checked?(%{action: "pipe_loop"} = target), do: loop_line?(target)

  def checked?(_target), do: false

  @doc """
  The quick picks of "Name this path", `[{id, words, tone}]`, each a chip in its colour: the
  labels of the step the line leaves, where it has its own (a classify step's), then Success,
  Reject and Otherwise (`MishkaAutomationWeb.Builder.Document.quick_picks/3`).
  """
  @spec quick_picks(map()) :: [{String.t(), String.t(), String.t()}]
  def quick_picks(%{type: :edge, id: id, document: %{} = document}),
    do: Document.quick_picks(document, id)

  def quick_picks(_target), do: Document.quick_picks()

  @doc """
  The colours of the row of dots, `[{tone, name, tone}]`: the palette a person may pick
  (`MishkaAutomation.PipeColour.palette/0`), the loop's amber left out.
  """
  @spec colours(map()) :: [{String.t(), String.t(), String.t()}]
  def colours(_target),
    do: Enum.map(PipeColour.palette(), fn {tone, name} -> {tone, name, tone} end)

  @doc """
  What the path items show as set on the pressed pipe: its name in "Name this path", its colour
  in the row of dots (a tone, or its own `"#rrggbb"`), and its own colour in "Custom colour…".
  """
  @spec picked(map()) :: String.t() | nil
  def picked(%{action: "pipe_name", type: :edge, id: id, document: %{} = document}),
    do: (Document.pipe_of(document, id) || %{})["label"]

  def picked(%{action: "pipe_colour", type: :edge, id: id, document: %{} = document}),
    do: document |> tone_of(id) |> then(&(&1 && to_string(&1)))

  def picked(%{action: "pipe_colour_custom", type: :edge, id: id, document: %{} = document}) do
    tone = document |> tone_of(id) |> to_string()
    if PipeColour.hex?(tone), do: tone
  end

  def picked(_target), do: nil

  defp tone_of(document, id),
    do:
      Enum.find_value(document.edges, &(Helpers.field(&1, :id) == id && Helpers.field(&1, :tone)))

  @doc """
  Whether "Make it a loop" is off on the pressed pipe: on a line that is not a loop, when the
  editor's rules take no loop back from its target group (`loop_choices/1` is empty).
  """
  @spec disabled?(map()) :: boolean()
  def disabled?(target), do: loop_off(target) != :on

  @doc """
  The groups a loop made on the pressed pipe may go back to, `[{group_id, name}]`, the line's
  source group first (`MishkaAutomationWeb.Builder.Document.loop_choices/3`); none on a loop line.
  """
  @spec loop_choices(map()) :: [{String.t(), String.t()}]
  def loop_choices(%{type: :edge, id: id, document: %{} = document} = target) do
    case loop_line?(target) do
      true -> []
      false -> Document.loop_choices(document, id, Map.get(target, :ctx) || %{})
    end
  end

  def loop_choices(_target), do: []

  defp loop_off(%{type: :edge, id: id, document: %{} = document} = target) do
    cond do
      loop_line?(target) -> :on
      loop_choices(target) != [] -> :on
      taken?(document, id) -> :taken
      true -> :refused
    end
  end

  defp loop_off(_target), do: :refused

  # A pipe from the line's target back to its source is there already.
  defp taken?(document, id) do
    case Document.pipe_of(document, id) do
      %{"from" => from, "to" => to} ->
        Enum.any?(document.edges, fn edge ->
          Map.take(Document.pipe_of(edge), ~w(from to)) == %{"from" => to, "to" => from}
        end)

      nil ->
        false
    end
  end

  defp kinds_here(%{type: :edge, id: id, document: %{} = document} = target) do
    ctx = Map.get(target, :ctx) || %{}
    Document.pipe_kinds(document, id, %{actor: ctx[:actor], site_id: Document.site_of(ctx)})
  end

  defp kinds_here(_target), do: []

  # A loop line is one the kinds of a pipe back are offered for, its own among them.
  defp loop_line?(target), do: target |> kinds_here() |> Enum.any?(&PipeKind.back?/1)

  defp meet_line?(target), do: target |> kinds_here() |> Enum.any?(&PipeKind.meets?/1)

  @doc """
  Makes the pressed pipe the kind its item names (`action`, `pipe_kind:<key>`), or, for "Make it
  a loop" (`pipe_loop`), adds the loop over it, back to `choice` when the payload names one.
  """
  @spec run(map()) ::
          {:ops, [map()], String.t()}
          | {:ops, [map()], String.t(), {:inspect, {:edge, String.t()}, String.t()}}
          | {:inspect, {:edge, String.t()}, String.t()}
          | :none
          | {:error, String.t()}
  def run(%{action: "pipe_kind:" <> key} = payload), do: make(payload, key)

  def run(%{action: "pipe_name", target: {:edge, id}, name: name} = payload) when is_binary(name),
    do:
      payload
      |> Map.get(:document)
      |> Document.name_path(id, name, extra(payload))
      |> told(payload, id)

  def run(%{action: "pipe_colour", target: {:edge, id}, choice: tone} = payload)
      when is_binary(tone),
      do: Document.recolour(payload.document, id, tone)

  def run(%{action: "pipe_colour_custom", target: {:edge, id}, colour: colour} = payload)
      when is_binary(colour) do
    with {:ops, _ops, _said} = made <- Document.recolour(payload.document, id, colour) do
      if PipeColour.near_loop?(colour) and not loop_line?(target_of(payload, id)),
        do:
          KindHost.flash(
            :info,
            gettext(
              "This colour is close to the loop's amber, so the line may read as a loop. It is kept."
            )
          )

      made
    end
  end

  def run(%{action: "pipe_loop", target: {:edge, id}} = payload), do: loop_back(payload, id)
  def run(_payload), do: :none

  # "Make it a loop": the loop back from the line's target, to `choice` or to its source group,
  # said with Undo and Edit settings once its ops are handed to the builder; nothing on a loop line.
  defp loop_back(%{document: document} = payload, id) do
    ctx = Map.get(payload, :ctx) || %{}
    target = %{type: :edge, id: id, document: document, ctx: ctx}

    with false <- loop_line?(target),
         {:ok, %{ops: ops, label: label, said: said, id: loop}} <-
           Document.loop_back(document, id, Map.get(payload, :choice), ctx) do
      KindHost.flash(:info, said,
        undo: true,
        action: {gettext("Edit settings"), {:inspect, {:edge, loop}, PipeRule.field_id(loop)}}
      )

      {:ops, ops, label}
    else
      true -> :none
      {:error, sentence} -> {:error, sentence}
    end
  end

  defp make(%{target: {:edge, id}, document: document} = payload, key) do
    case Document.pipe_of(document, id) do
      %{"kind" => "condition", "condition" => nil} when key == "condition" ->
        {:inspect, {:edge, id}, PipeRule.field_id(id)}

      %{"kind" => ^key} ->
        :none

      _other ->
        document |> Document.convert(id, key, %{}, extra(payload)) |> told(payload, id)
    end
  end

  defp make(_payload, _key), do: :none

  defp extra(payload) do
    ctx = Map.get(payload, :ctx) || %{}
    %{actor: ctx[:actor], site_id: Document.site_of(ctx), workflow_id: ctx[:id]}
  end

  defp target_of(payload, id),
    do: %{type: :edge, id: id, document: payload.document, ctx: Map.get(payload, :ctx) || %{}}

  # A line made a condition with nothing in When yet opens the Pipe tab with the focus in When,
  # so the draft's problem is never a surprise.
  defp told({:ops, ops, said} = made, payload, id) do
    case condition_left?(ops, payload.document, id) do
      true -> {:ops, ops, said, {:inspect, {:edge, id}, PipeRule.field_id(id)}}
      false -> made
    end
  end

  defp told(other, _payload, _id), do: other

  defp condition_left?(ops, document, id) do
    Enum.any?(
      ops,
      &match?(%{"kind" => "set_data", "path" => ["kind"], "value" => "condition"}, &1)
    ) and
      is_nil((Document.pipe_of(document, id) || %{})["condition"])
  end
end
