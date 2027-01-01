# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Builder.PromptSetup do
  @moduledoc """
  The Prompt chip of an AI step in the Builder (#266): what the step asks, who does the work, the
  job or model that answers with its fallback, the picture it looks at (only models that read
  pictures are offered then), and what its own type adds: the fields `ai.extract`
  reads, the labels of `ai.classify`, the question of `ai.answer` and the search it answers from, the
  candidates, the judge and the rubric of `ai.compare`, and
  the caps of `ai.agent`. One gervaz form for the six types: each field shows for the types whose
  settings hold it (`holds?/2`), so an extension's type that takes
  `MishkaAutomation.AI.StepType.CallFields` gets the shared ones. "The notes it answers from" offers
  what the Search Knowledge steps before the step found (`notes` in the defaults), so nobody writes a
  path.

  The fields of `ai.extract` and the labels of `ai.classify` go up and down a place, and are saved
  in the order they stand.

  It is saved as it is typed (`MishkaAutomation.Builder.Typed`, `MishkaAutomation.Builder.SetupForm`),
  one op a setting, so the step's tools and skills, which have forms of their own, are left alone.

  The form's `defaults` hold what the site offers (`offers`, `MishkaAutomation.AI.Builder.Offers`):
  its jobs with their models, and its models. A job or a model the step names that the site no
  longer has stays in the list with that said, so the box shows what is saved.
  """
  use Ash.Resource, domain: MishkaAutomation.AI.Builder, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  @behaviour MishkaAutomation.Builder.SetupForm

  alias MishkaAutomation.AI.Builder.{Offers, PromptSetup, RowsFit}
  alias MishkaAutomation.AI.Picture
  alias MishkaAutomation.Builder.{AskSetup, Rows, SetupForm, Typed}
  alias MishkaAutomation.Coding.Step.SessionSetup
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.Workflow.RunsOn

  alias MishkaAutomationWeb.AI.Inspector.{
    JobField,
    JudgeField,
    PicksHandler,
    PromptField,
    ReachField,
    WorkField
  }

  alias MishkaAutomationWeb.Coding.TaskChoices, as: Choices
  alias MishkaAutomationWeb.FormState
  alias MishkaGervaz.Errors
  alias MishkaGervaz.Form.Web.Events.{Helpers, RelationHandler}

  @most_candidates 3
  @numbers ~w(max_tokens rounds max_tool_calls max_minutes timeout_hours judge_max_tokens hours)
  @texts ~w(prompt picture question sources instructions rubric effort shape work reach agent if_off)
  @switches ~w(unsure judge_sees_models trusted)
  @caps @numbers ++ ["max_cost"]

  mishka_gervaz do
    form do
      identity do
        name :ai_prompt_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      groups do
        group :asks do
          fields [
            :prompt,
            :picture,
            :question,
            :sources,
            :work,
            :machine,
            :agent,
            :if_off,
            :hours,
            :reach,
            :trusted,
            :candidates,
            :judge,
            :model,
            :fallback_id,
            :job_facts,
            :effort,
            :fields,
            :shape,
            :labels,
            :unsure,
            :rubric,
            :judge_sees_models,
            :answered_by,
            :instructions
          ]
        end

        group :caps do
          fields [
            :max_tokens,
            :judge_max_tokens,
            :rounds,
            :max_tool_calls,
            :max_minutes,
            :max_cost,
            :timeout_hours
          ]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :prompt, PromptField do
          live_errors true
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :prompt)

          ui do
            label fn -> dgettext("mishka_gervaz", "Prompt") end
          end
        end

        field :picture, :text do
          live_errors true
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :picture)

          ui do
            label fn -> dgettext("mishka_gervaz", "A picture it looks at") end
            placeholder fn -> dgettext("mishka_gervaz", "None: it reads the prompt only") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The id of a picture of the media library, most often a value of the run, such as the id of a new file. Only models that read pictures are offered then."
              )
            end
          end
        end

        field :question, PromptField do
          live_errors true
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :question)

          ui do
            label fn -> dgettext("mishka_gervaz", "The question") end
          end
        end

        field :sources, :select do
          live_errors true
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :sources)
          options &PromptSetup.notes/1

          ui do
            label fn -> dgettext("mishka_gervaz", "The notes it answers from") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a search") end
            description &PromptSetup.notes_text/1
          end
        end

        field :work, WorkField do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Who does the work") end
          end
        end

        field :machine, :relation do
          resource MishkaAutomation.CodingMachine
          readonly &AskSetup.looking?/1
          visible &PromptSetup.mine?/1
          display_field &Choices.machine_and_agent/2
          search_field :name
          mode :search
          load_action :pick
          load &Choices.step_machines/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Machine and agent") end
            placeholder fn -> dgettext("mishka_gervaz", "Any machine of its project") end

            empty_text fn ->
              dgettext("mishka_gervaz", "No machine that takes work of this project matches")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only a machine whose page lets this workflow's project send it work is offered. No other one takes the step then."
              )
            end
          end
        end

        field :agent, :select do
          readonly &AskSetup.looking?/1
          visible &PromptSetup.any_machine?/1
          options &SessionSetup.agents/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Agent") end
            placeholder fn -> dgettext("mishka_gervaz", "Any agent") end
          end
        end

        field :if_off, :select do
          readonly &AskSetup.looking?/1
          visible &PromptSetup.by_agent?/1

          options [
            {dgettext_noop("mishka_gervaz", "Wait, then use the API model"), "api"},
            {dgettext_noop("mishka_gervaz", "Wait, then stop and say so"), "stop"}
          ]

          ui do
            label fn -> dgettext("mishka_gervaz", "If the machine is off") end
          end
        end

        field :hours, :number do
          live_errors true
          readonly &AskSetup.looking?/1
          visible &PromptSetup.by_agent?/1
          min 1
          max 72

          ui do
            label fn -> dgettext("mishka_gervaz", "Hours it waits") end
            placeholder fn -> dgettext("mishka_gervaz", "As the site says") end
          end
        end

        field :reach, ReachField do
          readonly &AskSetup.looking?/1
          visible &(PromptSetup.mine?(&1) and PromptSetup.any_machine?(&1))

          ui do
            label fn -> dgettext("mishka_gervaz", "How the step reaches your agent") end
          end
        end

        field :trusted, :toggle do
          readonly &AskSetup.looking?/1
          visible &PromptSetup.by_agent?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Any machine may take it") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Off, work that somebody outside the site started, such as by a web address or a form, waits for a machine with a strict sandbox."
              )
            end
          end
        end

        field :candidates, :relation do
          mode :search_multi
          live_errors true
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :candidates)
          options &PromptSetup.candidates/1

          ui do
            label fn -> dgettext("mishka_gervaz", "The models it compares") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the jobs and models") end
            empty_text fn -> dgettext("mishka_gervaz", "No job or model matches") end

            description fn ->
              dgettext("mishka_gervaz", "Two or three, each asked the same prompt at once.")
            end
          end
        end

        field :judge, JudgeField do
          visible &PromptSetup.holds?(&1, :candidates)

          ui do
            label fn -> dgettext("mishka_gervaz", "The judge") end
          end
        end

        field :model, :select do
          mode :search
          readonly &AskSetup.looking?/1
          visible &PromptSetup.model?/1
          options &PromptSetup.models/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Model") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the jobs and models") end
            empty_text fn -> dgettext("mishka_gervaz", "No job or model matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A job uses the model Settings gives it, so a change there reaches every step."
              )
            end
          end
        end

        field :fallback_id, :select do
          mode :search
          readonly &AskSetup.looking?/1
          visible &PromptSetup.own_model?/1
          options &PromptSetup.fallbacks/1

          ui do
            label fn -> dgettext("mishka_gervaz", "When that model is down") end
            placeholder fn -> dgettext("mishka_gervaz", "The step stops") end
            empty_text fn -> dgettext("mishka_gervaz", "No other model matches") end
          end
        end

        field :effort, :select do
          readonly &AskSetup.looking?/1
          options &PromptSetup.efforts/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Effort") end
            placeholder fn -> dgettext("mishka_gervaz", "As the job says") end
          end
        end

        field :job_facts, JobField do
          visible &PromptSetup.model?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "What the job says") end
          end
        end

        field :fields, :nested do
          live_errors true
          visible &PromptSetup.holds?(&1, :fields)
          readonly &AskSetup.looking?/1

          movable true

          row_label fn _field, index ->
            dgettext("mishka_gervaz", "Field {$n}", n: index + 1)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "The fields of its answer") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add a field") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Each is handed on by its name: small letters, digits and _."
              )
            end
          end

          nested_field :name, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "Name") end
              placeholder "total"
            end
          end

          nested_field :kind, :select do
            options [
              {dgettext_noop("mishka_gervaz", "Text"), "text"},
              {dgettext_noop("mishka_gervaz", "Number"), "number"},
              {dgettext_noop("mishka_gervaz", "Whole number"), "whole_number"},
              {dgettext_noop("mishka_gervaz", "Yes or no"), "yes_no"},
              {dgettext_noop("mishka_gervaz", "Date"), "date"},
              {dgettext_noop("mishka_gervaz", "List of texts"), "list"}
            ]

            ui do
              label fn -> dgettext("mishka_gervaz", "Kind") end
            end
          end

          nested_field :help, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "What the model reads about it") end
            end
          end

          nested_field :most, :number do
            ui do
              label fn -> dgettext("mishka_gervaz", "Most letters of a text") end
              placeholder fn -> dgettext("mishka_gervaz", "No limit") end
            end
          end

          nested_field :choices, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "The only answers a text may be") end
              placeholder fn -> dgettext("mishka_gervaz", "Any, or like: low, normal, high") end
            end
          end

          nested_field :needed, :checkbox do
            default true

            ui do
              label fn -> dgettext("mishka_gervaz", "Needed") end
            end
          end
        end

        field :shape, :select do
          live_errors true
          readonly &AskSetup.looking?/1
          visible &PromptSetup.shapes?/1
          options &PromptSetup.shapes/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Or the shape of an extension") end
            placeholder fn -> dgettext("mishka_gervaz", "None: the fields above") end
          end
        end

        field :labels, :nested do
          live_errors true
          visible &PromptSetup.holds?(&1, :labels)
          readonly &AskSetup.looking?/1

          movable true

          row_label fn _label, index ->
            dgettext("mishka_gervaz", "Label {$n}", n: index + 1)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "The labels it picks from") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add a label") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Two at least. Each label is a path the workflow may take."
              )
            end
          end

          nested_field :key, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "Label") end
              placeholder "refund"
            end
          end

          nested_field :means, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "What it means") end
            end
          end
        end

        field :unsure, :toggle do
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :unsure)

          ui do
            label fn -> dgettext("mishka_gervaz", "May answer unsure") end

            description fn ->
              dgettext("mishka_gervaz", "When no label fits it takes the path \"unsure\".")
            end
          end
        end

        field :rubric, :textarea do
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :rubric)

          ui do
            label fn -> dgettext("mishka_gervaz", "How the judge judges") end
            rows 3

            description fn ->
              dgettext("mishka_gervaz", "Left empty, it asks which answer does the work best.")
            end
          end
        end

        field :judge_sees_models, :toggle do
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :judge_sees_models)

          ui do
            label fn -> dgettext("mishka_gervaz", "The judge sees which model wrote what") end
          end
        end

        field :answered_by, :relation do
          resource MishkaCmsCore.Accounts.User
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :answered_by)
          display_field &MishkaAutomationWeb.Pickers.answerer_label/2
          search_field :email
          mode :search_multi
          load_action :picker_read
          load &MishkaAutomationWeb.Pickers.card_people/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Who approves its tools") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people by name or address") end

            empty_text fn ->
              dgettext(
                "mishka_gervaz",
                "Nobody who can open Decisions matches. Give a person access on People first."
              )
            end

            description fn state ->
              MishkaAutomationWeb.Pickers.shut_out(state, :answered_by) ||
                AskSetup.left_empty(state) ||
                dgettext("mishka_gervaz", "Left empty, the person the run acts as answers.")
            end
          end
        end

        field :instructions, :textarea do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Instructions") end
            rows 3

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The step's standing words, sent first and as written in every run."
              )
            end
          end
        end

        field :max_tokens, :number do
          live_errors true
          min 1
          max 64_000
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Longest answer") end
            description fn -> dgettext("mishka_gervaz", "In tokens.") end
          end
        end

        field :judge_max_tokens, :number do
          live_errors true
          min 1
          max 64_000
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :judge_max_tokens)

          ui do
            label fn -> dgettext("mishka_gervaz", "Longest verdict") end
            description fn -> dgettext("mishka_gervaz", "In tokens.") end
          end
        end

        field :rounds, :number do
          live_errors true
          min 1
          max 20
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :rounds)

          ui do
            label fn -> dgettext("mishka_gervaz", "Most rounds") end
            description &PromptSetup.rounds_text/1
          end
        end

        field :max_tool_calls, :number do
          live_errors true
          min 1
          max 100
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :max_tool_calls)

          ui do
            label fn -> dgettext("mishka_gervaz", "Most tool calls") end
            description fn -> dgettext("mishka_gervaz", "In all, 1 to 100.") end
          end
        end

        field :max_minutes, :number do
          live_errors true
          min 1
          max 120
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :max_minutes)

          ui do
            label fn -> dgettext("mishka_gervaz", "Most minutes") end

            description fn ->
              dgettext("mishka_gervaz", "A wait for a person is not counted.")
            end
          end
        end

        field :max_cost, :number do
          live_errors true
          min 0.01
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :max_cost)

          ui do
            label fn -> dgettext("mishka_gervaz", "Most cost") end

            description fn ->
              dgettext("mishka_gervaz", "US dollars a run. Left empty, only the budgets hold it.")
            end

            step 0.01
          end
        end

        field :timeout_hours, :number do
          live_errors true
          min 1
          max 720
          readonly &AskSetup.looking?/1
          visible &PromptSetup.holds?(&1, :timeout_hours)

          ui do
            label fn -> dgettext("mishka_gervaz", "A tool card waits") end

            description fn ->
              dgettext("mishka_gervaz", "Hours. Left empty, as the site says.")
            end
          end
        end
      end

      hooks do
        on_validate &PromptSetup.changed/2
      end

      events do
        relation PicksHandler
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept :*
      manual Typed.Kept

      validate RowsFit
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :prompt, :string, public?: true
    attribute :picture, :string, public?: true, constraints: [max_length: 300]
    attribute :question, :string, public?: true
    attribute :sources, :string, public?: true
    attribute :reach, :string, public?: true, default: "pull"
    attribute :work, :string, public?: true
    attribute :machine, :string, public?: true
    attribute :agent, :string, public?: true
    attribute :if_off, :string, public?: true, default: "api"
    attribute :hours, :integer, public?: true, constraints: [min: 1, max: 72]
    attribute :trusted, :boolean, public?: true, default: false
    attribute :candidates, {:array, :string}, public?: true
    attribute :judge, :string, public?: true
    attribute :model, :string, public?: true
    attribute :fallback_id, :string, public?: true
    attribute :effort, :string, public?: true
    attribute :job_facts, :string, public?: true
    attribute :fields, {:array, :map}, public?: true, default: []
    attribute :shape, :string, public?: true
    attribute :labels, {:array, :map}, public?: true, default: []
    attribute :unsure, :boolean, public?: true
    attribute :rubric, :string, public?: true
    attribute :judge_sees_models, :boolean, public?: true
    attribute :answered_by, {:array, :string}, public?: true
    attribute :instructions, :string, public?: true
    attribute :max_tokens, :integer, public?: true
    attribute :judge_max_tokens, :integer, public?: true
    attribute :rounds, :integer, public?: true
    attribute :max_tool_calls, :integer, public?: true
    attribute :max_minutes, :integer, public?: true
    attribute :max_cost, :float, public?: true
    attribute :timeout_hours, :integer, public?: true
  end

  ## What each type shows

  @doc "Whether the settings of the step the form sets up (`defaults`, `settings_module`) hold `key`."
  @spec holds?(map(), atom()) :: boolean()
  def holds?(%{defaults: %{settings_module: module}}, key)
      when is_atom(module) and not is_nil(module),
      do: module |> struct() |> Map.has_key?(key)

  def holds?(_state, _key), do: false

  @doc "Whether a coding agent does the step, a person's own or one on the server, as the form stands."
  @spec by_agent?(map()) :: boolean()
  def by_agent?(state), do: does(state) in ["mine", "server"]

  @doc """
  Who does the step as the form stands: `api`, `mine` or `server`, by its own choice or by what its group says
  under "Runs on" (`of_group/1`).
  """
  @spec does(map()) :: String.t()
  def does(state) do
    case holds?(state, :work) && said(state) do
      "group" -> state |> of_group() |> by_group()
      "" <> who -> who
      _no_choice -> "api"
    end
  end

  @doc ~s|The choice "Who does the work" shows: the step's own, or `group` while only its group says something.|
  @spec said(map()) :: String.t()
  def said(state) do
    unsaid = if of_group(state), do: "group", else: "api"

    case FormState.value(state, :work, unsaid) do
      none when none in [nil, ""] -> unsaid
      who -> who
    end
  end

  @doc """
  What the group of the step says under "Runs on", with the name of that group, or nil
  (`MishkaAutomation.Workflow.RunsOn.of/2`).
  """
  @spec of_group(map()) :: {String.t(), String.t()} | nil
  def of_group(%{defaults: defaults}), do: defaults[:group_runs_on]

  defp by_group(nil), do: "api"

  defp by_group({who, _group}),
    do: if(who in [RunsOn.server(), RunsOn.model()], do: who, else: "mine")

  @doc "Whether a coding agent does the step on any machine that may take it, as the form stands."
  @spec any_machine?(map()) :: boolean()
  def any_machine?(state),
    do: by_agent?(state) and not one?(state)

  # Its own machine by name, or the one of its group.
  defp one?(state),
    do: does(state) == "mine" and (said(state) == "group" or Choices.machine?(state))

  @doc "Whether the step says itself that a person's own agent does it, as the form stands."
  @spec mine?(map()) :: boolean()
  def mine?(state), do: holds?(state, :work) and said(state) == "mine"

  @doc "Whether a model of the site may answer the step: always, or when no machine took it in time."
  @spec model?(map()) :: boolean()
  def model?(state),
    do:
      holds?(state, :job) and
        not (by_agent?(state) and FormState.value(state, :if_off, "api") == "stop")

  @doc "Whether the step names a model of its own, which has no fallback but the one picked here."
  @spec own_model?(map()) :: boolean()
  def own_model?(state),
    do: model?(state) and match?("model:" <> _id, FormState.value(state, :model, "job:default"))

  @doc "The models that may answer when the step's own is down: every other one, and the one it names."
  @spec fallbacks(map()) :: [{String.t(), String.t()}]
  def fallbacks(%{defaults: defaults} = state) do
    own = FormState.value(state, :model, nil)
    named = defaults[:fallback_id]

    for {label, "model:" <> id = value} <-
          Offers.choices(
            defaults[:offers],
            if(named in [nil, ""], do: [], else: ["model:" <> named])
          ),
        value != own,
        do: {label, id}
  end

  def fallbacks(_state), do: []

  @most_rounds 20

  @doc """
  The line under "Most rounds": what a step may ask for, and the site's own limit where that is
  lower (`MishkaAutomation.Settings.SiteLimits.agent_rounds/1`).
  """
  @spec rounds_text(map()) :: String.t()
  def rounds_text(state) do
    case SiteLimits.agent_rounds(state.defaults[:site_id]) do
      most when most < @most_rounds ->
        dgettext(
          "mishka_gervaz",
          "Model calls, 1 to 20. This site stops every agent step after {$most}, whatever is set here.",
          most: most
        )

      _no_lower ->
        dgettext("mishka_gervaz", "Model calls, 1 to 20.")
    end
  end

  @doc "Whether the step may name an extension's shape, and one is offered or named."
  @spec shapes?(map()) :: boolean()
  def shapes?(state), do: holds?(state, :shape) and shapes(state) != []

  @doc "The shapes extensions offer, `{label, name}`, with the one the step names."
  @spec shapes(map()) :: [{String.t(), String.t()}]
  def shapes(%{defaults: defaults}) do
    offered = defaults[:offers][:shapes] || []

    case Map.get(defaults, :shape) do
      name when is_binary(name) and name != "" ->
        Enum.uniq_by(offered ++ [{name, name}], &elem(&1, 1))

      _none ->
        offered
    end
  end

  def shapes(_state), do: []

  @doc "The jobs, then the models, the step may name (`MishkaAutomation.AI.Builder.Offers.choices/2`)."
  @spec models(map()) :: [{String.t(), String.t()}]
  def models(%{defaults: defaults} = state) do
    Offers.choices(
      defaults[:offers],
      Enum.reject([defaults[:model] | List.wrap(defaults[:candidates])], &is_nil/1),
      holds?(state, :picture) and
        Picture.looks?(%{picture: FormState.value(state, :picture, nil)})
    )
  end

  def models(_state), do: []

  @doc """
  The jobs and models a comparison may still pick: every one (`models/1`), or, once three are picked
  (`most_candidates/0`), those three alone, so a fourth is never offered.
  """
  @spec candidates(map()) :: [{String.t(), String.t()}]
  def candidates(state) do
    picked = RelationHandler.get_current_selected_list(state, :candidates)

    case length(picked) >= @most_candidates do
      true -> state |> models() |> Enum.filter(&(elem(&1, 1) in picked))
      false -> models(state)
    end
  end

  @doc """
  The searches an Answer from notes step may answer from, `{the search step's name, the path of its hits}`:
  the ones before it (`notes` in the defaults), and the one it names when that is none of them.
  """
  @spec notes(map()) :: [{String.t(), String.t()}]
  def notes(%{defaults: defaults}) do
    offered = defaults[:notes] || []

    case Map.get(defaults, :sources) do
      path when is_binary(path) and path != "" ->
        Enum.uniq_by(offered ++ [{path, path}], &elem(&1, 1))

      _none ->
        offered
    end
  end

  def notes(_state), do: []

  @doc "The line under `notes/1`: what they are, or, with none to pick, which step is missing."
  @spec notes_text(map()) :: String.t()
  def notes_text(state) do
    case notes(state) do
      [] ->
        dgettext(
          "mishka_gervaz",
          "No step before this one searches the notes. Add a Search Knowledge step first."
        )

      _some ->
        dgettext(
          "mishka_gervaz",
          "What a Search Knowledge step before it found. It reads no other note."
        )
    end
  end

  @doc "The most models one comparison asks (`MishkaAutomation.AI.StepType.Compare`)."
  @spec most_candidates() :: pos_integer()
  def most_candidates, do: @most_candidates

  @doc "The efforts, `{label, value}`; none picked leaves the job's own."
  @spec efforts() :: [{String.t(), String.t()}]
  def efforts,
    do: [
      {dgettext("mishka_gervaz", "Low"), "low"},
      {dgettext("mishka_gervaz", "Medium"), "medium"},
      {dgettext("mishka_gervaz", "High"), "high"},
      {dgettext("mishka_gervaz", "Max"), "max"}
    ]

  ## The step's settings

  @impl SetupForm
  @doc "The form's values of a step's `settings`, an unset number or switch at its type's default."
  def values(settings) do
    settings = Shapes.to_data(settings)

    settings
    |> Map.take(@caps ++ @texts ++ @switches)
    |> Map.new(fn {key, value} -> {String.to_existing_atom(key), value} end)
    |> Map.put_new(:unsure, true)
    |> Map.put_new(:judge_sees_models, false)
    |> Map.merge(%{
      machine: settings["machine"],
      work: settings["work"],
      if_off: settings["if_off"] || "api",
      model: Offers.named(settings),
      fallback_id: settings["fallback_id"],
      candidates: settings["candidates"] |> List.wrap() |> Enum.map(&Offers.named/1),
      fields: settings["fields"] |> List.wrap() |> Enum.map(&kinded/1),
      labels: List.wrap(settings["labels"]),
      answered_by: for("user:" <> id <- List.wrap(settings["answered_by"]), do: id)
    })
  end

  @doc """
  The form's `on_validate`: what is typed goes into the draft (`Typed.changed/2`). A cap put in the
  form as it opens (`saved_numbers/1`) is a number, where one typed is a text: it changes nothing,
  and each one its field refuses has its sentence under it again, as when it was typed. A field
  just added to an answer starts as a needed text, what `MishkaAutomation.AI.StepType.Extract`
  takes one with neither said for.
  """
  @spec changed(map(), map()) :: map() | {map(), map()}
  def changed(%{"_target" => ["form", cap], "form" => form} = params, state) when cap in @caps do
    case is_number(form[cap]) do
      true -> {params, refused(form, state)}
      false -> Typed.changed(params, state)
    end
  end

  def changed(%{"form" => %{"fields" => rows} = form} = params, state),
    do: Typed.changed(%{params | "form" => %{form | "fields" => started(rows)}}, state)

  def changed(params, state), do: Typed.changed(params, state)

  defp started(%{} = rows), do: Map.new(rows, fn {at, row} -> {at, started_row(row)} end)
  defp started(rows) when is_list(rows), do: Enum.map(rows, &started_row/1)
  defp started(rows), do: rows

  defp started_row(row), do: kinded(row)

  # A field saved with no kind is a text and one that does not say it is needed is, and its select
  # and its box say so.
  defp kinded(%{} = row) do
    row
    |> Map.update("kind", "text", &((&1 in [nil, ""] && "text") || &1))
    |> Map.put("needed", Rows.needed?(row))
  end

  defp kinded(row), do: row

  defp refused(form, state) do
    state.static.fields
    |> Enum.filter(&is_number(form[to_string(&1.name)]))
    |> Helpers.validate_typed_params(form, state)
    |> Map.new(fn {field, {message, vars}} ->
      {field, [Errors.translate_error(message, vars)]}
    end)
  end

  @doc "The caps a step's `settings` hold, by field."
  @spec saved_numbers(map() | nil) :: %{atom() => number()}
  def saved_numbers(settings) do
    for {key, value} <- settings |> Shapes.to_data() |> Map.take(@caps),
        is_number(value),
        into: %{},
        do: {String.to_existing_atom(key), value}
  end

  @impl SetupForm
  def picks, do: [:candidates, :answered_by, :machine]

  @impl SetupForm
  def value_keys, do: ["prompt", "question", "picture"]

  @impl SetupForm
  @doc "One op for each setting the form shows for the step's type, a blank one taken out."
  def ops(id, values, %{settings_module: module} = defaults) do
    holds = module |> struct() |> Map.keys() |> MapSet.new(&to_string/1)

    values
    |> its_own_fallback()
    |> Enum.flat_map(&setting(&1, defaults))
    |> Enum.filter(fn {key, _value} -> MapSet.member?(holds, key) end)
    |> Enum.sort()
    |> Enum.map(fn {key, value} -> SetupForm.put(id, key, value) end)
  end

  # A job has its own fallback in Settings, so one picked for a model before goes with it.
  defp its_own_fallback(values) do
    values = Map.new(values)

    case Offers.of(values["model"]) do
      %{"job" => _job} -> Map.put(values, "fallback_id", nil)
      _its_own_or_none -> values
    end
  end

  # Nobody chose yet, so what its group says, now or later, still counts.
  defp setting({"work", "group"}, _defaults), do: [{"work", nil}]

  defp setting({"work", "api"}, defaults) do
    was = defaults |> Map.get(:settings, %{}) |> Shapes.to_data() |> Map.get("work")
    [{"work", if(was || defaults[:group_runs_on], do: "api")}]
  end

  defp setting({key, value}, _defaults) when key in @texts, do: [{key, text(value)}]

  defp setting({"machine", picked}, _defaults), do: [{"machine", Choices.picked(picked)}]

  defp setting({key, value}, _defaults) when key in @switches,
    do: [{key, value in [true, "true", "on"]}]

  defp setting({key, value}, _defaults) when key in @numbers do
    case number(value, &Integer.parse/1) do
      {:ok, number} -> [{key, number}]
      :error -> []
    end
  end

  defp setting({"max_cost", value}, _defaults) do
    case number(value, &Float.parse/1) do
      {:ok, cost} -> [{"max_cost", cost}]
      :error -> []
    end
  end

  defp setting({"model", value}, _defaults) do
    case Offers.of(value) do
      %{"job" => job} -> [{"job", job}, {"model_id", nil}]
      %{"model_id" => id} -> [{"job", nil}, {"model_id", id}]
      nil -> []
    end
  end

  defp setting({"fallback_id", picked}, _defaults), do: [{"fallback_id", Choices.picked(picked)}]

  defp setting({"candidates", picked}, _defaults) do
    candidates = picked |> List.wrap() |> Enum.map(&Offers.of/1) |> Enum.reject(&is_nil/1)
    [{"candidates", candidates}]
  end

  # A `role:` or `permission:` the draft names stays beside the people picked.
  defp setting({"answered_by", ids}, defaults) do
    picked = for id <- List.wrap(ids), id not in [nil, ""], do: "user:" <> id

    named =
      defaults
      |> Map.get(:settings, %{})
      |> Shapes.to_data()
      |> Map.get("answered_by")
      |> List.wrap()
      |> Enum.reject(&String.starts_with?(&1, "user:"))

    [{"answered_by", Enum.uniq(named ++ picked)}]
  end

  defp setting({"fields", rows}, _defaults), do: [{"fields", kept(rows, &Rows.field/1)}]
  defp setting({"labels", rows}, _defaults), do: [{"labels", kept(rows, &RowsFit.label/1)}]
  defp setting(_shown_only, _defaults), do: []

  defp kept(rows, shape) do
    case Rows.kept(rows, shape) do
      [] -> nil
      kept -> kept
    end
  end

  defp text(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      _words -> value
    end
  end

  defp text(_value), do: nil

  # What is not a number yet is left as it was saved; the field says so.
  defp number(value, _parse) when value in [nil, ""], do: {:ok, nil}
  defp number(value, _parse) when is_number(value), do: {:ok, value}

  defp number(value, parse) when is_binary(value) do
    case value |> String.trim() |> parse.() do
      {number, ""} -> {:ok, number}
      _not_a_number -> :error
    end
  end

  defp number(_value, _parse), do: :error
end
