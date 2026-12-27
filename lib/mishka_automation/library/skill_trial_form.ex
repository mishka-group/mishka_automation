# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Library.SkillTrialForm do
  @moduledoc """
  "Test it on a draft" on the page of one skill (#65): the piece of work, the version to try, what
  to set beside it and the model. It keeps nothing: the page takes the answers
  (`MishkaAutomation.Skills.Trial`) and shows both in its drawer.

  The page hands the choices in its `defaults` (`offers`, from `MishkaAutomation.Skills.Trial.offers/2`,
  and `versions`). A master on All sites picks the site whose model answers and pastes a text.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  import MishkaAutomationWeb.NextGervaz, only: [only_opens: 0]

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomationWeb.FormState

  mishka_gervaz do
    form do
      identity do
        name :library_skill_trial
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :work do
          fields [
            :site_id,
            :from,
            :asked,
            :text,
            :step_run_id,
            :version,
            :beside,
            :model_id
          ]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :site_id, :relation do
          display_field :name
          search_field :name
          mode :search
          restricted true
          load &MishkaAutomationWeb.Pickers.sites/2
          visible fn state -> state.defaults[:offers] == nil end

          ui do
            span 2
            label &SiteField.label/0

            description fn ->
              dgettext("mishka_gervaz", "Whose model answers and whose budget pays for it.")
            end
          end
        end

        field :from, :segmented do
          default "text"

          options fn ->
            [
              {dgettext("mishka_gervaz", "A text I paste"), "text"},
              {dgettext("mishka_gervaz", "A step that ran"), "step"}
            ]
          end

          visible fn state -> (state.defaults[:offers] || %{steps: []}).steps != [] end
          only_opens()

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "The work") end
          end
        end

        field :asked, :text do
          max_length 300
          visible &__MODULE__.pasted?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What the step asks of it") end
          end
        end

        field :text, :textarea do
          max_length 20_000
          visible &__MODULE__.pasted?/1

          ui do
            span 2
            rows 5
            label fn -> dgettext("mishka_gervaz", "Text to work on") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Paste a piece of work the skill is for.")
            end
          end
        end

        field :step_run_id, :select do
          options fn state -> (state.defaults[:offers] || %{steps: []}).steps end
          visible &__MODULE__.past?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "The step") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a step") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Of the latest 20. It is asked again what it was asked in that run, for a text answer."
              )
            end
          end
        end

        field :version, :select do
          required true
          options fn state -> state.defaults[:versions] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "Version") end
          end
        end

        field :beside, :select do
          required true

          options fn state ->
            [
              {dgettext("mishka_gervaz", "The same step without the skill"), "none"}
              | state.defaults[:versions] || []
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Beside it") end
          end
        end

        field :model_id, :select do
          options fn state -> (state.defaults[:offers] || %{models: []}).models end
          visible fn state -> (state.defaults[:offers] || %{models: []}).models != [] end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Model") end
            placeholder fn -> dgettext("mishka_gervaz", "The site's default model") end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:site_id, :from, :asked, :text, :step_run_id, :version, :beside, :model_id]

      manual MishkaAutomation.Library.SkillTrialForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :from, :string, public?: true, default: "text"
    attribute :asked, :string, public?: true, constraints: [max_length: 300]
    attribute :text, :string, public?: true, constraints: [max_length: 20_000]
    attribute :step_run_id, :uuid, public?: true
    attribute :version, :integer, allow_nil?: false, public?: true, constraints: [min: 1]
    attribute :beside, :string, allow_nil?: false, public?: true
    attribute :model_id, :uuid, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      public? true
      attribute_public? true
    end
  end

  @doc "Whether the form tries a pasted text."
  @spec pasted?(map()) :: boolean()
  def pasted?(state), do: not past?(state)

  @doc "Whether the form tries a step that ran."
  @spec past?(map()) :: boolean()
  def past?(state), do: to_string(FormState.value(state, :from, "text")) == "step"

  @doc "The form's answers as what `MishkaAutomation.Skills.Trial.run/3` tries, on `site_id` when the form names none."
  @spec work(struct(), String.t() | nil) :: map()
  def work(form, site_id) do
    beside =
      case Integer.parse(form.beside) do
        {number, ""} -> number
        _none -> nil
      end

    form
    |> Map.take([:version, :model_id])
    |> Map.merge(%{site_id: site_id || form.site_id, beside: beside})
    |> Map.merge(
      case form.from do
        "step" -> %{step_run_id: form.step_run_id, text: nil, asked: nil}
        _text -> %{step_run_id: nil, text: form.text, asked: form.asked}
      end
    )
  end
end

defmodule MishkaAutomation.Library.SkillTrialForm.Save do
  @moduledoc "Checks `MishkaAutomation.Library.SkillTrialForm` and hands it back: nothing is kept."

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Skills.Trial

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    form = Map.merge(changeset.data, changeset.attributes)
    site_id = Map.get(actor, :site_id) || form.site_id

    cond do
      missing = missing(form) ->
        {:error, field: missing, message: missing_words(missing)}

      is_nil(site_id) ->
        {:error, field: :site_id, message: gettext("Pick the site whose model answers.")}

      to_string(form.version) == form.beside ->
        {:error, field: :beside, message: gettext("Pick another one than the version you try.")}

      is_nil(form.model_id) and not Trial.available?(site_id) ->
        {:error,
         field: if(Map.get(actor, :site_id), do: :version, else: :site_id),
         message: gettext("This site has no model for it. Set one in Settings first.")}

      true ->
        {:ok, struct(form, id: Ash.UUID.generate())}
    end
  end

  defp missing(%{from: "step", step_run_id: nil}), do: :step_run_id
  defp missing(%{from: "step"}), do: nil
  defp missing(%{text: nil}), do: :text
  defp missing(%{asked: nil}), do: :asked
  defp missing(_form), do: nil

  defp missing_words(:step_run_id), do: gettext("Pick the step to try again.")
  defp missing_words(:text), do: gettext("Paste a text to try it on.")
  defp missing_words(:asked), do: gettext("Say what the step asks of the text.")
end
