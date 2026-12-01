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
  | `MishkaAutomation.Builder.AddPipe` | `:add` | `:add_edge`, green with its condition, or a loop with its cap (`loop`) |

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
  end

  def made(:rename_group, %{subject: id, name: name}) do
    %{
      op: %{"kind" => "rename", "id" => id, "label" => name},
      said: gettext(~s(The group is called "%{name}" now.), name: name),
      select: {:container, id}
    }
  end

  def made(:add_pipe, %{loop: true} = args), do: made(:add_loop, args)

  def made(:add_pipe, args) do
    %{
      op: %{"kind" => "add_edge", "item" => pipe(args, "ok", nil)},
      said: gettext(~s(The pipe "%{name}" was added to the draft.), name: args.name),
      select: {:container, args.from}
    }
  end

  def made(:add_loop, args) do
    %{
      op: %{"kind" => "add_edge", "item" => pipe(args, "loop", args.rounds)},
      said: gettext(~s(The loop "%{name}" was added to the draft.), name: args.name),
      select: {:container, args.from}
    }
  end

  defp pipe(args, tone, cap) do
    label =
      MishkaAutomationWeb.Builder.Document.pipe_label(%{
        "label" => args.name,
        "max_visits" => cap
      })

    %{
      "from" => args.from,
      "to" => args.to,
      "label" => label,
      "tone" => tone,
      "max_visits" => cap,
      "data" => %{
        "name" => args.name,
        "at_cap" => cap && "pipe",
        "condition" => condition(args)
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
        group :kind do
          fields [:loop]
        end

        group :pipe do
          fields [:from, :to, :value, :is, :compared_with, :name, :rounds]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :loop, :hidden do
          virtual true
        end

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
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Name on the pipe") end
            description fn -> dgettext("mishka_gervaz", "At most 28 characters.") end
          end
        end

        field :rounds, :number do
          virtual true
          visible fn state -> FormState.value(state, :loop, "false") == "true" end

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
      argument :loop, :boolean, default: false
      argument :from, :string, allow_nil?: false
      argument :to, :string, allow_nil?: false
      argument :value, :string
      argument :is, :string, default: "eq"
      argument :compared_with, :string
      argument :rounds, :integer
      manual {Make, form: :add_pipe}

      validate present(:name),
        message: dgettext_noop("mishka_gervaz", "Write a name for the pipe.")

      validate string_length(:name, max: 28),
        message: dgettext_noop("mishka_gervaz", "At most 28 characters.")

      validate argument_does_not_equal(:to, arg(:from)),
        where: [argument_equals(:loop, false)],
        message:
          dgettext_noop(
            "mishka_gervaz",
            "A pipe goes to another group. For the same group, add a loop."
          )

      validate present(:rounds),
        where: [argument_equals(:loop, true)],
        message: dgettext_noop("mishka_gervaz", "Every loop needs a cap.")

      validate compare(:rounds, greater_than_or_equal_to: 1, less_than_or_equal_to: 5),
        where: [argument_equals(:loop, true)],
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
