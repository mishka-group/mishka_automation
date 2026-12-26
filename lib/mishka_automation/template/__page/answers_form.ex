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
  shown under its own question with the page's sentence ("This is needed."). A question that takes a
  number says its range from the same guarded_struct (`MishkaAutomation.StepType.Page.Fields.ranges/1`).

  The questions a template marks `more: true` are a second field, "More options", in a group
  that starts closed, so the few questions every person answers stay on top and every other
  setting of its steps is one press away. Above them sit the workflow's Name (the template's
  name filled in) and its Project (the projects the person may add a workflow to, the one the
  template would pick first), so two workflows from one template need not share a name, and one
  select for each thing its steps use that the site lacks and something else can stand in for
  (`instead`, `MishkaAutomation.Template.Need.keys/1`).

  The page opens it with `template` (the key), `site_id`, `actor`, the answers so far (`answers`),
  `name`, `project_id` and `projects` (`{name, id}` pairs the page read once), `instead` and
  `instead_keys` in its `defaults`.
  Each change is handed to the page as `{:template_answers, form_id, answers}` and
  `{:template_meta, form_id, %{name:, project_id:, instead:}}` (`changed/2`), so the answers stay when the
  person goes back a step and returns, and kept for a reload (`MishkaAutomation.Template.Page.Kept`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.StepType.Page.Fields
  alias MishkaAutomation.Template
  alias MishkaAutomation.Template.Page.Kept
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
          fields [:template, :site_id, :name, :project_id, :instead, :answers]
        end

        group :more do
          fields [:more]
          collapsible true
          collapsed true

          visible fn state ->
            __MODULE__.more_keys(state.defaults) != []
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

        field :instead, :key_map do
          visible fn state -> state.defaults[:instead_keys] not in [nil, []] end
          options fn state -> state.defaults[:instead_keys] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "What this site does not have yet") end
          end
        end

        field :answers, :key_map do
          live_errors true

          visible fn state ->
            __MODULE__.keys(state.defaults) != []
          end

          options fn state -> __MODULE__.keys(state.defaults) end

          ui do
            label fn -> dgettext("mishka_gervaz", "A few questions") end
          end
        end

        field :more, :key_map do
          live_errors true

          options fn state ->
            __MODULE__.more_keys(state.defaults)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "The rest of its settings") end
          end
        end
      end

      hooks do
        on_validate &__MODULE__.changed/2
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Next: try it once") end
          loading_label fn -> dgettext("mishka_gervaz", "Checking…") end
        end
      end

      presentation do
        debounce 300
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :check do
      description "Checks the answers to a template's questions; nothing is saved."
      accept [:template, :site_id, :name, :project_id, :instead, :answers, :more]

      validate __MODULE__.Answers
      manual __MODULE__.Checked
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :template, :string, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true
    attribute :name, :string, public?: true, constraints: [allow_empty?: true]
    attribute :project_id, :uuid, public?: true
    attribute :instead, :map, public?: true, default: %{}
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
        |> ranged(Fields.ranges(entry.questions))

      :error ->
        []
    end
  end

  # A question that takes a number says from what to what, so a person reads it before they type.
  defp ranged(keys, ranges) do
    Enum.map(keys, fn key ->
      case {key[:type], ranges[key[:name]]} do
        {:number, range} when is_binary(range) -> Keyword.update!(key, :label, &said(&1, range))
        _unbounded -> key
      end
    end)
  end

  defp said(question, range) do
    case String.ends_with?(question, ["?", ".", ")"]) do
      true -> gettext("{$question} {$range}.", question: question, range: range)
      false -> gettext("{$question}. {$range}.", question: question, range: range)
    end
  end

  @doc """
  The form's `on_validate` hook: hands the answers typed so far (both fields as one map) and the
  name, project and `instead` to the page.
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
          into: picked(values, defaults),
          do: {key, values[key]}

    if meta != %{}, do: send(self(), {:template_meta, state.static.id, meta})
    keep(defaults, answers, meta)

    params
  end

  def changed(params, _state), do: params

  defp picked(%{"instead" => given}, defaults),
    do: %{"instead" => typed(given, defaults[:instead_keys] || [])}

  defp picked(_values, _defaults), do: %{}

  defp keep(%{template: template, actor: %{id: id}}, answers, meta)
       when answers != %{} or meta != %{},
       do: Kept.put(id, template, %{answers: answers, meta: meta})

  defp keep(_defaults, _answers, _meta), do: :ok

  defp typed(%{} = given, keys), do: KeyMap.parse_params(given, %{keys: keys})
  defp typed(_none, _keys), do: %{}

  @doc """
  The questions of the form's template marked `required: true` that `answers` leaves open, each
  `%{field:, message:}` as `MishkaAutomation.Template.answers/2` says a refused one: no answer, or
  for a question with a list one that is not on it. A form drops an emptied answer, so without this
  the question's default would be taken in its place. "More options" keep their defaults.
  """
  @spec unanswered(map(), map()) :: [%{field: atom(), message: String.t()}]
  def unanswered(defaults, answers) do
    for key <- keys(defaults),
        key[:required],
        not answered?(key, answers[to_string(key[:name])] || answers[key[:name]]),
        do: %{field: key[:name], message: gettext("This is needed.")}
  end

  defp answered?(_key, value) when value in [nil, "", []], do: false

  defp answered?(key, value) do
    case {key[:type], key[:options]} do
      {:select, options} when is_list(options) -> Enum.any?(options, &(option(&1) == value))
      _any_text -> not is_binary(value) or String.trim(value) != ""
    end
  end

  defp option({_label, value}), do: value
  defp option(value), do: value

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
    Refuses the questions left open (`AnswersForm.unanswered/2`), then builds the answers with the form's template (`MishkaAutomation.Template.answers/2`), read on
    the form's `site_id`, else its tenant: each refused answer is one error on its own key of
    `:answers` or `:more` (`path: [:answers]`), so the form draws it under its question.
    """
    use Ash.Resource.Validation
    use Gettext, backend: MishkaCmsCore.Gettext

    alias Ash.Error.Changes.InvalidAttribute
    alias MishkaAutomation.Template
    alias MishkaAutomation.Template.Page.AnswersForm

    @impl true
    def validate(changeset, _opts, context) do
      key = Ash.Changeset.get_attribute(changeset, :template)

      answers =
        AnswersForm.merged(
          Ash.Changeset.get_attribute(changeset, :answers),
          Ash.Changeset.get_attribute(changeset, :more)
        )

      site_id = Ash.Changeset.get_attribute(changeset, :site_id) || changeset.tenant

      asked = %{template: key, actor: context.actor, site_id: site_id}

      with {:ok, entry} <- Template.fetch(key, asked),
           [] <- AnswersForm.unanswered(asked, answers),
           {:ok, _built} <- Template.answers(entry, answers) do
        :ok
      else
        :error ->
          {:error, field: :template, message: gettext("There is no such template.")}

        [_open | _more] = open ->
          {:error, Enum.map(open, &error(&1, []))}

        {:error, refused} ->
          more = more_names(key, site_id, context.actor)
          {:error, Enum.map(refused, &error(&1, more))}
      end
    end

    defp error(%{field: nil, message: message}, _more),
      do: InvalidAttribute.exception(field: :answers, message: message)

    defp error(%{field: field, message: message}, more) do
      path = if(field in more, do: [:more], else: [:answers])
      InvalidAttribute.exception(field: field, path: path, message: message)
    end

    defp more_names(key, site_id, actor) do
      %{template: key, site_id: site_id, actor: actor}
      |> AnswersForm.more_keys()
      |> Enum.map(& &1[:name])
    end
  end
end
