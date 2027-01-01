# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Library do
  @moduledoc """
  The workflow builder's library (#33) and what it shows for a step type: its icon, the colour of
  its tile, and the small line under a step's name on the canvas. Every step type registered on
  `"automation:step_types"` (`MishkaAutomation.Plugins`) is drawn from here, an extension's as
  well as the core's.

  `steps/1` is the Steps tab of the library: every step type, in the section of the step family
  that claims it (`MishkaAutomation.StepFamily.claim/2`), the families in their order and the step
  types in theirs, then "Other steps" for the ones no family claims. A family that claims none is
  not shown; the steps a group's rules make (`MishkaAutomation.StepFamily.made?/1`) are not
  offered. The Triggers
  family also holds the ways a workflow starts (`MishkaAutomationWeb.Builder.TriggerPart`): a tile
  there sets the workflow's trigger, it adds no step. A step type turned off on the workflow's site
  (`MishkaAutomation.StepTypeSwitch`) is not offered (`MishkaAutomation.StepType.usable/1`).

  The Tools and Skills tabs are drawn by whoever adds them on `builder:components`
  (`tools?/1`, `skills?/1`), so the library names no AI module.

  Run a Lua script is shown to a person without the script permission
  (`MishkaAutomation.Resources.Validations.ScriptWriter`) in muted colours, pressed rather than
  dragged, with the reason as its hint: a press says that sentence and adds nothing
  (`MishkaAutomationWeb.Builder.Document.new_node/3`).

  A family may name the steps it will hold and does not yet
  (`c:MishkaAutomation.StepFamily.later/0`): they are drawn the same muted way and say that they come later.

  Fan out, For each and Join are the steps a Together or For each group compiles to
  (`MishkaAutomation.Workflow.Parts`). They stay in the library for a graph drawn by hand, and
  their tiles' hint and their Setup say so (`by_hand_note/1`): for most flows a group's own mode
  and its Done when do the same.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Plugins, StepFamily, StepType}
  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaAutomation.Workflow.Answerers
  alias MishkaAutomationWeb.Builder.TriggerPart
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Design.Icons
  alias MishkaCmsCore.Builder.Events

  @icons %{
    "http" => "globe",
    "health_check" => "check",
    "delay" => "clock",
    "condition" => "branch",
    "approval" => "user",
    "question" => "chat",
    "fan_out" => "split",
    "for_each" => "list",
    "join" => "route",
    "flow.log" => "doc",
    "flow.answer" => "reply",
    "cms.notify" => "bell",
    "data.transform" => "wand",
    "cms.send_email" => "mail",
    "cms.tool_call" => "plug",
    "ai.extract" => "list",
    "ai.classify" => "list",
    "ai.answer" => "book",
    "agent.session" => "code",
    "team.give" => "users"
  }

  @tones %{ai: "ai", agent: "ai", human: "human", check: "checks"}

  # The design's library tones: the tile's background and its ink.
  @colours %{
    trigger: {"var(--pb-success-soft-4)", "var(--pb-success)"},
    action: {"var(--pb-fill)", "var(--pb-text-3)"},
    ai: {"var(--pb-focus-soft-2)", "var(--pb-focus)"},
    checks: {"var(--pb-focus-cool-soft)", "var(--pb-focus-cool)"},
    message: {"var(--pb-focus-cool-soft)", "var(--pb-focus-cool)"},
    human: {"var(--pb-warning-soft-5)", "var(--pb-warning-6)"},
    cms: {"var(--pb-warning-soft-6)", "var(--pb-warning-6)"}
  }

  @doc """
  The Steps tab: one entry per step type offered, each `%{type, label, icon, section,
  section_label, tile, ink, line, words}`, where `section` is the family's key and `words` are the
  other names people know it by (`MishkaAutomation.Plugins.asked_by/1`), which the search reads. The
  builder's palette (`MishkaCmsCore.Builder.Kind`, `palette`) calls it with the editor's ctx.
  """
  @spec steps(map()) :: [map()]
  def steps(ctx) do
    families = Plugins.all(:step_families)

    by_family =
      ctx
      |> site()
      |> StepType.usable()
      |> Enum.map(&Map.put(&1.info(), :words, Plugins.asked_by(&1)))
      |> Enum.reject(&StepFamily.made?/1)
      |> Enum.group_by(&StepFamily.claim(&1, families))

    writer? = ScriptWriter.writer?(ctx[:actor])

    for section <- families ++ [nil],
        entry <-
          own(section) ++
            (by_family
             |> Map.get(section, [])
             |> Enum.map(
               &(&1
                 |> step_entry()
                 |> unclaimed(section, &1, families)
                 |> locked(writer?))
             )
             |> with_later(section)) do
      {key, label, tone} = section_of(section)
      {tile, ink} = Map.get(@colours, tone, @colours.action)

      entry
      |> Map.merge(%{section: key, section_label: label, tile: tile, ink: ink})
      |> muted()
    end
  end

  @doc "The Tools and Skills tabs' own entries: none, a `builder:components` plugin adds theirs."
  @spec added(map()) :: []
  def added(_ctx), do: []

  @doc "Whether the Library shows its Tools tab (`drawn?/1`)."
  @spec tools?(map()) :: boolean()
  def tools?(_ctx), do: drawn?("tools")

  @doc "Whether the Library shows its Skills tab (`drawn?/1`)."
  @spec skills?(map()) :: boolean()
  def skills?(_ctx), do: drawn?("skills")

  @doc """
  Whether a plugin on `builder:components` draws the body of the library tab `tab`
  (`MishkaCmsBuilderWeb.Live.KindParts.drawn/2`).
  """
  @spec drawn?(String.t()) :: boolean()
  def drawn?(tab), do: Enum.any?(Events.collect(:components, []), &(&1.group == tab))

  # An entry of Other steps says why it is there.
  defp unclaimed(entry, nil, info, families),
    do: %{entry | line: entry.line <> " " <> StepFamily.unclaimed_text(info, families)}

  defp unclaimed(entry, _family, _info, _families), do: entry

  # A family's section, or Other steps for the step types no family claims
  # (`MishkaAutomation.StepFamily.claim/2`).
  defp section_of(nil), do: {"other", gettext("Other steps"), :action}

  defp section_of(family) do
    info = family.info()
    {info.key, info.label, info.tone}
  end

  # The steps a family will hold (`c:MishkaAutomation.StepFamily.later/0`), each ahead of the step
  # type it names, else last. A family whose steps are all turned off shows none.
  defp with_later([_one | _more] = entries, family) when not is_nil(family) do
    case function_exported?(family, :later, 0) do
      true -> Enum.reduce(family.later(), entries, &put_later/2)
      false -> entries
    end
  end

  defp with_later(entries, _family), do: entries

  defp put_later(%{line: line} = later, entries) do
    entry = %{
      type: "later." <> later.key,
      label: later.label,
      icon: later.icon,
      svg: Icons.path(later.icon),
      line: line,
      pick: false,
      locked: line,
      drag_tip: line,
      badge: gettext("Later")
    }

    at = Enum.find_index(entries, &(&1.type == later[:before])) || length(entries)
    List.insert_at(entries, at, entry)
  end

  # Run a Lua script, for a person who may not write Lua: pressed, never dragged, saying why.
  defp locked(%{type: type} = entry, false) do
    case type == Plugins.key(MishkaAutomation.StepType.Script) do
      true ->
        sentence = ScriptWriter.refusal()
        Map.merge(entry, %{pick: false, locked: sentence, line: sentence, drag_tip: sentence})

      false ->
        entry
    end
  end

  defp locked(entry, _writer?), do: entry

  defp muted(%{locked: _sentence} = entry),
    do: %{entry | tile: "var(--pb-fill)", ink: "var(--pb-text-disabled)"}

  defp muted(entry), do: entry

  # A master edits a workflow of any site: the library is the workflow's site's.
  defp site(%{site_id: site_id}) when is_binary(site_id), do: site_id

  defp site(%{id: id}) when is_binary(id) do
    case Ash.get(MishkaAutomation.Workflow, id, action: :read_any, authorize?: false) do
      {:ok, workflow} -> workflow.site_id
      _gone -> nil
    end
  end

  defp site(_ctx), do: nil

  # The Triggers family holds the ways a workflow starts, which set its trigger
  # (`MishkaAutomationWeb.Builder.TriggerPart`) rather than add a step.
  defp own(nil), do: []

  defp own(family) do
    case Plugins.key(family) do
      "triggers" -> TriggerPart.entries()
      _other -> []
    end
  end

  defp step_entry(info) do
    %{
      type: info.key,
      label: info.label,
      icon: icon(info.key),
      svg: Icons.path(icon(info.key)),
      line: hinted(info.summary, by_hand_note(info.key)),
      words: info.words
    }
  end

  defp hinted(summary, nil), do: summary
  defp hinted(summary, note), do: summary <> " " <> note

  @doc """
  When to use a step type that a group's own options already give, or `nil` for any other: Fan
  out, For each and Join are for a graph drawn by hand; for most flows a group's Together or For
  each item and its Done when do the same.
  """
  @spec by_hand_note(String.t()) :: String.t() | nil
  def by_hand_note("fan_out"),
    do:
      gettext(
        "For most flows, set a group to Together and use its Done when; this tile is for drawing the graph by hand."
      )

  def by_hand_note("for_each"),
    do:
      gettext(
        "For most flows, set a group to For each item and use its Done when; this tile is for drawing the graph by hand."
      )

  def by_hand_note("join"),
    do:
      gettext(
        "For most flows, a Together or For each group joins by itself with its Done when; this tile is for drawing the graph by hand."
      )

  def by_hand_note(_type), do: nil

  @doc "The tile colours `{background, ink}` of a tone `tone/1` gives."
  @spec colours(String.t()) :: {String.t(), String.t()}
  def colours(tone) do
    key = Enum.find(Map.keys(@colours), &(Atom.to_string(&1) == tone)) || :action
    Map.fetch!(@colours, key)
  end

  @doc "The design icon of a step type: its own, else its kind's."
  @spec icon(String.t() | nil) :: String.t()
  def icon(type) do
    case Map.fetch(@icons, type) do
      {:ok, icon} -> icon
      :error -> kind_icon(type)
    end
  end

  defp kind_icon(type) do
    case kind(type) do
      nil -> "bolt"
      kind -> Design.step_kind(kind).icon
    end
  end

  @doc "The colour of a step type's tile: `ai`, `human`, `checks` or `action`."
  @spec tone(String.t() | nil) :: String.t()
  def tone(type), do: Map.get(@tones, kind(type), "action")

  @doc "The kind of a step type (`MishkaAutomation.StepType`), or `nil` when it is not installed."
  @spec kind(String.t() | nil) :: MishkaAutomation.StepType.kind() | nil
  def kind(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).kind
      :error -> nil
    end
  end

  @doc """
  The small line under a step's name, read from the step as the draft holds it (`"type"`,
  `"settings"`, `"retry"`): `Missing step type: gone.step` when no installed extension runs its
  type (`installed?/1`), `new · not set up yet` while its settings are not all it needs
  (`set_up?/2`, `people` those the workflow names to answer its cards), then its type's name, and how often it is tried again when it fails only when the
  step sets that itself (`Wait · 2 retries`); otherwise the workflow's "When a step fails" decides. A
  type whose outcomes come from its settings says how many go on (`Classify · 3 answers go on`), and a step
  with skills, a coding agent's too, names them (`Coding agent · skills: house-style, tone`). A step
  still named as its type says what the type does instead.
  """
  @spec line(map(), [String.t()]) :: String.t()
  def line(step, people \\ []) do
    set_up? = set_up?(step, people)

    case {installed?(step["type"]), set_up?, get_in(step, ["retry", "max_attempts"])} do
      {false, _set_up?, _attempts} ->
        gettext("Missing step type: {$type}", type: step["type"])

      {true, false, _attempts} ->
        gettext("new · not set up yet")

      {true, true, attempts} when is_integer(attempts) and attempts > 1 ->
        retries =
          gettext(
            ".input {$count :number}\n.match $count\none {{1 retry}}\n* {{{$count} retries}}",
            count: attempts - 1
          )

        step |> named_line() |> Kernel.++([retries]) |> Enum.join(" · ")

      {true, true, _attempts} ->
        step |> named_line() |> Enum.join(" · ")
    end
  end

  defp named_line(step),
    do: [kind_words(step)] ++ answer_words(answers(step)) ++ skill_words(step)

  defp answer_words([]), do: []

  defp answer_words(answers) do
    [
      gettext(
        ".input {$count :number}\n.match $count\none {{1 answer goes on}}\n* {{{$count} answers go on}}",
        count: length(answers)
      )
    ]
  end

  defp skill_words(%{"settings" => %{"skills" => [_one | _more] = skills}}) do
    [
      gettext(
        ".input {$count :number}\n.match $count\none {{skill: {$names}}}\n* {{skills: {$names}}}",
        count: length(skills),
        names: Enum.join(skills, ", ")
      )
    ]
  end

  defp skill_words(_none), do: []

  defp kind_words(%{"type" => type} = step) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> beside(module.info(), step["name"])
      :error -> type
    end
  end

  defp beside(%{label: name, summary: summary}, name), do: summary
  defp beside(%{label: label}, _name), do: label

  @doc """
  The answers of `step` (as the draft holds it) that go on to what comes after it, for a type whose
  outcomes come from its settings (`MishkaAutomation.StepType.own_outcomes/2`); none for any other.
  """
  @spec answers(map()) :: [String.t()]
  def answers(%{"type" => type} = step) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> StepType.own_outcomes(module, step["settings"])
      :error -> []
    end
  end

  @doc """
  Whether an installed extension runs the step type `type` (`MishkaAutomation.Plugins`). A step
  of a type that is not installed is drawn as a "Missing step type" card, the Audit flags it
  (`step_type`) and a run refuses it.
  """
  @spec installed?(String.t() | nil) :: boolean()
  def installed?(type), do: match?({:ok, _module}, Plugins.fetch(:step_types, type))

  @doc """
  Whether `step` (as the draft holds it) is set up: the check the Audit's draft makes of its
  settings (`MishkaAutomation.Workflow.Definition.settings_ok?/2`), where one that names nobody to
  answer its cards asks `people`, the workflow's (`MishkaAutomation.Workflow.Answerers`). A step
  type that is not installed counts as set up; the draft's problems say the rest.
  """
  @spec set_up?(map(), [String.t()]) :: boolean()
  def set_up?(%{"type" => type} = step, people \\ []) do
    settings = Answerers.fill(step, people)["settings"] || %{}
    MishkaAutomation.Workflow.Definition.settings_ok?(type, settings)
  end
end
