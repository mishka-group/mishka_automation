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
  | `none` | the run names no issue, so GitHub is not asked |

  What it hands on is what anyone may have written. `outside` says whether somebody who does not belong to
  the repository wrote the issue or a comment of it: a Coding agent step takes that as its "words from
  outside" and waits for a machine with a strict sandbox
  (`MishkaAutomation.Coding.Step.Session`). What reads like a key is taken out.

  It signs in with a connection of the kind `github`
  (`MishkaAutomation.Coding.Hosts.GitHub.Token`), and each call is kept on the connection's page. A try in
  the sandbox reads for real, and takes a sample while the connection is not there.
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
  alias MishkaAutomation.Connection.Missing
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepType.Helpers

  # The letters that go on: a value of a Coding agent step holds 20 000.
  @most 20_000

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
    end
  end

  @impl StepType
  @doc "The issue."
  def output, do: Output

  @impl StepType
  def asked_by, do: "GitHub, issue, ticket, bug report, comments, pull request text"

  @impl StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      connection: gettext("Connection"),
      repository: gettext("Repository"),
      issue: gettext("Issue")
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

  @impl Jido.Action
  def run(%{settings: settings} = params, context) do
    issue = settings.issue |> Helpers.written(Map.get(params, :input) || %{}) |> String.trim()

    cond do
      issue == "" ->
        {:ok, %{outcome: "none", output: %{}}}

      context[:sandbox] == true and Missing.missing?(settings.connection, context[:site_id]) ->
        {:ok, sampled(settings)}

      true ->
        read(settings, issue, context)
    end
  end

  defp sampled(%{connection: name, repository: repository}) do
    said =
      plain("default", gettext_noop("A sample answer: \"{$name}\" is not connected yet."),
        name: name
      )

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

  defp read(settings, issue, context) do
    with {:ok, {number, work}} <- Signed.ask(settings, context, &asked(&1, settings, issue)) do
      {:ok,
       %{
         outcome: "ok",
         output: %{
           "number" => String.to_integer(number),
           "title" => work.title |> Lines.received_text() |> String.slice(0, 300),
           "body" => cut(work.body),
           "comments" => comments(work.comments),
           "url" => work.url,
           "outside" => work.outside?
         }
       }}
    end
  end

  defp asked(client, %{repository: repository}, issue) do
    with {:ok, number} <- Repository.number(client.connection, repository, issue),
         {:ok, work} <- Repository.work(client, repository, number),
         do: {:ok, {number, work}}
  end

  # The newest ones stay when there are more letters than go on.
  defp comments(comments) do
    comments
    |> Enum.map_join("\n\n", &"#{&1.by}:\n#{&1.text}")
    |> Lines.received_text()
    |> String.slice(-@most..-1//1)
  end

  defp cut(text), do: text |> Lines.received_text() |> String.slice(0, @most)
end
