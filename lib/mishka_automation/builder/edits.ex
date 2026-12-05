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
  | `MishkaAutomation.Builder.AddPipe` | `:add` | `:add_edge`, a `condition` pipe (green), or a `loop` with its cap (`rounds`) |

  The form is opened with `defaults` naming what it edits: `subject` (a step or group id), `from`
  (the group it starts on), `name` (the current name), and the choices `groups` and `steps`
  (`{label, value}`). Its `after_save` hook is `saved/2`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc "The words of a pipe's condition, `is`, as the form offers them."
  @spec operators() :: [{String.t(), String.t()}]
  def operators do
    [
      {gettext("equal to"), "eq"},
      {gettext("not equal to"), "neq"},
      {gettext("less than"), "lt"},
      {gettext("more than"), "gt"},
      {gettext("contains"), "contains"},
      {gettext("empty"), "empty"}
    ]
  end

  @doc "The op, the sentence and what the editor selects after it, for one saved form."
  @spec made(atom(), map()) :: %{op: map(), said: String.t(), select: {atom(), String.t()} | nil}
  def made(:rename, %{of: "group"} = args), do: made(:rename_group, args)
  def made(:rename, args), do: made(:rename_step, args)

  def made(:rename_step, %{subject: id, name: name}) do
    %{
      op: %{"kind" => "rename", "id" => id, "label" => name},
      said: gettext(~s(The step is called "%{name}" now.), name: name),
      select: {:node, id}
    }
  end

  def made(:move_step, %{subject: id, to: to, name: name}) do
    %{
      op: %{"kind" => "move_node", "id" => id, "container" => to},
      said: gettext(~s("%{step}" was moved.), step: name),
      select: {:node, id}
    }
    item = pipe(args, "condition", nil)

  end

  def made(:rename_group, %{subject: id, name: name}) do
    %{
      op: %{"kind" => "rename", "id" => id, "label" => name},
      said: gettext(~s(The group is called "%{name}" now.), name: name),
      select: {:container, id}
    }
    item = pipe(args, "loop", args.rounds)

  end

  def made(:add_pipe, %{rounds: rounds} = args) when is_integer(rounds), do: made(:add_loop, args)

  def made(:add_pipe, args) do
    %{
      op: %{"kind" => "add_edge", "item" => item},
      said: added(item),
      select: {:container, args.from}
    }
  defp added(%{"label" => label}) when is_binary(label),
    do: gettext(~s(The pipe "%{name}" was added to the draft.), name: label)

  defp added(_item), do: gettext("The pipe was added to the draft.")

  end

  def made(:add_loop, args) do
    %{
      op: %{"kind" => "add_edge", "item" => item},
      said:
        gettext(~s(The loop "%{name}" was added to the draft.),
          name: args[:name] || item["label"]
        ),
      select: {:container, args.from}
    }
  end

  # A pipe of the kind `kind` (`MishkaAutomation.PipeKinds`): "+ Condition" a `condition` pipe
  # (`always` when it was given no condition), "+ Loop" a `loop` with its cap; drawn in its
  # kind's tone.
  defp pipe(args, kind, cap) do
    condition = condition(args)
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
      "tone" => module.tone(),
      "max_visits" => cap,
      "data" => %{
        "kind" => kind,
        "name" => args[:name],
        "at_cap" => cap && "pipe",
        "condition" => condition
      }
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp condition(%{value: value} = args) when is_binary(value) and value != "" do
    %{"value" => value, "is" => args[:is] || "eq", "compared_with" => args[:compared_with]}
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp condition(_args), do: nil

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
      |> Map.new(fn {key, value} -> {key, blank(value)} end)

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

