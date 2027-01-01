# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Page.TryForm do
  @moduledoc """
  "Try its form" of the One step type page (#63): the form the builder shows for a step of one
  type, drawn from its settings shape, beside the three things every step has (its name, the name
  of its output and its rule for failure). "Check the form" validates it and saves nothing: the
  resource has no table, and `:check` only answers what was checked.

  The page opens it with `key` (the step type's key), `site_id` and `actor` in its `defaults`. The step type's own fields
  are one `:key_map` field, its keys from `MishkaAutomation.Builder.Typed.setup_keys/1`, as the
  builder's Setup draws them; `:check` builds them with the step type's settings module, so a value
  the builder would refuse is refused here with the same sentence.

  The window's two buttons both submit the form, each naming itself in `run` (the submitter's
  `form[run]`): "Check the form" only checks; "Run it once in the sandbox" checks, and a form
  that passes is run once by the page (`MishkaAutomation.StepType.Page.TryRun`), so a refused
  form never runs. A master on All sites picks in "Site" where it runs (`{:site_picked, TryForm, site_id}`
  tells the page, which puts it in `defaults`). On one site the form has no such field.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  alias MishkaAutomation.Plugins
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.Helpers.SiteField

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

        field :site_id, :relation do
          resource MishkaCmsCore.Runtime.Site
          restricted true
          display_field :name
          search_field :name
          mode :search
          load &MishkaAutomationWeb.Pickers.sites/2

          ui do
            label &SiteField.label/0

            description fn ->
              dgettext("mishka_gervaz", "Where it runs once, and whose connections it may pick.")
            end
          end
        end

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
          options fn state -> MishkaAutomation.StepType.Page.TryForm.keys(state.defaults) end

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

      hooks do
        on_validate &MishkaAutomationWeb.Pickers.site_picked/2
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
      accept [:key, :site_id, :name, :settings, :output, :on_fail, :run]

      validate match(:output, @output),
        message: dgettext_noop("errors", ~s(Small letters, digits and _ only, like "draft".))

      validate MishkaAutomation.StepType.Page.TryForm.Settings
      manual MishkaAutomation.Builder.Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :key, :string, allow_nil?: false, public?: true

    attribute :site_id, :uuid do
      public? true
      description "The site a master on All sites runs it on; the page's own site otherwise."
    end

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

    attribute :run, :boolean do
      public? true
      default false
      description "True when the window's \"Run it once in the sandbox\" sent the form."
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
    case Plugins.fetch(:step_types, defaults[:key]) do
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
    (`MishkaAutomation.Workflow.Definition`): each refused field is one error on its own key of
    `:settings` (`path: [:settings]`), worded by `MishkaAutomation.StepType.Page.Fields.refused/2`,
    so the form draws it under that key's input.
    """
    use Ash.Resource.Validation
    use Gettext, backend: MishkaCmsCore.Gettext

    alias Ash.Error.Changes.InvalidAttribute
    alias MishkaAutomation.StepType.Page.Fields
    alias MishkaCmsCoreWeb.Forms.GuardedKeys

    @impl true
    def validate(changeset, _opts, _context) do
      key = Ash.Changeset.get_attribute(changeset, :key)
      settings = Ash.Changeset.get_attribute(changeset, :settings) || %{}

      case Plugins.fetch(:step_types, key) do
        {:ok, module} ->
          built(Plugins.values(module).settings, settings)

        :error ->
          {:error, field: :key, message: gettext("There is no step type {$type}.", type: key)}
      end
    end

    defp built(nil, _settings), do: :ok

    defp built(module, settings) do
      case module.builder(GuardedKeys.cast(settings, module)) do
        {:ok, _built} -> :ok
        {:error, errors} -> {:error, Enum.map(Fields.refused(module, errors), &error/1)}
      end
    end

    defp error(%{field: nil, message: message}),
      do: InvalidAttribute.exception(field: :settings, message: message)

    defp error(%{field: field, message: message}),
      do: InvalidAttribute.exception(field: field, path: [:settings], message: message)
  end
end
