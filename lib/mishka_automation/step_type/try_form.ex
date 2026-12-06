# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.TryForm do
  @moduledoc """
  "Try its form" of the One step type page (#63): the form the builder shows for a step of one
  type, drawn from its settings shape, beside the three things every step has (its name, the name
  of its output and its rule for failure). "Check the form" validates it and saves nothing: the
  resource has no table, and `:check` only answers what was checked.

  The page opens it with `key` (the step type's key), `site_id` and `actor` in its `defaults`. The step type's own fields
  are one `:key_map` field, its keys from `MishkaAutomation.Builder.Typed.setup_keys/1`, as the
  builder's Setup draws them; `:check` builds them with the step type's settings module, so a value
  the builder would refuse is refused here with the same sentence.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  alias MishkaAutomation.Plugins
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.StepTypes

  @output ~r/^[a-z][a-z0-9_]*$/

  mishka_gervaz do
    form do
      identity do
        name :try_step_type
      end

      source do
        actions do
          create :check
          read :read
        end

        access :update, false
      end

      fields do
        field :key, :hidden

        field :name, :text do
          required true
          max_length 60

          ui do
            label fn -> dgettext("mishka_gervaz", "Name of the step") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "At most 60 characters. Shown in the builder and in every run."
              )
            end
          end
        end

        field :settings, :key_map do
          live_errors true
          options fn state -> MishkaAutomation.StepType.TryForm.keys(state.defaults) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Its settings") end
          end
        end

        field :output, :text do
          required true
          max_length 40

          ui do
            label fn -> dgettext("mishka_gervaz", "Name of its output") end

            description fn ->
              dgettext("mishka_gervaz", "Later steps read it by this name.")
            end
          end
        end

        field :on_fail, :select do
          options fn ->
            [
              {dgettext("mishka_gervaz", "Stop the run"), "stop"},
              {dgettext("mishka_gervaz", "Try again, then stop"), "retry"},
              {dgettext("mishka_gervaz", "Ask a person"), "ask"},
              {dgettext("mishka_gervaz", "Go on without it"), "skip"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "When it fails") end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Check the form") end
          loading_label fn -> dgettext("mishka_gervaz", "Checking…") end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :check do
      description "Checks a try of a step type's form; nothing is saved."
      accept [:key, :name, :settings, :output, :on_fail]

      validate match(:output, @output),
        message: dgettext_noop("errors", ~s(Small letters, digits and _ only, like "draft".))

      validate MishkaAutomation.StepType.TryForm.Settings
      manual MishkaAutomation.Builder.Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :key, :string, allow_nil?: false, public?: true

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints max_length: 60
    end

    attribute :settings, :map, public?: true, default: %{}

    attribute :output, :string do
      allow_nil? false
      public? true
      constraints max_length: 40
    end

    attribute :on_fail, :atom do
      allow_nil? false
      public? true
      default :retry
      constraints one_of: [:stop, :retry, :ask, :skip]
    end
  end

  @doc """
  The keys of the form's step type's own fields (`key` in `defaults`), as the builder's Setup draws
  them for the site and the person in `defaults` (`site_id`, `actor`).
  """
  @spec keys(map()) :: [keyword()]
  def keys(defaults) do
    case StepTypes.fetch(defaults[:key]) do
      {:ok, module} ->
        defaults
        |> Map.take([:site_id, :actor])
        |> Map.merge(%{step_type: module, settings_module: Plugins.values(module).settings})
        |> Typed.setup_keys()

      :error ->
        []
    end
  end

  defmodule Settings do
    @moduledoc """
    Builds the try's settings with its step type's settings module, as a draft's step is built
    (`MishkaAutomation.Workflow.Definition`): each refused field is one error on `:settings`.
    """
    use Ash.Resource.Validation
    use Gettext, backend: MishkaCmsCore.Gettext

    require Logger

    alias MishkaAutomation.StepTypes
    alias MishkaCmsCoreWeb.Forms.GuardedKeys

    @impl true
    def validate(changeset, _opts, _context) do
      key = Ash.Changeset.get_attribute(changeset, :key)
      settings = Ash.Changeset.get_attribute(changeset, :settings) || %{}

      case StepTypes.fetch(key) do
        {:ok, module} ->
          built(Plugins.values(module).settings, settings)

        :error ->
          {:error, field: :key, message: gettext("There is no step type %{type}.", type: key)}
      end
    end

    defp built(nil, _settings), do: :ok

    defp built(module, settings) do
      case module.builder(GuardedKeys.cast(settings, module)) do
        {:ok, _built} -> :ok
        {:error, errors} -> {:error, Enum.map(List.wrap(errors), &error/1)}
      end
    end

    defp error(%{action: :required_fields, field: field}),
      do: [field: :settings, message: gettext("%{field} is needed.", field: label(field))]

    defp error(%{field: field, message: message}),
      do: [field: :settings, message: "#{field}: #{message}"]

    defp error(%{message: message}), do: [field: :settings, message: message]

    defp error(other) do
      Logger.info("automation step type try refused: #{inspect(other)}")
      [field: :settings, message: gettext("These settings are not complete.")]
    end

    defp label(field),
      do: field |> to_string() |> String.replace("_", " ") |> String.capitalize()
  end
end