defmodule MishkaAutomation.Builder.Rename do
  @moduledoc """
  "Rename the step" and "Rename the group" (#33), one form: opened with `of: "step"` a name of at
  most 40 characters, with `of: "group"` one of at most 24.
  """
  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    fragments: [MishkaAutomation.Builder.Edits.Fragment]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits
  alias MishkaAutomation.Builder.Edits.Make

  mishka_gervaz do
    form do
      identity do
        name :rename
      end

      source do
        actions do
          create :rename
          read :read
        end

        access :update, false
      end

      fields do
        field :subject, :hidden

        field :of, :hidden do
          virtual true
        end

        field :name, :text do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
          end
        end
      end

      hooks do
        after_save &Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :rename do
      accept [:subject, :name]
      argument :of, :string, default: "step", constraints: [match: ~r/^(step|group)$/]
      manual {Make, form: :rename}

      validate present([:subject, :name]),
        message: dgettext_noop("mishka_gervaz", "Write a name.")

      validate string_length(:name, max: 40),
        where: [argument_equals(:of, "step")],
        message: dgettext_noop("mishka_gervaz", "At most 40 characters.")

      validate string_length(:name, max: 24),
        where: [argument_equals(:of, "group")],
        message: dgettext_noop("mishka_gervaz", "At most 24 characters.")
    end
  end
end

defmodule MishkaAutomation.Builder.MoveStep do
  @moduledoc "\"Move a step to another group\" (#33): the group it goes to the end of."
  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    fragments: [MishkaAutomation.Builder.Edits.Fragment]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits
  alias MishkaAutomation.Builder.Edits.Make

  mishka_gervaz do
    form do
      identity do
        name :move_step
      end

      source do
        actions do
          create :move
          read :read
        end

        access :update, false
      end

      fields do
        field :subject, :hidden
        field :name, :hidden

        field :from, :hidden do
          virtual true
        end

        field :to, :select do
          virtual true
          options &Edits.choices(&1, :groups)

          ui do
            label fn -> dgettext("mishka_gervaz", "Group") end
          end
        end
      end

      hooks do
        after_save &Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :move do
      accept [:subject, :name]
      argument :from, :string
      argument :to, :string, allow_nil?: false
      manual {Make, form: :move_step}

      validate argument_does_not_equal(:to, arg(:from)),
        message: dgettext_noop("mishka_gervaz", "It is already in this group.")
    end
  end
end

defmodule MishkaAutomation.Builder.AddPipe do
  @moduledoc """
  "Add a condition and a pipe" and "Add a loop" (#33), one form: a green pipe from one group to
  another, taken when a value an earlier step handed on fits; or, opened with `loop: true` in its
  defaults, an amber pipe back to an earlier group (or the same one) with a cap of 1 to 5 rounds,
  after which the run takes the group's other pipe.
  """
  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    fragments: [MishkaAutomation.Builder.Edits.Fragment]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits
  alias MishkaAutomation.Builder.Edits.{Compared, Make}
  alias Phoenix.LiveView.JS

  alias MishkaAutomationWeb.FormState

  mishka_gervaz do
    form do
      identity do
        name :add_pipe
      end

      source do
        actions do
          create :add
          read :read
        end

        access :update, false
      end

      groups do
        group :pipe do
          fields [:from, :to, :value, :is, :compared_with, :name, :rounds]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :from, :select do
          virtual true
          options &Edits.choices(&1, :groups)

          ui do
            label fn -> dgettext("mishka_gervaz", "From group") end
          end
        end

        field :to, :select do
          virtual true
          options &Edits.choices(&1, :groups)

          ui do
            label fn -> dgettext("mishka_gervaz", "To group") end
          end
        end

        field :value, :select do
          virtual true
          options &Edits.choices(&1, :steps)

          ui do
            label fn -> dgettext("mishka_gervaz", "When this value") end

            description fn ->
              dgettext("mishka_gervaz", "A value that an earlier step handed on.")
            end
          end
        end

        field :is, :select do
          virtual true
          options fn -> Edits.operators() end

          ui do
            label fn -> dgettext("mishka_gervaz", "Is") end
          end
        end

        field :compared_with, :text do
          virtual true
          visible fn state -> FormState.value(state, :is, "eq") != "empty" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Compared with") end
            placeholder fn -> dgettext("mishka_gervaz", "approved") end
          end
        end

        field :name, :text do
          ui do
            label fn -> dgettext("mishka_gervaz", "Name on the pipe") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Optional, at most 28 characters. Empty: the pipe shows its condition, or a loop its rounds."
              )
            end
          end
        end

        field :rounds, :number do
          virtual true
          visible fn state -> state.defaults[:loop] == true end

          ui do
            label fn -> dgettext("mishka_gervaz", "At most this many rounds") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Every loop needs a cap. After it, the run takes the other pipe or asks a person."
              )
            end
          end
        end
      end

      hooks do
        after_save &Edits.saved/2

        js do
          after_save fn _id -> JS.push("close_window", target: "#pb-root") end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :add do
      accept [:name]
      argument :from, :string, allow_nil?: false
      argument :to, :string, allow_nil?: false
      argument :value, :string
      argument :is, :string, default: "eq"
      argument :compared_with, :string
      argument :rounds, :integer
      manual {Make, form: :add_pipe}

      validate string_length(:name, max: 28),
        message: dgettext_noop("mishka_gervaz", "At most 28 characters.")

      validate argument_does_not_equal(:to, arg(:from)),
        where: [absent(:rounds)],
        message:
          dgettext_noop(
            "mishka_gervaz",
            "A pipe goes to another group. For the same group, add a loop."
          )

      validate compare(:rounds, greater_than_or_equal_to: 1, less_than_or_equal_to: 5),
        where: [present(:rounds)],
        message: dgettext_noop("mishka_gervaz", "At least 1, at most 5.")

      validate Compared
    end
  end
