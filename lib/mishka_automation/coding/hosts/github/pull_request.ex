# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.PullRequest do
  @moduledoc """
  The step type `github.pull_request`: opens a pull request on GitHub for a branch that is already
  pushed, with a connection of the kind `github` (`MishkaAutomation.Coding.Hosts.GitHub.Token`).

  It pushes nothing itself. It reads the branch from GitHub and opens the pull request only when its last
  commit holds the tree the checks ran on; everything else that must hold is in
  `MishkaAutomation.Coding.Hosts.GitHub.Proposal`. An open pull request of the branch is answered
  instead of a second one, so a repeat makes nothing new.

  It changes something outside the site, so it asks first at levels 1 to 3, at 3 unless a confidence
  source says that the step is sure, and runs alone at level 4 (`MishkaAutomation.Trust.Gate`). Its card shows the repository, both branches, the title and
  the body. The repository and the branch it goes into are written in the step; the pushed branch,
  the tree, the title, the body and the issue may hold `{{path}}` of the run.

  With `task`, the coding task of a step Coding agent of the same run, it waits after the yes until the
  branch is pushed (`MishkaAutomation.Coding.Opening`), for `hours` at most, and writes the pull request
  on the task. A person who refuses stops the task.

  | Outcome | When |
  |---|---|
  | `ok` | the pull request is open |
  | `late` | nobody pushed what the checks ran on in time |
  | `stopped` | a person stopped the coding task |

  Each call is kept on the connection's page (`MishkaAutomation.Connection.Calls`). It fails with
  one sentence, and is tried again only when GitHub asks to wait, cannot answer or cannot be
  reached.
  """

  use MishkaAutomation.StepType,
    key: "github.pull_request",
    label: "Open a pull request",
    summary: "Opens a pull request on GitHub for a branch that was pushed and checked.",
    kind: :tool,
    effect: :outside,
    repeat: :keyed,
    waits: true,
    outcomes: ["ok", "late", "stopped"],
    failures: ["late", "stopped"],
    settings: MishkaAutomation.Coding.Hosts.GitHub.PullRequest.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Coding.Hosts.GitHub.{Proposal, PullRequestSetup, Repository, Signed}
  alias MishkaAutomation.Coding.Opening
  alias MishkaAutomation.Coding.Step.Job
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepType.{Helpers, Made}
  alias MishkaAutomation.Tools.Handed

  @written [:base, :branch, :tree, :title, :body, :issue, :task]
  @proposed [:branch, :base, :tree, :title, :body, :issue]

  defmodule Settings do
    @moduledoc "The connection, the repository, the pushed branch with the tree that was checked, and the words of the pull request."
    use GuardedStruct

    alias MishkaAutomation.Coding.Hosts.GitHub.Signed

    guardedstruct authorized_fields: true, main_validator: {Signed, :check_repository} do
      field :connection, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=40)"

      field :repository, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=140)",
        doc: "The repository, as `owner/name`."

      field :branch, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=300)",
        doc: "The branch that was pushed."

      field :tree, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=300)",
        doc: "The hash of the tree the checks ran on."

      field :base, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=200])",
        doc: "The branch it goes into; the repository's own first branch without it."

      field :title, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=500)"

      field :body, String.t(), derives: "validate(optional=[string, max_len=20000])"

      field :issue, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=300])",
        doc: "The number or the address of the issue it closes when it is merged."

      field :draft, boolean(), default: true, derives: "validate(boolean)"

      field :task, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=300])",
        doc:
          "The coding task whose branch it is, such as `{{steps.fix.output.task_id}}`: it then waits for the push."

      field :hours, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=72])",
        doc: "How long it waits for the push; the site's own number without it."
    end
  end

  defmodule Output do
    @moduledoc "What an Open a pull request step hands on: the pull request and the commit it holds."
    use GuardedStruct

    guardedstruct do
      field :number, integer(), derives: "validate(integer)", doc: "Its number, like 42."
      field :url, String.t(), derives: "validate(string)", doc: "Its address on GitHub."
      field :repository, String.t(), derives: "validate(string)", doc: "The repository."
      field :branch, String.t(), derives: "validate(string)", doc: "The branch it is for."
      field :commit, String.t(), derives: "validate(string)", doc: "The commit that was checked."

      field :why, String.t(),
        derives: "validate(optional=[string])",
        doc: "Why no pull request was opened."

      field :new, boolean(), derives: "validate(boolean)", doc: "Whether this step opened it."
      field :made, list(), derives: "validate(list)", doc: "The line a finished run lists."
    end
  end

  @impl StepType
  def output, do: Output

  @impl StepType
  def asked_by,
    do: "PR, merge request, propose a change, open a pull request, GitHub, code review"

  @impl StepType
  def setup_form, do: PullRequestSetup

  @impl StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      connection: gettext("Connection"),
      repository: gettext("Repository"),
      branch: gettext("Branch"),
      tree: gettext("Tree the checks ran on"),
      base: gettext("Goes into"),
      title: gettext("Title"),
      body: gettext("What it says"),
      issue: gettext("Issue it closes"),
      draft: gettext("Open it as a draft"),
      task: gettext("Coding task"),
      hours: gettext("Waits for the push")
    }

  @impl StepType
  @doc """
  The Setup's keys: Connection a choice of the site's GitHub connections, then the settings' own.
  The Builder draws them in a form of its own (`setup_form/0`), where the repository is searched.
  """
  def setup_keys(context), do: Signed.setup_keys(Settings, context)

  @impl StepType
  @doc "The connection the site has instead, when none of them is of the kind it takes."
  defdelegate setup_need(context), to: Signed, as: :need

  @impl StepType
  @doc "Why no yes lets it run now: the site switched its coding agents off."
  def cannot(_settings, context), do: Signed.cannot(context)

  @impl StepType
  @doc "The pull request a sandbox run writes down. GitHub is not asked."
  def preview(settings, context) do
    settings
    |> filled(context[:data] || %{})
    |> Map.take([:repository, :base, :draft | @written])
    |> Map.new(fn {name, value} -> {Atom.to_string(name), value} end)
    |> Map.put("connection", settings.connection)
    |> Lines.received()
  end

  @impl StepType
  @doc "An answer like GitHub's, for the steps after it in a sandbox run."
  def sample(settings, context) do
    %{branch: branch} = filled(settings, context[:data] || %{})

    %{
      "number" => 1,
      "url" => "https://github.com/" <> settings.repository <> "/pull/1",
      "repository" => settings.repository,
      "branch" => branch,
      "commit" => String.duplicate("0", 40),
      "new" => true,
      "made" => []
    }
  end

  @impl StepType
  @doc """
  The pull request as the card a person lets the step run on says it: a secret hidden, and what a
  person reads is what the step then sends, or a new card asks again.
  """
  def card(settings, context) do
    data = context[:data] || %{}
    place = gettext("What it opens")
    shown = said(settings, Lines.received(data))

    %{
      prompt:
        plain("default", gettext_noop("A pull request in {$repository}"),
          repository: settings.repository
        ),
      body: shown |> Handed.lines(place) |> Enum.join("\n"),
      look: Handed.listed(shown, place),
      handed: settings |> said(data) |> Enum.map(&Tuple.to_list/1) |> Handed.seal()
    }
  end

  defp said(settings, data) do
    asked = filled(settings, data)
    draft = if asked.draft, do: gettext("yes"), else: gettext("no")

    for {name, value} <- [
          {gettext("Repository"), asked.repository},
          {if(asked.task == "", do: gettext("Pushed branch"), else: gettext("Branch to push")),
           asked.branch},
          {gettext("Goes into"), into(asked.base)},
          {gettext("Title"), asked.title},
          {gettext("What it says"), asked.body},
          {gettext("Issue it closes"), asked.issue},
          {gettext("Draft"), draft},
          {gettext("Connection"), settings.connection},
          {gettext("Tree the checks ran on"), asked.tree},
          {gettext("After your yes"), asked.task != "" && gettext("the branch is pushed first")}
        ],
        value not in [nil, false, ""],
        do: {name, value}
  end

  defp into(base) when base in [nil, ""], do: gettext("the repository's own first branch")
  defp into(base), do: base

  defp filled(settings, data) do
    Enum.reduce(@written, Map.from_struct(settings), fn name, asked ->
      Map.update!(asked, name, &(&1 |> Helpers.written(data) |> String.trim()))
    end)
  end

  @impl StepType
  @doc "Why it ended without a pull request."
  def ended_text(outcome, %{"why" => why}) when outcome != "ok", do: why
  def ended_text(_outcome, _output), do: nil

  @impl StepType
  @doc "Its run goes on without it, so its coding task is stopped and nobody pushes any more."
  def outside_closed(task_id, site_id), do: Job.drop(task_id, site_id)

  @impl StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: settings} = params, context) do
    asked = filled(settings, Map.get(params, :input) || %{})

    case task(asked, context) do
      {:ok, task} ->
        settings |> Signed.ask(context, &open(&1, asked, task)) |> answered(asked, task)

      {:over, why} ->
        {:ok, %{outcome: "stopped", output: %{"why" => why}}}

      {:error, why} ->
        {:error, %{message: why, retryable: false}}
    end
  end

  defp task(%{task: ""}, _context), do: {:ok, nil}

  defp task(asked, context) do
    case Opening.task(asked, context[:run_id], context[:site_id]) do
      {:ok, %{state: state, stopped_why: why}} when state in [:stopped, :failed] ->
        {:over, why || gettext("Its coding task was stopped.")}

      found ->
        found
    end
  end

  # The branch of a coding task is waited for while it is not there, or not as the checks saw it.
  defp open(client, asked, nil), do: propose(client, asked)

  defp open(client, asked, _task) do
    with {:ok, true} <- Repository.pushed?(client, asked.repository, asked.branch, asked.tree),
         do: propose(client, asked)
  end

  defp propose(client, %{draft: draft?} = asked) do
    proposal = asked |> Map.take(@proposed) |> Map.put(:draft?, draft?)
    Proposal.open(client, asked.repository, proposal)
  end

  defp answered({:ok, false}, asked, task) do
    case Opening.wait(task, asked.hours) do
      {:waits, wait} ->
        {:ok, %{wait: %{outside: wait}}}

      :late ->
        why = gettext("Nobody pushed what the checks ran on in time.")
        :ok = Opening.failed(task, why)
        {:ok, %{outcome: "late", output: %{"why" => why, "branch" => asked.branch}}}

      {:error, why} ->
        {:error, %{message: why, retryable: true}}
    end
  end

  defp answered({:ok, opened}, %{repository: repository, branch: branch}, task) do
    if task, do: Opening.opened(task, opened.url)

    {:ok,
     %{
       outcome: "ok",
       output: %{
         "number" => opened.number,
         "url" => opened.url,
         "repository" => repository,
         "branch" => branch,
         "commit" => opened.sha,
         "new" => opened.new?,
         "made" => made(opened, repository)
       }
     }}
  end

  defp answered({:error, failure}, _asked, task) do
    if task && not failure.retryable, do: Opening.failed(task, failure.message)
    {:error, failure}
  end

  defp made(%{new?: false}, _repository), do: []

  defp made(%{number: number, url: url}, repository) do
    [
      Made.line(
        plain("default", gettext_noop("Pull request {$number} was opened in {$repository}"),
          number: "#" <> to_string(number),
          repository: repository
        ),
        url
      )
    ]
  end
end
