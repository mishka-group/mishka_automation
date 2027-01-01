# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.TaskForm do
  @moduledoc """
  "New task" (#40, board form `newTask`): which workflow runs it, what the work is, who does it and its
  rules, saved as the person on the page (`MishkaAutomation.Coding.Tasks.TaskForm.Save`).

    * With a workflow, one made from the template "Issue to pull request"
      (`MishkaAutomation.Coding.Template.IssueToPr`), a run of it starts: the answer's `run`. The
      project, the repository, the connection, the level and the checks are the workflow's own, so the
      form does not ask for them.
    * With none, one task is made and nothing follows it: the answer's `task`. The site reads its issue, or
      the issue or pull request its link leads to, with the comments, as a run of the workflow does
      (`MishkaAutomation.Coding.Repositories.work/2`), and it is work from outside when a stranger wrote some
      of it. An issue that cannot be read makes no task, and the form says why. On a site with no connection
      to the code host, and behind any other link, the agent reads, so the task says which one it is.
    * With no repository (`from: :plain`) it is always one task: what is wanted, the values its agent works
      with and the fields of the answer, which the site checks when the agent hands it in; files come back
      with it.
    * One task may have skills of the Library (`MishkaAutomationWeb.Builder.Picks`), for a person who may read
      them. The step of a workflow names its own, so with one picked the form says so and asks for none.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomation.Coding.WorkRows, only: [answer_rows: 0, value_rows: 1]

  alias MishkaAutomation.Coding.{RepositoryPicker, RepositoryPickerHandler}
  alias MishkaAutomation.Coding.Tasks.TaskForm.{Save, Shaped}
  alias MishkaAutomation.Coding.WorkRows
  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomationWeb.Builder.Picks
  alias MishkaAutomationWeb.Coding.TaskChoices, as: Choices
  alias MishkaAutomationWeb.Pickers

  mishka_gervaz do
    form do
      identity do
        name :coding_task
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
            :workflow_id,
            :project_id,
            :from,
            :connection_id,
            :repository,
            :issue,
            :link,
            :outside,
            :title,
            :body,
            :wanted,
            :input,
            :fields
          ]

          ui do
            columns 2
          end
        end

        group :worker do
          fields [:agent, :machine_id]

          ui do
            columns 2
          end
        end

        group :rules do
          fields [:skills, :level, :checks, :rounds, :budget]

          ui do
            columns 2
          end
        end
      end

      layout do
        mode :tabs
        navigation :free

        step :work do
          groups [:work]

          ui do
            label fn -> dgettext("mishka_gervaz", "The work") end
          end
        end

        step :worker do
          groups [:worker]

          ui do
            label fn -> dgettext("mishka_gervaz", "Who does it") end
          end
        end

        step :rules do
          groups [:rules]

          ui do
            label fn -> dgettext("mishka_gervaz", "Rules") end
          end
        end

        notice :unconnected do
          position {:before_group, :work}
          type :warning
          show_when &Choices.unconnected?/1
          render &MishkaAutomationWeb.Coding.Parts.unconnected/2
        end

        notice :open do
          position {:after_group, :worker}
          type :info
          show_when &Choices.open?/1

          content fn ->
            dgettext(
              "mishka_gervaz",
              "It shows under \"Ready to pull now\". Any agent that is connected through the hub may claim it, and a machine with a runner takes it by itself."
            )
          end
        end

        notice :skills do
          position {:before_group, :rules}
          type :info
          show_when &(not Choices.alone?(&1))

          content fn ->
            dgettext(
              "mishka_gervaz",
              "Its skills are the workflow's own: its step Coding agent names them."
            )
          end
        end

        notice :checks do
          position {:after_group, :rules}
          type :info
          show_when &Choices.repository?/1

          content fn ->
            dgettext(
              "mishka_gervaz",
              "The agent cannot pass its own work. Only the checks of this site can, and they run on its server runner."
            )
          end
        end
      end

      fields do
        field :site_id, :relation do
          resource MishkaCmsCore.Runtime.Site
          display_field :name
          search_field :name
          mode :search
          restricted true
          required true

          ui do
            span 2
            label &SiteField.label/0
          end
        end

        field :workflow_id, :relation do
          resource MishkaAutomation.Workflow
          display_field &Pickers.workflow_label/2
          search_field :name
          mode :search
          load_action :pick
          load &Choices.workflows/2
          visible &Choices.repository?/1
          depends_on :site_id
          include_nil fn -> dgettext("mishka_gervaz", "None, only the task") end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Which workflow does the work") end
            placeholder fn -> dgettext("mishka_gervaz", "None, only the task") end

            empty_text fn ->
              dgettext(
                "mishka_gervaz",
                "None is live. Make one from the template \"Issue to pull request\"."
              )
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It knows the repository, looks for open work first and ends in a pull request. Without one the checks run and nothing follows."
              )
            end
          end
        end

        field :project_id, :relation do
          visible &Choices.alone?/1
          resource MishkaAutomation.Project
          display_field &Choices.project_label/2
          search_field :name
          mode :search
          load_action :pick
          load &Choices.own_projects/2
          depends_on :site_id

          ui do
            label fn -> dgettext("mishka_gervaz", "Project") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the projects by name") end

            empty_text fn ->
              dgettext("mishka_gervaz", "No project you may start work in matches")
            end

            description &Choices.project_text/1
          end
        end

        field :connection_id, :relation do
          resource MishkaAutomation.Connection
          display_field :name
          search_field :name
          mode :search
          load_action :pick
          load &Choices.connections/2
          depends_on :project_id
          visible &Choices.placed?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Connection") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a connection") end

            empty_text fn ->
              dgettext("mishka_gervaz", "No connection for this project matches")
            end

            description &Choices.connection_text/1
          end
        end

        field :repository, :relation do
          mode :search
          visible &Choices.placed?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Repository") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the repositories by name") end

            empty_text fn ->
              dgettext("mishka_gervaz", "None by that name. Write the whole owner/name.")
            end

            description &Choices.repository_text/1
          end
        end

        field :from, :choice_cards do
          default "issue"
          options &Choices.sources/0
          marks_dirty false

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What is the work") end
          end
        end

        field :issue, :text do
          max_length 12
          visible &Choices.issue?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Issue") end
            placeholder "219"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Its number in the repository. The issue and its comments are read for the agent. A site with no connection to the repository leaves that to the agent."
              )
            end
          end
        end

        field :link, :text do
          max_length 500
          visible &Choices.link?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Link") end
            placeholder "https://github.com/owner/name/pull/231"

            description fn ->
              dgettext("mishka_gervaz", "A pull request, a failing CI run or an advisory.")
            end
          end
        end

        field :outside, :toggle do
          default true
          visible &Choices.link?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "It holds code from outside the team") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Then only a machine with a gVisor or microVM sandbox may take it."
              )
            end
          end
        end

        field :title, :text do
          max_length 90
          visible &(Choices.text?(&1) or Choices.plain?(&1))

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Title") end

            placeholder fn ->
              dgettext("mishka_gervaz", "The RSS feed has no language tag")
            end
          end
        end

        field :body, :textarea do
          max_length 20_000
          visible &Choices.text?/1

          ui do
            span 2
            rows 4
            label fn -> dgettext("mishka_gervaz", "What is wrong, and how to see it") end

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "Open /blog/feed. No item has a language. Feed readers need it."
              )
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The agent must be able to reproduce it. Say where to look."
              )
            end
          end
        end

        field :wanted, :textarea do
          max_length 20_000
          visible &Choices.plain?/1

          ui do
            span 2
            rows 4
            label fn -> dgettext("mishka_gervaz", "What you want back") end

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "Sort the price list by country and write one sentence about each change."
              )
            end

            description fn ->
              dgettext("mishka_gervaz", "Its agent hands in words, values and files.")
            end
          end
        end

        field :input, :nested do
          visible &Choices.plain?/1
          row_label fn _field, index -> dgettext("mishka_gervaz", "Value {$n}", n: index + 1) end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Values it works with") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add a value") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end

            description fn ->
              dgettext("mishka_gervaz", "The agent gets each by its name.")
            end
          end

          value_rows("tea;4.20")
        end

        field :fields, :nested do
          visible &Choices.plain?/1
          row_label fn _field, index -> dgettext("mishka_gervaz", "Field {$n}", n: index + 1) end

          ui do
            span 2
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

        field :agent, :choice_cards do
          default Choices.anyone()
          options &Choices.agents/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Which agent") end
          end
        end

        field :machine_id, :relation do
          resource MishkaAutomation.CodingMachine
          display_field :name
          search_field :name
          mode :search
          load_action :pick
          load &Choices.machines/2
          visible &Choices.named?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Where it runs") end
            placeholder fn -> dgettext("mishka_gervaz", "Any machine with this agent") end
            empty_text fn -> dgettext("mishka_gervaz", "No machine with this agent is paired") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A machine of a person works only while their agent is open."
              )
            end
          end
        end

        field :skills, Picks do
          visible &Choices.skills?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Skills") end
            extra %{reader: :agent}
          end
        end

        field :level, :choice_cards do
          default "1"
          options &Choices.levels/0
          visible &Choices.placed?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "How much may it do alone?") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Opening a pull request is an outside action. Below level 4 a person says yes first."
              )
            end
          end
        end

        field :checks, :multi_select do
          options &Choices.checks/0
          visible &Choices.placed?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Checks the server runs") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "At least one. Format, compile and tests are ticked. Tick the others when the repository has the tools for them. JavaScript needs Node in the runner's image."
              )
            end
          end
        end

        field :rounds, :number do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Fix rounds after a failed check") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Between 0 and 5. After the last one it stops and a person takes over."
              )
            end
          end
        end

        field :budget, :number do
          required true
          default 2

          ui do
            label fn -> dgettext("mishka_gervaz", "At most, for this task (USD)") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It counts what the machine reports. A person's own login reports an estimate."
              )
            end
          end
        end
      end

      hooks do
        on_validate fn params, state ->
          params
          |> Pickers.site_picked(state)
          |> WorkRows.started()
          |> Choices.agent_picked(state)
        end
      end

      data_loader do
        relation RepositoryPicker
      end

      events do
        relation RepositoryPickerHandler
      end

      presentation do
        debounce 300
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [
        :site_id,
        :workflow_id,
        :project_id,
        :repository,
        :connection_id,
        :from,
        :issue,
        :link,
        :outside,
        :title,
        :body,
        :wanted,
        :input,
        :fields,
        :agent,
        :machine_id,
        :skills,
        :level,
        :checks,
        :rounds,
        :budget
      ]

      # The workflows work on a repository, so the form shows none beside work without one.
      change set_attribute(:workflow_id, nil), where: [attribute_equals(:from, :plain)]

      validate present(:project_id), where: [absent(:workflow_id)]

      validate present(:repository),
        where: [absent(:workflow_id), attribute_does_not_equal(:from, :plain)],
        message: gettext_noop("Pick the repository.")

      validate match(:repository, ~r/\A[\w.-]+(\/[\w.-]+)*\z/),
        where: [absent(:workflow_id), present(:repository)],
        message: gettext_noop("A repository, like owner/name.")

      validate present(:issue),
        where: [attribute_equals(:from, :issue)],
        message: gettext_noop("Write the number of the issue, like 219.")

      validate match(:issue, ~r/\A#?[1-9]\d{0,8}\z/),
        where: [attribute_equals(:from, :issue), present(:issue)],
        message: gettext_noop("An issue number, like 219.")

      validate present(:link),
        where: [attribute_equals(:from, :link)],
        message: gettext_noop("Paste the link to the work.")

      validate match(:link, ~r/\Ahttps:\/\/\S+\z/),
        where: [attribute_equals(:from, :link), present(:link)],
        message: gettext_noop("A link starts with https:// and has no spaces.")

      validate present(:title),
        where: [attribute_in(:from, [:text, :plain])],
        message: gettext_noop("Give the work a title.")

      validate present(:body),
        where: [attribute_equals(:from, :text)],
        message: gettext_noop("Say what is wrong, and how to see it.")

      validate present(:wanted),
        where: [attribute_equals(:from, :plain)],
        message: gettext_noop("Say what you want back.")

      validate Shaped, where: [attribute_equals(:from, :plain)]

      validate attribute_does_not_equal(:checks, []),
        where: [absent(:workflow_id), attribute_does_not_equal(:from, :plain)],
        message: gettext_noop("A task needs at least one check on the server.")

      manual Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true
    attribute :workflow_id, :uuid, public?: true
    attribute :project_id, :uuid, public?: true
    attribute :repository, :string, public?: true, constraints: [max_length: 200]

    attribute :connection_id, :uuid, public?: true

    attribute :from, :atom,
      default: :issue,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:issue, :link, :text, :plain]]

    attribute :issue, :string, public?: true
    attribute :link, :string, public?: true, constraints: [max_length: 500]
    attribute :outside, :boolean, default: true, allow_nil?: false, public?: true
    attribute :title, :string, public?: true, constraints: [max_length: 90]
    attribute :body, :string, public?: true, constraints: [max_length: 20_000]
    attribute :wanted, :string, public?: true, constraints: [max_length: 20_000]
    attribute :input, {:array, :map}, default: [], public?: true
    attribute :fields, {:array, :map}, default: [], public?: true
    attribute :agent, :string, default: "any", allow_nil?: false, public?: true
    attribute :machine_id, :uuid, public?: true
    attribute :skills, :map, public?: true

    attribute :level, :integer,
      default: 1,
      allow_nil?: false,
      public?: true,
      constraints: [min: 1, max: 2]

    attribute :checks, {:array, :string},
      default: [],
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 20, items: [max_length: 80]]

    attribute :rounds, :integer,
      default: 2,
      allow_nil?: false,
      public?: true,
      constraints: [min: 0, max: 5]

    attribute :budget, :decimal,
      default: 2,
      allow_nil?: false,
      public?: true,
      constraints: [min: Decimal.new("0.1"), max: 50]

    attribute :task, :struct, constraints: [instance_of: MishkaAutomation.CodingTask]
    attribute :run, :struct, constraints: [instance_of: MishkaAutomation.Run]
  end
end

defmodule MishkaAutomation.Coding.Tasks.TaskForm.Shaped do
  @moduledoc "The rows of a task without a repository have names its agent can use, each once."

  use Ash.Resource.Validation

  alias Ash.Changeset
  alias MishkaAutomation.Builder.Rows
  alias MishkaAutomation.Coding.WorkRows

  @impl true
  def validate(changeset, _opts, _context) do
    Enum.find_value([input: &WorkRows.value/1, fields: &Rows.field/1], :ok, fn {field, kept} ->
      sentence =
        changeset |> Changeset.get_attribute(field) |> Rows.kept(kept) |> WorkRows.refused()

      sentence && {:error, field: field, message: sentence}
    end)
  end
end

defmodule MishkaAutomation.Coding.Tasks.TaskForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Coding.Tasks.TaskForm` as the person on the page (`MishkaAutomation.Scope`):
  through their twin of `MishkaAutomation.CodingTask :add`, or, with a workflow, of
  `MishkaAutomation.Run :start`.

  A run gets the issue by its number or its address, or the title and the words, and what the form chose for
  its Coding agent step as `how` (`MishkaAutomation.Coding.Step.Choices`). A link that is no issue and no pull
  request goes as words, since the workflow reads only those two.
  """

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Builder.Rows
  alias MishkaAutomation.Coding.{Repositories, Tasks, WorkRows}
  alias MishkaAutomation.Coding.Step.Job
  alias MishkaAutomation.{CodingMachine, CodingTask, Run, Scope, Workflow}
  alias MishkaAutomationWeb.Coding.TaskChoices
  alias MishkaAutomationWeb.Pickers

  @kept [:project_id, :repository, :connection_id, :level, :rounds, :budget]
  # A link to an issue or a pull request.
  @asks ~r{/(?:issues|pull)/[1-9][0-9]*(?:[/?#].*)?\z}

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    {:ok, form} = Ash.Changeset.apply_attributes(changeset)
    if form.workflow_id, do: start(form, actor), else: add(form, actor)
  end

  defp start(form, actor) do
    site_id = actor.site_id || form.site_id

    with {:ok, workflow} <- factory(form.workflow_id, site_id, actor),
         :ok <- machine(form, workflow),
         params = %{workflow_id: workflow.id, input: Map.put(asked(form), "how", how(form))},
         {:ok, run} <- Scope.create(Run, :start, params, actor, site_id),
         do: {:ok, %{form | run: run}}
  end

  # Only what the list offers, whatever the browser sent.
  defp factory(id, site_id, actor) do
    Workflow
    |> TaskChoices.factory(site_id)
    |> Ash.Query.filter(id == ^id)
    |> Ash.read_one(tenant: site_id, actor: actor)
    |> case do
      {:ok, %Workflow{} = workflow} ->
        {:ok, workflow}

      _none ->
        refused(:workflow_id, gettext("This workflow is not live any more. Pick another."))
    end
  end

  # Said on the form, before a run starts that could only fail.
  defp machine(form, workflow) do
    with %{machine_id: id, agent: agent} when is_binary(id) <- worker(form),
         machine =
           Ash.get!(CodingMachine, id,
             tenant: workflow.site_id,
             authorize?: false,
             not_found_error?: false
           ),
         wanted = %{agent: agent, project_id: workflow.project_id, outside: false},
         {:error, why} <- Tasks.fits(machine, wanted) do
      refused(:machine_id, why)
    else
      _none_or_fits -> :ok
    end
  end

  defp refused(field, why),
    do: {:error, Ash.Error.Changes.InvalidAttribute.exception(field: field, message: why)}

  defp asked(%{from: :issue, issue: issue}), do: %{"issue" => issue}

  defp asked(%{from: :link, link: link}) do
    case Regex.match?(@asks, link) do
      true -> %{"issue" => link}
      false -> %{"title" => gettext("Work from {$link}", link: link), "text" => link}
    end
  end

  defp asked(%{from: :text, title: title, body: body}), do: %{"title" => title, "text" => body}

  defp how(form) do
    form
    |> worker()
    |> Map.merge(%{rounds: form.rounds, budget: Decimal.to_string(form.budget, :normal)})
    |> Map.new(fn {name, value} -> {Atom.to_string(name), value} end)
  end

  defp add(form, actor) do
    site_id = actor.site_id || form.site_id

    params =
      form
      |> Map.take(@kept)
      |> Map.put(:checks, TaskChoices.only(form.checks))
      |> Map.put(:skill_names, names(form.skills))
      |> Map.merge(worker(form))
      |> Map.merge(work(form))

    with :ok <- runs_there(form.project_id, actor, site_id),
         {:ok, params} <- read(params, form, actor, site_id),
         {:ok, task} <- Scope.create(CodingTask, :add, params, actor, site_id) do
      {:ok, %{form | task: task}}
    else
      {:error, error} -> {:error, on_skills(error)}
    end
  end

  defp names(%{"skills" => names}) when is_list(names), do: Enum.filter(names, &is_binary/1)
  defp names(_none), do: []

  # What the task says of its skills stands under the field that picked them.
  defp on_skills(%{errors: errors} = refusal) do
    %{refusal | errors: Enum.map(errors, &on_skills/1)}
  end

  defp on_skills(%{field: :skill_names} = error), do: %{error | field: :skills}
  defp on_skills(error), do: error

  # As `CodingTask :add` asks, said on the field.
  defp runs_there(project_id, actor, site_id) do
    if is_nil(project_id) or Pickers.runs_in?(actor, site_id, project_id),
      do: :ok,
      else:
        refused(
          :project_id,
          gettext(
            "You may not start work in this project. Pick another, or ask for a role in it."
          )
        )
  end

  # The task with the words of its issue, read with the site's connection only for a person who may make
  # this task. A link may lead anywhere, so one the site cannot read stays the agent's to read.
  defp read(params, form, actor, site_id) do
    with reference when is_binary(reference) <- reference(form),
         :ok <- Scope.allowed(CodingTask, :add, params, actor, site_id),
         {:ok, words} <- form |> placed(site_id) |> Repositories.work(reference) do
      {:ok, Map.merge(params, said(words, form))}
    else
      {:error, why} when is_binary(why) and form.from == :issue -> refused(:issue, why)
      {:error, %{__exception__: true} = refusal} -> {:error, refusal}
      _none_or_unread -> {:ok, params}
    end
  end

  defp reference(%{from: :issue, issue: issue}), do: issue
  defp reference(%{from: :link, link: link}), do: if(Regex.match?(@asks, link), do: link)
  defp reference(_words), do: nil

  defp placed(form, site_id),
    do: form |> Map.take([:project_id, :connection_id, :repository]) |> Map.put(:site_id, site_id)

  defp said(words, form) do
    %{
      title: String.slice(words.title, 0, 200),
      body: body(words),
      outside: words.outside? or (form.from == :link and form.outside)
    }
  end

  defp body(%{comments: ""} = words), do: words.body
  defp body(words), do: words.body <> "\n\n" <> gettext("Comments:") <> "\n\n" <> words.comments

  # The machine of an agent that is not picked any more is none.
  defp worker(%{agent: agent, machine_id: machine_id}) do
    case agent == TaskChoices.anyone() do
      true -> %{}
      false -> %{agent: agent, machine_id: machine_id}
    end
  end

  defp work(%{from: :issue, issue: issue, repository: repository}) do
    number = String.trim_leading(issue, "#")

    %{
      number: String.to_integer(number),
      source: gettext("issue {$number}", number: number),
      title: gettext("Issue {$number} of {$repository}", number: number, repository: repository)
    }
  end

  defp work(%{from: :link, link: link, outside: outside?}),
    do: %{
      source: String.slice(link, 0, 200),
      title: String.slice(gettext("Work from {$link}", link: link), 0, 200),
      body: link,
      outside: outside?
    }

  # What only work on a repository has is taken back, whatever was picked before.
  defp work(%{from: :plain} = form),
    do: %{
      source: gettext("written by hand"),
      title: form.title,
      body: form.wanted,
      input: form.input |> Rows.kept(&WorkRows.value/1) |> Map.new(&{&1["name"], &1["value"]}),
      output_shape: form.fields |> Rows.kept(&Rows.field/1) |> Enum.map(&shaped/1) |> Job.shape(),
      repository: nil,
      connection_id: nil,
      level: 1,
      checks: []
    }

  defp work(%{from: :text, title: title, body: body}),
    do: %{source: gettext("written by hand"), title: title, body: body}

  defp shaped(row),
    do: %{name: row["name"], kind: row["kind"], needed: row["needed"], help: row["help"]}
end