end

defmodule MishkaAutomation.Builder.Edits.Compared do
  @moduledoc "A condition that is not \"empty\" says what its value is compared with."
  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def validate(changeset, _opts, _context) do
    is = Ash.Changeset.get_argument(changeset, :is)
    with_what = Ash.Changeset.get_argument(changeset, :compared_with)

    case is != "empty" and with_what in [nil, ""] do
      true ->
        {:error,
         field: :compared_with,
         message: dgettext("mishka_gervaz", "Say what the value is compared with.")}

      false ->
        :ok
    end
  end
end

defmodule MishkaAutomation.Builder.RenameWorkflow do
  @moduledoc """
  "Rename the workflow" (#33), opened from the builder's title: its name (at most 120 characters)
  and the sentence of what it does (at most 200). Unlike the other builder forms it writes at
  once: its manual create runs the workflow's `:update_settings` as the actor, with the name and
  the sentence only, so the Workflows list and every page read the new name, and the draft's
  `meta` follows (`MishkaAutomation.Resources.Changes.PutSettings`). Who may rename is who may
  change the workflow's settings: its project's publisher.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits

  mishka_gervaz do
    form do
      identity do
        name :rename_workflow
      end

      source do
        actions do
          create :rename
          read :read
        end

        access :update, false
      end

      fields do
        field :workflow_id, :hidden

        field :name, :text do
          required true
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
          end
        end

        field :description, :textarea do
          max_length 200

          ui do
            rows 2
            label fn -> dgettext("mishka_gervaz", "What it does") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Checks the site every hour and tells a person")
            end
          end
        end
      end

      hooks do
        after_save &Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :rename do
      accept [:workflow_id, :name, :description]
      manual MishkaAutomation.Builder.RenameWorkflow.Write

      validate present([:workflow_id, :name]),
        message: dgettext_noop("mishka_gervaz", "Write a name.")

      validate string_length(:name, max: 120),
        message: dgettext_noop("mishka_gervaz", "At most 120 characters.")

      validate string_length(:description, max: 200),
        message: dgettext_noop("mishka_gervaz", "At most 200 characters.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true
    attribute :name, :string, public?: true
    attribute :description, :string, public?: true
    attribute :said, :string, public?: true
  end
end

defmodule MishkaAutomation.Builder.RenameWorkflow.Write do
  @moduledoc "The manual create of `MishkaAutomation.Builder.RenameWorkflow`: `:update_settings` as the actor."
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Workflow

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    id = Changeset.get_attribute(changeset, :workflow_id)
    name = changeset |> Changeset.get_attribute(:name) |> String.trim()
    description = Changeset.get_attribute(changeset, :description)

    with {:ok, workflow} <- Ash.get(Workflow, id, action: :read_any, actor: actor),
         {:ok, renamed} <-
           MishkaAutomation.update_workflow_settings(
             workflow,
             %{name: name, description: description},
             actor: actor,
             tenant: workflow.site_id
           ) do
      {:ok,
       struct(changeset.resource,
         id: Ash.UUID.generate(),
         workflow_id: id,
         name: renamed.name,
         description: description,
         said: gettext(~s(The workflow is called "%{name}" now.), name: renamed.name)
       )}
    end
  end
end
