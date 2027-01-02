# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Draft do
  @moduledoc """
  The Builder's picture of a workflow (#33), as one guarded shape: steps sit in groups, and groups
  are joined by pipes. It is what `MishkaAutomation.Workflow`'s `draft` holds; `compile/1` turns it
  into the plain steps and edges a `MishkaAutomation.Workflow.Definition` takes, and the engine
  never sees a group.

  ```text
  Draft
  ├── meta, triggers, inputs, limits, knowledge, metadata  as the Definition takes them, passed on as given
  ├── groups   key, name, mode, x, y, note, rules (items or times, for a group that runs for each item)
  ├── steps    each a MishkaAutomation.Workflow.Step, with the key of its group
  └── pipes    from group, to group, kind, on, label, tone, condition or script, max_visits
  ```

  ## How a group compiles

  A group's `mode` is the key of a group mode (`MishkaAutomation.GroupMode`), found through
  `MishkaAutomation.Plugins`: the core's three below, or an extension's; an unknown key is refused
  on its group. The mode compiles the group (`MishkaAutomation.Workflow.Parts`).

    * `in_order`: its steps in a chain, each going on with its step type's first outcome, or with every
      good outcome it has from its own settings, such as a Classify step's labels
      (`MishkaAutomation.Workflow.Parts.goes_on/1`).
    * `together`: a `fan_out` step, every step after it at once, and a `join` step after them.
    * `for_each`: a `for_each` step reading the list at `rules.items` (or counting to `rules.times`), the steps in a chain, and a
      `join` step.

  A pipe leaves its group from the group's last step (the join, for the last two modes) on `on`,
  or when `on` is empty on every outcome that step goes on with which no other pipe of the group
  names, and enters the other group at its first step. A pipe with a condition goes through a `condition` step first: the pipes of one group and
  one `on` are tried in order, each condition's `false` leading to the next, and a pipe without a
  condition is the one taken when none holds. A pipe with an expression (`script` in its
  `language`, a loop's that goes round while it is true) is a pipe with a condition whose step
  holds that expression in place of a rule.
  A pipe's `max_visits` counts the runs of its group, the first one too; its edge, which enters
  the group, keeps one fewer (the times a run goes back, as the engine counts them), so a loop is
  capped where the Definition looks for it.

  Pipes of a kind that splits (`split`, "At the same time") are taken together: after the group stands
  a made `fan_out` step, one edge to each group they enter, and a made `join` step that the ways end
  at, both with the group's `rules.ways`. Which groups a way holds, where ways meet and what is
  refused is `MishkaAutomation.Workflow.Splits`.

  ## Starts and lines

  Each trigger of `triggers` is a start (`starts/1`), known by its key
  (`MishkaAutomation.Workflow.Trigger.key/2`): the first is the main one. A start begins in its
  own top-level group, its start group: the main one's is the first top-level group unless it
  names another (`start_group/1`; the Builder keeps the main trigger there), and every other one
  names its own. No two starts begin in one group.

  A start group may hold no step: its pipes then say where the run starts, at the first one's
  condition or at the group its plain pipe enters. `compile/2` writes that step, or the group's
  first step, as the trigger's `entry`, and puts the main one's first among the steps, so the
  definition's first step stays where a run by hand begins.

  A start's line is every group its start group reaches by pipes (`lines/1`), a pipe that joins
  another line (a `meet`, `MishkaAutomation.PipeKind.meets?/1`) left out. A group in the lines of
  two starts is refused ("Group X is in the lines of A and B."), so a run from one trigger never
  walks another's steps before the point where its line joins the other.

  A line joins another line only by a meet (`MishkaAutomation.PipeKind.Meet`): it goes from one
  start's line into another's, leaves from its line's last group (one with no other pipe onwards
  but its failure paths and loops), once per line, and with no `max_visits`. The group it enters
  runs for both lines' runs; nothing waits there.

  An "If it does not go well" pipe (`MishkaAutomation.PipeKind.any_failure/0`) becomes one edge for
  each outcome its group's last step may fail with, `error` among them, that no other plain pipe
  of the group follows. It carries no condition, expression or cap. In a group that catches its
  own failures, `error` stays the group's, and the fallback "take the pipe" leads to it.

  An in-order group whose failure rule carries on sends a member that failed for good to the next
  member, and the last one to where the group's pipes go, unless an "If it fails" pipe already
  leads the last member's failure.

  A step of an in-order group may name its own "If it still fails" (`fallback`, a
  `MishkaAutomation.Fallback` key): once its tries are used up its failure takes that fallback,
  made for the step as a group's is made for the group ("again" is the step itself, "carry on" the
  next member, or where the group's pipes go after the last), and not its group's retry, fallback
  or carrying on. On the last step of a group that does not catch, an "If it fails" pipe out of
  the group leads first. An unknown key is refused on the step.

  ## An empty group

  A group holds a step when one sits in it or in a group inside it, at any depth (`filled/2`). A
  group that holds none is a problem on the pipes that join it, unless a run skips it
  (`skipped?/2`): one pipe in, at most one out, neither an "If it fails" path nor a loop. The pipe
  coming in then enters where the pipe going out leads (its condition, or the group after it),
  and a run that comes in with no pipe out ends there. A start group may hold no step, as above.
  An empty group inside another has no pipes: its parent's run goes on past it, as if it were not
  there.

  The steps `compile/1` makes have ids holding two underscores (`write__join`, `pipe__2`), which a
  person's step may not have, so `of/1` can tell them apart and give the Builder its draft back
  from a published version.

  ## Where a problem is shown

  Every error carries where the Builder shows it: `:group` (its key, or its place from 1),
  `:step` (its id, or its place) or `:pipe` (its place from 1). An error the Definition finds on
  a step or an edge `compile/1` made is moved to the group or pipe that step or edge came from
  (`definition/1`), and its sentence never names a made step's id. A step nothing leads to is
  said on its group, by name, as "Nothing leads to the group Review. Draw a pipe into it from the
  start group or another group.", whichever step of the group it was. A group inside another has
  no pipes, so its sentence names the group on the canvas holding it, where the pipe goes.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]
  import MishkaAutomation.Workflow.Helpers, only: [checked: 2, error: 2, error: 3, found: 1]

  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.{PipeColour, PipeKind, Plugins, StepType}
  alias MishkaAutomation.Schema
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.Spend.GroupCap
  alias MishkaAutomation.StepType.Page.Fields
  alias MishkaAutomation.Tools.{Arguments, Use}

  alias MishkaAutomation.Workflow.{
    Answerers,
    Definition,
    GroupRules,
    Parts,
    Readable,
    RunsOn,
    Splits,
    Step,
    Trigger
  }

  @made "__"
  @tried "tries_from_workflow"
  @any_failure PipeKind.any_failure()

  defmodule Group do
    @moduledoc "One group of the Builder: a stage of the workflow whose steps run one way."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :key, String.t(),
        enforce: true,
        derives: "sanitize(trim, downcase) validate(string, max_len=24, regex=^[a-z][a-z0-9_]*$)"

      field :name, String.t(),
        enforce: true,
        derives: "sanitize(trim, squish) validate(string, not_empty, max_len=80)"

      field :mode, String.t(),
        default: "in_order",
        derives: "sanitize(trim, downcase) validate(string, max_len=80)",
        doc: "The key of a group mode (`MishkaAutomation.Plugins`, `:group_modes`)."

      field :x, integer(),
        default: 0,
        derives: "sanitize(clamp=[-100000, 100000]) validate(integer)"

      field :y, integer(),
        default: 0,
        derives: "sanitize(clamp=[-100000, 100000]) validate(integer)"

      field :note, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=200])"

      field :parent, String.t(),
        derives: "sanitize(trim, downcase) validate(optional=[string, max_len=24])",
        doc: "The key of the group it sits inside; empty for a top-level group."

      field :place, integer(),
        derives: "validate(optional=[integer, min_len=0, max_len=500])",
        doc: "Where it sits among its parent's steps: after that many of them; last when empty."

      field :level, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=4])",
        doc:
          "Its own autonomy level, 1 to 4: its steps run at this level or the workflow's, whichever is lower. Empty: the workflow's."

      field :budget, number(),
        derives: "validate(optional=[number, min_len=0, max_len=1000000])",
        doc:
          "The most its steps, and those of the groups inside it, may cost in one run, in US dollars; 0 lets nothing that costs run, empty is no limit (`MishkaAutomation.Spend.GroupCap`)."

      field :runs_on, String.t(),
        derives:
          "sanitize(trim, downcase) validate(optional=[string, max_len=36, regex=^(api|server|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})$])",
        doc:
          "Who does the work of its steps that do not say so themselves: `server`, the site's server runner, the id of a machine, or `api`, a model of the site whatever the group around says; empty, what the group around or each step says (`MishkaAutomation.Workflow.RunsOn`)."

      sub_field :rules, struct(), authorized_fields: true do
        field :items, String.t(),
          derives:
            "sanitize(trim) validate(optional=[string, max_len=200, regex=^[a-z0-9_]+(\\.[a-z0-9_]+)*$])",
          doc:
            "For a group that runs for each item: the path of the list, `steps.fetch.output.items`."

        field :times, integer(),
          derives: "validate(optional=[integer, min_len=1, max_len=1000000])",
          doc:
            "For a group that runs for each item with no list: how many times it runs, each run reading `item` (1 to the count) and `index` (0 up); at most its items limit."

        field :on_failure, String.t(),
          derives: "sanitize(trim, downcase) validate(optional=[string, max_len=80])",
          doc:
            "The key of a failure rule: what one failed step or branch does; `fail` when empty."

        field :join, String.t(),
          derives: "sanitize(trim, downcase) validate(optional=[string, max_len=80])",
          doc:
            "The key of a join rule: when a together or for-each group is done; `all` when empty."

        field :count, integer(),
          derives: "validate(optional=[integer, min_len=1, max_len=100000])",
          doc: "How many branches must succeed, for the `count` join rule."

        field :max_parallel, integer(),
          derives: "validate(optional=[integer, min_len=1, max_len=1000])",
          doc: "How many branches run at once."

        field :lane, String.t(),
          derives: "sanitize(trim, downcase) validate(optional=[enum=String[auto::item]])",
          doc:
            "For each: `auto` (the default) runs a body that cannot wait in chunks of 50; `item` keeps one branch per item."

        field :max_items, integer(),
          derives: "validate(optional=[integer, min_len=1, max_len=1000000])",
          doc: "How long a for-each list may be."

        field :time_limit_seconds, integer(),
          derives: "validate(optional=[integer, min_len=0, max_len=2592000])",
          doc:
            "How long the group may take, waits included; `0` is no limit, empty the workflow's."

        sub_field :retry, struct(), authorized_fields: true do
          field :times, integer(),
            derives: "validate(optional=[integer, min_len=0, max_len=100])",
            doc: "How many more times the group runs after it failed; 0 when empty."

          field :only, String.t(),
            derives: "sanitize(trim, downcase) validate(optional=[enum=String[failed::all]])",
            doc: "Together and for each: run again only what did not succeed (`failed`), or all."

          field :then, String.t(),
            derives: "sanitize(trim, downcase) validate(optional=[string, max_len=80])",
            doc: "The key of the fallback once the tries are used up; `pipe` when empty."
        end

        field :join_options, map(),
          derives: "validate(optional=[map])",
          doc: "The join rule's own options."

        field :failure_options, map(),
          derives: "validate(optional=[map])",
          doc: "The failure rule's own options."

        sub_field :ways, struct(),
          authorized_fields: true,
          doc:
            "The rules of the ways a run leaves this group by at the same time (`MishkaAutomation.Workflow.Splits`), each as the group's own rule of that name." do
          field :join, String.t(),
            derives: "sanitize(trim, downcase) validate(optional=[string, max_len=80])",
            doc:
              "The key of a join rule: when the run goes on where the ways meet; `all` when empty."

          field :count, integer(),
            derives: "validate(optional=[integer, min_len=1, max_len=500])",
            doc: "How many ways must succeed, for the `count` join rule; 1 is the first one done."

          field :on_failure, String.t(),
            derives: "sanitize(trim, downcase) validate(optional=[string, max_len=80])",
            doc: "The key of a failure rule: what one failed way does; `fail` when empty."

          field :max_parallel, integer(),
            derives: "validate(optional=[integer, min_len=1, max_len=1000])",
            doc: "How many ways run at once."

          field :time_limit_seconds, integer(),
            derives: "validate(optional=[integer, min_len=0, max_len=2592000])",
            doc:
              "How long the ways may take together, waits included; `0` is no limit, empty the workflow's."

          field :join_options, map(),
            derives: "validate(optional=[map])",
            doc: "The join rule's own options."

          field :failure_options, map(),
            derives: "validate(optional=[map])",
            doc: "The failure rule's own options."
        end
      end
    end
  end

  defmodule Pipe do
    @moduledoc "A pipe of the Builder: where a group sends its result, and when."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :from, String.t(),
        enforce: true,
        derives: "sanitize(trim, downcase) validate(string, max_len=24)"

      field :to, String.t(),
        enforce: true,
        derives: "sanitize(trim, downcase) validate(string, max_len=24)"

      field :on, String.t(),
        derives:
          "sanitize(trim, downcase) validate(optional=[string, max_len=40, regex=^[a-z][a-z0-9_]*$])",
        doc:
          "The outcome of the group's last step it follows; when empty, each one that step goes on with and no other pipe names."

      field :label, String.t(),
        derives: "sanitize(trim, squish) validate(optional=[string, max_len=28])"

      field :kind, String.t(),
        default: "always",
        derives:
          "sanitize(trim, downcase) validate(string, max_len=60, regex=^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)?$)",
        doc:
          "Its kind's key (`MishkaAutomation.PipeKind`): `always`, `condition`, `success`, `failure`, `loop`, `script_loop`, `meet`, or an extension's. The kind writes its `on`, `condition` or `script`, `max_visits`, `at_cap` and `tone`."

      field :tone, String.t(),
        derives: "sanitize(trim, downcase) validate(optional=[string, max_len=40])",
        doc:
          "The colour a person picked for it (`MishkaAutomation.PipeColour`): a palette tone such as `blue`, or a colour of its own as `#rrggbb`; left out, it is drawn in its kind's tone (`MishkaAutomation.PipeKind` `tone`). Its meaning is always its kind's, never its colour."

      field :max_visits, integer(),
        derives: "validate(optional=[integer])",
        doc:
          "For a loop, how many times its group runs, the first run counted (4 means 4 runs, so a run takes the pipe back 3 times); every loop needs it. From 2 to `MishkaAutomation.Settings.Defaults.loop_ceiling/0` (5 unless the config says), checked with the draft's other rules."

      field :keep_rounds, boolean(),
        derives: "validate(optional=[boolean])",
        doc:
          "For a loop: keep every round of the steps it runs again, so a later step reads `steps.<id>.rounds` (one entry per round with `round`, `outcome` and `output`) beside the last round's `outcome` and `output`."

      field :route, map(),
        derives: "validate(optional=[map])",
        doc:
          "Where the builder draws it, when an admin set that by hand: the side it leaves (`from`) and enters (`to`) by, and how far its bend was moved (`bend`, px). Drawing only; a run never reads it."

      field :at_cap, String.t(),
        default: "pipe",
        derives: "sanitize(trim, downcase) validate(enum=String[pipe::fail])",
        doc:
          "When its rounds are used up: `pipe` takes the next pipe of its group on the same result, or ends the run's path there when it has none (as a condition that does not hold would), `fail` fails the run."

      field :script, String.t(),
        derives: "validate(optional=[string, max_len=2000])",
        doc:
          "An expression that must say true for a run to take it, in place of a `condition` (a loop's that goes round while it is true, `MishkaAutomation.PipeKind.ScriptLoop`); it compiles to the pipe's `condition` step with that `script` (`MishkaAutomation.StepType.Condition`)."

      field :language, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=80])",
        doc:
          "The key of the script language `script` is written in (`MishkaAutomation.ScriptLanguages`); none is Lua."

      sub_field :condition, struct(), authorized_fields: true do
        field :value, String.t(),
          enforce: true,
          derives:
            "sanitize(trim) validate(string, max_len=200, regex=^[a-z0-9_]+(\\.[a-z0-9_]+)*$)"

        field :is, String.t(),
          default: "eq",
          derives:
            "sanitize(trim, downcase) validate(enum=String[eq::neq::gt::gte::lt::lte::contains::one_of::empty::not_empty])"

        field :compared_with, String.t(),
          derives: "sanitize(trim) validate(optional=[string, max_len=200])"
      end
    end
  end

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
    field :meta, map(), default: %{}
    field :triggers, list()
    field :inputs, map()
    field :limits, map(), default: %{}
    field :knowledge, map()
    field :groups, list(), default: [], derives: "validate(list, max_len=200)"
    field :steps, list(), default: [], derives: "validate(list, max_len=500)"
    field :pipes, list(), default: [], derives: "validate(list, max_len=500)"
    dynamic_field :metadata
  end

  @doc false
  def check(attrs) do
    with {:ok, built} <- build_parts(attrs),
         :ok <- unique_keys(built.groups) do
      %{groups: groups, steps: steps, pipes: pipes} = built
      by_key = Map.new(groups, &{&1.key, &1})
      starts = starts(%{triggers: Map.get(attrs, :triggers), groups: groups})

      [
        check_groups(groups, steps),
        check_times(groups, Map.get(attrs, :limits)),
        check_nesting(groups, by_key, Map.get(attrs, :limits)),
        check_steps(steps, by_key),
        check_starts(starts, Map.get(attrs, :triggers), by_key, pipes),
        check_pipes(pipes, by_key, steps, starts |> Enum.map(& &1.group) |> MapSet.new()),
        check_splits(pipes, groups, starts)
      ]
      |> Enum.concat()
      |> checked(Map.merge(attrs, built))
    end
  end

  # Groups, steps and pipes are built side by side, so a bad item of each is said at once; the
  # rules that compare them only run once all three built.
  defp build_parts(attrs) do
    built = [
      groups: build_list(Map.get(attrs, :groups), Group, :group),
      steps: build_list(Map.get(attrs, :steps), Step, :step),
      pipes: build_list(Map.get(attrs, :pipes), Pipe, :pipe)
    ]

    case block_errors(attrs) ++ Enum.flat_map(built, &failed/1) do
      [] -> {:ok, Map.new(built, fn {key, {:ok, items}} -> {key, items} end)}
      errors -> {:error, errors}
    end
  end

  # The workflow's own blocks, each held to the shape the Definition builds it with. What a draft
  # may still leave out, its name and a start's settings, is asked when it is published.
  defp block_errors(attrs) do
    [
      Definition.part(%{meta: named(attrs[:meta])}, :meta, Definition.Meta),
      Definition.part(attrs, :limits, Definition.Limits),
      Definition.part(attrs, :knowledge, Definition.Knowledge),
      Definition.part(attrs, :inputs, Schema),
      build_list(attrs[:triggers], Trigger, :trigger)
    ]
    |> Enum.flat_map(&found/1)
  end

  defp named(%{} = meta) when not is_struct(meta) do
    meta
    |> Value.string_keys()
    |> Map.update("name", "-", &if(&1 in [nil, ""], do: "-", else: &1))
  end

  defp named(nil), do: named(%{})
  defp named(meta), do: meta

  defp failed({_key, {:error, errors}}), do: errors
  defp failed(_built), do: []

  @doc """
  Builds the groups or the pipes a `MishkaAutomation.Workflow.Definition` keeps beside its steps
  and edges, so a version gives the Builder its picture back.
  """
  @spec build_kept(term(), :groups | :pipes) :: {:ok, list()} | {:error, [map()]}
  def build_kept(items, :groups), do: build_list(items, Group, :group)
  def build_kept(items, :pipes), do: build_list(items, Pipe, :pipe)

  @lists %{group: :groups, step: :steps, pipe: :pipes, trigger: :triggers}

  defp build_list(nil, _module, _key), do: {:ok, []}

  defp build_list(items, module, key) when is_list(items) do
    case Shapes.build_all(items, &build_item(&1, module, key)) do
      {:ok, built} ->
        {:ok, built}

      {:error, failed} ->
        errors =
          Enum.flat_map(failed, fn {n, errors} -> Enum.map(errors, &placed(&1, key, n)) end)

        {:error, errors}
    end
  end

  defp build_list(_items, _module, key),
    do: error(@lists[key], gettext("This part must be a list."), action: :list)

  defp placed(error, key, n), do: Map.put_new(error, key, n)

  defp build_item(%module{} = built, module, _key), do: {:ok, built}

  defp build_item(raw, module, _key) when is_map(raw) do
    with {:error, errors} <- module.builder(raw),
         do: {:error, errors |> List.wrap() |> Fields.plain(module, module)}
  end

  defp build_item(_raw, _module, key), do: error(key, gettext("Each item must be a map."))

  defp unique_keys(groups) do
    keys = Enum.map(groups, & &1.key)

    case keys -- Enum.uniq(keys) do
      [] ->
        :ok

      [key | _] ->
        error(
          :groups,
          plain("default", gettext_noop("Two groups have the key {$key}."), key: key),
          group: key
        )
    end
  end

  defp check_groups(groups, steps) do
    ceilings = Defaults.get().ceilings

    Enum.flat_map(groups, fn group ->
      members = Enum.filter(steps, &(&1.group == group.key))

      found(group_error(Plugins.fetch(:group_modes, group.mode), group, members)) ++
        Enum.flat_map(
          [group, %{group | rules: ways_rules(group)}],
          &(rule_errors(&1) ++ ceiling_errors(&1, ceilings))
        )
    end)
  end

  defp ways_rules(%{rules: %{ways: ways}}), do: ways
  defp ways_rules(_group), do: nil

  # A counted for-each group runs at most as many times as its items limit allows: its own
  # `max_items`, else the workflow's, else the app's, never above the app's ceiling.
  defp check_times(groups, limits) do
    defaults = Defaults.get()

    for %{key: key, rules: %{times: times} = rules} <- groups,
        is_integer(times),
        max = times_limit(rules, limits, defaults),
        times > max do
      found(
        error(
          :groups,
          plain(
            "default",
            gettext_noop(
              "This group runs {$times} times; its items limit allows at most {$max}."
            ),
            times: times,
            max: max
          ),
          group: key
        )
      )
    end
    |> Enum.concat()
  end

  defp times_limit(rules, limits, defaults) do
    asked = rules.max_items || limits_value(limits, :max_items) || defaults.groups.max_items
    min(asked, defaults.ceilings.max_items)
  end

  # A group inside a group names a parent that exists, never comes back to itself, sits no
  # deeper than `max_depth`, and has no pipes of its own: its result goes back to its parent.
  defp check_nesting(groups, by_key, limits) do
    defaults = Defaults.get()
    asked = limits_value(limits, :max_depth) || defaults.groups.max_depth
    max = min(asked, defaults.ceilings.max_depth)
    Enum.flat_map(groups, &found(nesting_error(&1, by_key, max)))
  end

  defp limits_value(%{} = limits, key),
    do: Map.get(limits, key) || Map.get(limits, Atom.to_string(key))

  defp limits_value(_limits, _key), do: nil

  defp nesting_error(%{parent: nil}, _by_key, _max), do: nil

  defp nesting_error(group, by_key, max) do
    group
    |> depth(by_key, MapSet.new())
    |> nesting_message(group, max)
    |> nesting_found(group)
  end

  defp nesting_message(:missing, group, _max),
    do:
      plain("default", gettext_noop("Group {$name} sits in {$parent}, which is not a group."),
        name: group.name,
        parent: group.parent
      )

  defp nesting_message(:cycle, group, _max),
    do: plain("default", gettext_noop("Group {$name} sits inside itself."), name: group.name)

  defp nesting_message(depth, _group, max) when depth > max,
    do: plain("default", gettext_noop("Groups may sit at most {$max} deep."), max: max)

  defp nesting_message(_depth, _group, _max), do: nil

  defp nesting_found(nil, _group), do: nil
  defp nesting_found(message, group), do: error(:groups, message, group: group.key)

  @doc false
  @spec depth(map(), map(), MapSet.t()) :: pos_integer() | :missing | :cycle
  def depth(%{parent: nil}, _by_key, _seen), do: 1

  def depth(group, by_key, seen) do
    cond do
      MapSet.member?(seen, group.key) ->
        :cycle

      not Map.has_key?(by_key, group.parent) ->
        :missing

      true ->
        group.parent
        |> then(&by_key[&1])
        |> depth(by_key, MapSet.put(seen, group.key))
        |> deeper()
    end
  end

  defp deeper(depth) when is_integer(depth), do: depth + 1
  defp deeper(other), do: other

  defp rule_errors(%{rules: %{} = rules} = group) do
    Enum.flat_map(
      [join_rules: rules.join, failure_rules: rules.on_failure, fallbacks: retry_then(rules)],
      &found(rule_error(&1, group))
    )
  end

  defp rule_errors(_group), do: []

  defp rule_error({_kind, nil}, _group), do: nil

  defp rule_error({kind, key}, group) do
    case Plugins.fetch(kind, key) do
      {:ok, _module} ->
        nil

      :error ->
        error(:groups, plain("default", gettext_noop("There is no rule {$key}."), key: key),
          group: group.key
        )
    end
  end

  defp retry_then(%{retry: %{then: then}}), do: then
  defp retry_then(_rules), do: nil

  defp ceiling_errors(%{rules: %{} = rules} = group, ceilings) do
    Enum.flat_map([:max_parallel, :max_items], fn key ->
      value = Map.get(rules, key)
      max = Map.fetch!(ceilings, key)

      if value && value > max do
        error(
          :groups,
          plain(
            "default",
            gettext_noop("This group asks for {$value}; this app allows at most {$max}."),
            value: value,
            max: max
          ),
          group: group.key
        )
        |> found()
      else
        []
      end
    end)
  end

  defp ceiling_errors(_group, _ceilings), do: []

  defp group_error(:error, group, _members),
    do:
      error(
        :groups,
        plain("default", gettext_noop("There is no group mode {$mode}."), mode: group.mode),
        group: group.key
      )

  defp group_error({:ok, mode}, group, members) do
    with true <- function_exported?(mode, :check, 2),
         {:error, message} <- mode.check(group, members) do
      error(:groups, message, group: group.key)
    else
      _ok -> nil
    end
  end

  defp check_steps(steps, by_key), do: Enum.flat_map(steps, &found(step_error(&1, by_key)))

  defp step_error(%{id: id} = step, by_key) do
    cond do
      String.contains?(id, @made) ->
        error(:steps, gettext("A step id may not hold two underscores in a row."), step: id)

      is_nil(step.group) ->
        error(
          :steps,
          plain("default", gettext_noop("Put step {$name} in a group."), name: step.name),
          step: id
        )

      not Map.has_key?(by_key, step.group) ->
        message =
          plain("default", gettext_noop("Step {$name} is in {$group}, which is not a group."),
            name: step.name,
            group: step.group
          )

        error(:steps, message, step: id)

      step.fallback not in [nil, ""] and Plugins.fetch(:fallbacks, step.fallback) == :error ->
        error(
          :steps,
          plain("default", gettext_noop("There is no rule {$key}."), key: step.fallback),
          step: id
        )

      true ->
        nil
    end
  end

  defp check_pipes(pipes, by_key, steps, start_groups) do
    filled = by_key |> Map.values() |> filled(steps)
    split = for %{type: "fan_out", group: group} <- steps, into: MapSet.new(), do: group

    pipes
    |> Enum.with_index(1)
    |> Enum.flat_map(fn {pipe, n} ->
      pipe_errors(pipe, n, by_key, split, {filled, start_groups, pipes})
    end)
  end

  # Where a run leaves a group several ways at the same time (`MishkaAutomation.Workflow.Splits`).
  defp check_splits(pipes, groups, starts) do
    names = for %{parent: nil} = group <- groups, into: %{}, do: {group.key, group.name}

    pipes
    |> Splits.errors(Enum.map(starts, & &1.group), names)
    |> Enum.flat_map(&found(error(:pipes, &1.message, pipe: &1.pipe, rule: &1.rule)))
  end

  # Every trigger has its key, and every start its own top-level group; only then are the lines
  # compared, each group in one line.
  defp check_starts(starts, triggers, by_key, pipes) do
    errors =
      Definition.key_errors(triggers) ++
        Enum.flat_map(starts, &found(start_error(&1, by_key))) ++ shared_starts(starts, by_key)

    case errors do
      [] ->
        lined = lined(starts, pipes)
        line_errors(lined, by_key) ++ meet_errors(lined, pipes, by_key)

      errors ->
        errors
    end
  end

  defp start_error(%{group: nil, place: 1}, _by_key), do: nil

  defp start_error(%{group: nil, place: n}, _by_key),
    do:
      error(
        :triggers,
        plain("default", gettext_noop("Trigger {$n} names no group to start in."), n: n),
        trigger: n
      )

  defp start_error(%{group: group, place: n}, by_key) do
    case by_key[group] do
      %{parent: nil} ->
        nil

      _not_top ->
        message =
          plain(
            "default",
            gettext_noop("Trigger {$n} starts in {$group}, which is not a top-level group."),
            n: n,
            group: group_name(by_key[group], group)
          )

        error(:triggers, message, trigger: n)
    end
  end

  defp group_name(%{name: name}, _key), do: name
  defp group_name(nil, key), do: key

  defp shared_starts(starts, by_key) do
    groups = for %{group: group} <- starts, is_binary(group), do: group

    groups
    |> Kernel.--(Enum.uniq(groups))
    |> Enum.uniq()
    |> Enum.flat_map(fn group ->
      message =
        plain("default", gettext_noop("Two triggers start in group {$name}."),
          name: group_name(by_key[group], group)
        )

      found(error(:triggers, message, group: group))
    end)
  end

  defp line_errors(lined, by_key) do
    named = Enum.with_index(lined)

    shared =
      for {{a, line_a}, i} <- named,
          {{b, line_b}, j} <- named,
          i < j,
          group <- line_a |> MapSet.intersection(line_b) |> Enum.sort(),
          do: {group, a, b}

    shared
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.flat_map(fn {group, a, b} ->
      message =
        plain(
          "default",
          gettext_noop(
            "Group {$group} is in the lines of {$a} and {$b}. To go on in another trigger's line, use a pipe that joins another line."
          ),
          group: by_key[group].name,
          a: by_key[a.group].name,
          b: by_key[b.group].name
        )

      found(error(:groups, message, group: group))
    end)
  end

  # A meet goes from one start's line into another's, leaves from its line's last group, has no
  # rounds, and is its line's only one.
  defp meet_errors(lined, pipes, by_key) do
    line_of = for {start, line} <- lined, group <- line, into: %{}, do: {group, start}

    meets =
      for {pipe, n} <- Enum.with_index(pipes, 1),
          meet?(pipe),
          do: {pipe, n, line_of[pipe.from], line_of[pipe.to]}

    placed = Enum.flat_map(meets, &found(meet_error(&1, pipes, by_key)))

    once =
      meets
      |> Enum.filter(fn {_pipe, _n, from, to} -> from != nil and to != nil and from != to end)
      |> Enum.group_by(fn {_pipe, _n, from, _to} -> from.key end)
      |> Enum.flat_map(fn {_key, [_first | more]} ->
        Enum.flat_map(more, &once_error(&1, by_key))
      end)

    placed ++ once
  end

  defp meet_error({%{max_visits: cap}, n, _from, _to}, _pipes, _by_key) when is_integer(cap),
    do:
      error(
        :pipes,
        gettext("A pipe that joins another line is taken once: it has no rounds."),
        pipe: n
      )

  defp meet_error({_pipe, n, from, to}, _pipes, _by_key)
       when is_nil(from) or is_nil(to) or from == to,
       do:
         error(
           :pipes,
           gettext(
             "A pipe that joins another line goes from one trigger's line into a group of another trigger's line."
           ),
           pipe: n
         )

  defp meet_error({pipe, n, _from, _to}, pipes, by_key) do
    case Enum.any?(pipes, &onwards?(&1, pipe)) do
      true ->
        message =
          plain(
            "default",
            gettext_noop(
              "A line joins another line from its last group, and {$group} has other pipes onwards."
            ),
            group: by_key[pipe.from].name
          )

        error(:pipes, message, pipe: n)

      false ->
        nil
    end
  end

  defp once_error({_pipe, n, from, _to}, by_key) do
    message =
      plain(
        "default",
        gettext_noop("A line leaves to another line once, and the line of {$line} already does."),
        line: by_key[from.group].name
      )

    found(error(:pipes, message, pipe: n))
  end

  # Another pipe from the meet's group that a run may take onwards: not a failure path, a loop
  # or a meet.
  defp onwards?(other, meet) do
    other != meet and other.from == meet.from and
      case Plugins.fetch(:pipe_kinds, other.kind) do
        {:ok, kind} ->
          not (PipeKind.back?(kind) or PipeKind.meets?(kind) or kind.info().tone == "no")

        :error ->
          true
      end
  end

  defp meet?(pipe) do
    case Plugins.fetch(:pipe_kinds, field(pipe, :kind) || "always") do
      {:ok, kind} -> PipeKind.meets?(kind)
      :error -> false
    end
  end

  defp splits?(pipe) do
    case Plugins.fetch(:pipe_kinds, field(pipe, :kind) || "always") do
      {:ok, kind} -> PipeKind.splits?(kind)
      :error -> false
    end
  end

  @doc """
  Each start of a draft (built, or as stored), the main one first: its `key`
  (`MishkaAutomation.Workflow.Trigger.key/2`), the `group` it starts in (its own, or for the main
  one without it `start_group/1`), its `trigger` as the draft keeps it and its `place` from 1. A
  draft that keeps no trigger has one start, by hand.
  """
  @spec starts(t() | map()) :: [
          %{key: String.t() | nil, group: String.t() | nil, trigger: map(), place: pos_integer()}
        ]
  def starts(draft) do
    groups = field(draft, :groups) || []

    case field(draft, :triggers) do
      [_ | _] = triggers -> triggers |> Enum.with_index(1) |> Enum.map(&start(&1, groups))
      _none -> [start({%{"type" => "manual"}, 1}, groups)]
    end
  end

  defp start({trigger, n}, groups) do
    trigger = if is_map(trigger), do: trigger, else: %{}

    %{
      key: Trigger.key(trigger, n),
      group: start_in(field(trigger, :group), n, groups),
      trigger: trigger,
      place: n
    }
  end

  @doc """
  Each start of a workflow's `triggers` with the name a person knows it by, the main one first:
  `{key, name}`, its start group's name (`starts/1`), or "trigger N" when that group is not among
  `groups`. Takes built or stored triggers and groups, as a draft or a definition keeps them.
  """
  @spec start_names(list(), list()) :: [{String.t() | nil, String.t()}]
  def start_names(triggers, groups) do
    names =
      for group <- groups, is_map(group), into: %{}, do: {field(group, :key), field(group, :name)}

    for start <- starts(%{triggers: triggers, groups: groups}),
        do:
          {start.key,
           names[start.group] || plain("default", gettext_noop("trigger {$n}"), n: start.place)}
  end

  defp start_in(group, 1, groups) when group in [nil, ""], do: start_group(groups)
  defp start_in("", _n, _groups), do: nil
  defp start_in(group, _n, _groups), do: group

  @doc """
  Each start's line, by its key: the keys of the top-level groups a run from it may reach, its
  start group included, along the draft's pipes (`MishkaAutomation.Workflow.Definition.reach/2`)
  but those that join another line (`MishkaAutomation.PipeKind.meets?/1`), so a group a meet
  enters stays in its own line only. A start with no group has an empty line.
  """
  @spec lines(t() | map()) :: %{optional(String.t() | nil) => MapSet.t(String.t())}
  def lines(draft) do
    draft
    |> starts()
    |> lined(field(draft, :pipes) || [])
    |> Map.new(fn {start, line} -> {start.key, line} end)
  end

  @doc """
  What a stored draft's main start leads to when nothing shows it: nil when its group holds a step or a
  pipe leaves it, and when the draft has no step at all. Else the `start` group, the group a run `begins`
  in all the same (`compile/2` takes the first that holds a step), and the top-level groups nothing leads
  to (`unled`), in the draft's order. A pipe that goes back to an earlier group leads to nothing new.
  """
  @spec alone(map()) :: %{start: String.t(), begins: String.t(), unled: [String.t()]} | nil
  def alone(draft) do
    pipes = draft |> field(:pipes) |> List.wrap() |> Enum.filter(&is_map/1)
    draft |> starts() |> Enum.map(& &1.group) |> standing(filled_tops(draft), pipes)
  end

  defp standing([start | _others] = starts, [begins | _more] = tops, pipes)
       when is_binary(start) do
    joined? = start in tops or Enum.any?(pipes, &(field(&1, :from) == start))
    led = for pipe <- pipes, not back?(pipe), do: field(pipe, :to)

    if not joined?, do: %{start: start, begins: begins, unled: (tops -- starts) -- led}
  end

  defp standing(_starts, _no_step_or_group, _pipes), do: nil

  defp filled_tops(draft) do
    groups = List.wrap(field(draft, :groups))
    filled = filled(groups, List.wrap(field(draft, :steps)))
    for group <- groups, key = top_key(group), MapSet.member?(filled, key), do: key
  end

  defp lined(starts, pipes) do
    pairs =
      for pipe <- pipes,
          is_map(pipe),
          not meet?(pipe),
          do: {field(pipe, :from), field(pipe, :to)}

    Enum.map(starts, &{&1, line_of(&1.group, pairs)})
  end

  defp line_of(nil, _pairs), do: MapSet.new()
  defp line_of(group, pairs), do: Definition.reach(pairs, [group])

  @doc """
  The key of the group a run from the main trigger starts in when it names none: the first
  top-level one, where the Builder keeps that trigger. Takes built groups or stored ones; `nil`
  when there is none.
  """
  @spec start_group([Group.t() | map()]) :: String.t() | nil
  def start_group(groups) when is_list(groups), do: Enum.find_value(groups, &top_key/1)
  def start_group(_groups), do: nil

  defp top_key(%{parent: nil, key: key}), do: key
  defp top_key(%{"key" => key} = group) when not is_map_key(group, "parent"), do: key
  defp top_key(%{"key" => key, "parent" => nil}), do: key
  defp top_key(_group), do: nil

  defp pipe_errors(pipe, n, by_key, split, {_filled, _starts, pipes} = filled) do
    [
      kind_error(pipe, n) || any_failure_error(pipe, n) || split_error(pipe, n),
      tone_error(pipe, n),
      otherwise_error(pipe, n, pipes, by_key, pipe.from in split),
      paths_error(pipe, n, pipes, Defaults.max_paths()),
      loop_error(pipe, n, Defaults.loop_ceiling()),
      child_error(pipe, n, by_key) || joins_error(pipe, n, by_key, filled)
    ]
    |> Enum.flat_map(&found/1)
  end

  # A pipe's kind is a registered one, and the fields that kind is made of are there: a condition
  # its rule, a kind that follows an outcome (`PipeKind.outcomes?/1`, the success and failure
  # paths) the outcome it follows. A loop's rounds and an outcome the step before never ends with
  # are the loop rules' and the Definition's own errors.
  defp kind_error(%{kind: kind} = pipe, n) do
    case Plugins.fetch(:pipe_kinds, kind) do
      {:ok, module} ->
        fields_error(kind, module, pipe, n)

      :error ->
        pipe_kind_error(
          plain("default", gettext_noop("This pipe's kind \"{$kind}\" is not installed."),
            kind: kind
          ),
          n
        )
    end
  end

  defp fields_error("condition", _module, %{condition: nil}, n),
    do: pipe_kind_error(gettext("This pipe is a condition with nothing written in When."), n)

  defp fields_error(_kind, module, %{on: on}, n) when on in [nil, ""] do
    case PipeKind.outcomes?(module) do
      true ->
        pipe_kind_error(
          gettext(
            "This pipe follows an outcome of its group's last step: name it in on, such as ok, approved or rejected."
          ),
          n
        )

      false ->
        nil
    end
  end

  defp fields_error(_kind, _module, _pipe, _n), do: nil

  defp pipe_kind_error(message, n), do: error(:pipes, message, pipe: n, rule: "pipe_kind")

  defp any_failure_error(%{on: @any_failure} = pipe, n) do
    if conditional?(pipe) or is_integer(pipe.max_visits),
      do:
        pipe_kind_error(
          gettext(
            "A pipe for every way a step may not go well has no condition and no rounds. Name one outcome instead."
          ),
          n
        )
  end

  defp any_failure_error(_pipe, _n), do: nil

  # A way is taken whenever its group is done, so its pipe asks nothing.
  defp split_error(pipe, n) do
    if splits?(pipe) and
         (conditional?(pipe) or is_integer(pipe.max_visits) or pipe.on not in [nil, ""]),
       do:
         pipe_kind_error(
           gettext(
             "An arrow \"At the same time\" is always taken: it has no condition, no result to wait for and no rounds."
           ),
           n
         )
  end

  # A pipe's colour is its kind's, a colour of the palette (`MishkaAutomation.PipeColour`) or one
  # of its own (`#rrggbb`); a pipe forwards never takes the loop's amber, which the canvas routes
  # as a loop.
  defp tone_error(%{max_visits: cap}, _n) when is_integer(cap), do: nil
  defp tone_error(%{script: script}, _n) when is_binary(script), do: nil

  defp tone_error(%{tone: tone, kind: kind}, n) do
    case Plugins.fetch(:pipe_kinds, kind) do
      {:ok, module} ->
        own = module.info().tone

        cond do
          tone in [nil, "", own] ->
            nil

          tone == "loop" ->
            pipe_kind_error(gettext("Amber is the loop's colour. Give this line another one."), n)

          PipeColour.pickable?(tone) ->
            nil

          true ->
            pipe_kind_error(
              gettext(
                "This pipe's colour \"{$tone}\" is not one of the row, nor a #rrggbb colour.",
                tone: tone
              ),
              n
            )
        end

      :error ->
        nil
    end
  end

  # A group has one Otherwise line (kind `always`, no condition) on each outcome: a run takes it
  # when no condition line beside it holds, so a second could never be told apart. Who put a Fan out in the
  # group (`split?`) wants both at once, which two lines of the kind `split` do.
  defp otherwise_error(pipe, n, pipes, by_key, split?) do
    earlier = Enum.take(pipes, n - 1)

    case otherwise?(pipe) and Enum.any?(earlier, &(path?(&1, pipe) and otherwise?(&1))) do
      true ->
        name = group_name(by_key[pipe.from], pipe.from)
        error(:pipes, second_otherwise(name, split?), pipe: n, rule: "paths")

      false ->
        nil
    end
  end

  defp second_otherwise(name, false),
    do: gettext("{$group} already has an Otherwise line. Give this one a condition.", group: name)

  defp second_otherwise(name, true),
    do:
      gettext(
        "{$group} already has an Otherwise line. To go both ways at once, make both lines \"At the same time\".",
        group: name
      )

  # At most `groups.max_paths` condition lines out of a group on one outcome, when a developer set
  # a limit (`MishkaAutomation.Settings.Defaults.max_paths/0`); none by default.
  defp paths_error(_pipe, _n, _pipes, nil), do: nil

  defp paths_error(pipe, n, pipes, max) do
    count = pipes |> Enum.take(n) |> Enum.count(&(path?(&1, pipe) and condition_path?(&1)))

    if condition_path?(pipe) and count > max,
      do:
        error(
          :pipes,
          gettext("A group has at most {$max} condition lines on one result.", max: max),
          pipe: n,
          rule: "paths"
        )
  end

  # A pipe that names no kind but holds a condition is a condition line, as the builder reads it.
  defp otherwise?(pipe), do: pipe.kind in [nil, "always"] and not conditional?(pipe)

  defp condition_path?(pipe),
    do: pipe.kind == "condition" or (pipe.kind in [nil, "always"] and conditional?(pipe))

  # Two lines are paths of one group when they leave it on one outcome and neither goes back
  # round: a loop is not a path, whatever its kind says.
  defp path?(other, pipe),
    do: other.from == pipe.from and other.on == pipe.on and not loop?(other) and not loop?(pipe)

  defp loop?(pipe), do: is_integer(pipe.max_visits) or is_binary(pipe.script)

  defp child_error(pipe, n, by_key) do
    if child?(by_key[pipe.from]) or child?(by_key[pipe.to]) do
      message =
        gettext("A group inside a group has no pipes; its result goes back to its parent.")

      error(:pipes, message, pipe: n)
    end
  end

  defp loop_error(%{max_visits: visits}, n, max)
       when is_integer(visits) and (visits < 2 or visits > max),
       do:
         error(:pipes, loop_words(max),
           pipe: n,
           rule: "loop_cap"
         )

  defp loop_error(_pipe, _n, _max), do: nil

  @doc "The sentence that says how many runs a loop's group may make, `max` the most."
  @spec loop_words(pos_integer()) :: String.t()
  def loop_words(max),
    do:
      plain(
        "default",
        gettext_noop(
          "A loop runs its group from 2 to {$max} times, the first run counted: 4 means 4 runs."
        ),
        max: max
      )

  defp joins_error(pipe, n, by_key, {filled, start, pipes}) do
    cond do
      not Map.has_key?(by_key, pipe.from) or not Map.has_key?(by_key, pipe.to) ->
        error(:pipes, gettext("A pipe joins two groups of this workflow."), pipe: n)

      pipe.from == pipe.to and is_nil(pipe.max_visits) ->
        error(:pipes, gettext("A pipe goes to another group. For the same group, add a loop."),
          pipe: n,
          rule: "loop_cap"
        )

      empty = pipe |> joined(start) |> Enum.find(&stopped?(&1, filled, pipes)) ->
        message =
          plain("default", gettext_noop("Group {$name} has no steps yet."),
            name: by_key[empty].name
          )

        error(:pipes, message, pipe: n, group: empty, rule: "empty_group")

      unanswered?(pipe.condition) ->
        error(:pipes, gettext("Say what the value is compared with."), pipe: n, rule: "pipe_rule")

      true ->
        nil
    end
  end

  @doc """
  The keys of the groups that hold a step anywhere inside them: its own, or one of a group inside
  it, at any depth. A group holding only inner groups that hold no step is empty, as is each of
  those inner groups. Takes built or stored groups and steps.
  """
  @spec filled(list(), list()) :: MapSet.t(String.t())
  def filled(groups, steps) when is_list(groups) and is_list(steps) do
    parents =
      for group <- groups,
          is_map(group),
          into: %{},
          do: {field(group, :key), field(group, :parent)}

    for step <- steps,
        is_map(step),
        key <- holders(field(step, :group), parents, MapSet.new()),
        into: MapSet.new(),
        do: key
  end

  def filled(_groups, _steps), do: MapSet.new()

  defp holders(key, _parents, _seen) when key in [nil, ""], do: []

  defp holders(key, parents, seen) do
    case MapSet.member?(seen, key) do
      true -> []
      false -> [key | holders(parents[key], parents, MapSet.put(seen, key))]
    end
  end

  # A group with no step stops a pipe unless a run skips it (`skipped?/2`).
  defp stopped?(group, filled, pipes),
    do: not MapSet.member?(filled, group) and not skipped?(group, pipes)

  @doc """
  Whether a run skips the group `key` when it holds no step: exactly one pipe enters it, from
  another group, and at most one leaves it, to another group, neither an "If it fails" path, a loop
  nor a way of a split. The compiled plan passes straight through it (`compile/2`): the pipe coming in goes on to
  where the pipe going out leads, through that pipe's condition when it has one, and the run ends
  there when no pipe leaves. Its rules (retry, failure, fallback, time limit) do nothing, since it
  holds nothing. Any other empty group splits or joins the flow, and stays a problem. Takes built
  or stored pipes.
  """
  @spec skipped?(String.t(), list()) :: boolean()
  def skipped?(key, pipes) when is_list(pipes) do
    into = Enum.filter(pipes, &(field(&1, :to) == key))
    out = Enum.filter(pipes, &(field(&1, :from) == key))

    match?([_], into) and Enum.count_until(out, 2) < 2 and Enum.all?(into ++ out, &straight?/1)
  end

  def skipped?(_key, _pipes), do: false

  defp straight?(pipe) do
    field(pipe, :from) != field(pipe, :to) and is_nil(field(pipe, :max_visits)) and
      field(pipe, :on) not in ["error", @any_failure] and
      case Plugins.fetch(:pipe_kinds, field(pipe, :kind) || "always") do
        {:ok, kind} ->
          not (PipeKind.back?(kind) or PipeKind.splits?(kind)) and kind.info().tone != "no"

        :error ->
          false
      end
  end

  # A pipe may leave a start group while it holds no step (the trigger alone): the run then
  # starts where the pipe leads.
  defp joined(%{from: from, to: to}, start_groups) do
    case MapSet.member?(start_groups, from) do
      true -> [to]
      false -> [from, to]
    end
  end

  defp child?(%{parent: parent}) when is_binary(parent), do: true
  defp child?(_group), do: false

  defp unanswered?(%{is: is, compared_with: with}) when with in [nil, ""],
    do: MishkaAutomation.StepType.Condition.valued?(is)

  defp unanswered?(_condition), do: false

  @doc """
  The attrs `MishkaAutomation.Workflow.Definition.builder/1` takes for a draft (a map, as stored,
  or built), or the draft's own errors. See the moduledoc for how groups and pipes compile. A
  group's rules it sets none of come from the defaults of `site_id`, the workflow's site
  (`MishkaAutomation.Settings.Defaults.get/1`; nil is every site's).
  """
  @spec compile(map() | t(), String.t() | nil) :: {:ok, map()} | {:error, [map()]}
  def compile(draft, site_id \\ nil)

  def compile(%__MODULE__{} = draft, site_id) do
    with {:ok, limits} <- Definition.part(draft, :limits, Definition.Limits),
         do: {:ok, compiled(draft, limits, site_id)}
  end

  def compile(draft, site_id) when is_map(draft) do
    with {:ok, built} <- builder(draft), do: compile(built, site_id)
  end

  @doc """
  Builds the draft into a `MishkaAutomation.Workflow.Definition`, through `compile/1`. An error the
  Definition finds on a step or an edge `compile/1` made names its group or pipe instead. A draft
  that does not compile still says each step that is not set up, each For each and Fan out without
  a Join, and each rule path that reads nothing
  (`MishkaAutomation.Workflow.Definition.path_errors/1`). `site_id`
  is the workflow's site, whose defaults fill what the draft leaves out (`compile/2`), and whose
  rows a step type's `c:MishkaAutomation.StepType.check_site/2` reads once the definition builds.

  `step_retries:` in `opts` is the workflow's "When a step fails": a step of a stored draft that
  sets no `retry.max_attempts` is tried that many times again (`step_retries + 1` tries), and the
  steps it filled are named in the definition's `metadata`, so `of/1` gives the draft back
  without them. A step that sets its own keeps it; without the option, a step takes
  `MishkaAutomation.Workflow.Step.Retry`'s default.

  A step that asks a person and names nobody asks the people the draft names for the whole workflow
  (`MishkaAutomation.Workflow.Answerers.put/1`), marked in the `metadata` the same way.

  `run_mode:` is the workflow's own `run_mode` ("How it runs", ADR 0017). The workflow holds it and
  its draft never does, so whatever builds the draft as the next version would keep it gives it here.
  """
  @spec definition(map() | t(), String.t() | nil, keyword()) ::
          {:ok, Definition.t()} | {:error, [map()]}
  def definition(draft, site_id \\ nil, opts \\ []) do
    draft =
      draft
      |> RunsOn.put()
      |> Answerers.put()
      |> tried(opts[:step_retries])
      |> moded(opts[:run_mode])

    case compile(draft, site_id) do
      {:ok, attrs} ->
        attrs
        |> Definition.builder()
        |> on_site(site_id)
        |> built(attrs)
        |> beside(starts_errors(draft, site_id) ++ tool_errors(draft, site_id))

      {:error, errors} ->
        errors = draft |> on_parts(errors)
        {read, _unread} = Readable.split(draft)

        {:error,
         errors ++
           starts_errors(read, site_id) ++
           tool_errors(read, site_id) ++
           settings_errors(read, errors) ++ join_errors(read) ++ path_errors(read)}
    end
  end

  # A part of a stored draft is named by its own name where it has one, and by its place where not.
  defp on_parts(draft, errors) do
    data = Shapes.to_data(draft)

    for error <- errors do
      error |> on_part(:step, data["steps"], "id") |> on_part(:group, data["groups"], "key")
    end
  end

  defp on_part(error, key, items, name) when is_map_key(error, key) and is_list(items) do
    with n when is_integer(n) <- error[key],
         %{^name => name} when is_binary(name) <- Enum.at(items, n - 1) do
      Map.put(error, key, name)
    else
      _named -> error
    end
  end

  defp on_part(error, _key, _items, _name), do: error

  defp beside(built, []), do: built
  defp beside({:ok, _definition}, over), do: {:error, over}
  defp beside({:error, errors}, over), do: {:error, Enum.uniq(over ++ errors)}

  # Only a group in order: every other mode joins its branches by itself.
  defp join_errors(draft) do
    in_order =
      for group <- draft |> Shapes.to_data() |> Map.get("groups") |> List.wrap(),
          is_map(group),
          group["mode"] in [nil, "in_order"],
          do: group["key"]

    draft
    |> raw_steps()
    |> Enum.filter(&(is_map(&1) and field(&1, :group) in in_order))
    |> Enum.map(&Map.new([:id, :name, :type, :group], fn key -> {key, field(&1, key)} end))
    |> Definition.join_errors()
  end

  defp tried(%{} = draft, retries)
       when is_integer(retries) and retries >= 0 and not is_struct(draft) do
    data = Shapes.to_data(draft)

    case Enum.map_reduce(raw_steps(data), [], &tried_step(&1, &2, retries + 1)) do
      {_steps, []} -> data
      {steps, filled} -> data |> Map.put("steps", steps) |> tried_named(Enum.reverse(filled))
    end
  end

  defp tried(draft, _retries), do: draft

  defp moded(%{} = draft, mode) when not is_nil(mode) and not is_struct(draft) do
    draft
    |> Shapes.to_data()
    |> Map.update("limits", %{"run_mode" => to_string(mode)}, fn
      limits when is_map(limits) or is_nil(limits) ->
        Map.put(limits || %{}, "run_mode", to_string(mode))

      wrong_kind ->
        wrong_kind
    end)
  end

  defp moded(draft, _mode), do: draft

  defp tried_named(%{"metadata" => metadata} = data, _filled)
       when not is_map(metadata) and not is_nil(metadata),
       do: data

  defp tried_named(data, filled),
    do: Map.put(data, "metadata", Map.put(data["metadata"] || %{}, @tried, filled))

  defp tried_step(%{"retry" => retry} = step, filled, _tries)
       when not is_map(retry) and not is_nil(retry),
       do: {step, filled}

  defp tried_step(%{"retry" => %{"max_attempts" => attempts}} = step, filled, _tries)
       when not is_nil(attempts),
       do: {step, filled}

  defp tried_step(%{"id" => id} = step, filled, tries) when is_binary(id) do
    retry = Map.put(step["retry"] || %{}, "max_attempts", tries)
    {Map.put(step, "retry", retry), [id | filled]}
  end

  defp tried_step(step, filled, _tries), do: {step, filled}

  # More triggers than the site allows (`MishkaAutomation.Settings.Defaults.max_starts/1`).
  defp starts_errors(draft, site_id) do
    count = draft |> raw_triggers() |> length()
    max = Defaults.max_starts(site_id)

    case count > max do
      true ->
        :triggers
        |> error(
          plain(
            "default",
            gettext_noop("This workflow has {$count} starts; this site allows at most {$max}."),
            count: count,
            max: max
          )
        )
        |> found()

      false ->
        []
    end
  end

  # A step type's own rules on the site's rows (`c:MishkaAutomation.StepType.check_site/2`), asked
  # once the definition builds, each refusal said on its step.
  defp on_site({:ok, definition}, site_id) when is_binary(site_id) do
    definition.steps
    |> Enum.flat_map(&site_errors(&1, site_id))
    |> checked(definition)
  end

  defp on_site(built, _site_id), do: built

  defp site_errors(step, site_id) do
    with {:ok, module} <- Plugins.fetch(:step_types, step.type),
         true <- function_exported?(module, :check_site, 2),
         {:error, message} <- module.check_site(step.settings, site_id) do
      :steps |> error(message, step: step.id, rule: "site_check") |> found()
    else
      _fine -> []
    end
  end

  # A "Use a CMS tool" step whose call would fail at every run: its values are not ones the tool takes
  # (`MishkaAutomation.Tools.Arguments`), or the site no longer has the outside server's tool (#66).
  # One read of the site's servers, and only when a step calls one; without a site nothing is said of
  # an outside tool.
  defp tool_errors(draft, site_id) do
    calls =
      for step <- raw_steps(draft),
          is_map(step),
          step = Shapes.to_data(step),
          tool = Use.tool_of(step),
          do: {step, tool}

    outside = outside_tools(calls, site_id)

    for {step, tool} <- calls,
        {field, message} when message != nil <- [tool_error(step, tool, outside, site_id)],
        found <- found(error(field, message, step: step["id"], group: step["group"])),
        do: found
  end

  defp tool_error(_step, "outside:" <> _tool, _outside, nil), do: {:args, nil}

  defp tool_error(step, "outside:" <> _rest = tool, outside, _site_id) do
    case Enum.any?(outside, &(&1.name == tool)) do
      true ->
        {:args, Arguments.wrong(tool, get_in(step, ["settings", "args"]), outside)}

      false ->
        {:steps,
         plain(
           "default",
           gettext_noop(
             "The step calls {$tool}, a tool of an outside server this site no longer has. Pick another tool or add the server again."
           ),
           tool: tool
         )}
    end
  end

  defp tool_error(step, tool, _outside, _site_id),
    do: {:args, Arguments.wrong(tool, get_in(step, ["settings", "args"]))}

  defp outside_tools(calls, site_id) do
    case site_id != nil and Enum.any?(calls, &match?({_step, "outside:" <> _tool}, &1)) do
      true -> MishkaAutomation.Hub.Servers.site_tools(site_id)
      false -> []
    end
  end

  defp raw_triggers(%__MODULE__{triggers: triggers}) when is_list(triggers), do: triggers
  defp raw_triggers(%{"triggers" => triggers}) when is_list(triggers), do: triggers
  defp raw_triggers(%{triggers: triggers}) when is_list(triggers), do: triggers
  defp raw_triggers(_draft), do: []

  defp built({:ok, definition}, _attrs), do: {:ok, definition}

  defp built({:error, errors}, attrs) do
    groups = Map.new(attrs["groups"] || [], &{&1["key"], &1})
    {:error, Enum.map(errors, &(&1 |> locate(attrs) |> worded(groups)))}
  end

  # A run comes into a group, never into one of its steps, so a step nothing leads to is said on
  # its group, by the group's name, whether a person made the step or `compile/1` did. A group
  # inside another has no pipes: it runs when the group on the canvas holding it runs, so the
  # pipe goes into that one.
  defp worded(%{rule: "unreached", group: group} = found, groups)
       when is_map_key(groups, group) do
    name = groups[group]["name"]

    message =
      case outermost(group, groups, MapSet.new()) do
        ^group ->
          plain(
            "default",
            gettext_noop(
              "Nothing leads to the group {$group}. Draw a pipe into it from the start group or another group."
            ),
            group: name
          )

        top ->
          plain(
            "default",
            gettext_noop(
              "Nothing leads to the group {$group}. It runs inside {$top}, so draw a pipe into {$top} from the start group or another group."
            ),
            group: name,
            top: groups[top]["name"]
          )
      end

    found |> Map.delete(:step) |> Map.put(:message, message)
  end

  defp worded(found, _groups), do: found

  # The group on the canvas that `key` sits inside at any depth, or `key` itself.
  defp outermost(key, groups, seen) do
    parent = groups[key]["parent"]

    case is_map_key(groups, parent) and not MapSet.member?(seen, parent) do
      true -> outermost(parent, groups, MapSet.put(seen, key))
      false -> key
    end
  end

  # A draft that does not build still says every step that is not set up, so a bad pipe never
  # hides them: each step it holds is built as the Definition would (its type and settings). A
  # draft keeps steps that are not set up yet, so `builder/1` never asks this.
  defp settings_errors(draft, errors) do
    named = MapSet.new(errors, & &1[:step])

    draft
    |> raw_steps()
    |> Enum.filter(&is_map/1)
    |> Enum.map(&Shapes.to_data/1)
    |> Enum.reject(&MapSet.member?(named, &1["id"]))
    |> Enum.flat_map(&step_errors/1)
  end

  # Its rules' paths too, each said on its own, as `Definition.path_errors/1` judges them.
  defp path_errors(draft) do
    steps = raw_steps(draft)

    groups =
      for step <- steps, is_map(step), into: %{}, do: {field(step, :id), field(step, :group)}

    steps
    |> Definition.path_errors()
    |> Enum.map(&Map.put(&1, :group, groups[&1.step]))
  end

  defp field(step, key), do: Map.get(step, key) || Map.get(step, to_string(key))

  defp raw_steps(%__MODULE__{steps: steps}), do: steps
  defp raw_steps(%{"steps" => steps}) when is_list(steps), do: steps
  defp raw_steps(%{steps: steps}) when is_list(steps), do: steps
  defp raw_steps(_draft), do: []

  defp step_errors(%{"id" => id} = step) when is_binary(id) do
    case Definition.build_step(step) do
      {:ok, _built} -> []
      {:error, errors} -> Enum.map(errors, &Map.merge(&1, %{step: id, group: step["group"]}))
    end
  end

  defp step_errors(_step), do: []

  @doc """
  What may surprise a person in a draft that builds, without stopping it from being published:
  a group that starts over when it fails (an in-order group with `retry.times` above 0) and holds
  a step whose effect cannot be taken back (`effect: :permanent`) runs that step again. One map per
  warning, with `:group`, `:step` and `:message`.
  """
  @spec warnings(map() | t()) :: [map()]
  def warnings(%__MODULE__{} = draft) do
    for %{mode: "in_order"} = group <- draft.groups,
        retried?(group),
        step <- draft.steps,
        step.group == group.key,
        permanent?(step) do
      %{
        group: group.key,
        step: step.id,
        message:
          plain(
            "default",
            gettext_noop(
              "Group {$group} starts over when it fails, and runs {$step} again, which cannot be taken back."
            ),
            group: group.name,
            step: step.name
          )
      }
    end
  end

  def warnings(draft) when is_map(draft) do
    case builder(draft) do
      {:ok, built} -> warnings(built)
      {:error, _errors} -> []
    end
  end

  @doc """
  `warnings/1` of the draft and those of `definition`, the one it built, for the site `site_id`
  (`MishkaAutomation.Workflow.Definition.warnings/2`): what the Builder's Audit and a workflow's
  `draft_problems` show without stopping a publish.
  """
  @spec warnings(map() | t(), Definition.t(), String.t() | nil) :: [map()]
  def warnings(draft, %Definition{} = definition, site_id \\ nil),
    do: warnings(draft) ++ Definition.warnings(definition, site_id)

  @doc """
  The warnings of a draft that does not build: those that read its starts alone
  (`MishkaAutomation.Workflow.Definition.start_warnings/1`), shown beside its errors.
  """
  @spec start_warnings(map() | t()) :: [map()]
  def start_warnings(draft), do: draft |> raw_triggers() |> Definition.start_warnings()

  defp retried?(%{rules: %{retry: %{times: times}}}) when is_integer(times) and times > 0,
    do: true

  defp retried?(_group), do: false

  defp permanent?(%{type: type}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).effect == :permanent
      :error -> false
    end
  end

  @doc """
  The draft a built definition was compiled from, as stored data: its groups, its pipes and the
  steps a person made. Publishing and restoring put it back on the workflow. A limit the person
  left empty stays out of it, so the draft never holds a value nobody typed: a run limit left
  empty keeps taking the site's (`MishkaAutomation.Settings.Defaults.run_limit/2`), and a step's
  tries filled from the workflow's "When a step fails" (`definition/3`) keep taking it, as a step that
  names nobody to answer its cards keeps asking the workflow's people (`MishkaAutomation.Workflow.Answerers`).
  """
  @spec of(Definition.t() | map()) :: map()
  def of(definition) do
    data = Shapes.to_data(definition)
    filled = get_in(data, ["metadata", @tried]) || []
    of_groups = get_in(data, ["metadata", RunsOn.mark()]) || []
    of_workflow = get_in(data, ["metadata", Answerers.mark()]) || []

    data
    |> Map.take([
      "meta",
      "triggers",
      "inputs",
      "limits",
      "knowledge",
      "metadata",
      "groups",
      "pipes"
    ])
    |> Map.update("limits", nil, &set_limits/1)
    |> Map.update("triggers", nil, &unentered/1)
    |> Map.update("metadata", nil, &untried_metadata/1)
    |> Map.put(
      "steps",
      for(
        step <- data["steps"] || [],
        not made?(step),
        do:
          step
          |> untried(filled)
          |> RunsOn.out(of_groups)
          |> Answerers.out(of_workflow)
          |> Map.drop(["keep_rounds", "group_budgets"])
      )
    )
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  @doc "The name in a definition's `metadata` of the steps whose tries came from the workflow's own."
  @spec tried_mark() :: String.t()
  def tried_mark, do: @tried

  defp untried_metadata(%{} = metadata),
    do: Map.drop(metadata, [@tried, RunsOn.mark(), Answerers.mark()])

  defp untried_metadata(metadata), do: metadata

  defp untried(%{"id" => id, "retry" => %{} = retry} = step, filled) do
    case id in filled do
      true -> Map.put(step, "retry", Map.delete(retry, "max_attempts"))
      false -> step
    end
  end

  defp untried(step, _filled), do: step

  defp set_limits(%{} = limits), do: Map.reject(limits, fn {_key, value} -> is_nil(value) end)
  defp set_limits(limits), do: limits

  # A trigger's entry is written by `compile/2`, never by a person.
  defp unentered(triggers) when is_list(triggers),
    do: Enum.map(triggers, &if(is_map(&1), do: Map.delete(&1, "entry"), else: &1))

  defp unentered(triggers), do: triggers

  @doc "Whether a step of a definition was made by `compile/1`, not by a person."
  @spec made?(map()) :: boolean()
  def made?(%{"id" => id}) when is_binary(id), do: String.contains?(id, @made)
  def made?(%{id: id}) when is_binary(id), do: String.contains?(id, @made)
  def made?(_step), do: false

  @doc """
  Each of `steps` with its place and its number among the steps a person made. A join or a check
  a pipe compiled to has a place and no number, so the numbers go as far as a count of the steps.

      iex> steps = [%{"id" => "read"}, %{"id" => "read__loop"}, %{"id" => "tell"}]
      iex> for {step, {place, number}} <- MishkaAutomation.Workflow.Draft.numbered(steps), do: {step["id"], place, number}
      [{"read", 0, 1}, {"read__loop", 1, nil}, {"tell", 2, 2}]
  """
  @spec numbered([map()]) :: [{map(), {non_neg_integer(), pos_integer() | nil}}]
  def numbered(steps) do
    {numbered, _last} =
      steps
      |> Enum.with_index()
      |> Enum.map_reduce(0, fn {step, at}, last ->
        case made?(step) do
          true -> {{step, {at, nil}}, last}
          false -> {{step, {at, last + 1}}, last + 1}
        end
      end)

    numbered
  end

  @doc """
  The ids of the steps a person made on the line of the start `key` (`nil` is the main one's), in
  the definition's order: the steps a run of it counts and its cards number, as the publish window
  and the lane count them. The ones a group or a pipe compiled to are not among them.
  """
  @spec own_steps(Definition.t(), String.t() | nil) :: [String.t()]
  def own_steps(definition, key) do
    line = Definition.line(definition, key)
    for %{id: id} = step <- definition.steps, id in line, not made?(step), do: id
  end

  defp compiled(draft, limits, site_id) do
    defaults = Defaults.get(site_id)

    rules = Map.new(draft.groups, &{&1.key, GroupRules.resolve(&1, limits, defaults)})

    wired = Splits.wired(draft.pipes, draft |> starts() |> Enum.map(& &1.group))
    onwards = wired.onwards
    all_parts = compile_groups(draft, rules)
    parts = Enum.filter(all_parts, &is_nil(&1.parent))
    made = Map.new(all_parts, &{&1.key, &1})

    caught =
      for group <- draft.groups,
          catches?(made[group.key], rules[group.key]),
          into: MapSet.new(),
          do: group.key

    piped =
      Enum.reject(wired.pipes, fn {pipe, _n} ->
        pipe.on == "error" and MapSet.member?(caught, pipe.from)
      end)

    split = split_parts(wired.splits, draft, {limits, defaults}, made)
    by_key = made |> Map.merge(split) |> passed_through(draft, piped)
    names = names(draft.groups, wired.splits)

    catches =
      draft.groups
      |> Enum.map(&catch_part(&1, by_key[&1.key], rules[&1.key], onwards, by_key))
      |> Enum.reject(&is_nil/1)

    carried =
      draft.groups
      |> Enum.reject(&MapSet.member?(caught, &1.key))
      |> Enum.flat_map(&carry_on_edges(&1, by_key[&1.key], rules[&1.key], onwards, by_key))

    own =
      Enum.flat_map(draft.groups, &own_fallbacks(&1, by_key[&1.key], onwards, by_key, caught))

    owned = MapSet.new(own, & &1.step)
    catches = Enum.map(catches, &%{&1 | edges: unowned(&1.edges, owned)})
    carried = unowned(carried, owned)

    {pipe_steps, pipe_edges} =
      piped
      |> Enum.flat_map(&followed(&1, piped, by_key, caught))
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort_by(fn {_bucket, [{_pipe, n} | _]} -> n end)
      |> open_ends(by_key)
      |> Enum.map(fn {ons, pipes, rest} -> pipe_chain(pipes, ons, rest, by_key, names) end)
      |> Enum.unzip()

    pipe_edges = List.flatten(pipe_edges)

    steps =
      (Enum.flat_map(parts, &part_steps(&1, wired.splits, split)) ++
         List.flatten(pipe_steps) ++
         Enum.flat_map(catches, & &1.steps) ++ Enum.flat_map(own, & &1.steps))
      |> kept_rounds(draft)
      |> group_levels(draft)
      |> group_budgets(draft)

    entries =
      Map.new(starts(draft), &{&1.place, entry(by_key[&1.group], piped, by_key)})

    %{
      "meta" => draft.meta,
      "triggers" => entered(draft.triggers, entries),
      "inputs" => draft.inputs,
      "limits" => draft.limits,
      "knowledge" => draft.knowledge,
      "metadata" => draft.metadata,
      "groups" => draft.groups,
      "pipes" => draft.pipes,
      "steps" => opened(steps, entries[1]),
      "edges" =>
        Enum.flat_map(parts, & &1.edges) ++
          Enum.flat_map(wired.splits, &split_edges(&1, by_key, pipe_edges, onwards)) ++
          pipe_edges ++
          Enum.flat_map(catches, & &1.edges) ++ carried ++ Enum.flat_map(own, & &1.edges)
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
    |> Shapes.to_data()
  end

  defp names(groups, splits) do
    names = Map.new(groups, &{&1.key, &1.name})
    Enum.into(splits, names, &{Parts.meeting_key(&1.group), names[&1.meets]})
  end

  # Each split's own part, by the two places a pipe enters it: its made start, after the group, and
  # its join, where the ways end.
  defp split_parts(splits, draft, {limits, defaults}, made) do
    groups = Map.new(draft.groups, &{&1.key, &1})

    for %{group: key, ways: ways} <- splits, reduce: %{} do
      parts ->
        entries = for %{first: first, pipe: n} <- ways, do: {made[first].entry, n}
        part = Parts.ways(groups[key], entries, GroupRules.ways(groups[key], limits, defaults))

        Map.merge(parts, %{
          Parts.ways_key(key) => part,
          Parts.meeting_key(key) => %{part | entry: part.exit}
        })
    end
  end

  # A group's steps in the order a run meets them: the join of the ways that meet at it first, and
  # after it the start of the ways that leave it, whose join follows at once when they meet nowhere.
  defp part_steps(part, splits, split) do
    joins =
      for %{group: key, meets: meets} <- splits, meets == part.key do
        List.last(split[Parts.ways_key(key)].steps)
      end

    leaves =
      for %{group: key, meets: meets} <- splits, key == part.key do
        [start, join] = split[Parts.ways_key(key)].steps
        if meets, do: [start], else: [start, join]
      end

    joins ++ part.steps ++ List.flatten(leaves)
  end

  # A split's edges into its ways, and the one its join takes when the ways failed: the failure path
  # the last step of the split group takes, or the one that group's own fallback holds.
  defp split_edges(%{group: key}, by_key, pipe_edges, onwards) do
    %{exit: join, edges: edges} = by_key[Parts.ways_key(key)]
    %{exit: last} = part = by_key[key]

    failed =
      case {Enum.find(pipe_edges, &(last != nil and &1.from == last and &1.on == "error")),
            pipe_targets(%{key: key, name: nil}, part, onwards, by_key).error_pipe} do
        {%{} = edge, _target} -> [%{edge | from: join}]
        {nil, nil} -> []
        {nil, target} -> [Parts.edge(join, target, "error", group: key)]
      end

    edges ++ failed
  end

  # The outcomes a pipe leads from, each with the pipe: the one it names or its group's own, and
  # for `any_failure` every failure of the group's last step no other plain pipe follows.
  defp followed({%{on: @any_failure, from: from}, _n} = numbered, piped, by_key, caught) do
    named = for {%{from: ^from} = pipe, _n} <- piped, not conditional?(pipe), do: pipe.on
    group_own = if MapSet.member?(caught, from), do: ["error"], else: []

    for on <- failures_of(by_key[from]) -- (named ++ group_own), do: {{from, [on]}, numbered}
  end

  defp followed({%{on: on, from: from}, _n} = numbered, _piped, _by_key, _caught)
       when is_binary(on),
       do: [{{from, [on]}, numbered}]

  defp followed({%{from: from}, _n} = numbered, piped, by_key, _caught) do
    named = for {%{from: ^from, on: on}, _n} when is_binary(on) <- piped, do: on

    case Parts.ons(by_key[from]) do
      [on] -> [{{from, [on]}, numbered}]
      several -> [{{from, unnamed(several -- named, by_key[from])}, numbered}]
    end
  end

  defp unnamed([], part), do: [part.on]
  defp unnamed(ons, _part), do: ons

  # Each chain of pipes with where it goes on when none of its conditions holds and it has no plain
  # pipe: a chain on one of several outcomes a step goes on with goes on to the pipes that name none.
  defp open_ends(chains, by_key) do
    rest =
      for {{from, _ons}, [{%{on: nil}, _n} | _more] = pipes} <- chains, into: %{} do
        {from, pipes |> Enum.split_with(&checked?(&1, Parts.ons(by_key[from]))) |> opens(by_key)}
      end

    for {{from, ons}, [{%{on: named}, _n} | _more] = pipes} <- chains do
      several = Parts.ons(by_key[from])
      shared? = is_binary(named) and named in several and match?([_one, _two | _more], several)
      {ons, pipes, if(shared?, do: rest[from])}
    end
  end

  defp opens({[{_pipe, n} | _more], _plain}, _by_key), do: {check_id(n), n}
  defp opens({[], [{pipe, n} | _more]}, by_key), do: {by_key[pipe.to].entry, n}

  defp failures_of(part) do
    with %{type: type} = step <- Enum.find(part.steps, &(&1.id == part.exit)),
         {:ok, module} <- Plugins.fetch(:step_types, type) do
      own = StepType.failures(Plugins.values(module)) -- ["error"]
      Enum.filter(own, &(&1 in StepType.outcomes(module, step.settings))) ++ ["error"]
    else
      _made_or_unknown -> ["error"]
    end
  end

  # A loop that keeps its rounds marks every step it runs again (`keep_rounds`), so the engine
  # keeps each round of them: the steps of the groups on a way from the group it goes back to up
  # to the group it leaves, and of the groups inside them.
  defp kept_rounds(steps, draft) do
    case Enum.filter(draft.pipes, &(&1.keep_rounds == true and is_integer(&1.max_visits))) do
      [] ->
        steps

      loops ->
        looped = Enum.reduce(loops, MapSet.new(), &MapSet.union(&2, loop_body(&1, draft)))
        Enum.map(steps, &mark_rounds(&1, looped))
    end
  end

  # A step of a group with its own level, or inside one, carries the lowest level on its way up,
  # which the engine's level gate takes when it is lower than the run's (`MishkaAutomation.Engine.Walk`).
  defp group_levels(steps, draft) do
    by_key = Map.new(draft.groups, &{&1.key, &1})

    case Enum.any?(draft.groups, &is_integer(&1.level)) do
      false -> steps
      true -> Enum.map(steps, &group_level(&1, by_key))
    end
  end

  defp group_level(%{"group" => group} = step, by_key) do
    case level_up(group, by_key, nil, []) do
      nil -> step
      level -> Map.put(step, "level", level)
    end
  end

  defp group_level(%{group: group} = step, by_key) do
    case level_up(group, by_key, nil, []) do
      nil -> step
      level -> Map.put(step, :level, level)
    end
  end

  defp group_level(step, _by_key), do: step

  defp level_up(nil, _by_key, level, _seen), do: level

  defp level_up(key, by_key, level, seen) do
    case {key in seen, by_key[key]} do
      {false, %{level: own, parent: parent}} ->
        level_up(parent, by_key, lowest(level, own), [key | seen])

      _gone_or_looped ->
        level
    end
  end

  defp lowest(nil, own), do: own
  defp lowest(level, nil), do: level
  defp lowest(level, own), do: min(level, own)

  # A step carries the budget of each group on its way up that has one, the nearest first, and the
  # whole run's last (`max_cost`), so the engine asks no other step or row for them
  # (`MishkaAutomation.Spend.GroupCap`).
  defp group_budgets(steps, draft) do
    by_key = Map.new(draft.groups, &{&1.key, &1})
    run = draft.limits |> limits_value(:max_cost) |> run_budget()
    Enum.map(steps, &group_budget(&1, by_key, run))
  end

  defp run_budget(nil), do: []
  defp run_budget(cap), do: [GroupCap.run(cap)]

  defp group_budget(%{"group" => group} = step, by_key, run) do
    case budgets_up(group, by_key, []) ++ run do
      [] -> step
      budgets -> Map.put(step, "group_budgets", budgets)
    end
  end

  defp group_budget(%{group: group} = step, by_key, run) do
    case budgets_up(group, by_key, []) ++ run do
      [] -> Map.replace(step, :group_budgets, nil)
      budgets -> Map.put(step, :group_budgets, budgets)
    end
  end

  defp group_budget(step, _by_key, _run), do: step

  defp budgets_up(key, by_key, seen) do
    case {key in seen, by_key[key]} do
      {false, %{budget: cap, parent: parent, name: name}} ->
        budget_of(key, name, cap) ++ budgets_up(parent, by_key, [key | seen])

      _none_gone_or_looped ->
        []
    end
  end

  defp budget_of(_key, _name, nil), do: []
  defp budget_of(key, name, cap), do: [%{"group" => key, "name" => name, "cap" => cap}]

  defp mark_rounds(step, looped) do
    case MapSet.member?(looped, Map.get(step, :group)) do
      true -> Map.put(step, :keep_rounds, true)
      false -> step
    end
  end

  defp loop_body(loop, draft) do
    forward = Enum.reject(draft.pipes, &is_integer(&1.max_visits))
    after_to = reached(loop.to, forward, & &1.from, & &1.to)
    before_from = reached(loop.from, forward, & &1.to, & &1.from)

    draft.groups
    |> Enum.map(& &1.key)
    |> Enum.filter(&(MapSet.member?(after_to, &1) and MapSet.member?(before_from, &1)))
    |> MapSet.new()
    |> MapSet.union(MapSet.new([loop.to, loop.from]))
    |> with_inner(draft.groups)
  end

  # The groups `key` leads to along `pipes` (from `from` to `to` of each), itself among them.
  defp reached(key, pipes, from, to) do
    Stream.iterate(MapSet.new([key]), fn seen ->
      for pipe <- pipes, MapSet.member?(seen, from.(pipe)), into: seen, do: to.(pipe)
    end)
    |> Stream.chunk_every(2, 1)
    |> Enum.find_value(fn [seen, next] -> if MapSet.equal?(seen, next), do: seen end)
  end

  defp with_inner(keys, groups) do
    inner = for %{key: key, parent: parent} <- groups, MapSet.member?(keys, parent), do: key
    grown = MapSet.union(keys, MapSet.new(inner))

    case MapSet.equal?(grown, keys) do
      true -> keys
      false -> with_inner(grown, groups)
    end
  end

  # An empty group a run skips (`skipped?/2`) is entered where its pipe out leads: that pipe's
  # condition, the group after it (itself skipped, when it is one too), or nowhere.
  defp passed_through(by_key, draft, piped) do
    starts = draft |> starts() |> MapSet.new(& &1.group)

    skipped =
      for %{key: key, parent: nil} <- draft.groups,
          by_key[key].entry == nil,
          not MapSet.member?(starts, key),
          skipped?(key, draft.pipes),
          into: MapSet.new(),
          do: key

    Enum.reduce(skipped, by_key, &through(&2, &1, piped, skipped, MapSet.new()))
  end

  defp through(by_key, key, piped, skipped, seen) do
    seen = MapSet.put(seen, key)

    after_it =
      case Enum.find(piped, fn {pipe, _n} -> pipe.from == key end) do
        {%{to: to}, _n} -> to
        nil -> nil
      end

    by_key =
      case MapSet.member?(skipped, after_it) and not MapSet.member?(seen, after_it) do
        true -> through(by_key, after_it, piped, skipped, seen)
        false -> by_key
      end

    put_in(by_key, [key, :entry], entry(by_key[key], piped, by_key))
  end

  # A group with a retry or a fallback other than the default gets one made `caught` step every
  # failure leads to: a capped loop back to its entry, then the fallback (ADR 0006). A group with
  # neither, and no failure rule that carries on, makes nothing.
  defp catches?(%{entry: nil}, _rules), do: false

  defp catches?(_part, rules) do
    retry = rules["retry"] || %{}
    {retry["times"] || 0, retry["then"] || "pipe"} != {0, "pipe"}
  end

  defp catch_part(group, part, rules, pipes, by_key) do
    case catches?(part, rules) do
      true ->
        retry = rules["retry"] || %{}

        caught(
          group,
          part,
          rules,
          retry["times"] || 0,
          retry["then"] || "pipe",
          pipe_targets(group, part, pipes, by_key)
        )

      false ->
        nil
    end
  end

  defp caught(group, part, rules, times, then, context) do
    {:ok, fallback} = Plugins.fetch(:fallbacks, then)
    fall = fallback.compile(group, context)

    step =
      group
      |> Parts.made_step(
        "failed",
        "caught",
        plain("default", gettext_noop("{$group}: failed"), group: group.name)
      )
      |> Map.merge(%{
        settings: %{"group" => group.name, "times" => times},
        retry: %{"max_attempts" => 1}
      })

    back =
      case times do
        0 ->
          [Parts.edge(step.id, fall.entry, "ok", group: group.key)]

        n ->
          [
            Parts.edge(step.id, part.entry, "ok",
              group: group.key,
              max_visits: n,
              exhausted_to: fall.entry
            )
          ]
      end

    %{
      key: group.key,
      steps: [step | fall.steps],
      edges: failures(group, part, rules, step.id) ++ back ++ fall.edges
    }
  end

  # A step's own "If it still fails" (`fallback`), in a group that runs in order: its failure
  # enters the fallback, made for the step as a group's is for the group (`again` the step itself,
  # `carry_on` the next member or where the group's pipes go, `error_pipe` the group's "If it
  # fails" pipe), and leaves its group's catch and carry-on edges (`unowned/2`). On the last step
  # of a group whose "If it fails" pipe it already takes (a group that does not catch), the pipe
  # leads and the step's choice is not made.
  defp own_fallbacks(_group, %{entry: nil}, _pipes, _by_key, _caught), do: []

  defp own_fallbacks(%{mode: "in_order"} = group, part, pipes, by_key, caught) do
    targets = pipe_targets(group, part, pipes, by_key)
    members = part.members
    last = length(members) - 1

    for {%Step{fallback: key} = step, at} <- Enum.with_index(members),
        key not in [nil, ""],
        not (at == last and is_binary(targets.error_pipe) and
               not MapSet.member?(caught, group.key)),
        do:
          own_fallback(group, {step, at}, key, next_entry(members, at, targets.carry_on), targets)
  end

  defp own_fallbacks(_group, _part, _pipes, _by_key, _caught), do: []

  defp next_entry(members, at, carry_on) do
    case Enum.at(members, at + 1) do
      nil -> carry_on
      next -> Parts.link(next).entry
    end
  end

  defp own_fallback(group, {step, at}, key, next, targets) do
    {:ok, fallback} = Plugins.fetch(:fallbacks, key)
    name = plain("default", gettext_noop("{$group}: {$step}"), group: group.name, step: step.name)
    own = %{group | key: "#{group.key}#{@made}s#{at + 1}", name: name}

    fall =
      fallback.compile(own, %{
        again: step.id,
        carry_on: next,
        error_pipe: targets.error_pipe,
        name: name
      })

    %{
      step: step.id,
      steps: Enum.map(fall.steps, &Map.put(&1, :group, group.key)),
      edges:
        Enum.map(
          [Parts.edge(step.id, fall.entry, "error", group: group.key) | fall.edges],
          &Map.put(&1, :group, group.key)
        )
    }
  end

  defp unowned(edges, owned),
    do: Enum.reject(edges, &(&1.on == "error" and MapSet.member?(owned, &1.from)))

  # An in-order group whose failure rule carries on (`chain: :skip`): a member that failed for good
  # goes on to the next member, the last one to where the group's pipes go; its output is
  # `%{"error" => message}`, which later steps read. A together or for-each group carries on
  # through its gate instead.
  defp carry_on_edges(_group, %{entry: nil}, _rules, _pipes, _by_key), do: []

  defp carry_on_edges(group, part, rules, pipes, by_key) do
    with false <- gate?(part),
         {:ok, rule} <- Plugins.fetch(:failure_rules, rules["on_failure"] || "fail"),
         :skip <- rule.info().chain do
      links = Enum.map(part.members, &Parts.link/1)
      targets = pipe_targets(group, part, pipes, by_key)
      after_last = if targets.error_pipe, do: nil, else: targets.carry_on
      nexts = Enum.map(Enum.drop(links, 1), & &1.entry) ++ [after_last]

      for {link, to} <- Enum.zip(links, nexts),
          not is_nil(to),
          do: Parts.edge(link.exit, to, "error", group: group.key)
    else
      _no -> []
    end
  end

  defp gate?(part) do
    match?(
      %{type: type} when type in ["fan_out", "for_each"],
      Enum.find(part.steps, &(&1.id == part.entry))
    )
  end

  # where a failure of the group enters its catch step: the join's error, or each member's
  defp failures(group, part, _rules, to) do
    case Enum.find(part.steps, &(&1.id == part.entry)) do
      %{type: type} when type in ["fan_out", "for_each"] ->
        [Parts.edge(part.exit, to, "error", group: group.key)]

      _in_order ->
        Enum.map(part.members, &Parts.edge(Parts.link(&1).exit, to, "error", group: group.key))
    end
  end

  defp pipe_targets(group, part, pipes, by_key) do
    target = fn on ->
      Enum.find_value(pipes, fn pipe ->
        (pipe.from == group.key and not conditional?(pipe) and (pipe.on || part.on) == on) &&
          by_key[pipe.to].entry
      end)
    end

    %{
      again: part.entry,
      carry_on: target.(part.on),
      error_pipe: target.("error") || target.(@any_failure),
      name: group.name
    }
  end

  # Bottom-up: a group's members are its steps and the groups inside it (each compiled first),
  # in place order; the parent's mode treats a child's part like one step.
  defp compile_groups(draft, rules) do
    children = Enum.group_by(draft.groups, & &1.parent)
    Enum.map(draft.groups, &compiled_group(&1, draft, children, rules))
  end

  defp compiled_group(group, draft, children, rules) do
    steps = Enum.filter(draft.steps, &(&1.group == group.key))

    inner =
      for child <- Map.get(children, group.key, []),
          part = compiled_group(child, draft, children, rules),
          part.entry != nil,
          do: {child.place || length(steps), part}

    members = place(steps, inner)

    group
    |> group_part(members, %{rules: rules[group.key]})
    |> Map.merge(%{members: members, parent: group.parent})
  end

  defp place(steps, inner) do
    inner
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.reverse()
    |> Enum.reduce(steps, fn {at, part}, members ->
      List.insert_at(members, min(at, length(steps)), part)
    end)
  end

  defp group_part(group, [], _context), do: Parts.empty(group)

  defp group_part(group, members, context) do
    {:ok, mode} = Plugins.fetch(:group_modes, group.mode)
    mode.compile(group, members, context)
  end

  # Where a run from a start begins: its start group's first step, or when the group holds none,
  # the first condition of the pipes that leave it, or else where its first pipe leads. Nil for a
  # start with no group, or an empty one no pipe leaves.
  defp entry(nil, _piped, _by_key), do: nil

  defp entry(%{entry: nil, key: start}, piped, by_key) do
    out = Enum.filter(piped, fn {pipe, _n} -> pipe.from == start end)

    case Enum.find(out, fn {pipe, _n} -> conditional?(pipe) end) do
      {_pipe, n} -> check_id(n)
      nil -> Enum.find_value(out, fn {pipe, _n} -> by_key[pipe.to].entry end)
    end
  end

  defp entry(%{entry: entry}, _piped, _by_key), do: entry

  defp entered(triggers, entries) when is_list(triggers) do
    triggers
    |> Enum.with_index(1)
    |> Enum.map(fn
      {trigger, n} when is_map(trigger) ->
        trigger |> Map.drop([:entry, "entry"]) |> Map.put("entry", entries[n])

      {trigger, _n} ->
        trigger
    end)
  end

  defp entered(triggers, _entries), do: triggers

  defp opened(steps, nil), do: steps

  defp opened(steps, id) do
    {first, rest} = Enum.split_with(steps, &(Map.get(&1, :id) == id))
    first ++ rest
  end

  defp pipe_chain(pipes, ons, rest, by_key, names) do
    {checked, plain} = Enum.split_with(pipes, &checked?(&1, ons))
    checked = Enum.sort_by(checked, fn {pipe, _n} -> not conditional?(pipe) end)
    [{first, _n} | _] = pipes
    exit = by_key[first.from].exit
    starts = Enum.map(ons, &{exit, &1})
    nexts = next_pipes(checked, plain, rest, by_key)

    {steps, edges, last} =
      checked
      |> Enum.zip(nexts)
      |> Enum.reduce({[], [], starts}, fn {{pipe, n}, next}, {steps, edges, starts} ->
        check = condition_step(pipe, n, names, exit)
        into = Enum.flat_map(starts, &entered(&1, check.id, n))

        out =
          taken(
            check.id,
            by_key[pipe.to].entry,
            [pipe: n, max_visits: goes_back(pipe.max_visits)] ++ at_cap(pipe, next)
          )

        {[check | steps], out ++ into ++ edges, [{check.id, "false"}]}
      end)

    plain_edges =
      for {pipe, n} <- plain, {from, on} <- last, from != nil, by_key[pipe.to].entry != nil do
        origin = [pipe: n, max_visits: goes_back(pipe.max_visits)] ++ at_cap(pipe, nil)
        Parts.edge(from, by_key[pipe.to].entry, on, origin)
      end

    {Enum.reverse(steps), Enum.reverse(edges, plain_edges ++ to_rest(plain, rest, last))}
  end

  defp to_rest([], {to, n}, last) when is_binary(to), do: Enum.flat_map(last, &entered(&1, to, n))
  defp to_rest(_plain, _none, _last), do: []

  # A pipe that goes through a check of its own first: one with a condition, and a capped one on
  # several outcomes, so that its rounds are counted at one place and not once for each.
  defp checked?({pipe, _n}, ons),
    do: conditional?(pipe) or (is_integer(pipe.max_visits) and match?([_one, _two | _], ons))

  # The edge a condition that holds takes; none into an empty group the run ends at.
  defp taken(_from, nil, _origin), do: []
  defp taken(from, to, origin), do: [Parts.edge(from, to, "true", origin)]

  # The edge into a pipe's condition step; none from a start group that holds no step.
  defp entered({nil, _on}, _to, _n), do: []
  defp entered({from, on}, to, n), do: [Parts.edge(from, to, on, pipe: n)]

  # Where each checked pipe's run goes when it is not taken: the next pipe's check, or the plain
  # pipe's target, or the pipes that name no outcome (`rest`), or nowhere.
  defp next_pipes(checked, plain, rest, by_key) do
    fallback =
      case {plain, rest} do
        {[{pipe, _n} | _], _rest} -> by_key[pipe.to].entry
        {[], {to, _n}} -> to
        {[], nil} -> nil
      end

    checks = Enum.map(checked, fn {_pipe, n} -> check_id(n) end)
    Enum.drop(checks, 1) ++ [fallback]
  end

  defp check_id(n), do: "pipe" <> @made <> Integer.to_string(n)

  # A pipe's cap counts the runs of its group, the first one too; its edge counts the times a run
  # goes back, one fewer.
  defp goes_back(runs) when is_integer(runs), do: runs - 1
  defp goes_back(nil), do: nil

  # What a capped pipe's edge does once its rounds are used up: "Take the next pipe" goes to
  # `next`, or ends the path where there is none, as a condition that does not hold would;
  # "Fail the run" leaves the edge with neither, so the run fails.
  defp at_cap(%{max_visits: nil}, _next), do: []
  defp at_cap(%{at_cap: "pipe"}, nil), do: [ends_at_cap: true]
  defp at_cap(%{at_cap: "pipe"}, next), do: [exhausted_to: next]
  defp at_cap(_pipe, _next), do: []

  # A pipe a run takes only when something holds: its condition, or its expression.
  defp conditional?(%{script: script}) when is_binary(script), do: true
  defp conditional?(pipe), do: pipe.condition != nil

  defp condition_step(%{script: script} = pipe, n, names, _exit) when is_binary(script) do
    %{
      id: check_id(n),
      type: "condition",
      name: check_name(pipe, n, names),
      pipe: n,
      settings:
        Map.reject(%{"script" => script, "language" => pipe.language}, &is_nil(elem(&1, 1)))
    }
  end

  defp condition_step(pipe, n, names, exit) do
    %{
      id: check_id(n),
      type: "condition",
      name: check_name(pipe, n, names),
      pipe: n,
      settings: %{"match" => "all", "rules" => [rule(pipe.condition, exit)]}
    }
  end

  # A pipe with no condition holds each time the step before it has ended.
  defp rule(nil, exit), do: %{"path" => "steps.#{exit}.outcome", "op" => "not_empty"}

  defp rule(rule, _exit),
    do: %{"path" => rule.value, "op" => rule.is, "value" => rule.compared_with}

  # The name of a pipe's check on the run page: the pipe's label (or "Pipe 2") and where the pipe
  # leads in the builder's words, "Score again (loop back to Score)" for a pipe back.
  defp check_name(pipe, n, names) do
    label = pipe.label || plain("default", gettext_noop("Pipe {$n}"), n: n)
    to = Map.get(names, pipe.to, pipe.to)

    case back?(pipe) do
      true ->
        plain("default", gettext_noop("{$pipe} (loop back to {$group})"), pipe: label, group: to)

      false ->
        plain("default", gettext_noop("{$pipe} (the pipe to {$group})"), pipe: label, group: to)
    end
  end

  # A pipe stored without a kind (`always`) is a loop when it has a cap, as the builder reads it.
  defp back?(pipe) do
    kind =
      case {field(pipe, :kind), field(pipe, :max_visits)} do
        {kind, _cap} when kind not in [nil, "always"] -> kind
        {_plain, cap} when is_integer(cap) -> "loop"
        _plain -> "always"
      end

    case Plugins.fetch(:pipe_kinds, kind) do
      {:ok, kind} -> PipeKind.back?(kind)
      :error -> false
    end
  end

  defp locate(%{step: step} = found, attrs) do
    attrs["steps"]
    |> find_step(step)
    |> origin(found, :step)
  end

  defp locate(%{edge: n} = found, attrs) when is_integer(n) do
    attrs["edges"]
    |> Enum.at(n - 1)
    |> origin(found, :edge)
  end

  defp locate(found, _attrs), do: found

  defp find_step(steps, n) when is_integer(n), do: Enum.at(steps, n - 1)
  defp find_step(steps, id), do: Enum.find(steps, &(&1["id"] == id))

  defp origin(%{"pipe" => n}, found, key) when is_integer(n),
    do: found |> Map.delete(key) |> Map.put(:pipe, n)

  defp origin(%{"id" => id, "group" => group} = step, found, :step) when is_binary(group) do
    case made?(step) do
      true -> found |> Map.delete(:step) |> Map.put(:group, Parts.group_of(group))
      false -> Map.merge(found, %{step: id, group: group})
    end
  end

  defp origin(%{"group" => group}, found, :edge) when is_binary(group),
    do: found |> Map.delete(:edge) |> Map.put(:group, group)

  defp origin(_compiled, found, _key), do: found
end
