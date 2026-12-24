# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.PullRequest do
  @moduledoc """
  The step type `github.pull_request`: opens a pull request on GitHub for a branch that is already
  pushed, with a connection of the kind `github` (`MishkaAutomation.Coding.Hosts.GitHub.Token`).

  It pushes nothing. It reads the branch from GitHub and opens the pull request only when its last
  commit holds the tree the checks ran on; everything else that must hold is in
  `MishkaAutomation.Coding.Hosts.GitHub.Proposal`. An open pull request of the branch is answered
  instead of a second one, so a repeat makes nothing new.

  It changes something outside the site, so below the level "Trusted" it asks first
  (`MishkaAutomation.Trust.Gate`), and its card shows the repository, both branches, the title and
  the body. The repository and the branch it goes into are written in the step; the pushed branch,
  the tree, the title, the body and the issue may hold `{{path}}` of the run.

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
    outcomes: ["ok"],
    settings: MishkaAutomation.Coding.Hosts.GitHub.PullRequest.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Coding.Hosts.GitHub.{Api, Proposal, PullRequestSetup, Repository}
  alias MishkaAutomation.Connection.{Calls, Skips}
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepType.{Helpers, Made}
  alias MishkaAutomation.Tools.Handed

  @written [:branch, :tree, :title, :body, :issue]

  defmodule Settings do
    @moduledoc "The connection, the repository, the pushed branch with the tree that was checked, and the words of the pull request."
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    alias MishkaAutomation.Coding.Hosts.GitHub.Repository

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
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
    end

    @doc false
    def check(%{repository: repository} = attrs) when is_binary(repository) do
      case Repository.key?(String.trim(repository)) do
        true ->
          {:ok, attrs}

        false ->
          {:error,
           %{
             field: :repository,
             action: :repository,
             message: gettext("A repository is written as owner/name.")
           }}
      end
    end

    def check(attrs), do: {:ok, attrs}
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
      branch: gettext("Pushed branch"),
      tree: gettext("Tree the checks ran on"),
      base: gettext("Goes into"),
      title: gettext("Title"),
      body: gettext("What it says"),
      issue: gettext("Issue it closes"),
      draft: gettext("Open it as a draft")
    }

  @impl StepType
  @doc """
  The Setup's keys: Connection a choice of the site's GitHub connections, then the settings' own.
  The Builder draws them in a form of its own (`setup_form/0`), where the repository is searched.
  """
  def setup_keys(context) do
    connection = [
      name: :connection,
      type: :select,
      options: connections(context),
      label: gettext("Connection"),
      required: true
    ]

    rest =
      Settings
      |> MishkaCmsCoreWeb.Forms.GuardedKeys.keys()
      |> Enum.reject(&(&1[:name] == :connection))

    [connection | rest]
  end

  @doc """
  The names of the GitHub connections of a site the person may pick, `{name, name}`; `context`
  holds the `:site_id` and the `:actor`. One query, none without a site.
  """
  @spec connections(map()) :: [{String.t(), String.t()}]
  def connections(%{site_id: site_id, actor: actor}) when is_binary(site_id) do
    query = Ash.Query.filter(MishkaAutomation.Connection, kind == "github")

    [tenant: site_id, actor: actor, query: query]
    |> MishkaAutomation.list_sendable_connections()
    |> case do
      {:ok, connections} -> Enum.map(connections, &{to_string(&1.name), to_string(&1.name)})
      {:error, _not_allowed} -> []
    end
  end

  def connections(_no_site), do: []

  @impl StepType
  @doc "Why no yes lets it run now: the site switched its coding agents off."
  def cannot(_settings, context) do
    case Coding.on?(context[:site_id]) do
      true -> nil
      false -> gettext("The coding agents of this site are switched off, in Settings, Plugins.")
    end
  end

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
          {gettext("Pushed branch"), asked.branch},
          {gettext("Goes into"), into(asked.base)},
          {gettext("Title"), asked.title},
          {gettext("What it says"), asked.body},
          {gettext("Issue it closes"), asked.issue},
          {gettext("Draft"), draft},
          {gettext("Connection"), settings.connection},
          {gettext("Tree the checks ran on"), asked.tree}
        ],
        value not in [nil, ""],
        do: {name, value}
  end

  defp into(base) when base in [nil, ""], do: gettext("the repository's own first branch")
  defp into(base), do: base

  defp filled(settings, data) do
    Enum.reduce(@written, Map.from_struct(settings), fn name, asked ->
      Map.update!(asked, name, &(&1 |> Helpers.written(data) |> String.trim()))
    end)
  end

  @impl Jido.Action
  def run(%{settings: settings} = params, context) do
    asked = filled(settings, Map.get(params, :input) || %{})

    with nil <- cannot(settings, context),
         {:ok, signed} <- signed(settings, context) do
      signed.connection
      |> Api.client(signed.attach, &heard(&1, &2, signed, context))
      |> Proposal.open(settings.repository, Map.put(asked, :draft?, asked.draft))
      |> used(signed, context)
      |> answered(asked)
    else
      {:error, reason} -> {:error, reason}
      sentence -> {:error, %{message: sentence, retryable: false}}
    end
  end

  @final [:not_here, :unattended, :other_host, :in_the_clear]

  defp signed(settings, context) do
    with {:ok, path} <- Repository.path(settings.repository),
         {:ok, signed} <-
           MishkaAutomation.sign_connection(context[:run_id], settings.connection, path,
             authorize?: false
           ) do
      {:ok, signed}
    else
      {:error, %Ash.Error.Invalid{errors: [%{message: sentence} = refusal | _]}} ->
        why = refusal |> Map.get(:vars, []) |> Keyword.get(:why)
        {:error, %{message: sentence, retryable: why not in @final}}

      {:error, %{message: _sentence} = failure} ->
        {:error, Map.take(failure, [:message, :retryable])}
    end
  end

  # Every call is a line on the connection's page.
  defp heard(call, answer, signed, context) do
    Calls.record(signed.connection, answer, taken(answer), %{
      run_id: context[:run_id],
      workflow_id: signed[:workflow_id],
      step_id: context[:step_id],
      method: call.method,
      url: call.url,
      ms: call.ms
    })
  end

  defp taken({:ok, %{status: status}}) when status in 200..299, do: {:ok, %{}}
  defp taken({:ok, %{status: status}}), do: {:error, %{message: to_string(status)}}
  defp taken({_refused_or_error, sentence}), do: {:error, %{message: sentence}}

  # Whether GitHub took the token, once for the step: a 403 that asks to wait says nothing of it.
  defp used(result, %{connection: connection} = signed, context) do
    status = status(result)

    MishkaAutomation.connection_used!(connection, Skips.refused?(status),
      tenant: connection.site_id,
      authorize?: false
    )

    Skips.called(
      connection,
      %{
        workflow_id: signed[:workflow_id],
        run: context[:run_id],
        sandbox: context[:sandbox] == true
      },
      status
    )

    result
  end

  defp status({:ok, _opened}), do: 200
  defp status({:error, %{status: status}}), do: status

  defp answered({:ok, opened}, %{repository: repository, branch: branch}) do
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

  defp answered({:error, failure}, _asked),
    do: {:error, Map.take(failure, [:message, :retryable])}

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
