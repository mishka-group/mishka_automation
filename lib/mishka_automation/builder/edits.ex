# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Edits do
  @moduledoc """
  The workflow builder's forms (#33) as Ash resources with no table: "Rename the step", "Move a
  step to another group", "Rename the group", "Add a condition and a pipe" and "Add a loop". Each
  is a gervaz form over one `create` action, whose validations hold #33's rules and say its error
  sentences under their fields. Saving one writes nothing: the action makes the change the form
  asks for, one op of the builder's graph (`MishkaCmsBuilder.Graph.Op`), and the sentence the
  toast says, which `MishkaAutomationWeb.Builder.FormWindow` hands to the open editor.

  | Resource | Action | Op |
  |---|---|---|
  | `MishkaAutomation.Builder.Rename` | `:rename` | `:rename` of the step or the group (`of`) |
  | `MishkaAutomation.Builder.MoveStep` | `:move` | `:move_node` to the end of the group |
  | `MishkaAutomation.Builder.ValuePick` | `:pick` | `:set_data` of one text setting, `{{path}}` written at its end |
  | `MishkaAutomation.Builder.AddPipe` | `:add` | `:add_edge`, a `condition` pipe (green), or a `loop` with its cap (`rounds`), a `script_loop` when it goes round while a Lua expression is true (`while`, `script`) |

  The form is opened with `defaults` naming what it edits: `subject` (a step or group id), `from`
  (the group it starts on), `name` (the current name), and the choices `groups` (`{label,
  value}`) and, for a pipe, `readable` (the values a rule may read, by the group it leaves). Its `after_save` hook is `saved/2`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.Defaults
  alias MishkaCmsBuilder.DocumentSession

  @doc "The op, the sentence and what the editor selects after it, for one saved form."
  @spec made(atom(), map()) :: %{op: map(), said: String.t(), select: {atom(), String.t()} | nil}
  def made(:rename, %{of: "group"} = args), do: made(:rename_group, args)
  def made(:rename, args), do: made(:rename_step, args)

  def made(:rename_step, %{subject: id, name: name}) do
    %{
      op: %{"kind" => "rename", "id" => id, "label" => name},
      said: gettext("The step is called \"{$name}\" now.", name: name),
      select: {:node, id}
    }
  end

  def made(:move_step, %{subject: id, to: to, name: name}) do
    %{
      op: %{"kind" => "move_node", "id" => id, "container" => to},
      said: gettext("\"{$step}\" was moved.", step: name),
      select: {:node, id}
    }
  end

  def made(:value_pick, %{subject: id, field: field, path: path} = args) do
    at = String.split(args[:at] || "settings", ".") ++ [field]

    %{
      op: %{
        "kind" => "set_data",
        "id" => id,
        "path" => at,
        "value" => (args[:was] || "") <> "{{" <> path <> "}}"
      },
      said:
        gettext("\\{\\{{$path}\\}\\} was added to \"{$field}\".",
          path: path,
          field: args[:label] || field
        ),
      select: {:node, id}
    }
  end

  def made(:rename_group, %{subject: id, name: name}) do
    %{
      op: %{"kind" => "rename", "id" => id, "label" => name},
      said: gettext("The group is called \"{$name}\" now.", name: name),
      select: {:container, id}
    }
  end

  def made(:add_pipe, %{rounds: rounds} = args) when is_integer(rounds), do: made(:add_loop, args)

  def made(:add_pipe, args) do
    item = pipe(args, "condition", nil)

    %{
      op: %{"kind" => "add_edge", "item" => item},
      said: added(item),
      select: {:container, args.from}
    }
  end

  def made(:add_loop, args) do
    item = pipe(args, loop_kind(args), args.rounds)

    %{
      op: %{"kind" => "add_edge", "item" => item},
      said:
        gettext("The loop \"{$name}\" was added to the draft.",
          name: args[:name] || item["label"]
        ),
      select: {:container, args.from}
    }
  end

  @doc """
  What a new loop starts with, the "+ Loop" form's and the line menu's "Make it a loop" alike: its
  name ("Redo") and its runs, the first counted (`MishkaAutomation.Settings.Defaults.loop_runs/0`,
  3 unless the app says another).
  """
  @spec loop_defaults() :: %{name: String.t(), rounds: pos_integer()}
  def loop_defaults, do: %{name: gettext("Redo"), rounds: Defaults.loop_runs()}

  defp added(%{"label" => label}) when is_binary(label),
    do: gettext("The pipe \"{$name}\" was added to the draft.", name: label)

  defp added(_item), do: gettext("The pipe was added to the draft.")

  defp loop_kind(%{while: "lua"}), do: "script_loop"
  defp loop_kind(_args), do: "loop"

  # A pipe of the kind `kind` (`MishkaAutomation.PipeKind`): "+ Condition" a `condition` pipe
  # (`always` when it was given no condition), "+ Loop" a `loop` with its cap, or a
  # `script_loop` with its cap and Lua expression; drawn in its kind's tone.
  defp pipe(args, kind, cap) do
    {condition, script} = holds(kind, args)
    kind = if kind == "condition" and is_nil(condition), do: "always", else: kind
    {:ok, module} = MishkaAutomation.Plugins.fetch(:pipe_kinds, kind)

    label =
      MishkaAutomationWeb.Builder.Document.pipe_words(
        %{"label" => args[:name], "max_visits" => cap, "condition" => condition, "kind" => kind},
        %{}
      )

    %{
      "from" => args.from,
      "to" => args.to,
      "label" => label,
      "tone" => module.info().tone,
      "max_visits" => cap,
      "data" => %{
        "kind" => kind,
        "name" => args[:name],
        "at_cap" => cap && "pipe",
        "condition" => condition,
        "script" => script,
        "language" => script && language(args[:language])
      }
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  # A loop's language is kept only when it is not Lua, so a Lua loop's data is as it always was.
  defp language(language) do
    key = MishkaAutomation.ScriptLanguages.key(language)
    if key == MishkaAutomation.ScriptLanguages.default(), do: nil, else: key
  end

  defp holds("script_loop", args), do: {nil, args[:script]}
  defp holds(_kind, args), do: {condition(args), nil}

  defp condition(%{value: value} = args) when is_binary(value) and value != "" do
    %{
      "value" => at_path(value, args[:path]),
      "is" => args[:is] || "eq",
      "compared_with" => args[:compared_with]
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp condition(_args), do: nil

  # A key inside the value chosen, `steps.check.output` with `result.level` reading
  # `steps.check.output.result.level`.
  defp at_path(value, path) when is_binary(path) and path != "", do: value <> "." <> path
  defp at_path(value, _path), do: value

  @doc """
  The forms' `after_save` hook: hands the saved edit to the window that opened the form, named in
  the form's `defaults` as `notify: {module, id}`, which makes it in the editor's session.
  """
  @spec saved(struct(), map()) :: :ok
  def saved(record, %{defaults: %{notify: {module, id}}}) do
    Phoenix.LiveView.send_update(module, id: id, saved: record)
    :ok
  end

  def saved(_record, _state), do: :ok

  @doc """
  The `before_save` hook of a form that writes at once, outside the editor's session: on a builder
  page that may not change the draft (`MishkaCmsBuilder.DocumentSession.locked/2`), named by the
  `token` in the form's `defaults`, nothing is saved and the form says why. A form opened anywhere
  but the builder gives no `token` and saves as always.
  """
  @spec held(map(), map()) :: map() | {:halt, String.t()}
  def held(params, %{defaults: %{token: token}}) when is_binary(token) do
    case DocumentSession.locked(token) do
      nil -> params
      sentence -> {:halt, sentence}
    end
  end

  def held(params, _state), do: params

  @doc "The choices of a select field, read from the form's `defaults`."
  @spec choices(map(), atom()) :: [{String.t(), String.t()}]
  def choices(%{defaults: defaults}, key) when is_map(defaults), do: Map.get(defaults, key, [])
  def choices(_state, _key), do: []
end

defmodule MishkaAutomation.Builder.Edits.Make do
  @moduledoc """
  The manual create of every builder form (`MishkaAutomation.Builder.Edits`): the record it gives
  back holds the op, the sentence and the selection; nothing is written.
  """
  use Ash.Resource.ManualCreate

  alias MishkaAutomation.Builder.Edits

  @impl true
  def create(changeset, opts, _context) do
    args =
      changeset.arguments
      |> Map.merge(changeset.attributes)
      |> Map.new(fn
        {:was, value} -> {:was, value}
        {key, value} -> {key, blank(value)}
      end)

    made = Edits.made(opts[:form], args)
    {:ok, struct(changeset.resource, Map.put(made, :id, Ash.UUID.generate()))}
  end

  defp blank(value) when is_binary(value), do: String.trim(value)
  defp blank(value), do: value
end

defmodule MishkaAutomation.Builder.Edits.Fragment do
  @moduledoc "What every builder form resource shares: no table, an id, and what a save made."
  use Spark.Dsl.Fragment, of: Ash.Resource

  attributes do
    uuid_primary_key :id
    attribute :op, :map, public?: true
    attribute :said, :string, public?: true
    attribute :select, :term, public?: true
    attribute :subject, :string, public?: true
    attribute :name, :string, public?: true
  end
end

defmodule MishkaAutomation.Builder.Edits.Capped do
  @moduledoc "A new loop's cap is one a loop may have (`MishkaAutomation.PipeKind.Loop.capped/1`)."
  use Ash.Resource.Validation

  @impl true
  def validate(changeset, _opts, _context) do
    case changeset
         |> Ash.Changeset.get_argument(:rounds)
         |> MishkaAutomation.PipeKind.Loop.capped() do
      :ok -> :ok
      {:error, sentence} -> {:error, field: :rounds, message: sentence}
    end
  end
end

defmodule MishkaAutomation.Builder.Edits.Compared do
  @moduledoc "A condition whose operator compares with a value says what that value is."
  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def validate(changeset, _opts, _context) do
    is = Ash.Changeset.get_argument(changeset, :is)
    with_what = Ash.Changeset.get_argument(changeset, :compared_with)

    case MishkaAutomation.StepType.Condition.valued?(is) and with_what in [nil, ""] do
      true ->
        {:error,
         field: :compared_with,
         message: dgettext("mishka_gervaz", "Say what the value is compared with.")}

      false ->
        :ok
    end
  end
end
