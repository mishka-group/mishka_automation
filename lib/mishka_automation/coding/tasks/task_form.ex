# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.TaskForm do
  @moduledoc """
  "New task" (#40, board form `newTask`): what the work is, who does it and its rules, saved through
  `MishkaAutomation.CodingTask`'s `:add`, or `:master_add` for a master, as the person on the page. The
  answer's `task` is the task that was made.

  The work is an issue, a link or words. The site reads neither the issue nor the link yet: its
  agent does, so the task says which one it is.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Tasks.TaskForm.Save
  alias MishkaAutomation.Helpers.SiteField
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
            :project_id,
            :repository,
            :connection_id,
            :from,
            :issue,
            :link,
            :outside,
            :title,
            :body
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
          fields [:level, :checks, :rounds, :budget]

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

        notice :factory do
          position {:after_group, :work}
          type :info

          content fn ->
            dgettext(
              "mishka_gervaz",
              "Its agent does the whole task for now. The factory workflows, such as \"Issue to pull request\", are not built yet."
            )
          end
        end

        notice :open do
          position {:after_group, :worker}
          type :info
          show_when &Choices.open?/1

          content fn ->
            dgettext(
              "mishka_gervaz",
              "It shows under \"Ready to pull now\". Any agent that is connected through the hub may claim it."
            )
          end
        end

        notice :checks do
          position {:after_group, :rules}
          type :info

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

        field :project_id, :relation do
          required true
          resource MishkaAutomation.Project
          display_field :name
          search_field :name
          mode :search
          load_action :pick
          load &Pickers.site_projects/2
          depends_on :site_id

          ui do
            label fn -> dgettext("mishka_gervaz", "Project") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the projects by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No project of this site matches") end

            description fn ->
              dgettext("mishka_gervaz", "Only machines this project may send work to take it.")
            end
          end
        end

        field :repository, :text do
          required true
          max_length 200

          ui do
            label fn -> dgettext("mishka_gervaz", "Repository") end
            placeholder "owner/name"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "As its host names it. The agent must be able to reach it."
              )
            end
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

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Connection") end
            placeholder fn -> dgettext("mishka_gervaz", "The only one of this site") end

            empty_text fn ->
              dgettext("mishka_gervaz", "No connection for this project matches")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Pick one when this site has more than one connection to the place its code is kept."
              )
            end
          end
        end

        field :from, :choice_cards do
          default "issue"
          options &Choices.sources/0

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
                "Its number in the repository. The agent reads the issue and its comments."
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
          visible &Choices.text?/1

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
          depends_on :agent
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

        field :level, :choice_cards do
          default "1"
          options &Choices.levels/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "How much may it do alone?") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Opening a pull request is an outside action. At level 1 and 2 a person says yes first."
              )
            end
          end
        end

        field :checks, :multi_select do
          options &Choices.checks/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Checks the server runs") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "At least one. All of them are ticked unless you take one away."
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

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [
        :site_id,
        :project_id,
        :repository,
        :from,
        :issue,
        :link,
        :outside,
        :title,
        :body,
        :agent,
        :machine_id,
        :level,
        :checks,
        :rounds,
        :budget
      ]

      validate present(:project_id)

      validate match(:repository, ~r/\A[\w.-]+(\/[\w.-]+)*\z/),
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
        where: [attribute_equals(:from, :text)],
        message: gettext_noop("Give the work a title.")

      validate present(:body),
        where: [attribute_equals(:from, :text)],
        message: gettext_noop("Say what is wrong, and how to see it.")

      validate attribute_does_not_equal(:checks, []),
        message: gettext_noop("A task needs at least one check on the server.")

      manual Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true
    attribute :project_id, :uuid, public?: true

    attribute :repository, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 200]

    attribute :connection_id, :uuid, public?: true

    attribute :from, :atom,
      default: :issue,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:issue, :link, :text]]

    attribute :issue, :string, public?: true
    attribute :link, :string, public?: true, constraints: [max_length: 500]
    attribute :outside, :boolean, default: true, allow_nil?: false, public?: true
    attribute :title, :string, public?: true, constraints: [max_length: 90]
    attribute :body, :string, public?: true, constraints: [max_length: 20_000]
    attribute :agent, :string, default: "any", allow_nil?: false, public?: true
    attribute :machine_id, :uuid, public?: true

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
  end
end

defmodule MishkaAutomation.Coding.Tasks.TaskForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Coding.Tasks.TaskForm` as the person on the page, through their twin of
  `MishkaAutomation.CodingTask :add` (`MishkaAutomation.Scope.create/5`).
  """

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{CodingTask, Scope}
  alias MishkaAutomationWeb.Coding.TaskChoices

  @kept [:project_id, :repository, :connection_id, :level, :rounds, :budget]

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    {:ok, form} = Ash.Changeset.apply_attributes(changeset)

    params =
      form
      |> Map.take(@kept)
      |> Map.put(:checks, TaskChoices.only(form.checks))
      |> Map.merge(worker(form))
      |> Map.merge(work(form))

    with {:ok, task} <-
           Scope.create(CodingTask, :add, params, actor, actor.site_id || form.site_id),
         do: {:ok, %{form | task: task}}
  end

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

  defp work(%{from: :text, title: title, body: body}),
    do: %{source: gettext("written by hand"), title: title, body: body}
end
