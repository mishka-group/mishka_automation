# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.Pulls do
  @moduledoc """
  What GitHub says of one open pull request: the pull request itself (`read/3`), one comment of it
  (`comment/4`), a workflow of it that ended (`ended/3`), whether a person may write to its repository
  (`writer?/3`) and what is open into its branch (`into/3`).

  A webhook only names what happened. Every word and every name a step goes on with is read here again,
  with the site's own connection.
  """

  alias MishkaAutomation.Coding.Hosts.GitHub.{Api, Repository}

  @read 100

  @typedoc "A pull request. `same?` when its branch is in the repository itself, and not in a copy of it."
  @type pull :: %{
          number: pos_integer(),
          title: String.t(),
          body: String.t(),
          url: String.t(),
          branch: String.t(),
          base: String.t(),
          sha: String.t(),
          open?: boolean(),
          same?: boolean()
        }

  @typedoc """
  One comment. `place` is the file and the line it stands at, nil for one of the talk. `number` is the pull
  request it is on, nil when GitHub names none.
  """
  @type comment :: %{
          by: String.t(),
          person?: boolean(),
          text: String.t(),
          url: String.t(),
          number: pos_integer() | nil,
          place: String.t() | nil
        }

  @doc "The pull request `number` of the repository `key`."
  @spec read(Api.client(), String.t(), pos_integer()) ::
          {:ok, pull()} | {:error, Api.failure()}
  def read(client, key, number) do
    with {:ok, path} <- Repository.path(key),
         {:ok,
          %{
            body:
              %{
                "title" => title,
                "html_url" => url,
                "state" => state,
                "head" => %{"ref" => branch, "sha" => sha} = head,
                "base" => %{"ref" => base}
              } = pull
          }} <- Api.get(client, "#{path}/pulls/#{number}", key) do
      {:ok,
       %{
         number: number,
         title: title,
         body: pull["body"] || "",
         url: url,
         branch: branch,
         base: base,
         sha: sha,
         open?: state == "open",
         same?: same?(head["repo"], key)
       }}
    else
      other -> Repository.unread(other)
    end
  end

  # A copy that was deleted has no name, and is no copy of ours.
  defp same?(%{"full_name" => of}, key), do: String.downcase(of) == String.downcase(key)
  defp same?(_gone, _key), do: false

  @doc "The comment `id`: `:talk` for one under the pull request, `:line` for one at a line of its change."
  @spec comment(Api.client(), String.t(), :talk | :line, pos_integer()) ::
          {:ok, comment()} | {:error, Api.failure()}
  def comment(client, key, kind, id) do
    {folder, of} =
      if kind == :line, do: {"pulls", "pull_request_url"}, else: {"issues", "issue_url"}

    with {:ok, path} <- Repository.path(key),
         {:ok, %{body: %{"html_url" => url, "user" => user} = comment}} <-
           Api.get(client, "#{path}/#{folder}/comments/#{id}", key),
         {:ok, number} <- last(comment[of]) do
      {:ok,
       %{
         by: name(user),
         person?: is_map(user) and user["type"] == "User",
         text: comment["body"] || "",
         url: url,
         number: number,
         place: place(comment)
       }}
    else
      other -> Repository.unread(other)
    end
  end

  defp name(%{"login" => login}) when is_binary(login), do: login
  defp name(_gone), do: ""

  defp place(%{"path" => path} = comment) when is_binary(path) do
    case comment["line"] || comment["original_line"] do
      line when is_integer(line) -> "#{path}:#{line}"
      _whole_file -> path
    end
  end

  defp place(_talk), do: nil

  # The number at the end of an address of the API.
  defp last(address) when is_binary(address) do
    case address |> String.split("/") |> List.last() |> Integer.parse() do
      {number, ""} when number > 0 -> {:ok, number}
      _none -> {:ok, nil}
    end
  end

  defp last(_none), do: {:ok, nil}

  @doc "Whether `login` may write to the repository now. GitHub names no right of who is nobody there."
  @spec writer?(Api.client(), String.t(), String.t()) ::
          {:ok, boolean()} | {:error, Api.failure()}
  def writer?(_client, _key, ""), do: {:ok, false}

  def writer?(client, key, login) do
    with {:ok, path} <- Repository.path(key),
         address = "#{path}/collaborators/#{URI.encode_www_form(login)}/permission",
         {:ok, %{body: %{"permission" => right}}} <-
           client |> Api.may_miss() |> Api.get(address, key) do
      {:ok, right in ["admin", "write"]}
    else
      {:error, %{status: 404}} -> {:ok, false}
      other -> Repository.unread(other)
    end
  end

  @doc """
  The run `id` of a workflow of GitHub Actions: whether it failed, the commit it ran on, the pull requests
  it ran for, and its jobs that failed, one a line with the steps that did.
  """
  @spec ended(Api.client(), String.t(), pos_integer()) ::
          {:ok,
           %{
             failed?: boolean(),
             name: String.t(),
             url: String.t(),
             sha: String.t(),
             numbers: [pos_integer()],
             jobs: String.t()
           }}
          | {:error, Api.failure()}
  def ended(client, key, id) do
    with {:ok, path} <- Repository.path(key),
         {:ok, %{body: %{"html_url" => url, "head_sha" => sha} = run}} <-
           Api.get(client, "#{path}/actions/runs/#{id}", key),
         {:ok, %{body: %{"jobs" => jobs}}} when is_list(jobs) <-
           Api.get(client, "#{path}/actions/runs/#{id}/jobs", key, per_page: @read) do
      {:ok,
       %{
         failed?: run["conclusion"] == "failure",
         name: run["name"] || "",
         url: url,
         sha: sha,
         numbers: for(%{"number" => number} <- run["pull_requests"] || [], do: number),
         jobs: jobs |> Enum.filter(&failed?/1) |> Enum.map_join("\n", &job/1)
       }}
    else
      other -> Repository.unread(other)
    end
  end

  defp failed?(%{"conclusion" => conclusion}), do: conclusion == "failure"
  defp failed?(_runs), do: false

  defp job(%{"name" => name} = job) do
    case for %{"name" => step} = one <- job["steps"] || [], failed?(one), do: step do
      [] -> name
      steps -> "#{name}: #{Enum.join(steps, ", ")}"
    end
  end

  @doc "The open pull requests into `branch`, each its number and the branch it comes from."
  @spec into(Api.client(), String.t(), String.t()) ::
          {:ok, [%{number: pos_integer(), branch: String.t()}]} | {:error, Api.failure()}
  def into(client, key, branch) do
    with {:ok, path} <- Repository.path(key),
         {:ok, %{body: pulls}} when is_list(pulls) <-
           Api.get(client, path <> "/pulls", key, state: "open", base: branch, per_page: @read) do
      {:ok,
       for(
         %{"number" => number, "head" => %{"ref" => from}, "base" => %{"ref" => ^branch}} <-
           pulls,
         do: %{number: number, branch: from}
       )}
    else
      other -> Repository.unread(other)
    end
  end
end
