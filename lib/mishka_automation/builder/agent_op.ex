# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.AgentOp do
  @moduledoc """
  One change an agent asks of the workflow builder's open draft (`workflows.apply`, #204), in the
  builder's own words: a step, a group, a pipe, the trigger or the inputs. `graph_ops/3` turns it
  into the ops of the builder's graph (`MishkaCmsBuilder.Graph.Op`) through the very function or
  form the canvas runs for a person, so a form's own validation refuses a bad value with its field
  and its sentence, and the kind's `check/3` (`MishkaAutomationWeb.Builder.Document`) still holds
  every rule of #33 inside the change.

  | `op` | Needs | Takes | Made by |
  |---|---|---|---|
  | `add_step` | `type` | `group`, `id`, `name`, `settings`, `after`, `ends_on` | the library's `MishkaAutomationWeb.Builder.Document.new_node/3`, `settings` built with the type's settings |
  | `set_up_step` | `step` | `settings`, `setup`, `ends_on` | the type's settings (`MishkaAutomation.Workflow.Definition.build_step/1`); `setup` is the Guard (`MishkaAutomation.Builder.StepGuard`: `timeout_seconds`, `attempts`, `fallback`, `review`), its `checks` and its `sandbox` answer |
  | `rename_step` | `step`, `name` | | `MishkaAutomation.Builder.Rename` |
  | `move_step` | `step`, `group` | `after` | `MishkaAutomation.Builder.MoveStep` |
  | `remove_step` | `step` | | the canvas's delete |
  | `add_group` | | `id`, `name` (either names it), `setup` | the toolbar's + Group, then `set_up_group` |
  | `set_up_group` | `group`, `setup` | | `MishkaAutomation.Builder.GroupSetup` (`mode`, `items`, `times`, `join`, `count`, `max_parallel`, `level`, `runs_on` (`server`, `machine` with the id of one in `machine`, or `api` for a model of the site inside a group that says something else), `note`, `parent`…); with a `parent`, `after_in_parent` says where in it |
  | `rename_group` | `group`, `name` | | `MishkaAutomation.Builder.Rename` |
  | `remove_group` | `group` | | the canvas's delete (a group holding steps stays) |
  | `add_pipe` | `from`, `to` | `kind`, `name`, `setup` | `MishkaAutomation.Builder.AddPipe` (`value`, `path`, `is`, `compared_with`; a loop's `rounds`, `while`, `script`); with a `kind` the pipe of that kind, as `set_up_pipe` makes it (`always` follows with no condition, `success` and `failure` an outcome, `on`) |
  | `set_up_pipe` | `pipe`, `kind` | `name`, `setup` | the Pipe tab (`MishkaAutomationWeb.Builder.Document.convert/5`, the kind's own `apply/3`) |
  | `remove_pipe` | `pipe` | | the canvas's delete |
  | `copy_parts` | `parts` | `group` | the canvas's Duplicate (`MishkaCmsBuilder.Graph.Clipboard`): steps beside the first of them, or in `group`; a group with all it holds |
  | `move_pipe` | `pipe`, `place` | | the order a run tries the conditions of one group in (`MishkaAutomationWeb.Builder.Document.place_path/3`), 1 first |
  | `set_trigger` | `type` | `settings`, `start` | the library's Triggers (`MishkaAutomationWeb.Builder.TriggerPart.set/3`), `settings` built with the trigger's settings; `start` names another start than the main one, by its group |
  | `add_start` | `type` | `id`, `name`, `settings` | the library's "Add another start", then `set_trigger`; `id` and `name` are its group's |
  | `remove_start` | `start` | | the start's own Remove; the main one stays |
  | `set_inputs` | `fields` | | `MishkaAutomation.Builder.WorkflowInputs`, the shape checked by `MishkaAutomation.Schema.builder/1` |
  | `set_run_limit` | `seconds` | | `MishkaAutomation.Builder.RunLimit`, lowered only |

  `after` names the step or the inner group a new or moved step runs just after, in the group it goes
  to; without it the step goes last. A new step that names no group goes to the one of its `after`, or to
  the start's own while no other group holds a step; where it could be one of several it is asked for.
  The longer name of a new part is cut at a word to what the canvas's form takes, and a pipe said from
  the last step of a group, or to the first of one, is the group's.

  A key an op does not take is refused by name, so an agent never sends a value it believes was
  kept. A step's settings must build: a person may leave a step half set up while typing, an
  agent says the whole of it at once, so what would not publish is refused before it lands.

  A group's level is never raised by an agent, nor any limit of the workflow: that is the kind's
  `check/3`, which refuses the same change made with the builder's own ops (`builder:kind:apply`).
  Publishing stays a person's.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Builder.{AddPipe, Edits, GroupSetup, MoveStep, Rename, StepGuard, Typed}
  alias MishkaAutomation.Builder.{RunLimit, StepSandbox, WorkflowInputs}
  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.{Plugins, Shapes, StepType}
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.StepType.{Condition, ForEach}
  alias MishkaAutomation.Workflow.{Answerers, Definition, Draft}
  alias MishkaAutomationWeb.Builder.{Document, Helpers, TriggerPart}
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilder.Graph.Clipboard
  alias MishkaCmsBuilder.Graph.Op, as: GraphOp

  @takes %{
    "add_step" => {~w(type), ~w(group id name settings after ends_on)},
    "set_up_step" => {~w(step), ~w(settings setup ends_on)},
    "rename_step" => {~w(step name), []},
    "move_step" => {~w(step group), ~w(after)},
    "remove_step" => {~w(step), []},
    "add_group" => {[], ~w(id name setup)},
    "set_up_group" => {~w(group setup), []},
    "rename_group" => {~w(group name), []},
    "remove_group" => {~w(group), []},
    "add_pipe" => {~w(from to), ~w(kind name setup)},
    "set_up_pipe" => {~w(pipe kind), ~w(name setup)},
    "remove_pipe" => {~w(pipe), []},
    "copy_parts" => {~w(parts), ~w(group)},
    "move_pipe" => {~w(pipe place), []},
    "set_trigger" => {~w(type), ~w(settings start)},
    "add_start" => {~w(type), ~w(id name settings)},
    "remove_start" => {~w(start), []},
    "set_inputs" => {~w(fields), []},
    "set_run_limit" => {~w(seconds), []}
  }

  # The most letters the canvas's own forms take (`Rename`, `AddPipe`).
  @name_most %{
    "add_step" => 40,
    "rename_step" => 40,
    "add_group" => 24,
    "rename_group" => 24,
    "add_pipe" => 28,
    "set_up_pipe" => 28,
    "add_start" => 24
  }

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :fits} do
    field :op, String.t(),
      enforce: true,
      derives:
        "sanitize(trim) validate(enum=String[add_step::set_up_step::rename_step::move_step::remove_step::add_group::set_up_group::rename_group::remove_group::add_pipe::set_up_pipe::remove_pipe::copy_parts::move_pipe::set_trigger::add_start::remove_start::set_inputs::set_run_limit])"

    field :step, String.t(), derives: "validate(string, not_empty, max_len=80)"
    field :group, String.t(), derives: "validate(string, not_empty, max_len=80)"
    field :pipe, String.t(), derives: "validate(string, not_empty, max_len=80)"
    field :from, String.t(), derives: "validate(string, not_empty, max_len=80)"
    field :to, String.t(), derives: "validate(string, not_empty, max_len=80)"
    field :after, String.t(), derives: "validate(string, not_empty, max_len=80)"
    field :id, String.t(), derives: "validate(string, max_len=40, regex=^[a-z][a-z0-9_]*$)"
    field :type, String.t(), derives: "validate(string, not_empty, max_len=120)"
    field :kind, String.t(), derives: "validate(string, not_empty, max_len=120)"
    field :name, String.t(), derives: "validate(string, max_len=160)"
    field :settings, map(), derives: "validate(map)"
    field :setup, map(), derives: "validate(map)"
    field :fields, list(), derives: "validate(list, max_len=100)"
    field :ends_on, list(), derives: "validate(list, max_len=50)"
    field :start, String.t(), derives: "validate(string, not_empty, max_len=80)"
    field :parts, list(), derives: "validate(list, not_empty, max_len=50, each=[string])"
    field :place, integer(), derives: "validate(integer, min_len=1)"
    field :seconds, integer(), derives: "validate(integer, min_len=1, max_len=2592000)"
  end

  @doc """
  The ops an agent may send, each with the keys it needs, the keys it may add, for one that takes a
  `setup` what that may hold, for one that takes `fields` what each holds, and for one that names a
  part the most letters its form takes.
  """
  @spec ops() :: [
          %{
            required(:op) => String.t(),
            required(:needs) => [String.t()],
            required(:takes) => [String.t()],
            optional(:setup) => %{String.t() => String.t()},
            optional(:fields) => %{String.t() => String.t()},
            optional(:name_most) => pos_integer()
          }
        ]
  def ops do
    group = group_keys()
    rule = rule_keys()

    setups = %{
      "add_group" => group,
      "set_up_group" => group,
      "add_pipe" => rule,
      "set_up_pipe" => %{"on" => "the outcome a success or failure pipe follows"},
      "set_up_step" => %{
        "timeout_seconds" => "seconds one try may take",
        "attempts" => "tries in all",
        "fallback" => "when every try failed: " <> offered(:fallbacks),
        "review" =>
          "when a person looks at it: level (as the workflow's), before, result or error",
        "checks" =>
          "what its output has to pass, a list of check, options and when_fails (hold, ask or note), in place of those it has; a path is output.<name>. The checks: " <>
            checks_offered(),
        "sandbox" =>
          "what a sandbox run takes as its answer: outcome, one of its type's or error, and output, a map; null for the usual"
      }
    }

    @takes
    |> Enum.map(fn {op, {needs, takes}} ->
      %{
        op: op,
        needs: needs,
        takes: takes,
        setup: setups[op],
        fields: if(op == "set_inputs", do: input_keys()),
        name_most: @name_most[op]
      }
      |> Map.reject(fn {_key, value} -> is_nil(value) end)
    end)
    |> Enum.sort_by(& &1.op)
  end

  @doc "Whether `op` is the name of an op an agent may send."
  @spec op?(term()) :: boolean()
  def op?(op) when is_binary(op), do: is_map_key(@takes, String.trim(op))
  def op?(_no_text), do: false

  @doc "What a call with no op of these, or a word that is none, is told: the ops by name."
  @spec offered_ops() :: String.t()
  def offered_ops do
    names = @takes |> Map.keys() |> Enum.sort() |> Enum.join(", ")
    plain("default", gettext_noop("op is one of {$ops}."), ops: names)
  end

  # What each value a run asks for holds, as its form in the canvas does.
  defp input_keys,
    do: %{
      "name" => "how a step reads it: {{input.<name>}}",
      "label" => "what the person reads",
      "type" =>
        "string, text, integer, float, boolean, date, datetime, select, multi_select, group or list",
      "required" => "true or false",
      "fields" =>
        "a group or a list: what one item holds, each said as here; a list of addresses has one field address, read as {{item.address}} in a loop over input.<name>",
      "options" =>
        "a select or multi_select: its choices, each a word or {value, label}; a step reads the value",
      "default" => "its value when none is given"
    }

  # The group's rules an agent sets most, their choices the plugins' own.
  defp group_keys,
    do: %{
      "mode" => modes(),
      "items" => "for_each: the list it goes through, a path like steps.fetch.output.items",
      "times" => "for_each: how many times it runs, in place of a list",
      "join" => "together and for_each, when it is done: " <> offered(:join_rules),
      "count" => "how many must succeed, for a join that counts",
      "parent" =>
        "the group it sits inside, as one step of it; no pipe goes to or from such a group",
      "after_in_parent" =>
        "only with a parent: the step or group of the parent that runs just before it; left out: it runs last",
      "on_failure" => "when a step fails: " <> offered(:failure_rules),
      "retry_times" => "tries of the whole group",
      "max_parallel" => "how many run at once",
      "note" => "a note on the canvas"
    }

  defp rule_keys,
    do: %{
      "kind" =>
        "beside setup, not in it: " <>
          offered(:pipe_kinds) <> "; left out: a condition with a setup, always without",
      "value" => "a condition: the path it reads, like steps.check.output.label",
      "is" => Enum.map_join(Condition.operators(), ", ", &elem(&1, 1)),
      "compared_with" => "the value it is compared with",
      "on" =>
        "the outcome a success pipe follows, or a failure pipe for one of the step's failures, left out for all of them; an always or a condition pipe follows ok, or each label of a step such as ai.classify that no success pipe takes, never a refusal or an error. A group that runs together or for_each ends as one, ok or error, whatever one of its steps ended with",
      "rounds" =>
        "2 to #{Defaults.loop_ceiling()}: a loop, back to an earlier group, while the condition holds"
    }

  # What each mode does and what a later group reads of it, a line each, from the modes themselves.
  defp modes do
    :group_modes
    |> Plugins.all()
    |> Enum.map_join("\n", fn mode ->
      hands_on = if function_exported?(mode, :hands_on, 0), do: " " <> mode.hands_on()
      "#{mode.info().key}: #{mode.info().summary}#{hands_on}"
    end)
  end

  defp offered(plugins), do: plugins |> Plugins.infos() |> Enum.map_join(", ", & &1.key)

  @doc false
  def fits(%{} = attrs) do
    op = with name when is_binary(name) <- Map.get(attrs, :op), do: String.trim(name)
    given = attrs |> Map.keys() |> Enum.map(&to_string/1) |> List.delete("op")

    case @takes do
      %{^op => {needs, takes}} ->
        missing = Enum.map(needs -- given, &needed(&1, op))
        unknown = Enum.map(given -- (needs ++ takes), &unknown(&1, op))

        case missing ++ unknown do
          [] -> {:ok, attrs}
          errors -> {:error, errors}
        end

      _unknown_op ->
        {:ok, attrs}
    end
  end

  defp needed(key, op),
    do: %{
      field: String.to_existing_atom(key),
      action: :required,
      message: plain("default", gettext_noop("{$op} needs {$key}."), op: op, key: key)
    }

  defp unknown(key, op),
    do: %{field: :op, action: :authorized_fields, message: not_taken(op, key)}

  @doc "Why `op` does not take `key`, and where it goes when that is its `setup`."
  @spec not_taken(String.t(), String.t()) :: String.t()
  def not_taken(op, key) do
    case Enum.find(ops(), &(&1.op == op)) do
      %{setup: %{^key => _words}} ->
        plain("default", gettext_noop("{$op} takes {$key} inside its setup."), op: op, key: key)

      %{needs: needs, takes: takes} ->
        plain("default", gettext_noop("{$op} does not take {$key}. It takes {$keys}."),
          op: op,
          key: key,
          keys: Enum.join(needs ++ takes, ", ")
        )

      nil ->
        plain("default", gettext_noop("{$op} does not take {$key}."), op: op, key: key)
    end
  end

  @doc """
  The ops of the builder's graph that make `op` on `document` (the editor's graph, a
  `MishkaCmsBuilder.Graph`), for `ctx` (`actor`, `site_id`, `id`), or the field and the sentence
  that refuse it. `document` is the graph as the ops before this one left it, so an op may name a
  step or a group an earlier op of the same call added.
  """
  @spec graph_ops(t() | map(), map(), map()) :: {:ok, [map()]} | {:error, {atom(), String.t()}}
  def graph_ops(%{op: "add_step"} = op, document, ctx) do
    with {:ok, group} <- home(document, op),
         {:ok, item} <- new_step(op, document, ctx),
         {:ok, item} <- named(item, fitting(op), "step"),
         {:ok, item} <- settled(item, op.settings, document),
         {:ok, ends} <- ends_ops(item, item["data"]["settings"], op.ends_on),
         {:ok, at} <- slot(document, group, op.after, nil) do
      {:ok, [Map.merge(%{"kind" => "add_node", "item" => item, "container" => group}, at) | ends]}
    end
  end

  def graph_ops(%{op: "set_up_step"} = op, document, _ctx) do
    with {:ok, node} <- step(document, op.step),
         :ok <- given(op.settings || op.setup || op.ends_on, :settings),
         {:ok, settings} <- settings_ops(node, op.settings, document),
         {:ok, ends} <- ends_ops(node, settled_with(settings, node), op.ends_on),
         {:ok, guard, answer} <- answer_ops(node, op.setup && Shapes.to_data(op.setup)),
         {:ok, guard} <- guard_ops(op.step, guard) do
      {:ok, settings ++ ends ++ guard ++ answer}
    end
  end

  def graph_ops(%{op: "rename_step"} = op, document, _ctx) do
    with {:ok, _node} <- step(document, op.step),
         do: form(Rename, :rename, %{subject: op.step, name: op.name, of: "step"})
  end

  def graph_ops(%{op: "move_step"} = op, document, _ctx) do
    with {:ok, node} <- step(document, op.step),
         {:ok, to} <- container(document, op.group, :group),
         {:ok, at} <- slot(document, to, op.after, op.step),
         {:ok, [moved]} <- moved(at, node, to) do
      {:ok, [Map.merge(moved, at)]}
    end
  end

  def graph_ops(%{op: "remove_step"} = op, document, _ctx) do
    with {:ok, _node} <- step(document, op.step),
         do: {:ok, [%{"kind" => "remove_node", "id" => op.step}]}
  end

  def graph_ops(%{op: "add_group"} = op, document, ctx) do
    with {:ok, item} <- new_group(op, document),
         {:ok, item} <- named(item, fitting(op), "group"),
         {:ok, setup} <- group_setup(item["id"], op.setup, add_container(item, document), ctx) do
      {:ok, [%{"kind" => "add_container", "item" => item} | setup]}
    end
  end

  def graph_ops(%{op: "set_up_group"} = op, document, ctx) do
    with {:ok, id} <- container(document, op.group, :group),
         do: group_setup(id, op.setup, document, ctx)
  end

  def graph_ops(%{op: "rename_group"} = op, document, _ctx) do
    with {:ok, _id} <- container(document, op.group, :group),
         do: form(Rename, :rename, %{subject: op.group, name: op.name, of: "group"})
  end

  def graph_ops(%{op: "remove_group"} = op, document, _ctx) do
    with {:ok, id} <- container(document, op.group, :group),
         do: {:ok, [%{"kind" => "remove_container", "id" => id}]}
  end

  # A pipe said with no kind and no rule is the plain one, as the canvas draws it.
  def graph_ops(%{op: "add_pipe", kind: nil, setup: setup} = op, document, ctx)
      when setup in [nil, %{}],
      do: graph_ops(%{op | kind: "always"}, document, ctx)

  # A condition and a loop have a form of their own, below.
  def graph_ops(%{op: "add_pipe", kind: kind} = op, document, _ctx)
      when is_binary(kind) and kind not in ~w(condition loop script_loop) do
    with {:ok, from} <- on_canvas(document, op.from, :from),
         {:ok, to} <- on_canvas(document, op.to, :to) do
      # The plain pipe the canvas draws, then the one it is made into, as one op.
      %{op: %{"item" => item} = added} = Edits.made(:add_pipe, %{from: from, to: to})
      item = Map.put(item, "id", Ash.UUID.generate())
      added = %{added | "item" => item}

      with {:ok, next} <- with_pipe(document, added),
           {:ok, made} <- made_pipe(next, item["id"], op),
           do: {:ok, [added | made]}
    end
  end

  def graph_ops(%{op: "add_pipe"} = op, document, _ctx) do
    with {:ok, from} <- on_canvas(document, op.from, :from),
         {:ok, to} <- on_canvas(document, op.to, :to) do
      args =
        op.setup
        |> then(&(&1 && &1 |> Shapes.to_data() |> bare("value")))
        |> atomized(AddPipe, :add)
        |> Map.merge(%{from: from, to: to, name: op.name})

      form(AddPipe, :add, args)
    end
  end

  def graph_ops(%{op: "set_up_pipe"} = op, document, _ctx), do: made_pipe(document, op.pipe, op)

  def graph_ops(%{op: "remove_pipe"} = op, document, _ctx) do
    case Document.pipe_of(document, op.pipe) do
      nil -> {:error, {:pipe, gone(:pipe, op.pipe)}}
      _pipe -> {:ok, [%{"kind" => "remove_edge", "id" => op.pipe}]}
    end
  end

  # Copied as the canvas duplicates a part: under free ids, with the pipes between the copied parts.
  def graph_ops(%{op: "copy_parts"} = op, document, ctx) do
    with :ok <- all_there(document, op.parts),
         {:ok, into} <- copied_into(document, op) do
      document
      |> Clipboard.paste(Clipboard.copy(document, op.parts),
        shift: 24,
        into: into,
        fresh: &copied(&1, document, ctx),
        verb: :duplicated
      )
      |> case do
        {:ops, ops, _words} -> {:ok, Enum.map(ops, &Shapes.to_data/1)}
        {:error, sentence} -> {:error, {:parts, sentence}}
      end
    end
  end

  def graph_ops(%{op: "move_pipe"} = op, document, _ctx) do
    case Document.place_path(document, op.pipe, op.place) do
      {:ops, ops, _words} -> {:ok, ops}
      :none -> {:ok, []}
      {:error, sentence} -> {:error, {:pipe, sentence}}
    end
  end

  def graph_ops(%{op: "set_trigger"} = op, document, ctx) do
    with {:ok, ctx} <- at_start(document, op.start, ctx),
         {:ops, ops, _words} <- TriggerPart.set(op.type, document, ctx),
         {:ok, settings} <- trigger_settings(ops, op) do
      {:ok, ops ++ settings}
    else
      {:error, {_field, _sentence} = refused} -> {:error, refused}
      {:error, sentence} -> {:error, {:type, sentence}}
    end
  end

  # The library's "Add another start", then the way it starts.
  def graph_ops(%{op: "add_start"} = op, document, ctx) do
    with {:ops, added, _words} <- TriggerPart.add_start(document, ctx),
         {:ok, added} <- own_start(added, op, document),
         {:ok, next} <- made(added, document),
         [%{"item" => %{"id" => group}} | _trigger] = added,
         {:ok, ops} <- graph_ops(%{op | op: "set_trigger", start: group}, next, ctx) do
      {:ok, added ++ ops}
    else
      {:error, {_field, _sentence} = refused} -> {:error, refused}
      {:error, sentence} -> {:error, {:op, sentence}}
    end
  end

  # The canvas takes a start away from its own tab only, never as a step that is removed. So the graph
  # without it is put in place as a whole.
  def graph_ops(%{op: "remove_start"} = op, document, _ctx) do
    with {:ok, trigger} <- start(document, op.start),
         {:ops, ops, _words} <- TriggerPart.remove_start(document, Helpers.field(trigger, :id)),
         {:ok, next} <- made(ops, document) do
      {:ok, [%{"kind" => "replace", "graph" => Graph.dump(next)}]}
    else
      {:error, {_field, _sentence} = refused} -> {:error, refused}
      {:error, sentence} -> {:error, {:start, sentence}}
    end
  end

  def graph_ops(%{op: "set_inputs"} = op, document, _ctx) do
    rows = Enum.map(op.fields, &Shapes.to_data/1)

    with {:ok, _checked} <- form(WorkflowInputs, :keep, %{fields: rows}, :record),
         inputs = WorkflowInputs.from_rows(rows, WorkflowInputs.of(document)),
         :ok <- input_shape(inputs) do
      {:ok, WorkflowInputs.op(document, inputs)}
    end
  end

  def graph_ops(%{op: "set_run_limit", seconds: seconds}, _document, _ctx),
    do: {:ok, Typed.ops(RunLimit, TriggerPart.main_id(), %{"max_run_seconds" => seconds}, %{})}

  defp all_there(document, parts) do
    case Enum.find(parts, &(Graph.get(document, &1) == nil)) do
      nil -> :ok
      id -> {:error, {:parts, gone(:step, id)}}
    end
  end

  # Steps alone go into the group said, else beside the first of them. A group stands by itself.
  defp copied_into(document, %{group: "" <> group}), do: container(document, group, :group)

  defp copied_into(document, %{parts: [first | _rest]}),
    do: {:ok, document |> Graph.get(first) |> Map.get(:container)}

  defp copied(node, document, ctx) do
    with {:ok, made} <-
           Document.new_node(
             %{type: node["type"], copy_of: node["id"], label: node["label"], data: node["data"]},
             document,
             ctx
           ),
         do: Map.merge(node, made)
  end

  defp at_start(_document, nil, ctx), do: {:ok, ctx}

  defp at_start(document, id, ctx) do
    with {:ok, trigger} <- start(document, id),
         do: {:ok, Map.put(ctx, :selection, {:node, Helpers.field(trigger, :id)})}
  end

  # A start by its group's id or its trigger's.
  defp start(document, id) do
    starts = Enum.filter(document.nodes, &TriggerPart.trigger?(Shapes.to_data(&1)))

    case Enum.find(starts, &(id in [Helpers.field(&1, :id), Helpers.field(&1, :container)])) do
      nil ->
        groups = Enum.map_join(starts, ", ", &Helpers.field(&1, :container))

        {:error,
         {:start,
          plain("default", gettext_noop("{$id} is no start. The starts: {$groups}."),
            id: id,
            groups: groups
          )}}

      trigger ->
        {:ok, trigger}
    end
  end

  # The start the canvas adds, under the id and the name the agent gives its group.
  defp own_start([%{"item" => group} = added, trigger], op, document) do
    with {:ok, group} <- own_id(group, op.id, document),
         {:ok, group} <- named(group, fitting(op), "group") do
      id = group["id"]

      {:ok,
       [
         %{added | "item" => group},
         trigger
         |> Map.put("container", id)
         |> put_in(["item", "data", "trigger", "group"], id)
       ]}
    end
  end

  defp made(ops, document) do
    Enum.reduce_while(ops, {:ok, document}, fn params, {:ok, graph} ->
      with {:ok, op} <- GraphOp.build(params),
           {:ok, next, _focus} <- GraphOp.apply_to(op, graph) do
        {:cont, {:ok, next}}
      else
        {:error, "" <> sentence} -> {:halt, {:error, sentence}}
        _refused -> {:halt, {:error, plain("default", gettext_noop("This op is not valid."), [])}}
      end
    end)
  end

  # The group of a new step: the one it names, else the one of the part it goes after, else the start's
  # own, unless another group holds steps already.
  defp home(document, %{group: "" <> group}), do: container(document, group, :group)

  defp home(document, %{after: "" <> member}) do
    group = Enum.find(document.containers, &(Helpers.field(&1, :id) == member))

    case group && Helpers.field(group, :parent) do
      nil ->
        with {:ok, node} <- step(document, member), do: {:ok, Helpers.field(node, :container)}

      parent ->
        {:ok, parent}
    end
  end

  defp home(document, _no_place) do
    draft = Document.to_draft(document)
    start = draft |> Draft.starts() |> hd() |> Map.fetch!(:group)

    case draft["steps"] |> Enum.map(& &1["group"]) |> Enum.uniq() do
      used when is_binary(start) and used in [[], [start]] ->
        {:ok, start}

      _elsewhere ->
        groups = Enum.map_join(document.containers, ", ", &Helpers.field(&1, :id))

        {:error,
         {:group,
          plain("default", gettext_noop("Say the group of this step, one of {$groups}."),
            groups: groups
          )}}
    end
  end

  # A NEW STEP is the library's, as a palette entry makes it, under the id the agent names when it
  # is free.
  defp new_step(op, document, ctx) do
    case Document.new_node(%{type: op.type, label: op.name}, document, ctx) do
      {:ok, item} -> own_id(item, op.id, document)
      {:error, sentence} -> {:error, {:type, sentence}}
    end
  end

  defp own_id(item, nil, _document), do: {:ok, item}

  defp own_id(item, id, document) do
    case Document.free_id(id, document) do
      ^id -> {:ok, Map.put(item, "id", id)}
      _taken -> {:error, {:id, taken(id)}}
    end
  end

  # The name of a new part as the canvas's form takes one, cut at a word: only a name, so a turn is
  # not spent on it.
  defp fitting(%{name: nil}), do: nil

  defp fitting(%{op: op, name: name}) do
    most = @name_most[op]
    name = String.trim(name)

    case String.length(name) > most do
      true -> name |> String.slice(0, most) |> at_a_word(String.at(name, most))
      false -> name
    end
  end

  @joining ~w(a an and at by each for from in into of on or the to with)

  defp at_a_word(cut, " "), do: ended_well(String.split(cut))

  defp at_a_word(cut, _inside_a_word) do
    case cut |> String.split(" ") |> Enum.drop(-1) do
      [] -> cut
      words -> ended_well(words)
    end
  end

  # Without the words a cut name would end on and mean nothing by ("Write and save the").
  defp ended_well(words) do
    words
    |> Enum.reverse()
    |> Enum.drop_while(&(String.downcase(&1) in @joining))
    |> case do
      [] -> Enum.join(words, " ")
      kept -> kept |> Enum.reverse() |> Enum.join(" ")
    end
  end

  defp named(item, nil, _of), do: {:ok, item}

  defp named(item, name, of) do
    with {:ok, _op} <- form(Rename, :rename, %{subject: item["id"], name: name, of: of}),
         do: {:ok, Map.put(item, "label", String.trim(name))}
  end

  # A move inside its own group is one only when it says where; the canvas's form refuses the rest.
  defp moved(%{"index" => _at}, node, to),
    do: {:ok, [%{"kind" => "move_node", "id" => Helpers.field(node, :id), "container" => to}]}

  defp moved(_last, node, to) do
    form(MoveStep, :move, %{
      subject: Helpers.field(node, :id),
      name: Helpers.field(node, :label),
      from: Helpers.field(node, :container),
      to: to
    })
  end

  # Where a part goes in `group`: just after the member `after` names, or last.
  defp slot(_document, _group, nil, _moved), do: {:ok, %{}}

  defp slot(document, group, member, moved) do
    document
    |> Graph.members(group)
    |> Enum.map(&Helpers.field(&1, :id))
    |> List.delete(moved)
    |> Enum.find_index(&(&1 == member))
    |> case do
      nil ->
        {:error,
         {:after,
          plain("default", gettext_noop("{$id} is not a step or a group inside {$group}."),
            id: member,
            group: group
          )}}

      at ->
        {:ok, %{"index" => at + 1}}
    end
  end

  defp settled(item, nil, _document), do: {:ok, item}

  defp settled(item, settings, document) do
    with {:ok, _ops} <- settings_ops(item, settings, document) do
      {:ok, put_in(item, ["data", "settings"], Shapes.to_data(settings))}
    end
  end

  # A STEP'S SETTINGS build with its type's settings and pass its own check, as a publish asks
  # (`Definition.build_step/1`): the field and the sentence of the first that does not. One that names
  # nobody to answer its cards asks the workflow's people.
  defp settings_ops(_node, nil, _document), do: {:ok, []}

  defp settings_ops(node, settings, document) do
    id = Helpers.field(node, :id)
    data = Shapes.to_data(settings)

    raw = %{
      "id" => id,
      "type" => Helpers.field(node, :type),
      "name" => Helpers.field(node, :label) || id,
      "settings" => data
    }

    case raw |> Answerers.fill(Document.answerers(document)) |> Definition.build_step() do
      {:ok, _built} ->
        {:ok, [%{"kind" => "set_data", "id" => id, "path" => ["settings"], "value" => data}]}

      {:error, errors} ->
        {:error, first_error(errors, :settings)}
    end
  end

  # What a sandbox run takes as the step's answer. Running it for real there is a person's: it reaches
  # outside or costs money.
  defp answer_ops(node, %{"sandbox" => answer} = setup) do
    with {:ok, values} <- sandbox_answer(node, answer) do
      guard = setup |> Map.delete("sandbox") |> or_nil()
      {:ok, guard, Typed.ops(StepSandbox, Helpers.field(node, :id), values, %{})}
    end
  end

  defp answer_ops(_node, setup), do: {:ok, setup, []}

  defp sandbox_answer(_node, nil), do: {:ok, %{}}

  defp sandbox_answer(node, %{} = answer) do
    {:ok, module} = Plugins.fetch(:step_types, Helpers.field(node, :type))
    data = node |> Helpers.field(:data) |> Shapes.to_data()
    outcomes = StepType.outcomes(module, data["settings"] || %{}) ++ ["error"]
    outcome = answer["outcome"] || hd(outcomes)

    case {outcome in outcomes, answer["output"] || %{}, Map.keys(answer) -- ~w(outcome output)} do
      {true, %{} = output, []} ->
        {:ok, %{"mode" => "answer", "outcome" => outcome, "output" => output}}

      _not_one ->
        {:error,
         {:setup,
          plain(
            "default",
            gettext_noop("sandbox takes an outcome, one of {$outcomes}, and an output, a map."),
            outcomes: Enum.join(outcomes, ", ")
          )}}
    end
  end

  defp sandbox_answer(node, _no_map), do: sandbox_answer(node, %{"output" => []})

  # The outcomes of a step a run may end on, each one of its own that went well.
  defp ends_ops(_step, _settings, nil), do: {:ok, []}

  defp ends_ops(step, settings, ends_on) do
    own =
      case Plugins.fetch(:step_types, Helpers.field(step, :type)) do
        {:ok, module} -> StepType.own_outcomes(module, settings)
        :error -> []
      end

    case {own, Enum.uniq(ends_on) -- own} do
      {[], _none_of_its_own} ->
        {:error,
         {:ends_on,
          plain(
            "default",
            gettext_noop("This step has no outcomes of its own, so it takes no ends_on."),
            []
          )}}

      {_own, []} ->
        {:ok,
         [
           %{
             "kind" => "set_data",
             "id" => Helpers.field(step, :id),
             "path" => ["ends_on"],
             "value" => Enum.uniq(ends_on)
           }
         ]}

      {own, _unknown} ->
        {:error,
         {:ends_on,
          plain("default", gettext_noop("ends_on names some of {$own}."),
            own: Enum.join(own, ", ")
          )}}
    end
  end

  # The settings a step has once its `settings` ops are made.
  defp settled_with(ops, node) do
    case Enum.find(ops, &(&1["path"] == ["settings"])) do
      %{"value" => settings} -> settings
      nil -> node |> Helpers.field(:data) |> Shapes.to_data() |> Map.get("settings")
    end
  end

  defp guard_ops(_id, nil), do: {:ok, []}

  defp guard_ops(id, %{"checks" => checks} = setup) do
    with {:ok, built} <- checks_of(id, checks),
         {:ok, guard} <- guard_ops(id, setup |> Map.delete("checks") |> or_nil()) do
      {:ok, [%{"kind" => "set_data", "id" => id, "path" => ["checks"], "value" => built} | guard]}
    end
  end

  defp guard_ops(id, setup) do
    with {:ok, _checked} <- form(StepGuard, :keep, atomized(setup, StepGuard, :keep), :record) do
      {:ok, Typed.ops(StepGuard, id, Shapes.to_data(setup), %{})}
    end
  end

  defp or_nil(setup) when setup == %{}, do: nil
  defp or_nil(setup), do: setup

  defp checks_of(id, checks) when is_list(checks) do
    case Definition.checks(%{id: id, checks: checks}) do
      {:ok, _built} -> {:ok, Shapes.to_data(checks)}
      {:error, errors} -> {:error, first_error(errors, :setup)}
    end
  end

  defp checks_of(_id, _checks),
    do:
      {:error,
       {:setup, plain("default", gettext_noop("The checks of a step are a list of maps."), [])}}

  defp checks_offered do
    checks =
      for grader <- Plugins.all(:checks),
          key = Plugins.key(grader),
          :step in Plugins.values(grader).runs_on,
          do: "#{key} (#{grader.info().summary})"

    packs =
      for pack <- Plugins.all(:check_packs) do
        "#{Packs.key(Plugins.key(pack))} (a pack, its option profile is " <>
          "#{Enum.join(Packs.profiles(), ", ")}: #{pack.info().summary})"
      end

    Enum.join(packs ++ checks, "; ")
  end

  # A NEW GROUP is the toolbar's + Group: in order, under the key the agent names, else one made
  # from its name.
  defp new_group(%{id: nil, name: nil} = op, _document),
    do: {:error, {:name, needed("name", op.op).message}}

  # A draft keeps a group under its id, so one the draft would not take is refused here: given
  # another, the later ops of the call would name a group that is not there.
  defp new_group(%{id: "" <> id} = op, document) do
    case id =~ ~r/^[a-z][a-z0-9_]{0,23}$/ do
      true ->
        made_group(op, document)

      false ->
        {:error,
         {:id,
          plain(
            "default",
            gettext_noop(
              "A group's id is lower case letters, digits and _, starts with a letter and has at most 24 characters."
            ),
            []
          )}}
    end
  end

  defp new_group(op, document), do: made_group(op, document)

  defp made_group(op, document) do
    base =
      (op.id || op.name)
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, "_")
      |> String.trim("_")
      |> then(&if(Regex.match?(~r/^[a-z]/, &1), do: &1, else: "group_" <> &1))
      |> String.slice(0, if(op.id, do: 24, else: 20))

    %{
      "id" => Document.free_id(base, document),
      "label" => op.name || label_of(op.id),
      "badge" => Document.mode_label("in_order"),
      "data" => %{"mode" => "in_order", "rules" => %{}}
    }
    |> own_id(op.id, document)
  end

  # A group named by its id alone reads it as words, as short as the canvas's form takes a name.
  defp label_of(id),
    do:
      id
      |> String.replace("_", " ")
      |> String.capitalize()
      |> String.slice(0, 24)
      |> String.trim()

  defp add_container(item, document) do
    container = %{id: item["id"], label: item["label"], parent: nil, data: item["data"]}
    %{document | containers: document.containers ++ [container]}
  end

  defp with_pipe(document, added) do
    with {:ok, op} <- GraphOp.build(added),
         {:ok, next, _pipe} <- GraphOp.apply_to(op, document) do
      {:ok, next}
    else
      _refused ->
        {:error,
         {:to, plain("default", gettext_noop("No pipe can go between these groups."), [])}}
    end
  end

  # A PIPE OF ITS KIND is the Pipe tab's, the kind's own `apply/3`.
  defp made_pipe(document, id, op) do
    params =
      (op.setup || %{})
      |> Shapes.to_data()
      |> then(&if(is_binary(op.name), do: Map.put(&1, "name", op.name), else: &1))

    case Document.convert(document, id, op.kind, params) do
      {:ops, ops, _words} -> {:ok, ops}
      {:error, sentence} -> {:error, {:pipe, sentence}}
    end
  end

  # A GROUP'S SETUP is the Group tab's, through its own form and `Typed.ops/4`, with what the group
  # holds now as the form's defaults. A level raised is the kind's `check/3`'s to refuse, which
  # knows the workflow's level.
  defp group_setup(_id, nil, _document, _ctx), do: {:ok, []}

  defp group_setup(id, setup, document, _ctx) do
    group = Enum.find(document.containers, &(Helpers.field(&1, :id) == id))
    data = group |> Helpers.field(:data) |> Shapes.to_data()
    rules = data["rules"] || %{}

    defaults = %{
      parent: Helpers.field(group, :parent),
      items: rules["items"],
      times: rules["times"]
    }

    {member, values} = setup |> Shapes.to_data() |> bare("items") |> Map.pop("after_in_parent")
    checked = atomized(values, GroupSetup, :keep)

    with {:ok, _checked} <- form(GroupSetup, :keep, checked, :record),
         :ok <- a_list(values["items"]),
         {:ok, ops} <- seated(document, id, member, values["parent"] || defaults.parent),
         do: {:ok, Typed.ops(GroupSetup, id, values, defaults) ++ ops}
  end

  # The list of a loop is a path, as the for-each step holds it (`StepType.ForEach.Settings`).
  defp a_list(nil), do: :ok

  defp a_list(items) do
    case ForEach.Settings.builder(%{"items" => items}) do
      {:ok, _path} ->
        :ok

      {:error, _not_a_path} ->
        {:error,
         {:items,
          plain(
            "default",
            gettext_noop("items is the path of a list, like steps.fetch.output.records."),
            []
          )}}
    end
  end

  # A path written as a text writes it, `{{path}}`, is that path where only a path can stand.
  defp bare(setup, key) do
    with text when is_binary(text) <- setup[key],
         [_all, path] <- Regex.run(~r/^\s*\{\{\s*([^{}\s]+)\s*\}\}\s*$/, text) do
      Map.put(setup, key, path)
    else
      _as_it_is -> setup
    end
  end

  # An inner group's place among what its parent holds, when the setup names what runs before it.
  defp seated(_document, _id, nil, _parent), do: {:ok, []}

  defp seated(_document, _id, _member, parent) when parent in [nil, ""],
    do:
      {:error,
       {:after_in_parent,
        plain(
          "default",
          gettext_noop("after_in_parent is for a group inside another: name its parent."),
          []
        )}}

  defp seated(document, id, member, parent) do
    with {:ok, parent} <- container(document, parent, :parent),
         {:ok, at} <- slot(document, parent, member, id),
         do: {:ok, [Map.merge(%{"kind" => "nest", "id" => id, "container" => parent}, at)]}
  end

  defp trigger_settings(_ops, %{settings: nil}), do: {:ok, []}

  defp trigger_settings([%{"id" => id} | _rest], %{type: type, settings: settings}) do
    data = Shapes.to_data(settings)

    case TriggerPart.settings_module(%{"type" => type}) do
      nil ->
        {:error,
         {:settings, plain("default", gettext_noop("This way to start takes no settings."), [])}}

      module ->
        case module.builder(data) do
          {:ok, _built} ->
            {:ok,
             [
               %{
                 "kind" => "set_data",
                 "id" => id,
                 "path" => ["trigger", "settings"],
                 "value" => data
               }
             ]}

          {:error, errors} ->
            {:error, first_error(errors, :settings)}
        end
    end
  end

  defp input_shape(nil), do: :ok

  defp input_shape(inputs) do
    case MishkaAutomation.Schema.builder(inputs) do
      {:ok, _shape} -> :ok
      {:error, errors} -> {:error, first_error(List.wrap(errors), :fields)}
    end
  end

  # A FORM OF THE CANVAS, run as the window runs it: its action's validations refuse a bad value
  # with its field, and a saved edit hands its op (`MishkaAutomation.Builder.Edits`).
  defp form(resource, action, args, answer \\ :op) do
    resource
    |> Ash.Changeset.for_create(action, args)
    |> Ash.create(authorize?: false)
    |> case do
      {:ok, record} when answer == :op -> {:ok, [record.op]}
      {:ok, record} -> {:ok, record}
      {:error, error} -> {:error, form_refusal(error, resource)}
    end
  end

  defp form_refusal(%{errors: [first | _rest]}, resource), do: form_refusal(first, resource)

  defp form_refusal(error, resource) do
    field = Map.get(error, :field) || List.first(Map.get(error, :fields) || []) || :setup
    {field, MishkaGervaz.Errors.extract_error_message(error, resource)}
  end

  # The keys of `setup` the form's action takes, as atoms, and every other one as it came, so the
  # action refuses it by name.
  defp atomized(nil, _resource, _action), do: %{}

  defp atomized(setup, resource, action) do
    known =
      resource
      |> Ash.Resource.Info.action(action)
      |> then(&(Enum.map(&1.arguments, fn argument -> argument.name end) ++ &1.accept))
      |> Map.new(&{Atom.to_string(&1), &1})

    Map.new(setup, fn {key, value} -> {Map.get(known, to_string(key), to_string(key)), value} end)
  end

  defp first_error([%{} = error | _rest], fallback) do
    field = error[:field] || fallback
    message = error[:message] || plain("default", gettext_noop("This value is not valid."), [])
    {field_atom(field, fallback), MishkaGervaz.Errors.translate_error(to_string(message), [])}
  end

  defp first_error(_errors, fallback),
    do: {fallback, plain("default", gettext_noop("This value is not valid."), [])}

  defp field_atom(field, _fallback) when is_atom(field), do: field
  defp field_atom(_field, fallback), do: fallback

  defp given(nil, field),
    do: {:error, {field, plain("default", gettext_noop("Send settings, setup or both."), [])}}

  defp given(_value, _field), do: :ok

  defp step(document, id) do
    case Enum.find(document.nodes, &(Helpers.field(&1, :id) == id)) do
      nil ->
        {:error, {:step, gone(:step, id)}}

      node ->
        case TriggerPart.trigger?(Shapes.to_data(node)) do
          true ->
            {:error,
             {:step,
              plain("default", gettext_noop("{$id} is the trigger: change it with set_trigger."),
                id: id
              )}}

          false ->
            {:ok, node}
        end
    end
  end

  defp container(document, id, field) do
    case Enum.any?(document.containers, &(Helpers.field(&1, :id) == id)) do
      true -> {:ok, id}
      false -> {:error, {field, no_group(document, id)}}
    end
  end

  # A step's id where a group's goes is told which group holds the step.
  defp no_group(document, id) do
    case Enum.find(document.nodes, &(Helpers.field(&1, :id) == id)) do
      nil ->
        gone(:group, id)

      node ->
        plain(
          "default",
          gettext_noop(
            "{$id} is a step: name its group, {$group}. The steps of one group run one after another, with no pipe between them."
          ),
          id: id,
          group: Helpers.field(node, :container)
        )
    end
  end

  # A group a pipe may leave or reach: one inside another has none.
  defp on_canvas(document, id, field) do
    with {:ok, id} <- container(document, end_of(document, id, field), field) do
      group = Enum.find(document.containers, &(Helpers.field(&1, :id) == id))

      case Helpers.field(group, :parent) do
        nil -> {:ok, id}
        parent -> {:error, {field, inside(id, parent)}}
      end
    end
  end

  # The group a pipe said by a step means: it leaves after a group's last step and enters at its
  # first, so of those two only.
  defp end_of(document, id, field) do
    with %{} = node <- Enum.find(document.nodes, &(Helpers.field(&1, :id) == id)),
         group = Helpers.field(node, :container),
         members = Graph.members(document, group),
         ^id <- Helpers.field(if(field == :from, do: List.last(members), else: hd(members)), :id) do
      group
    else
      _a_group_or_between -> id
    end
  end

  defp inside(id, parent),
    do:
      plain(
        "default",
        gettext_noop(
          "{$id} is inside {$parent}, so no pipe goes to or from it: join the groups that are inside none."
        ),
        id: id,
        parent: parent
      )

  defp gone(:step, id), do: plain("default", gettext_noop("There is no step {$id}."), id: id)
  defp gone(:group, id), do: plain("default", gettext_noop("There is no group {$id}."), id: id)
  defp gone(:pipe, id), do: plain("default", gettext_noop("There is no pipe {$id}."), id: id)

  defp taken(id),
    do: plain("default", gettext_noop("{$id} is taken by another part of the workflow."), id: id)
end
