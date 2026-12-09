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

  The questions a template marks `more: true` are a second field, "More options", in a group
  that starts closed, so the few questions every person answers stay on top and every other
  setting of its steps is one press away. Above them sit the workflow's Name (the template's
  name filled in) and its Project (the projects the person may add a workflow to, the one the
  template would pick first), so two workflows from one template need not share a name.

  The page opens it with `template` (the key), `site_id`, `actor`, the answers so far (`answers`),
  `name`, `project_id` and `projects` (`{name, id}` pairs the page read once) in its `defaults`.
  Each change is handed to the page as `{:template_answers, form_id, answers}` and
  `{:template_meta, form_id, %{name:, project_id:}}` (`changed/2`), so the answers stay when the
  person goes back a step and returns.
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

      groups do
        group :main do
          fields [:template, :site_id, :name, :project_id, :answers]
        end

        group :more do
          fields [:more]
          collapsible true
          collapsed true

          visible fn state ->
            MishkaAutomation.Template.Page.AnswersForm.more_keys(state.defaults) != []
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "More options") end
          end
        end
      end

      fields do
        field :template, :hidden
        field :site_id, :hidden

        field :name, :text do
          required true
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
          end
        end

        field :project_id, :select do
          required true
          mode :search
          options fn state -> state.defaults[:projects] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "Project") end

            description fn ->
              dgettext("mishka_gervaz", "The project decides who may see, run and change it.")
            end
          end
        end

        field :answers, :key_map do
          live_errors true

          visible fn state ->
            MishkaAutomation.Template.Page.AnswersForm.keys(state.defaults) != []
          end

          options fn state -> MishkaAutomation.Template.Page.AnswersForm.keys(state.defaults) end

          ui do
            label fn -> dgettext("mishka_gervaz", "A few questions") end
          end
        end

        field :more, :key_map do
          live_errors true

          options fn state ->
            MishkaAutomation.Template.Page.AnswersForm.more_keys(state.defaults)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "The rest of its settings") end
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
      accept [:template, :site_id, :name, :project_id, :answers, :more]

      validate MishkaAutomation.Template.Page.AnswersForm.Answers
      manual MishkaAutomation.Template.Page.AnswersForm.Checked
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :template, :string, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true
    attribute :name, :string, public?: true, constraints: [allow_empty?: true]
    attribute :project_id, :uuid, public?: true
    attribute :answers, :map, public?: true, default: %{}
    attribute :more, :map, public?: true, default: %{}
  end

  @doc """
  The keys of the form's template (`template` in `defaults`), for the site and the person in
  `defaults` (`site_id`, `actor`).
  """
  @spec keys(map()) :: [keyword()]
  def keys(defaults), do: defaults |> all_keys() |> Enum.reject(& &1[:more]) |> Enum.map(&plain/1)

  @doc "The keys of the form's template its developer put under \"More options\" (`more: true`)."
  @spec more_keys(map()) :: [keyword()]
  def more_keys(defaults),
    do: defaults |> all_keys() |> Enum.filter(& &1[:more]) |> Enum.map(&plain/1)

  defp plain(key), do: Keyword.delete(key, :more)

  defp all_keys(defaults) do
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

  @doc """
  The form's `on_validate` hook: hands the answers typed so far (both fields as one map) and the
  name and project to the page.
  """
  @spec changed(map(), map()) :: map()
  def changed(params, %{defaults: defaults} = state) do
    values = Map.get(params, "form", params)

    answers =
      Map.merge(
        typed(values["answers"], keys(defaults)),
        typed(values["more"], more_keys(defaults))
      )

    if answers != %{}, do: send(self(), {:template_answers, state.static.id, answers})

    meta =
      for key <- ["name", "project_id"],
          Map.has_key?(values, key),
          into: %{},
          do: {key, values[key]}

    if meta != %{}, do: send(self(), {:template_meta, state.static.id, meta})

    params
  end

  def changed(params, _state), do: params

  defp typed(%{} = given, keys), do: KeyMap.parse_params(given, %{keys: keys})
  defp typed(_none, _keys), do: %{}

  @doc "The answers the form sent: its two fields, the questions and \"More options\", as one map."
  @spec merged(map() | nil, map() | nil) :: map()
  def merged(answers, more), do: Map.merge(answers || %{}, more || %{})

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

      answers =
        MishkaAutomation.Template.Page.AnswersForm.merged(
          Ash.Changeset.get_attribute(changeset, :answers),
          Ash.Changeset.get_attribute(changeset, :more)
        )

      site_id = Ash.Changeset.get_attribute(changeset, :site_id) || changeset.tenant

      with {:ok, entry} <- Template.fetch(key, %{actor: context.actor, site_id: site_id}),
           {:ok, _built} <- Template.answers(entry, answers) do
        :ok
      else
        :error ->
          {:error, field: :template, message: gettext("There is no such template.")}

        {:error, [_one] = refused} ->
          more = more_names(key, site_id, context.actor)
          {:error, Enum.map(refused, &[field: field(&1, more), message: &1.message])}

        {:error, refused} ->
          more = more_names(key, site_id, context.actor)
          {:error, Enum.map(refused, &[field: field(&1, more), message: named(&1)])}
      end
    end

    # A refused answer of "More options" is drawn under that field, any other under the questions.
    defp field(%{field: field}, more) when is_atom(field) and not is_nil(field),
      do: if(field in more, do: :more, else: :answers)

    defp field(_refused, _more), do: :answers

    defp more_names(key, site_id, actor) do
      %{template: key, site_id: site_id, actor: actor}
      |> MishkaAutomation.Template.Page.AnswersForm.more_keys()
      |> Enum.map(& &1[:name])
    end

    defp named(%{field: nil, message: message}), do: message

    defp named(%{field: field, message: message}),
      do: gettext("%{question}: %{message}", question: field, message: message)
  end
end
