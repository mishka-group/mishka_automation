# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Page.AnswersForm do
  @moduledoc """
  "A few questions", step 3 of the Templates page's setup (#34): a template's questions as one
  gervaz form, drawn from its guarded_struct the way a step's settings are
  (`MishkaAutomation.Builder.Typed.setup_keys/1`: the template's `setup_keys/1` when it has one,
  else every field of its questions). The resource has no table: `:check` builds the answers with
  the template (`MishkaAutomation.Template.answers/2`) and keeps nothing, so a refused answer is
  shown under the questions with the page's sentence ("This is needed.").

  The page opens it with `template` (the key), `site_id`, `actor` and the answers so far
  (`answers`) in its `defaults`. Each change is handed to the page as
  `{:template_answers, form_id, answers}` (`changed/2`), so the answers stay when the person goes
  back a step and returns.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.Template
  alias MishkaGervaz.Form.Types.Field.KeyMap

  mishka_gervaz do
    form do
      identity do
        name :template_answers
      end

      source do
        actions do
          create :check
          read :read
        end

        access :update, false
      end

      fields do
        field :template, :hidden
        field :site_id, :hidden

        field :answers, :key_map do
          live_errors true
          options fn state -> MishkaAutomation.Template.Page.AnswersForm.keys(state.defaults) end

          ui do
            label fn -> dgettext("mishka_gervaz", "A few questions") end
          end
        end
      end

      hooks do
        on_validate &MishkaAutomation.Template.Page.AnswersForm.changed/2
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Next: try it once") end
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
      description "Checks the answers to a template's questions; nothing is saved."
      accept [:template, :site_id, :answers]

      validate MishkaAutomation.Template.Page.AnswersForm.Answers
      manual MishkaAutomation.Template.Page.AnswersForm.Checked
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :template, :string, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true
    attribute :answers, :map, public?: true, default: %{}
  end

  @doc """
  The keys of the form's template (`template` in `defaults`), for the site and the person in
  `defaults` (`site_id`, `actor`).
  """
  @spec keys(map()) :: [keyword()]
  def keys(defaults) do
    case Template.fetch(defaults[:template], Map.take(defaults, [:site_id, :actor])) do
      {:ok, %{questions: nil}} ->
        []

      {:ok, entry} ->
        defaults
        |> Map.take([:site_id, :actor])
        |> Map.merge(%{
          step_type: entry.keys_from,
          settings_module: entry.questions,
          asks: entry.asks
        })
        |> Typed.setup_keys()

      :error ->
        []
    end
  end

  @doc "The form's `on_validate` hook: hands the answers typed so far to the page."
  @spec changed(map(), map()) :: map()
  def changed(params, %{defaults: defaults} = state) do
    values = Map.get(params, "form", params)

    case values["answers"] do
      %{} = typed ->
        answers = KeyMap.parse_params(typed, %{keys: keys(defaults)})
        send(self(), {:template_answers, state.static.id, answers})

      _none ->
        :ok
    end

    params
  end

  def changed(params, _state), do: params

  defmodule Checked do
    @moduledoc "The create of the questions form: the checked answers, kept nowhere."
    use Ash.Resource.ManualCreate

    @impl true
    def create(changeset, _opts, _context), do: Ash.Changeset.apply_attributes(changeset)
  end

  defmodule Answers do
    @moduledoc """
    Builds the answers with the form's template (`MishkaAutomation.Template.answers/2`), read on
    the form's `site_id`, else its tenant: each refused answer is one error on `:answers`, named by
    its question when there are several.
    """
    use Ash.Resource.Validation
    use Gettext, backend: MishkaCmsCore.Gettext

    alias MishkaAutomation.Template

    @impl true
    def validate(changeset, _opts, context) do
      key = Ash.Changeset.get_attribute(changeset, :template)
      answers = Ash.Changeset.get_attribute(changeset, :answers) || %{}
      site_id = Ash.Changeset.get_attribute(changeset, :site_id) || changeset.tenant

      with {:ok, entry} <- Template.fetch(key, %{actor: context.actor, site_id: site_id}),
           {:ok, _built} <- Template.answers(entry, answers) do
        :ok
      else
        :error ->
          {:error, field: :template, message: gettext("There is no such template.")}

        {:error, [_one] = refused} ->
          {:error, Enum.map(refused, &[field: :answers, message: &1.message])}

        {:error, refused} ->
          {:error, Enum.map(refused, &[field: :answers, message: named(&1)])}
      end
    end

    defp named(%{field: nil, message: message}), do: message

    defp named(%{field: field, message: message}),
      do: gettext("%{question}: %{message}", question: field, message: message)
  end
end
