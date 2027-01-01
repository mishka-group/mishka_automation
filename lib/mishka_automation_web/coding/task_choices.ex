# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.TaskChoices do
  @moduledoc """
  What the form "New task" offers (`MishkaAutomation.Coding.Tasks.TaskForm`, #40): where the work is
  written, who does it and how much it may do alone, and which of its fields show; and what the forms
  of a task's own page do (`MishkaAutomation.Coding.Tasks.JobForm`, #70).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias MishkaAutomation.Coding.{Checks, Tasks}
  alias MishkaAutomation.Coding.Machines.Open
  alias MishkaAutomation.Coding.Template.IssueToPr
  alias MishkaAutomation.{CodingMachine, CodingTask, Connection, Plugins}
  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.Coding.MachineWords
  alias MishkaAutomationWeb.{Design, FormState, Pickers}
  alias MishkaAutomationWeb.Templates.WorkflowParts

  @anyone "any"
  @same "same"

  @doc "The value of \"Whoever takes it\"."
  @spec anyone() :: String.t()
  def anyone, do: @anyone

  @doc "What the work is."
  @spec sources() :: [keyword()]
  def sources,
    do: [
      [value: "issue", label: gettext("An issue"), description: gettext("Its number.")],
      [
        value: "link",
        label: gettext("A link"),
        description: gettext("A pull request, a failing CI run or an advisory.")
      ],
      [
        value: "text",
        label: gettext("I describe it"),
        description: gettext("What is wrong, in your words.")
      ],
      [
        value: "plain",
        label: gettext("No repository"),
        description: gettext("Any other work: words, values and files come back.")
      ]
    ]

  @doc "Every coding agent of this installation, and whoever takes it."
  @spec agents() :: [keyword()]
  def agents do
    named_agents() ++
      [
        [
          value: @anyone,
          label: gettext("Whoever takes it"),
          description: gettext("It waits as \"Ready\" until an agent claims it.")
        ]
      ]
  end

  @doc "Every coding agent of this installation."
  @spec named_agents() :: [keyword()]
  def named_agents do
    for info <- Plugins.infos(:coding_agents),
        do: [value: info.key, label: info.label, description: info.summary]
  end

  @doc """
  The agent a form picks for `task` when nobody named one: that of the machine of its project that was
  seen last, else the first of the installation. One read.
  """
  @spec paired_agent(CodingTask.t()) :: String.t() | nil
  def paired_agent(%{site_id: site_id, project_id: project_id}) do
    CodingMachine
    |> Ash.Query.filter(
      not is_nil(paired_at) and is_nil(unpaired_at) and ^project_id in project_ids
    )
    |> Ash.Query.sort(seen_at: :desc_nils_last, id: :asc)
    |> Ash.Query.select([:id, :agent])
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> case do
      nil -> named_agents() |> List.first([]) |> Keyword.get(:value)
      machine -> machine.agent
    end
  end

  @doc "Who does a new attempt: whoever did the last, or an agent by name."
  @spec next_agents() :: [{String.t(), String.t()}]
  def next_agents do
    [
      {gettext("The same as before"), @same}
      | Enum.map(named_agents(), &{&1[:label], &1[:value]})
    ]
  end

  @doc "What `next_agents/0`'s `value` changes of the task."
  @spec next(String.t() | nil) :: map()
  def next(value) when value in [nil, "", @same], do: %{}
  def next(agent), do: %{agent: agent}

  @doc """
  The levels a new task may have: at 1 and 2 a person says yes before a pull request, and 3 and 4
  are closed, since no coding task has earned them, with what opens them on the form's site.
  """
  @spec levels(map()) :: [keyword()]
  def levels(state) do
    rule = state |> Pickers.site_id() |> Trust.rule()

    for level <- Design.levels() do
      [
        value: to_string(level),
        label: gettext("Level {$level}", level: level),
        description: level |> WorkflowParts.opens(rule) |> List.first(Design.level(level).rule),
        disabled: level > 2
      ]
    end
  end

  @doc "The checks of this installation, the small ones first."
  @spec checks() :: [{String.t(), String.t()}]
  defdelegate checks, to: Checks, as: :offered

  @doc "The ones that are ticked when the form opens: every check that needs no picking."
  @spec usual_checks() :: [String.t()]
  def usual_checks, do: Enum.map(Checks.wanted(%{checks: []}), & &1.key)

  @doc """
  The ticked checks as a task keeps them: none named when they are the usual ones, so a check that
  joins them later counts too.
  """
  @spec only([String.t()]) :: [String.t()]
  def only(ticked), do: if(Enum.sort(usual_checks()) == Enum.sort(ticked), do: [], else: ticked)

  @doc "The paired machines of the form's site that run the picked agent, by name."
  @spec machines(Ash.Query.t(), map()) :: Ash.Query.t()
  def machines(query, state) do
    case Pickers.site_id(state) do
      nil ->
        Ash.Query.filter(query, false)

      site_id ->
        agent = FormState.value(state, :agent, @anyone)

        query
        |> Ash.Query.filter(site_id == ^site_id and agent == ^agent)
        |> Ash.Query.sort(name: :asc, id: :asc)
    end
  end

  @doc """
  The `on_validate` hook of both forms: the machine picked for one agent goes when another agent is picked, and
  the list of machines with it, so nobody saves one that runs something else. It runs in the page's process.
  """
  @spec agent_picked(map(), map()) :: map()
  def agent_picked(%{"_target" => ["form", "agent"]} = params, %{static: %{id: id}}) do
    MishkaGervaz.Form.Web.Live.put_values(id, %{machine_id: nil})
    params
  end

  def agent_picked(params, _state), do: params

  @doc """
  The machines a step of the form's workflow may name (`MishkaAutomation.Coding.Machines.Named`), by name: the
  paired ones of its site whose page lets the workflow's project send them work. The server runner has a
  choice of its own. One read of the workflow.
  """
  @spec step_machines(Ash.Query.t(), map()) :: Ash.Query.t()
  def step_machines(query, %{defaults: %{site_id: "" <> site_id, workflow_id: "" <> workflow_id}}) do
    case Sign.workflow_of(site_id, workflow_id) do
      %{project_id: "" <> project_id} ->
        query
        |> Ash.Query.filter(
          site_id == ^site_id and kind != :server and ^project_id in project_ids
        )
        |> Ash.Query.sort(name: :asc, id: :asc)

      _in_no_project ->
        Ash.Query.filter(query, false)
    end
  end

  def step_machines(query, _state), do: Ash.Query.filter(query, false)

  @doc "A machine in the picker of a step: its name and its agent."
  @spec machine_and_agent(CodingMachine.t(), map()) :: String.t()
  def machine_and_agent(machine, _state),
    do:
      gettext("{$machine} · {$agent}", machine: machine.name, agent: MachineWords.agent(machine))

  @doc "Whether the form of a step names a machine, as it stands."
  @spec machine?(map()) :: boolean()
  def machine?(state), do: FormState.value(state, :machine, nil) not in [nil, ""]

  @doc "The one machine a picker sends, or nil."
  @spec picked(term()) :: String.t() | nil
  def picked(value), do: value |> List.wrap() |> Enum.find(&(&1 not in [nil, ""]))

  @doc "What an empty \"Where it runs\" means for a task that is given away: work from outside needs a machine by name."
  @spec where_text(map()) :: String.t()
  def where_text(%{defaults: %{outside: true}}),
    do: gettext("Name the machine: work from outside goes to no other one.")

  def where_text(_state),
    do:
      gettext(
        "Left empty, any machine with this agent may take it. A machine of a person works only while their agent is open."
      )

  @doc "A machine in the picker; for work from outside with whether it has a strict sandbox."
  @spec machine_label(CodingMachine.t(), map()) :: String.t()
  def machine_label(machine, %{defaults: %{outside: true}}) do
    case Tasks.strict?(machine) do
      true -> gettext("{$machine} · strict sandbox", machine: machine.name)
      false -> gettext("{$machine} · no strict sandbox", machine: machine.name)
    end
  end

  def machine_label(machine, _state), do: to_string(machine.name)

  @doc "The workflows \"New task\" may start on the form's site, by name."
  @spec workflows(Ash.Query.t(), map()) :: Ash.Query.t()
  def workflows(query, state) do
    case Pickers.site_id(state) do
      nil -> Ash.Query.filter(query, false)
      site_id -> query |> factory(site_id) |> Ash.Query.sort(name: :asc, id: :asc)
    end
  end

  @doc """
  The live workflows of a site that were made from the template "Issue to pull request": a run of them
  takes what the form asks for.
  """
  @spec factory(Ash.Query.t() | module(), String.t()) :: Ash.Query.t()
  def factory(query, site_id) do
    Ash.Query.filter(
      query,
      site_id == ^site_id and template_key == ^IssueToPr.key() and state == :active
    )
  end

  @doc "Whether it is one task and no run of a workflow, so the form asks for its project."
  @spec alone?(map()) :: boolean()
  def alone?(state),
    do: plain?(state) or FormState.value(state, :workflow_id, nil) in [nil, ""]

  @doc """
  Whether the form offers skills: for one task, whose person may read those of its site
  (`MishkaAutomation.Coding.Tasks.Skills.reader?/3`). The step of a workflow names its own.
  """
  @spec skills?(map()) :: boolean()
  def skills?(state),
    do: alone?(state) and Tasks.Skills.reader?(state.current_user, Pickers.site_id(state))

  @doc "Whether it is one task on a repository, so the form asks for all a workflow would know."
  @spec placed?(map()) :: boolean()
  def placed?(state), do: repository?(state) and alone?(state)

  @doc """
  Every project of the form's site, by name, each with whether some machine takes its tasks
  (`MishkaAutomation.Coding.Machines.Open.projects/1`), for `project_label/2`. One read more.
  """
  @spec projects(Ash.Query.t(), map()) :: Ash.Query.t()
  def projects(query, state), do: query |> Pickers.site_projects(state) |> with_taken(state)

  @doc "Those of `projects/2` this person may start work in (`MishkaAutomationWeb.Pickers.run_projects/2`)."
  @spec own_projects(Ash.Query.t(), map()) :: Ash.Query.t()
  def own_projects(query, state), do: query |> Pickers.run_projects(state) |> with_taken(state)

  defp with_taken(offered, state) do
    case Pickers.site_id(state) do
      nil ->
        offered

      site_id ->
        taken = Open.projects(site_id)
        Ash.Query.calculate(offered, :taken, :boolean, expr(id in ^taken))
    end
  end

  @doc "A project of `projects/2` in the picker, which says when no machine takes its tasks."
  @spec project_label(map(), map()) :: String.t()
  def project_label(%{calculations: %{taken: false}} = project, state),
    do:
      gettext("{$project} · no machine works for it",
        project: Pickers.project_label(project, state)
      )

  def project_label(project, state), do: Pickers.project_label(project, state)

  @doc """
  The line under the project. `works` of the form's defaults are the projects some machine takes tasks of, read
  when the window opened; a master who picks the site in the form sees it in each `project_label/2`.
  """
  @spec project_text(map()) :: String.t()
  def project_text(%{defaults: %{works: []}}),
    do:
      gettext(
        "No machine works for a project of this site yet, so the task would wait. Pair a machine on this page, or add the project in the settings of one."
      )

  def project_text(%{defaults: %{works: works}} = state) do
    picked = FormState.value(state, :project_id, nil)

    if picked in [nil, "" | works],
      do: sent_to(),
      else:
        gettext(
          "No machine works for this project yet, so the task would wait. Add the project in the settings of a machine, or pick another one."
        )
  end

  def project_text(_state), do: sent_to()

  defp sent_to, do: gettext("Only machines this project may send work to take it.")

  @doc """
  The connections of `site_id` to a place code is kept, each with who may use it, for what a form says of
  them (`unconnected?/1`, `connection_text/1`, `repository_text/1`): its defaults keep them as `connected`. One
  query.
  """
  @spec connected(String.t()) :: [Connection.t()]
  def connected(site_id) do
    Connection
    |> Ash.Query.filter(kind in ^kinds() and who in [:site, :projects])
    |> Ash.Query.select([:id, :who, :project_ids])
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp kinds, do: for(host <- Plugins.all(:coding_hosts), do: host.info().connection_kind)

  @doc "Whether the form asks for a repository and its site, or the picked project, has no connection to read it with."
  @spec unconnected?(map()) :: boolean()
  def unconnected?(state), do: placed?(state) and usable(state) == []

  # Those the picked project may use, every one while none is picked, and nil while the site is not known.
  defp usable(%{defaults: %{connected: connected}} = state) do
    case FormState.value(state, :project_id, nil) do
      project_id when project_id in [nil, ""] -> connected
      project_id -> Enum.filter(connected, &(&1.who == :site or project_id in &1.project_ids))
    end
  end

  defp usable(_state), do: nil

  @doc "What the notice of a form with no connection says (`MishkaAutomationWeb.Coding.Parts.unconnected/2`)."
  @spec unconnected_text(map()) :: String.t()
  def unconnected_text(%{defaults: %{connected: []}}),
    do:
      gettext(
        "This site has no connection to {$host} yet, so its repositories and issues can't be read here.",
        host: hosts()
      )

  def unconnected_text(_state),
    do:
      gettext(
        "No connection to {$host} is for this project, so its repositories and issues can't be read here.",
        host: hosts()
      )

  defp hosts do
    case Plugins.infos(:coding_hosts) do
      [%{label: label}] -> label
      _several -> gettext("a place code is kept")
    end
  end

  @doc "The line under Connection: which one a task uses while none is picked."
  @spec connection_text(map()) :: String.t()
  def connection_text(state) do
    case usable(state) do
      [] ->
        gettext("There is none to pick yet.")

      [_only] ->
        gettext("There is one for this project. It is used when you pick none.")

      _several_or_not_known ->
        gettext("Pick one when there is more than one for this project.")
    end
  end

  @doc "The line under Repository."
  @spec repository_text(map()) :: String.t()
  def repository_text(state) do
    case usable(state) do
      [] ->
        gettext("Write the whole owner/name. The machine must be able to reach it.")

      _some_or_not_known ->
        gettext("Those the connection reaches. The machine must be able to reach it too.")
    end
  end

  @doc "The connections a task of the picked project may use to a place code is kept, by name."
  @spec connections(Ash.Query.t(), map()) :: Ash.Query.t()
  def connections(query, state) do
    case {Pickers.site_id(state), state |> FormState.value(:project_id, "") |> Ecto.UUID.cast()} do
      {site_id, {:ok, project_id}} when is_binary(site_id) ->
        query
        |> Ash.Query.filter(site_id == ^site_id and kind in ^kinds())
        |> Ash.Query.filter(who == :site or (who == :projects and ^project_id in project_ids))

      _not_picked ->
        Ash.Query.filter(query, false)
    end
  end

  @doc "Whether the work is an issue."
  @spec issue?(map()) :: boolean()
  def issue?(state), do: from(state) == "issue"

  @doc "Whether the work is behind a link."
  @spec link?(map()) :: boolean()
  def link?(state), do: from(state) == "link"

  @doc "Whether a person describes the work."
  @spec text?(map()) :: boolean()
  def text?(state), do: from(state) == "text"

  @doc "Whether the work has no repository."
  @spec plain?(map()) :: boolean()
  def plain?(state), do: from(state) == "plain"

  @doc "Whether the work is on a repository."
  @spec repository?(map()) :: boolean()
  def repository?(state), do: not plain?(state)

  defp from(state), do: FormState.value(state, :from, "issue")

  @doc "Whether the form gives a task to an agent."
  @spec giving?(map()) :: boolean()
  def giving?(state), do: part(state) == "give"

  @doc "Whether the form starts a task again."
  @spec hinting?(map()) :: boolean()
  def hinting?(state), do: part(state) in ["hint", "again"]

  @doc "Whether the form tells the agent something."
  @spec saying?(map()) :: boolean()
  def saying?(state), do: part(state) == "say"

  defp part(state), do: FormState.value(state, :part, nil)

  @doc "Whether one agent is picked, so a machine of it may be too."
  @spec named?(map()) :: boolean()
  def named?(state), do: not open?(state)

  @doc "Whether any agent may take it."
  @spec open?(map()) :: boolean()
  def open?(state), do: FormState.value(state, :agent, @anyone) == @anyone
end
