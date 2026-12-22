# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.ValuePick do
  @moduledoc """
  "+ Value from a step" (#155) in the builder's window: a value an earlier step gives, written as
  `{{path}}` at the end of one of the step's text settings. An agent picks through it too. A
  person who wants the value at the caret presses its chip on the Setup instead
  (`MishkaAutomationWeb.Builder.StepRail`, #250).

  "Value" is a search picker, paged, over what the steps before this one give
  (`MishkaAutomationWeb.Builder.Values.earlier/2`, in `values` of the form's `defaults`), each
  named by its step, its path and the kind of its value; a path that does not start with `input`,
  `steps`, `trigger` or `run` is refused. "Into" offers the step's text settings (`fields` in
  `defaults`); the setting's text as it is now comes as `texts`, and `at` is where the settings
  sit in the step's data.
  """
  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    fragments: [MishkaAutomation.Builder.Edits.Fragment]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits
  alias MishkaAutomation.Builder.Edits.Make

  @doc """
  The form's `before_save`: the save carries where the settings sit (`at`), the chosen
  setting's text as it is now (`was`) and its label, read from the form's `defaults`.
  """
  @spec before_save(map(), map()) :: map()
  def before_save(%{"form" => form} = params, %{defaults: defaults}) do
    field = form["field"] || ""

    label =
      Enum.find_value(defaults[:fields] || [], field, fn {label, key} -> key == field && label end)

    kept = %{
      "was" => Map.get(defaults[:texts] || %{}, field) || "",
      "at" => Enum.join(defaults[:at] || ["settings"], "."),
      "label" => label
    }

    %{params | "form" => Map.merge(form, kept)}
  end

  def before_save(params, _state), do: params

  mishka_gervaz do
    form do
      identity do
        name :value_pick
      end

      source do
        actions do
          create :pick
          read :read
        end

        access :update, false
      end

      fields do
        field :subject, :hidden
        field :name, :hidden

        field :path, :select do
          virtual true
          mode :search
          options &Edits.choices(&1, :values)

          ui do
            label fn -> dgettext("mishka_gervaz", "Value") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Search what the steps before this one give: the step, the path and its kind."
              )
            end
          end
        end

        field :field, :select do
          virtual true
          options &Edits.choices(&1, :fields)

          ui do
            label fn -> dgettext("mishka_gervaz", "Into") end
          end
        end
      end

      hooks do
        before_save &__MODULE__.before_save/2
        after_save &Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :pick do
      accept [:subject, :name]
      argument :path, :string, allow_nil?: false
      argument :field, :string, allow_nil?: false
      argument :was, :string, default: "", constraints: [trim?: false, allow_empty?: true]
      argument :at, :string, default: "settings"
      argument :label, :string
      manual {Make, form: :value_pick}

      validate {__MODULE__.Path, []}
    end
  end
end

defmodule MishkaAutomation.Builder.ValuePick.Path do
  @moduledoc """
  The value "+ Value from a step" writes is one a run holds: a path a placeholder may hold
  (`MishkaAutomation.StepType.Helpers.placeholders/1`) under `input`, `steps`, `trigger` or `run`.
  """
  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.StepType.Helpers

  @roots ["input", "steps", "trigger", "run"]

  @impl true
  def validate(changeset, _opts, _context) do
    path = Ash.Changeset.get_argument(changeset, :path)

    case is_binary(path) and Helpers.placeholders("{{" <> path <> "}}") == [path] and
           hd(String.split(path, ".")) in @roots do
      true ->
        :ok

      false ->
        {:error,
         field: :path,
         message:
           dgettext(
             "mishka_gervaz",
             "A value starts with input, steps, trigger or run, like steps.fetch.output.price."
           )}
    end
  end
end
