# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.PullNews do
  @moduledoc """
  The step type `github.pull_news`: what a call of a repository's webhook says of an open pull request,
  for a workflow that looks after it.

  | Outcome | When |
  |---|---|
  | `comment` | somebody who may write to the repository commented on it, in the talk or at a line |
  | `failed` | a workflow of GitHub Actions failed on its last commit |
  | `none` | anything else; `why` says what |

  The call only names what happened: the comment, who wrote it, the pull request and the failed jobs are
  read from GitHub with the site's connection. Nothing is done for

    * a comment of somebody who may not write to the repository, or of a bot;
    * a pull request from a copy of the repository, or one that is closed;
    * a comment this site left itself, which ends with `mark/0`;
    * a commit that is not the last one any more;
    * a pull request that has a fix of this site waiting, and a fix itself when its own jobs fail, so no
      failure starts the next one.

  The webhook sends the events "Issue comments", "Pull request review comments" and "Workflow runs". The
  token may read Metadata, Pull requests, Issues and Actions. A try in the sandbox takes a sample while
  the connection is not there or the repository has nothing of what the call names.
  """

  use MishkaAutomation.StepType,
    key: "github.pull_news",
    label: "Look at news of a pull request",
    summary:
      "Reads the comment or the failed jobs a GitHub webhook tells of, when they are to be acted on.",
    kind: :tool,
    effect: :none,
    repeat: :harmless,
    outcomes: ["comment", "failed", "none"],
    settings: MishkaAutomation.Coding.Hosts.GitHub.PullNews.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Coding.Hosts.GitHub.{Pulls, Repository, Signed}
  alias MishkaAutomation.Coding.Tasks.Branch
  alias MishkaAutomation.Connection.Missing
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepType.Helpers

  @mark "<!-- mishka-automation -->"
  # A value of a Coding agent step holds 20 000 letters.
  @most 20_000

  defmodule Settings do
    @moduledoc "The connection, the repository and the call of the webhook."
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

      field :event, String.t(),
        default: "{{input}}",
        derives: "sanitize(trim) validate(string, not_empty, max_len=300)",
        doc: "Where the run holds what the webhook sent."
    end
  end

  defmodule Output do
    @moduledoc "What a Look at news of a pull request step hands on."
    use GuardedStruct

    guardedstruct do
      field :number, integer(),
        derives: "validate(optional=[integer])",
        doc: "The number of the pull request."

      field :title, String.t(), derives: "validate(optional=[string])", doc: "Its title."

      field :body, String.t(),
        derives: "validate(optional=[string])",
        doc: "What its author says of it, at most 20 000 letters."

      field :branch, String.t(),
        derives: "validate(optional=[string])",
        doc: "Its branch, which a fix starts from and goes into."

      field :base, String.t(),
        derives: "validate(optional=[string])",
        doc: "The branch it goes into."

      field :text, String.t(),
        derives: "validate(optional=[string])",
        doc: "The comment, or the jobs that failed, one a line; at most 20 000 letters."

      field :place, String.t(),
        derives: "validate(optional=[string])",
        doc: "The file and the line a comment stands at."

      field :by, String.t(), derives: "validate(optional=[string])", doc: "Who commented."

      field :url, String.t(),
        derives: "validate(optional=[string])",
        doc: "The address of the comment or of the failed workflow."

      field :why, String.t(),
        derives: "validate(optional=[string])",
        doc: "Why there is nothing to do."
    end
  end

  @doc """
  What a comment of this site ends with, so it is no news to this step. GitHub does not show it.

      iex> MishkaAutomation.Coding.Hosts.GitHub.PullNews.mark()
      "<!-- mishka-automation -->"
  """
  @spec mark() :: String.t()
  def mark, do: @mark

  @impl StepType
  @doc "The news."
  def output, do: Output

  @impl StepType
  def asked_by, do: "GitHub, pull request, comment, review, CI failed, webhook, babysitter"

  @impl StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      connection: gettext("Connection"),
      repository: gettext("Repository"),
      event: gettext("What the webhook sent")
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
  @doc "Who commented wrote its words; an answer without them has none."
  def words_of(_settings, %{"why" => _nothing_new}), do: :passes
  def words_of(_settings, news), do: {:outside, news["by"]}

  @impl StepType
  @doc "Its number."
  def typed(_settings), do: %{"number" => %{"number" => true}}

  @impl StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: settings} = params, context) do
    event =
      %{"event" => settings.event}
      |> Helpers.filled(Map.get(params, :input) || %{})
      |> Map.get("event")
      |> named()

    cond do
      event == nil ->
        nothing(gettext("The call tells of no comment on a pull request and of no workflow."))

      context[:sandbox] == true and Missing.missing?(settings.connection, context[:site_id]) ->
        {:ok, sampled(event, not_connected(settings.connection))}

      true ->
        case Signed.ask(settings, context, &asked(event, &1, settings.repository, context)) do
          {:ok, :not_there} -> {:ok, sampled(event, not_there(settings.repository))}
          {:ok, news} -> said(news)
          {:error, failure} -> {:error, failure}
        end
    end
  end

  defp asked(event, client, repository, context),
    do: event |> news(client, repository) |> Signed.in_a_try(client, repository, context)

  # What a call names. Its words are not taken.
  defp named(%{"action" => "created", "comment" => %{"id" => id}, "pull_request" => %{}})
       when is_integer(id),
       do: {:line, id}

  defp named(%{
         "action" => "created",
         "comment" => %{"id" => id},
         "issue" => %{"pull_request" => %{}}
       })
       when is_integer(id),
       do: {:talk, id}

  defp named(%{"action" => "completed", "workflow_run" => %{"id" => id}}) when is_integer(id),
    do: {:run, id}

  defp named(_other), do: nil

  defp said({:none, why}), do: nothing(why)
  defp said({outcome, output}), do: {:ok, %{outcome: outcome, output: output}}

  defp nothing(why), do: {:ok, %{outcome: "none", output: %{"why" => why}}}

  defp not_connected(name),
    do:
      plain("default", gettext_noop("A sample answer: \"{$name}\" is not connected yet."),
        name: name
      )

  defp not_there(repository),
    do:
      plain(
        "default",
        gettext_noop("A sample answer: {$repository} has nothing of what this call names."),
        repository: repository
      )

  defp sampled({kind, _id}, said) do
    %{
      outcome: if(kind == :run, do: "failed", else: "comment"),
      output: %{
        "number" => 1,
        "title" => gettext("A sample pull request"),
        "body" => "",
        "branch" => "sample",
        "base" => "main",
        "text" => gettext("What is wrong, and how to see it."),
        "url" => "https://github.com/",
        "sample" => true
      },
      log: [%{level: "warn", message: said}]
    }
  end

  ## What is news

  defp news({:run, id}, client, key) do
    with {:ok, %{failed?: true, numbers: [number | _more]} = run} <- Pulls.ended(client, key, id),
         {:ok, pull} <- Pulls.read(client, key, number),
         :news <- looked_after(pull),
         :news <- newest(pull, run),
         :news <- first(client, key, pull),
         {:ok, open} <- Pulls.into(client, key, pull.branch),
         :news <- nobody(open) do
      {:ok, {"failed", output(pull, %{"text" => cut(failed(run)), "url" => run.url})}}
    else
      {:ok, %{failed?: false}} -> none(gettext("The workflow did not fail."))
      {:ok, _on_a_branch} -> none(gettext("The workflow ran for no pull request."))
      other -> or_none(other)
    end
  end

  defp news({kind, id}, client, key) do
    with {:ok, comment} <- Pulls.comment(client, key, kind, id),
         :news <- a_person(comment),
         {:writer, {:ok, true}} <- {:writer, Pulls.writer?(client, key, comment.by)},
         {:ok, pull} <- Pulls.read(client, key, comment.number),
         :news <- looked_after(pull) do
      {:ok,
       {"comment",
        output(pull, %{
          "text" => cut(comment.text),
          "place" => comment.place,
          "by" => comment.by,
          "url" => comment.url
        })}}
    else
      {:writer, {:ok, false}} ->
        none(gettext("Who commented may not write to the repository."))

      {:writer, failure} ->
        failure

      other ->
        or_none(other)
    end
  end

  defp or_none({:none, _why} = none), do: {:ok, none}
  defp or_none({:error, failure}), do: {:error, failure}

  defp none(why), do: {:ok, {:none, why}}

  defp a_person(%{number: nil}), do: {:none, gettext("The comment is on no pull request.")}
  defp a_person(%{person?: false}), do: {:none, gettext("A bot commented.")}

  defp a_person(%{text: text}) do
    if String.contains?(text, @mark),
      do: {:none, gettext("This site left the comment itself.")},
      else: :news
  end

  defp looked_after(%{open?: false}), do: {:none, gettext("The pull request is closed.")}

  defp looked_after(%{same?: false}),
    do: {:none, gettext("The pull request comes from a copy of the repository.")}

  defp looked_after(_pull), do: :news

  defp newest(%{sha: sha}, %{sha: sha}), do: :news
  defp newest(_pull, _run), do: {:none, gettext("Newer commits came since.")}

  # A branch of this site that goes into the first one is a whole piece of work; any other is a fix.
  defp first(client, key, %{branch: branch, base: base}) do
    with true <- Branch.ours?(branch),
         {:ok, %{branch: first}} when first != base <- Repository.facts(client, key) do
      {:none, gettext("It is a fix itself, so a person looks at it.")}
    else
      {:error, failure} -> {:error, failure}
      _not_a_fix -> :news
    end
  end

  defp nobody(open) do
    case Enum.find(open, &Branch.ours?(&1.branch)) do
      nil ->
        :news

      %{number: number} ->
        {:none,
         plain("default", gettext_noop("A fix of it waits already: {$number}."),
           number: "#" <> Integer.to_string(number)
         )}
    end
  end

  defp failed(%{name: name, jobs: ""}), do: name
  defp failed(%{name: name, jobs: jobs}), do: name <> "\n" <> jobs

  defp output(pull, more) do
    %{
      "number" => pull.number,
      "title" => pull.title |> Lines.received_text() |> String.slice(0, 300),
      "body" => cut(pull.body),
      "branch" => pull.branch,
      "base" => pull.base
    }
    |> Map.merge(more)
    |> Map.reject(fn {_name, value} -> is_nil(value) end)
  end

  defp cut(text), do: text |> Lines.received_text() |> String.slice(0, @most)
end
