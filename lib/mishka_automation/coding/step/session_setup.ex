# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Step.SessionSetup do
  @moduledoc """
  The Setup of a Coding agent step (`MishkaAutomation.Coding.Step.Session`): the machine or the agent, the task, the
  values it works with, the skills its agent follows, whether it is told the approved lessons, the fields of its answer, the fix rounds and the hours it waits; and for work on
  code the connection, the repositories it reaches (`MishkaAutomation.Coding.RepositoryPicker`) and the
  checks. Saved as it is typed (`MishkaAutomation.Builder.Typed`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  @behaviour MishkaAutomation.Builder.SetupForm

  import MishkaAutomation.Coding.WorkRows, only: [answer_rows: 0, value_rows: 1]

  alias MishkaAutomation.Builder.{AskSetup, Rows, SetupForm, Typed}
  alias MishkaAutomation.Coding.{Checks, Repositories, RepositoryPicker, RepositoryPickerHandler}
  alias MishkaAutomation.Coding.Step.SessionSetup
  alias MishkaAutomation.Coding.WorkRows
  alias MishkaAutomation.{Plugins, Shapes}
  alias MishkaAutomation.Workflow.RunsOn
  alias MishkaAutomationWeb.Builder.Picks
  alias MishkaAutomationWeb.Coding.TaskChoices, as: Choices
  alias MishkaAutomationWeb.FormState

  @numbers ~w(rounds hours js_most_kb)
  @texts ~w(agent task title connection repository js_folder from outside choices)

  mishka_gervaz do
    form do
      identity do
        name :coding_session_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :machine, :relation do
          resource MishkaAutomation.CodingMachine
          readonly &AskSetup.looking?/1
          display_field &Choices.machine_and_agent/2
          search_field :name
          mode :search
          load_action :pick
          load &Choices.step_machines/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Where it runs") end
            placeholder fn -> dgettext("mishka_gervaz", "Any machine of its project") end

            empty_text fn ->
              dgettext("mishka_gervaz", "No machine that takes work of this project matches")
            end

            description &SessionSetup.where_words/1
          end
        end

        field :agent, :select do
          readonly &AskSetup.looking?/1
          visible &(not Choices.machine?(&1))
          options &SessionSetup.agents/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Agent") end
            placeholder fn -> dgettext("mishka_gervaz", "Any agent") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It runs on a machine paired on the page Coding agents. The step waits until one takes the task."
              )
            end
          end
        end

        field :connection, :select do
          live_errors true
          readonly &AskSetup.looking?/1
          options &Repositories.offered/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Where the code is") end
            placeholder fn -> dgettext("mishka_gervaz", "It works on no code") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The site's connections to a code host, such as GitHub. Add one in Settings, Connections. Without one it hands in words, values and files."
              )
            end
          end
        end

        field :repository, :relation do
          mode :search
          readonly &AskSetup.looking?/1
          visible &SessionSetup.code?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Repository") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the repositories by name") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It works on a branch of its own. Nothing is pushed: the next steps get the branch, the change and what the checks said."
              )
            end

            empty_text fn ->
              dgettext("mishka_gervaz", "None by that name. Write the whole owner/name.")
            end
          end
        end

        field :checks, :multi_select do
          readonly &AskSetup.looking?/1
          options &SessionSetup.checks/1
          visible &SessionSetup.code?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Checks it must pass") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The site's server runner runs them on what the agent hands in. None ticked, and no pack among its Checks: Format, Compile and Tests. Tick a tool such as Credo only when the repository has it."
              )
            end
          end
        end

        field :js_folder, :text do
          live_errors true
          readonly &AskSetup.looking?/1
          visible &SessionSetup.code?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Folder of the JavaScript project") end
            placeholder fn -> dgettext("mishka_gervaz", "The top of the repository") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Where its package.json is, such as assets. For the checks of JS and TypeScript."
              )
            end
          end
        end

        field :js_most_kb, :number do
          live_errors true
          readonly &AskSetup.looking?/1
          visible &SessionSetup.code?/1
          min 1
          max 100_000

          ui do
            label fn -> dgettext("mishka_gervaz", "Most its bundle may weigh, in KB") end
            placeholder fn -> "300" end
          end
        end

        field :task, :textarea do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Task") end
            rows 5
            placeholder fn -> dgettext("mishka_gervaz", "Say what you want back.") end
          end
        end

        field :title, :text do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Name of the task") end
            placeholder fn -> dgettext("mishka_gervaz", "The first line of the task") end
          end
        end

        field :input, :nested do
          live_errors true
          readonly &AskSetup.looking?/1

          movable true

          row_label fn _field, index -> dgettext("mishka_gervaz", "Value {$n}", n: index + 1) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Values it works with") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add a value") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The agent gets each by its name. A value like {$path} stays a list or a table.",
                path: "{{steps.read.output}}"
              )
            end
          end

          value_rows("{{input.rows}}")
        end

        field :skills, Picks do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Skills") end
            extra %{reader: :agent}
          end
        end

        field :lessons, :toggle do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Read approved lessons") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Its agent is told what people said of earlier work, once somebody approved it as a lesson of this step, this workflow, its repository, its project or the site."
              )
            end
          end
        end

        field :fields, :nested do
          live_errors true
          readonly &AskSetup.looking?/1

          movable true

          row_label fn _field, index -> dgettext("mishka_gervaz", "Field {$n}", n: index + 1) end

          ui do
            label fn -> dgettext("mishka_gervaz", "The fields of its answer") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add a field") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "An answer that does not fit goes back to the agent. None: only its words and files."
              )
            end
          end

          answer_rows()
        end

        field :rounds, :number do
          live_errors true
          readonly &AskSetup.looking?/1
          min 0
          max 5

          ui do
            label fn -> dgettext("mishka_gervaz", "Fix rounds") end
            placeholder fn -> dgettext("mishka_gervaz", "As the site says") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "How often it may try again after an answer that does not fit."
              )
            end
          end
        end

        field :hours, :number do
          live_errors true
          readonly &AskSetup.looking?/1
          min 1
          max 72

          ui do
            label fn -> dgettext("mishka_gervaz", "Waits for a machine, in hours") end
            placeholder fn -> dgettext("mishka_gervaz", "As the site says") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Then it takes the path \"late\", or the run stops and says so when nothing follows it."
              )
            end
          end
        end

        field :from, :text do
          readonly &AskSetup.looking?/1
          visible &SessionSetup.code?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Starts from the branch") end
            placeholder fn -> "{{steps.news.output.branch}}" end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Such as the branch of a pull request. Empty, the repository's first branch."
              )
            end
          end
        end

        field :outside, :text do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Its words come from outside") end
            placeholder fn -> "{{steps.issue.output.outside}}" end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A yes or no of a step before. On a yes the task waits for a machine with a strict sandbox."
              )
            end
          end
        end

        field :choices, :text do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "What the start chose") end
            placeholder fn -> "{{input.how}}" end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Lets \"New task\" on the page Coding agents pick the agent, the machine, the rounds and the budget."
              )
            end
          end
        end

        field :trusted, :toggle do
          readonly &AskSetup.looking?/1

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
      end

      hooks do
        on_validate &SessionSetup.changed/2
      end

      data_loader do
        relation RepositoryPicker
      end

      events do
        relation RepositoryPickerHandler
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
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :machine, :string, public?: true
    attribute :agent, :string, public?: true
    attribute :connection, :string, public?: true
    attribute :repository, :string, public?: true
    attribute :checks, {:array, :string}, public?: true, default: []
    attribute :js_folder, :string, public?: true, constraints: [max_length: 200]
    attribute :js_most_kb, :integer, public?: true, constraints: [min: 1, max: 100_000]
    attribute :task, :string, public?: true, constraints: [max_length: 50_000]
    attribute :title, :string, public?: true, constraints: [max_length: 500]
    attribute :from, :string, public?: true, constraints: [max_length: 300]
    attribute :outside, :string, public?: true, constraints: [max_length: 300]
    attribute :choices, :string, public?: true, constraints: [max_length: 300]
    attribute :input, {:array, :map}, public?: true, default: []
    attribute :fields, {:array, :map}, public?: true, default: []
    attribute :skills, :map, public?: true
    attribute :lessons, :boolean, public?: true, default: true
    attribute :rounds, :integer, public?: true, constraints: [min: 0, max: 5]
    attribute :hours, :integer, public?: true, constraints: [min: 1, max: 72]
    attribute :trusted, :boolean, public?: true, default: false
  end

  @doc "The coding agents a step may name, with the saved one when its plugin is gone."
  @spec agents(map()) :: [{String.t(), String.t()}]
  def agents(state) do
    offered = for info <- Plugins.infos(:coding_agents), do: {info.label, info.key}

    case get_in(state, [Access.key(:defaults, %{}), Access.key(:agent)]) do
      key when is_binary(key) and key != "" ->
        gone = dgettext("mishka_gervaz", "{$name} (no longer installed)", name: key)
        Enum.uniq_by(offered ++ [{gone, key}], &elem(&1, 1))

      _any ->
        offered
    end
  end

  @doc ~s|What stands under "Where it runs": what the picker offers, and the machine an empty one takes from its group.|
  @spec where_words(map()) :: String.t()
  def where_words(state) do
    case {Choices.machine?(state), RunsOn.machine_of(state.defaults[:group_runs_on])} do
      {false, "" <> group} ->
        dgettext(
          "mishka_gervaz",
          "Left empty, with no agent picked, it runs on the one machine its group \"{$group}\" names under Runs on.",
          group: group
        )

      _own_or_none ->
        dgettext(
          "mishka_gervaz",
          "Only a machine whose page lets this workflow's project send it work is offered. No other one takes the step then."
        )
    end
  end

  @doc "Whether the form shows what belongs to a repository: once a connection is picked."
  @spec code?(map()) :: boolean()
  def code?(state), do: FormState.value(state, :connection, nil) not in [nil, ""]

  @doc "The checks of the site, with the saved ones whose plugin is gone."
  @spec checks(map()) :: [{String.t(), String.t()}]
  def checks(state) do
    kept = state |> get_in([Access.key(:defaults, %{}), Access.key(:checks)]) |> List.wrap()
    gone = &dgettext("mishka_gervaz", "{$name} (no longer installed)", name: &1)

    Enum.uniq_by(Checks.offered() ++ for(key <- kept, do: {gone.(key), key}), &elem(&1, 1))
  end

  @impl SetupForm
  def picks, do: [:repository, :machine]

  @impl SetupForm
  def values(settings) do
    settings = Shapes.to_data(settings)

    %{
      machine: settings["machine"],
      agent: settings["agent"],
      connection: settings["connection"],
      repository: settings["repository"],
      checks: List.wrap(settings["checks"]),
      js_folder: settings["js_folder"],
      js_most_kb: settings["js_most_kb"],
      task: settings["task"],
      title: settings["title"],
      from: settings["from"],
      outside: settings["outside"],
      choices: settings["choices"],
      input: List.wrap(settings["input"]),
      fields: settings["fields"] |> List.wrap() |> Enum.map(&WorkRows.kinded/1),
      skills: %{"skills" => List.wrap(settings["skills"])},
      lessons: settings["lessons"] != false,
      rounds: settings["rounds"],
      hours: settings["hours"],
      trusted: settings["trusted"] == true
    }
  end

  @doc "The form's `on_validate`: a field just added starts as a needed text, then what is typed is saved."
  @spec changed(map(), map()) :: map()
  def changed(params, state), do: params |> WorkRows.started() |> Typed.changed(state)

  @impl SetupForm
  @doc "One op a setting the browser sent, so what it did not send stays."
  def ops(step_id, values, _defaults) do
    for {key, value} <- values |> placed() |> Enum.sort(),
        {:ok, kept} <- [setting(key, value)],
        do: SetupForm.put(step_id, key, kept)
  end

  # The repository, its branch and its checks are asked for only with a connection, so they leave with it.
  defp placed(%{"connection" => none} = values) when none in [nil, ""],
    do:
      Map.merge(values, %{
        "repository" => nil,
        "from" => nil,
        "checks" => [],
        "js_folder" => nil,
        "js_most_kb" => nil
      })

  defp placed(values), do: values

  defp setting(key, value) when key in @texts, do: {:ok, text(value)}
  defp setting("machine", picked), do: {:ok, Choices.picked(picked)}

  defp setting("checks", keys), do: {:ok, keys |> List.wrap() |> Enum.reject(&(&1 in [nil, ""]))}

  defp setting("skills", %{"skills" => names}) when is_list(names),
    do: {:ok, names |> Enum.filter(&is_binary/1) |> Enum.uniq()}

  defp setting(switch, value) when switch in ["trusted", "lessons"],
    do: {:ok, value in [true, "true", "on"]}

  defp setting("input", rows), do: {:ok, Rows.kept(rows, &WorkRows.value/1)}
  defp setting("fields", rows), do: {:ok, Rows.kept(rows, &Rows.field/1)}

  # What is not a number yet is left as it was saved; the field says so.
  defp setting(key, value) when key in @numbers, do: SetupForm.number(value)

  defp setting(_shown_only, _value), do: :error

  defp text(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      _written -> value
    end
  end

  defp text(_none), do: nil

  @impl SetupForm
  def value_keys, do: ["task", "title"]
end
