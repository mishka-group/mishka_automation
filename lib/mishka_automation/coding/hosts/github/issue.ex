# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.Issue do
  @moduledoc """
  The step type `github.issue`: reads an issue or a pull request of a GitHub repository, with its newest
  comments, for the steps after it. The issue is named by its number or its address, and may be a
  `{{path}}` of the run.

  | Outcome | When |
  |---|---|
  | `ok` | it was read |
  | `changed` | it is closed, or its words are not those of `seen` any more; `why` says which |
  | `none` | the run names no issue, so GitHub is not asked |

  `seen` is the seal an earlier step read its title and text under
  (`MishkaAutomation.Coding.Hosts.GitHub.NewIssue`). With it, a step after a person's yes acts only on the
  words the person saw. It costs one call more.

  What it hands on is what anyone may have written. `outside` says whether somebody who does not belong to
  the repository wrote the issue or a comment of it: a Coding agent step takes that as its "words from
  outside" and waits for a machine with a strict sandbox
  (`MishkaAutomation.Coding.Step.Session`). What reads like a key is taken out.

  It signs in with a connection of the kind `github`
  (`MishkaAutomation.Coding.Hosts.GitHub.Token`), and each call is kept on the connection's page. A try in
  the sandbox reads for real, and takes a sample while the connection is not there or the repository
  has no such issue.
  """

  use MishkaAutomation.StepType,
    key: "github.issue",
    label: "Read an issue",
    summary: "Reads an issue or a pull request of a GitHub repository, with its comments.",
    kind: :tool,
    effect: :none,
    repeat: :harmless,
    outcomes: ["ok", "none"],
    settings: MishkaAutomation.Coding.Hosts.GitHub.Issue.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Coding.Hosts.GitHub.{Repository, Signed}
  alias MishkaAutomation.Coding.Repositories
  alias MishkaAutomation.Connection.Missing
  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepType.Helpers

  defmodule Settings do
    @moduledoc "The connection, the repository and the issue."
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

      field :issue, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=300)",
        doc: "Its number, such as `12`, or its address on GitHub."

      field :seen, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=300])",
        doc: "The seal its words had when they were looked at. Empty reads it as it is."
    end
  end

  defmodule Output do
    @moduledoc "What a Read an issue step hands on."
    use GuardedStruct

    guardedstruct do
      field :number, integer(), derives: "validate(optional=[integer])", doc: "Its number."
      field :title, String.t(), derives: "validate(optional=[string])", doc: "Its title."

      field :body, String.t(),
        derives: "validate(optional=[string])",
        doc: "What it says, at most 20 000 letters."

      field :comments, String.t(),
        derives: "validate(optional=[string])",
        doc: "Its newest comments, each under the name of who wrote it, at most 20 000 letters."

      field :url, String.t(), derives: "validate(optional=[string])", doc: "Its address."

      field :outside, boolean(),
        derives: "validate(optional=[boolean])",
        doc: "Whether somebody who does not belong to the repository wrote some of it."

      field :why, String.t(),
        derives: "validate(optional=[string])",
        doc: "On `changed`: what changed."
    end
  end

  @impl StepType
  @doc "The issue."
  def output, do: Output

  @impl StepType
  @doc "`changed` is an outcome only of a step that names the words it saw (`seen`)."
  def outcomes_of(%{seen: seen}) when seen not in [nil, ""], do: ["ok", "changed", "none"]
  def outcomes_of(%{"seen" => seen}) when seen not in [nil, ""], do: ["ok", "changed", "none"]
  def outcomes_of(_settings), do: ["ok", "none"]

  @impl StepType
  def asked_by, do: "GitHub, issue, ticket, bug report, comments, pull request text"

  @impl StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      connection: gettext("Connection"),
      repository: gettext("Repository"),
      issue: gettext("Issue"),
      seen: gettext("Only while its words are")
    }

  @impl StepType
  @doc "The Setup's keys: Connection a choice of the site's GitHub connections."
  def setup_keys(context), do: Signed.setup_keys(Settings, context)

  @impl StepType
  @doc "The connection the site has instead, when none of them is of the kind it takes."
  defdelegate setup_need(context), to: Signed, as: :need

  @impl StepType
  @doc "Why it cannot run now: the site switched its coding agents off."
  def cannot(_settings, context), do: Signed.cannot(context)

  @impl StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl StepType
  @doc "From outside unless everybody who wrote in it belongs to the repository."
  def words_of(_settings, %{"outside" => false}), do: :ours
  def words_of(_settings, _issue), do: :outside

  @impl StepType
  @doc "Its number, and whether somebody outside wrote in it."
  def typed(_settings),
    do: %{"number" => %{"number" => true}, "outside" => %{"yes_no" => true}}

  @impl Jido.Action
  def run(%{settings: settings} = params, context) do
    data = Map.get(params, :input) || %{}
    issue = settings.issue |> Helpers.written(data) |> String.trim()
    seen = seen(settings.seen, data)

    cond do
      issue == "" ->
        {:ok, %{outcome: "none", output: %{}}}

      context[:sandbox] == true and Missing.missing?(settings.connection, context[:site_id]) ->
        {:ok, sampled(settings, not_connected(settings.connection))}

      true ->
        read(settings, issue, seen, context)
    end
  end

  # A seal the run does not hold is none that fits, so nothing is done on it.
  defp seen(seen, _data) when seen in [nil, ""], do: nil
  defp seen(seen, data), do: seen |> Helpers.written(data) |> String.trim()

  defp not_connected(name),
    do:
      plain("default", gettext_noop("A sample answer: \"{$name}\" is not connected yet."),
        name: name
      )

  defp sampled(%{repository: repository}, said) do
    %{
      outcome: "ok",
      output: %{
        "number" => 1,
        "title" => gettext("A sample issue"),
        "body" => gettext("What is wrong, and how to see it."),
        "comments" => "",
        "url" => "https://github.com/" <> repository <> "/issues/1",
        "outside" => false,
        "sample" => true
      },
      log: [%{level: "warn", message: said}]
    }
  end

  defp read(settings, issue, seen, context) do
    case Signed.ask(settings, context, &asked(&1, settings, issue, seen, context)) do
      {:ok, {:not_there, number}} ->
        {:ok, sampled(settings, Signed.no_such(settings.repository, number))}

      {:ok, answer} ->
        {:ok, said(answer)}

      {:error, failure} ->
        {:error, failure}
    end
  end

  defp said({:changed, why}), do: %{outcome: "changed", output: %{"why" => why}}

  defp said({number, work}) do
    words = Repositories.words(work)

    %{
      outcome: "ok",
      output: %{
        "number" => String.to_integer(number),
        "title" => words.title,
        "body" => words.body,
        "comments" => words.comments,
        "url" => words.url,
        "outside" => words.outside?
      }
    }
  end

  defp asked(client, %{repository: repository}, issue, seen, context) do
    with {:ok, number} <- Repository.number(client.connection, repository, issue),
         {:ok, read} <-
           client
           |> work(repository, number, seen)
           |> Signed.in_a_try(client, repository, context) do
      {:ok, if(read == :not_there, do: {:not_there, number}, else: read)}
    end
  end

  defp work(client, repository, number, seen) do
    with :same <- same(client, repository, number, seen),
         {:ok, work} <- Repository.work(client, repository, number) do
      {:ok, {number, work}}
    else
      {:changed, _why} = changed -> {:ok, changed}
      {:error, failure} -> {:error, failure}
    end
  end

  defp same(_client, _repository, _number, nil), do: :same

  defp same(client, repository, number, seen) do
    case Repository.opened(client, repository, String.to_integer(number)) do
      {:ok, %{open?: false}} -> {:changed, gettext("It is closed already.")}
      {:ok, %{seal: ^seen}} -> :same
      {:ok, _other_words} -> {:changed, gettext("Its words changed since they were looked at.")}
      {:error, failure} -> {:error, failure}
    end
  end
end
