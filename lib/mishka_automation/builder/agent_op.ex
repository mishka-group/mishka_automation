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
  | `add_step` | `type`, `group` | `id`, `name`, `settings` | the library's `MishkaAutomationWeb.Builder.Document.new_node/3`, `settings` built with the type's settings |
  | `set_up_step` | `step` | `settings`, `setup` | the type's settings (`MishkaAutomation.Workflow.Definition.build_step/1`); `setup` is the Guard (`MishkaAutomation.Builder.StepGuard`: `timeout_seconds`, `attempts`, `fallback`, `review`) |
  | `rename_step` | `step`, `name` | | `MishkaAutomation.Builder.Rename` |
  | `move_step` | `step`, `group` | | `MishkaAutomation.Builder.MoveStep` |
  | `remove_step` | `step` | | the canvas's delete |
  | `add_group` | `name` | `id`, `setup` | the toolbar's + Group, then `set_up_group` |
  | `set_up_group` | `group`, `setup` | | `MishkaAutomation.Builder.GroupSetup` (`mode`, `items`, `times`, `join`, `count`, `max_parallel`, `level`, `note`, `parent`…) |
  | `rename_group` | `group`, `name` | | `MishkaAutomation.Builder.Rename` |
  | `remove_group` | `group` | | the canvas's delete (a group holding steps stays) |
  | `add_pipe` | `from`, `to` | `name`, `setup` | `MishkaAutomation.Builder.AddPipe` (`value`, `path`, `is`, `compared_with`; a loop's `rounds`, `while`, `script`) |
  | `set_up_pipe` | `pipe`, `kind` | `name`, `setup` | the Pipe tab (`MishkaAutomationWeb.Builder.Document.convert/5`, the kind's own `apply/3`) |
  | `remove_pipe` | `pipe` | | the canvas's delete |
  | `set_trigger` | `type` | `settings` | the library's Triggers (`MishkaAutomationWeb.Builder.TriggerPart.set/3`), `settings` built with the trigger's settings |
  | `set_inputs` | `fields` | | `MishkaAutomation.Builder.WorkflowInputs`, the shape checked by `MishkaAutomation.Schema.builder/1` |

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

  alias MishkaAutomation.Builder.{AddPipe, GroupSetup, MoveStep, Rename, StepGuard, Typed}
  alias MishkaAutomation.Builder.WorkflowInputs
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.Workflow.Definition
  alias MishkaAutomationWeb.Builder.{Document, Helpers, TriggerPart}

  @takes %{
    "add_step" => {~w(type group), ~w(id name settings)},
    "set_up_step" => {~w(step), ~w(settings setup)},
    "rename_step" => {~w(step name), []},
    "move_step" => {~w(step group), []},
    "remove_step" => {~w(step), []},
    "add_group" => {~w(name), ~w(id setup)},
    "set_up_group" => {~w(group setup), []},
    "rename_group" => {~w(group name), []},
    "remove_group" => {~w(group), []},
    "add_pipe" => {~w(from to), ~w(name setup)},
    "set_up_pipe" => {~w(pipe kind), ~w(name setup)},
    "remove_pipe" => {~w(pipe), []},
    "set_trigger" => {~w(type), ~w(settings)},
    "set_inputs" => {~w(fields), []}
  }

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :fits} do
    field :op, String.t(),
      enforce: true,
      derives:
        "sanitize(trim) validate(enum=String[add_step::set_up_step::rename_step::move_step::remove_step::add_group::set_up_group::rename_group::remove_group::add_pipe::set_up_pipe::remove_pipe::set_trigger::set_inputs])"

    field :step, String.t(), derives: "validate(string, not_empty, max_len=80)"
    field :group, String.t(), derives: "validate(string, not_empty, max_len=80)"
    field :pipe, String.t(), derives: "validate(string, not_empty, max_len=80)"
    field :from, String.t(), derives: "validate(string, not_empty, max_len=80)"
    field :to, String.t(), derives: "validate(string, not_empty, max_len=80)"
    field :id, String.t(), derives: "validate(string, max_len=40, regex=^[a-z][a-z0-9_]*$)"
    field :type, String.t(), derives: "validate(string, not_empty, max_len=120)"
    field :kind, String.t(), derives: "validate(string, not_empty, max_len=120)"
    field :name, String.t(), derives: "validate(string, max_len=160)"
    field :settings, map(), derives: "validate(map)"
    field :setup, map(), derives: "validate(map)"
    field :fields, list(), derives: "validate(list, max_len=100)"
  end

  @doc "The ops an agent may send, each with the keys it needs and the keys it may add."
  @spec ops() :: [%{op: String.t(), needs: [String.t()], takes: [String.t()]}]
  def ops,
    do:
      @takes
      |> Enum.map(fn {op, {needs, takes}} -> %{op: op, needs: needs, takes: takes} end)
      |> Enum.sort_by(& &1.op)

  @doc false
  def fits(%{} = attrs) do
    op = attrs |> Map.get(:op) |> to_string() |> String.trim()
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
    do: %{
      field: :op,
      action: :authorized_fields,
      message: plain("default", gettext_noop("{$op} does not take {$key}."), op: op, key: key)
    }

  @doc """
  The ops of the builder's graph that make `op` on `document` (the editor's graph, a
  `MishkaCmsBuilder.Graph`), for `ctx` (`actor`, `site_id`, `id`), or the field and the sentence
  that refuse it. `document` is the graph as the ops before this one left it, so an op may name a
  step or a group an earlier op of the same call added.
  """
  @spec graph_ops(t() | map(), map(), map()) :: {:ok, [map()]} | {:error, {atom(), String.t()}}
  def graph_ops(%{op: "add_step"} = op, document, ctx) do
    with {:ok, group} <- container(document, op.group, :group),
         {:ok, item} <- new_step(op, document, ctx),
         {:ok, item} <- named(item, op.name, "step"),
         {:ok, item} <- settled(item, op.settings) do
      {:ok, [%{"kind" => "add_node", "item" => item, "container" => group}]}
    end
  end

  def graph_ops(%{op: "set_up_step"} = op, document, _ctx) do
    with {:ok, node} <- step(document, op.step),
         :ok <- given(op.settings || op.setup, :settings),
         {:ok, settings} <- settings_ops(node, op.settings),
         {:ok, guard} <- guard_ops(op.step, op.setup) do
      {:ok, settings ++ guard}
    end
  end

  def graph_ops(%{op: "rename_step"} = op, document, _ctx) do
    with {:ok, _node} <- step(document, op.step),
         do: form(Rename, :rename, %{subject: op.step, name: op.name, of: "step"})
  end

  def graph_ops(%{op: "move_step"} = op, document, _ctx) do
    with {:ok, node} <- step(document, op.step),
         {:ok, to} <- container(document, op.group, :group) do
      form(MoveStep, :move, %{
        subject: op.step,
        name: Helpers.field(node, :label),
        from: Helpers.field(node, :container),
        to: to
      })
    end
  end

  def graph_ops(%{op: "remove_step"} = op, document, _ctx) do
    with {:ok, _node} <- step(document, op.step),
         do: {:ok, [%{"kind" => "remove_node", "id" => op.step}]}
  end

  def graph_ops(%{op: "add_group"} = op, document, ctx) do
    with {:ok, item} <- new_group(op, document),
         {:ok, item} <- named(item, op.name, "group"),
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

  def graph_ops(%{op: "add_pipe"} = op, document, _ctx) do
    with {:ok, from} <- container(document, op.from, :from),
         {:ok, to} <- container(document, op.to, :to) do
      args =
        op.setup |> atomized(AddPipe, :add) |> Map.merge(%{from: from, to: to, name: op.name})

      form(AddPipe, :add, args)
    end
  end

  def graph_ops(%{op: "set_up_pipe"} = op, document, _ctx) do
    params =
      (op.setup || %{})
      |> Shapes.to_data()
      |> then(&if(is_binary(op.name), do: Map.put(&1, "name", op.name), else: &1))

    case Document.convert(document, op.pipe, op.kind, params) do
      {:ops, ops, _words} -> {:ok, ops}
      {:error, sentence} -> {:error, {:pipe, sentence}}
    end
  end

  def graph_ops(%{op: "remove_pipe"} = op, document, _ctx) do
    case Document.pipe_of(document, op.pipe) do
      nil -> {:error, {:pipe, gone(:pipe, op.pipe)}}
      _pipe -> {:ok, [%{"kind" => "remove_edge", "id" => op.pipe}]}
    end
  end

  def graph_ops(%{op: "set_trigger"} = op, document, ctx) do
    with {:ops, ops, _words} <- TriggerPart.set(op.type, document, ctx),
         {:ok, settings} <- trigger_settings(ops, op) do
      {:ok, ops ++ settings}
    else
      {:error, {_field, _sentence} = refused} -> {:error, refused}
      {:error, sentence} -> {:error, {:type, sentence}}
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

  defp named(item, nil, _of), do: {:ok, item}

  defp named(item, name, of) do
    with {:ok, _op} <- form(Rename, :rename, %{subject: item["id"], name: name, of: of}),
         do: {:ok, Map.put(item, "label", String.trim(name))}
  end

  defp settled(item, nil), do: {:ok, item}

  defp settled(item, settings) do
    with {:ok, _ops} <- settings_ops(item, settings) do
      {:ok, put_in(item, ["data", "settings"], Shapes.to_data(settings))}
    end
  end

  # A STEP'S SETTINGS build with its type's settings and pass its own check, as a publish asks
  # (`Definition.build_step/1`): the field and the sentence of the first that does not.
  defp settings_ops(_node, nil), do: {:ok, []}

  defp settings_ops(node, settings) do
    id = Helpers.field(node, :id)
    data = Shapes.to_data(settings)

    raw = %{
      "id" => id,
      "type" => Helpers.field(node, :type),
      "name" => Helpers.field(node, :label) || id,
      "settings" => data
    }

    case Definition.build_step(raw) do
      {:ok, _built} ->
        {:ok, [%{"kind" => "set_data", "id" => id, "path" => ["settings"], "value" => data}]}

      {:error, errors} ->
        {:error, first_error(errors, :settings)}
    end
  end

  defp guard_ops(_id, nil), do: {:ok, []}

  defp guard_ops(id, setup) do
    with {:ok, _checked} <- form(StepGuard, :keep, atomized(setup, StepGuard, :keep), :record) do
      {:ok, Typed.ops(StepGuard, id, Shapes.to_data(setup), %{})}
    end
  end

  # A NEW GROUP is the toolbar's + Group: in order, under the key the agent names, else one made
  # from its name.
  defp new_group(op, document) do
    base =
      (op.id || op.name)
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, "_")
      |> String.trim("_")
      |> String.slice(0, 30)
      |> then(&if(Regex.match?(~r/^[a-z]/, &1), do: &1, else: "group_" <> &1))

    %{
      "id" => Document.free_id(base, document),
      "label" => op.name,
      "badge" => Document.mode_label("in_order"),
      "data" => %{"mode" => "in_order", "rules" => %{}}
    }
    |> own_id(op.id, document)
  end

  defp add_container(item, document) do
    container = %{id: item["id"], label: item["label"], parent: nil, data: item["data"]}
    %{document | containers: document.containers ++ [container]}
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

    values = Shapes.to_data(setup)

    with {:ok, _checked} <- form(GroupSetup, :keep, atomized(setup, GroupSetup, :keep), :record),
         do: {:ok, Typed.ops(GroupSetup, id, values, defaults)}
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
      false -> {:error, {field, gone(:group, id)}}
    end
  end

  defp gone(:step, id), do: plain("default", gettext_noop("There is no step {$id}."), id: id)
  defp gone(:group, id), do: plain("default", gettext_noop("There is no group {$id}."), id: id)
  defp gone(:pipe, id), do: plain("default", gettext_noop("There is no pipe {$id}."), id: id)

  defp taken(id),
    do: plain("default", gettext_noop("{$id} is taken by another part of the workflow."), id: id)
end
