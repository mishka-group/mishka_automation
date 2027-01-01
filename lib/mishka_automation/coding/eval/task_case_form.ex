# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Eval.TaskCaseForm do
  @moduledoc """
  "Add a case" and "Edit the case" of the suite "Coding agents" (`MishkaAutomation.Coding.Eval.Subject`, #24):
  the task as "New task" asks for it, the checks that must pass, what the agent may change, and what one try may
  take in fix rounds, minutes and dollars.

  Where the work starts is saved as a commit, read once from the code host, so a run months later solves the
  same task. The checks of the case are `MishkaAutomation.Coding.Eval.Solved` and, when paths are named,
  `MishkaAutomation.Coding.Eval.OnlyIn`; any other check it has is kept.

  It is saved through `MishkaAutomation.EvalCase :add` or `:edit` (`:master_add`, `:master_edit` for a master),
  as the person on the page; the answer is the case, its `kept`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Coding.Eval.OnlyIn
  alias MishkaAutomation.Coding.{RepositoryPicker, RepositoryPickerHandler}
  alias MishkaAutomation.Meanwhile
  alias MishkaAutomationWeb.Coding.TaskChoices, as: Choices
  alias MishkaAutomationWeb.Pickers

  mishka_gervaz do
    form do
      identity do
        name :coding_eval_case
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :case do
          fields [
            :opened,
            :name,
            :title,
            :body,
            :project_id,
            :connection_id,
            :repository,
            :base,
            :checks,
            :may_change,
            :rounds,
            :minutes,
            :dollars,
            :held
          ]

          ui do
            columns 2
          end
        end
      end

      layout do
        notice :unconnected do
          position {:before_group, :case}
          type :warning
          show_when &Choices.unconnected?/1
          render &MishkaAutomationWeb.Coding.Parts.unconnected/2
        end
      end

      fields do
        field :opened, :hidden

        field :name, :text do
          required true
          max_length 120

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "The feed has no language tag") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Say what the case is about. It shows in lists and reports."
              )
            end
          end
        end

        field :title, :text do
          required true
          max_length 200

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Title of the task") end
            placeholder fn -> dgettext("mishka_gervaz", "The RSS feed has no language tag") end
          end
        end

        field :body, :textarea do
          required true
          max_length 20_000

          ui do
            span 2
            rows 5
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
                "The agent reads this and the repository, nothing else. Keep the task small, and say what must hold when it is done."
              )
            end
          end
        end

        field :project_id, :relation do
          required true
          resource MishkaAutomation.Project
          display_field &Choices.project_label/2
          search_field :name
          mode :search
          load_action :pick
          load &Choices.projects/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Project") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the projects by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No project of this site matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only a machine that works for this project tries the case."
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
            label fn -> dgettext("mishka_gervaz", "Connection") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a connection") end

            empty_text fn ->
              dgettext("mishka_gervaz", "No connection for this project matches")
            end

            description &Choices.connection_text/1
          end
        end

        field :repository, :relation do
          required true
          mode :search

          ui do
            label fn -> dgettext("mishka_gervaz", "Repository") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the repositories by name") end

            empty_text fn ->
              dgettext("mishka_gervaz", "None by that name. Write the whole owner/name.")
            end

            description &Choices.repository_text/1
          end
        end

        field :base, :text do
          max_length 200

          ui do
            label fn -> dgettext("mishka_gervaz", "It starts from") end
            placeholder fn -> dgettext("mishka_gervaz", "The last commit of its first branch") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A branch, a tag or a commit. It is kept as the commit it is now, so every run solves the same task."
              )
            end
          end
        end

        field :checks, :multi_select do
          required true
          options &Choices.checks/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Checks that must pass") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The server runs them on what the agent hands in. All of them must pass."
              )
            end
          end
        end

        field :may_change, :textarea do
          max_length 5_000

          ui do
            span 2
            rows 3
            label fn -> dgettext("mishka_gervaz", "What it may change") end
            placeholder fn -> dgettext("mishka_gervaz", "lib/shop\ntest") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "One a line: a file, a folder, or a pattern such as lib/**/*.ex. The case fails when the agent changes anything else. Empty: anything. The agent is not told, so say it above when it has to know."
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
                "Between 0 and 5. After the last one the task is not solved."
              )
            end
          end
        end

        field :minutes, :number do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "At most, in minutes") end

            description fn ->
              dgettext("mishka_gervaz", "Between 5 and 240, its checks included.")
            end
          end
        end

        field :dollars, :number do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "At most, for one try (USD)") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The task ends there. The limit of the suite has to hold it."
              )
            end
          end
        end

        field :held, :toggle do
          default false

          ui do
            label fn -> dgettext("mishka_gervaz", "Hold it back") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "It still runs and counts, and is never shown to a lesson."
              )
            end
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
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
        :suite_id,
        :site_id,
        :case_id,
        :opened,
        :name,
        :title,
        :body,
        :project_id,
        :connection_id,
        :repository,
        :base,
        :checks,
        :may_change,
        :rounds,
        :minutes,
        :dollars,
        :held
      ]

      validate match(:repository, ~r/\A[\w.-]+(\/[\w.-]+)*\z/),
        message: gettext_noop("A repository, like owner/name.")

      validate attribute_does_not_equal(:checks, []),
        message: gettext_noop("A task needs at least one check on the server.")

      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What the record was when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :suite_id, :uuid, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true
    attribute :case_id, :uuid, public?: true

    attribute :name, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 120]

    attribute :title, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 200]

    attribute :body, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 20_000]

    attribute :project_id, :uuid, allow_nil?: false, public?: true
    attribute :connection_id, :uuid, public?: true

    attribute :repository, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 200]

    attribute :base, :string, public?: true, constraints: [max_length: 200]

    attribute :checks, {:array, :string},
      default: [],
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 20, items: [max_length: 80]]

    attribute :may_change, :string, public?: true, constraints: [max_length: 5_000]

    attribute :rounds, :integer,
      default: 2,
      allow_nil?: false,
      public?: true,
      constraints: [min: 0, max: 5]

    attribute :minutes, :integer,
      default: 30,
      allow_nil?: false,
      public?: true,
      constraints: [min: 5, max: 240]

    attribute :dollars, :decimal,
      default: 1,
      allow_nil?: false,
      public?: true,
      constraints: [min: Decimal.new("0.1"), max: 50]

    attribute :held, :boolean, public?: true, default: false

    attribute :kept, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.EvalCase]
  end

  @doc "The line under the window's title."
  @spec says() :: String.t()
  def says, do: dgettext("mishka_gervaz", "A small task, and what must hold when it is done.")

  @doc "What the form starts with for the case it edits, or for a new one in the `suite`. One read, three for a new one."
  @spec defaults(MishkaAutomation.EvalCase.t() | nil, %{suite: struct(), actor: map()}) :: map()
  def defaults(nil, %{suite: %{site_id: site_id}, actor: actor}) do
    works = Coding.Machines.Open.projects(site_id)
    project = Pickers.default_project(actor, site_id, works)

    %{
      works: works,
      connected: Choices.connected(site_id),
      project_id: project && project.id,
      checks: Choices.usual_checks(),
      rounds: Coding.settings(site_id).rounds,
      minutes: 30,
      dollars: 1,
      held: false
    }
  end

  def defaults(kase, _context) do
    kept = kept(kase)

    Map.merge(kept, %{
      case_id: kase.id,
      opened: Meanwhile.opened(kept),
      connected: Choices.connected(kase.site_id)
    })
  end

  @doc "What `kase` has for each field the form saves."
  @spec kept(MishkaAutomation.EvalCase.t()) :: map()
  def kept(%{input: input} = kase) do
    %{
      name: kase.name,
      title: input["title"],
      body: input["body"],
      project_id: input["project_id"],
      connection_id: input["connection_id"],
      repository: input["repository"],
      base: input["base"],
      checks: if(input["checks"] in [nil, []], do: Choices.usual_checks(), else: input["checks"]),
      may_change: may_change(kase.expect),
      rounds: input["rounds"],
      minutes: input["minutes"],
      dollars: input["dollars"],
      held: kase.held
    }
  end

  defp may_change(expect) do
    key = OnlyIn.info().key

    with %{"options" => %{"paths" => paths}} <- Enum.find(expect, &(&1["check"] == key)),
         do: Enum.join(paths, "\n")
  end
end

defmodule MishkaAutomation.Coding.Eval.TaskCaseForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Coding.Eval.TaskCaseForm`: a new case through `MishkaAutomation.EvalCase :add`
  (`:master_add` for a master), or the case of `case_id` through `:edit` (`:master_edit`), as the person on the
  page. A commit that is typed whole is not asked for again.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Coding.Eval.{OnlyIn, Solved, TaskCaseForm}
  alias MishkaAutomation.Coding.Repositories
  alias MishkaAutomation.{EvalCase, Meanwhile}
  alias MishkaAutomationWeb.Coding.TaskChoices

  @fields ~w(opened suite_id site_id case_id name title body project_id connection_id repository base checks may_change rounds minutes dollars held)a
  @commit ~r/\A([0-9a-f]{40}|[0-9a-f]{64})\z/

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    values = Map.new(@fields, &{&1, Changeset.get_attribute(changeset, &1)})
    values = %{values | site_id: actor.site_id || values.site_id}
    values = %{values | dollars: Decimal.to_string(values.dollars, :normal)}

    with {:ok, kase} <- kase(values, actor),
         {:ok, mine} <- mine(kase, values),
         {:ok, mine} <- from_commit(mine, values.site_id),
         {:ok, kept} <- save(kase, fields(mine, kase), values, actor) do
      {:ok, struct(changeset.resource, Map.merge(values, %{id: Ash.UUID.generate(), kept: kept}))}
    end
  end

  defp kase(%{case_id: nil}, _actor), do: {:ok, nil}

  defp kase(%{case_id: id, site_id: site_id}, actor),
    do: Ash.get(EvalCase, id, actor: actor, tenant: site_id)

  defp mine(nil, values), do: {:ok, values}
  defp mine(kase, values), do: Meanwhile.mine(values.opened, values, TaskCaseForm.kept(kase))

  defp from_commit(%{base: base} = values, site_id) do
    if is_binary(base) and Regex.match?(@commit, base),
      do: {:ok, values},
      else: read(values, base, site_id)
  end

  defp read(values, base, site_id) do
    with {:ok, host, connection} <-
           values
           |> Map.take([:project_id, :connection_id])
           |> Map.put(:site_id, site_id)
           |> Repositories.host(),
         {:ok, %{sha: sha}} <- host.commit(connection, values.repository, base) do
      {:ok, %{values | base: sha}}
    else
      {:error, why} ->
        field = if base in [nil, ""], do: :repository, else: :base
        {:error, InvalidAttribute.exception(field: field, message: why)}
    end
  end

  defp fields(values, kase) do
    before = kase || %{input: %{}, expect: []}

    input =
      Map.merge(before.input, %{
        "title" => values.title,
        "body" => values.body,
        "project_id" => values.project_id,
        "connection_id" => values.connection_id,
        "repository" => values.repository,
        "base" => values.base,
        "checks" => TaskChoices.only(values.checks),
        "rounds" => values.rounds,
        "minutes" => values.minutes,
        "dollars" => values.dollars
      })

    %{
      name: values.name,
      held: values.held || false,
      input: Map.reject(input, fn {_name, value} -> is_nil(value) end),
      expect: checks(values.may_change) ++ others(before.expect)
    }
  end

  defp checks(may_change) do
    paths =
      (may_change || "")
      |> String.split("\n")
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    [%{"check" => Solved.info().key, "options" => %{}, "must" => true}] ++
      if(paths == [],
        do: [],
        else: [%{"check" => OnlyIn.info().key, "options" => %{"paths" => paths}, "must" => true}]
      )
  end

  defp others(expect),
    do: Enum.reject(expect, &(&1["check"] in [Solved.info().key, OnlyIn.info().key]))

  defp save(nil, fields, values, actor) do
    {action, given, tenant} =
      if actor.site_id,
        do: {:add, fields, actor.site_id},
        else: {:master_add, Map.put(fields, :site_id, values.site_id), nil}

    EvalCase
    |> Changeset.for_create(action, Map.put(given, :suite_id, values.suite_id),
      actor: actor,
      tenant: tenant
    )
    |> Ash.create()
    |> named()
  end

  defp save(kase, fields, _values, actor) do
    kase
    |> Ash.Resource.put_metadata(:tenant, actor.site_id)
    |> Changeset.for_update(if(actor.site_id, do: :edit, else: :master_edit), fields,
      actor: actor,
      tenant: actor.site_id
    )
    |> Ash.update()
    |> named()
  end

  # What the case's own rules refuse, on the field of the form a person can mend it in.
  defp named({:error, %{errors: errors}}), do: {:error, Enum.map(errors, &on_field/1)}
  defp named(answer), do: answer

  defp on_field(%{field: :input} = error), do: %{error | field: :repository}
  defp on_field(%{field: :expect} = error), do: %{error | field: :may_change}
  defp on_field(error), do: error
end
