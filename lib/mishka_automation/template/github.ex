# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.GitHub do
  @moduledoc """
  What the templates that work on a GitHub repository share (#34): their answers, the fragment
  `MishkaAutomation.Template.GitHub.Asks` (the repository as `owner/name`, and the site's connection
  that signs in, "GitHub" unless the person picks another), their keys, the connection they need
  and one call of its API (`call/4`).

  They start on GitHub's own webhook. GitHub signs its calls its own way, so the start keeps its
  secret in the webhook's address (`verify: "address"`); the person copies that address from the
  workflow's Triggers into the repository's webhook settings, content type JSON.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.Questions

  @connection "GitHub"

  defmodule Asks do
    @moduledoc "The repository a template works on, and the connection it signs in with."
    use Spark.Dsl.Fragment, of: GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext
    import GuardedStruct, only: [guardedstruct: 2]

    alias MishkaAutomation.Coding.Hosts.GitHub.Repository

    guardedstruct authorized_fields: true do
      field :repo, String.t(),
        default: "example/repository",
        validator: {__MODULE__, :as_github_names_it},
        derives: "sanitize(trim) validate(string)"

      field :connection, String.t(),
        default: "GitHub",
        derives: "sanitize(trim) validate(string, not_empty, max_len=40)"
    end

    @doc false
    def as_github_names_it(:repo, repo) when is_binary(repo) do
      if repo |> String.trim() |> Repository.key?(),
        do: {:ok, :repo, repo},
        else: {:error, :repo, gettext("A repository is written as owner/name.")}
    end

    def as_github_names_it(name, other), do: {:ok, name, other}
  end

  @doc "The name of the connection they sign in with, unless the person picks another."
  @spec connection() :: String.t()
  def connection, do: @connection

  @doc "The key of the repository."
  @spec repo_key() :: keyword()
  def repo_key do
    [
      name: :repo,
      type: :text,
      label: gettext("Which repository?"),
      placeholder: "owner/name",
      required: true
    ]
  end

  @doc """
  The key of the connection, under "More options". `kinds` narrows the ones it offers: a template with
  a step of GitHub's own takes no other kind.
  """
  @spec connection_key(map(), [String.t()] | nil) :: keyword()
  def connection_key(context, kinds \\ nil),
    do: Questions.service_key(context, @connection, kinds)

  @doc "What a coding agent is told of its answer, which a template puts into the text of a pull request."
  @spec pull_request_text() :: String.t()
  def pull_request_text do
    "What you hand in as your answer is the text of the pull request, for people who did not see the work: " <>
      "what was wrong, what you changed and why. Write nothing in it about commits, the branch or pushing."
  end

  @doc """
  The sample input of a template's try: `call`, what GitHub's webhook sends, about the repository the
  person named, as GitHub says it. A template hands it on from `c:MishkaAutomation.Template.sample_input/1`.
  """
  @spec sample(struct(), map()) :: map()
  def sample(answers, call), do: Map.put(call, "repository", %{"full_name" => answers.repo})

  @doc "The start both take: GitHub's webhook, its secret in the address."
  @spec trigger() :: map()
  def trigger, do: %{"type" => "webhook", "settings" => %{"verify" => "address"}}

  @doc """
  The settings of a call of the repository's API: `path` after `/repos/<owner>/<name>`, with
  `more` over them (`"body"`, `"headers"`, `"expect_status"`).
  """
  @spec call(map(), String.t(), String.t(), map()) :: map()
  def call(answers, method, path, more \\ %{}) do
    Map.merge(
      %{
        "method" => method,
        "connection" => answers.connection,
        "url" => "/repos/" <> answers.repo <> path,
        "headers" => %{
          "accept" => "application/vnd.github+json",
          "content-type" => "application/json"
        },
        "timeout_ms" => 20_000
      },
      more
    )
  end
end
