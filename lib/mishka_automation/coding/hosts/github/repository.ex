# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.Repository do
  @moduledoc """
  What Automation asks GitHub about a repository, `"owner/name"`, through one client
  (`MishkaAutomation.Coding.Hosts.GitHub.Api`): the repositories a token reaches, an issue with its
  comments, the commit of a branch, what GitHub's own checks say of it. Nothing here writes: a pull
  request is opened by `MishkaAutomation.Coding.Hosts.GitHub.Proposal`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Coding.{Alike, Host}
  alias MishkaAutomation.Coding.Hosts.GitHub.{Api, Token}

  @shown 20
  @read 100
  # A search reads at most this many hundreds of repositories: GitHub cannot search a token's own.
  @most_reads 5
  # The open issues and pull requests are read at most this many hundreds deep.
  @open_reads 3
  @inside ~w(OWNER MEMBER COLLABORATOR)

  @doc "How many repositories a page holds."
  @spec shown() :: pos_integer()
  def shown, do: @shown

  @doc "Whether `key` names a repository: an owner, a slash and a name, as GitHub takes them."
  @spec key?(term()) :: boolean()
  def key?(key) when is_binary(key) do
    Regex.match?(~r/\A[A-Za-z0-9][A-Za-z0-9-]{0,38}\/[A-Za-z0-9._-]{1,100}\z/, key) and
      not String.ends_with?(key, ["/.", "/.."])
  end

  def key?(_other), do: false

  @doc "The path of the repository `key`, or the sentence of a key that names none."
  @spec path(String.t()) :: {:ok, String.t()} | {:error, Api.failure()}
  def path(key) do
    case key?(key) do
      true -> {:ok, "/repos/" <> key}
      false -> {:error, Api.final(gettext("A repository is written as owner/name."))}
    end
  end

  @doc "`part` as one piece of a path."
  @spec piece(String.t()) :: String.t()
  def piece(part), do: URI.encode(part, &URI.char_unreserved?/1)

  @doc "The address git clones the repository `key` from, on the connection's own GitHub."
  @spec address(map(), String.t()) :: {:ok, String.t()} | {:error, Api.failure()}
  def address(connection, key) do
    with {:ok, _path} <- path(key),
         do: {:ok, "https://" <> web_host(connection) <> "/" <> key <> ".git"}
  end

  ## The repositories of a token

  @doc "The keys of the `count` repositories pushed to last, and whether the answer shows a token that may push."
  @spec latest(Api.client(), pos_integer()) ::
          {:ok, %{keys: [String.t()], pushes?: boolean()}} | {:error, Api.failure()}
  def latest(client, count) do
    with {:ok, response} <- mine(client, count, 1) do
      keys = for %{"full_name" => key} <- listed(response), key?(key), do: key
      {:ok, %{keys: keys, pushes?: Token.pushes?(response)}}
    end
  end

  @doc """
  A page of the repositories of the token, the ones pushed to last first, those whose name holds
  `search`. GitHub has no search over a token's own repositories, so a search reads the last 500 of
  them; one written whole, `owner/name`, is asked for by its name and is found however old it is.
  """
  @spec page(Api.client(), String.t(), pos_integer()) ::
          {:ok, %{repositories: [Host.repository()], more?: boolean()}} | {:error, Api.failure()}
  def page(client, search, page) do
    case search |> to_string() |> String.trim() |> String.downcase() do
      "" -> plain_page(client, page)
      words -> found_page(client, words, page)
    end
  end

  defp plain_page(client, page) do
    with {:ok, response} <- mine(client, @shown, page) do
      listed = listed(response)

      {:ok,
       %{repositories: Enum.flat_map(listed, &repository/1), more?: length(listed) == @shown}}
    end
  end

  defp found_page(client, words, page) do
    with {:ok, whole} <- whole(client, words),
         {:ok, found} <- found(client, words, page * @shown + 1 - length(whole), 1, []) do
      matches = Enum.uniq_by(whole ++ found, & &1.key)
      shown = Enum.slice(matches, (page - 1) * @shown, @shown)
      {:ok, %{repositories: shown, more?: length(matches) > page * @shown}}
    end
  end

  defp whole(client, words) do
    with true <- key?(words),
         {:ok, response} <- Api.get(client, "/repos/" <> words, words) do
      {:ok, repository(response.body)}
    else
      false -> {:ok, []}
      {:error, %{status: 404}} -> {:ok, []}
      {:error, failure} -> {:error, failure}
    end
  end

  defp found(client, words, needed, read, found) do
    with {:ok, response} <- mine(client, @read, read) do
      listed = listed(response)

      matches =
        found ++
          (listed
           |> Enum.flat_map(&repository/1)
           |> Enum.filter(&String.contains?(String.downcase(&1.key), words)))

      case length(matches) >= needed or length(listed) < @read or read == @most_reads do
        true -> {:ok, matches}
        false -> found(client, words, needed, read + 1, matches)
      end
    end
  end

  defp mine(client, count, page),
    do:
      Api.get(client, "/user/repos", gettext("repositories"),
        sort: "pushed",
        per_page: count,
        page: page
      )

  defp listed(%{body: body}) when is_list(body), do: body
  defp listed(_response), do: []

  defp repository(%{"full_name" => key, "html_url" => url} = repository) do
    case key?(key) do
      true ->
        [
          %{
            key: key,
            name: key |> String.split("/") |> List.last(),
            url: url,
            branch: repository["default_branch"] || "main"
          }
        ]

      false ->
        []
    end
  end

  defp repository(_other), do: []

  ## One repository

  @doc """
  The default branch of a repository, whether it is archived, and whether the answer shows a token
  that may push (`MishkaAutomation.Coding.Hosts.GitHub.Token.pushes?/1`). GitHub leads the old name of
  a renamed one to the new: that is a failure which says the new name, since who holds the old name
  later is anybody's guess.
  """
  @spec facts(Api.client(), String.t()) ::
          {:ok, %{branch: String.t(), archived?: boolean(), pushes?: boolean()}}
          | {:error, Api.failure()}
  def facts(client, key) do
    with {:ok, path} <- path(key),
         {:ok, %{body: %{"default_branch" => branch, "full_name" => now} = body} = response} <-
           Api.get(client, path, key),
         :ok <- same(key, now) do
      {:ok,
       %{
         branch: branch,
         archived?: body["archived"] == true,
         pushes?: Token.pushes?(response)
       }}
    else
      other -> unread(other)
    end
  end

  defp same(key, now) do
    case String.downcase(key) == String.downcase(now) do
      true ->
        :ok

      false ->
        {:error,
         Api.final(
           plain("default", gettext_noop("{$old} is {$new} now. Name it so."), old: key, new: now)
         )}
    end
  end

  @doc "The last commit of a branch, its tree, and whether GitHub protects the branch."
  @spec branch(Api.client(), String.t(), String.t()) ::
          {:ok, %{sha: String.t(), tree: String.t(), protected?: boolean()}}
          | {:error, Api.failure()}
  def branch(client, key, name) do
    what =
      plain("default", gettext_noop("branch {$branch} of {$repository}"),
        branch: name,
        repository: key
      )

    with {:ok, path} <- path(key),
         {:ok,
          %{
            body: %{"commit" => %{"sha" => sha, "commit" => %{"tree" => %{"sha" => tree}}}} = body
          }} <-
           Api.get(client, path <> "/branches/" <> piece(name), what) do
      {:ok, %{sha: sha, tree: tree, protected?: body["protected"] == true}}
    else
      other -> unread(other)
    end
  end

  @doc """
  Whether the branch `name` is there and its last commit holds `tree`. A repository that can't be read is
  an error, never a branch that is not there: GitHub answers both the same.
  """
  @spec pushed?(Api.client(), String.t(), String.t(), String.t()) ::
          {:ok, boolean()} | {:error, Api.failure()}
  def pushed?(client, key, name, tree) do
    case client |> Api.may_miss() |> branch(key, name) do
      {:ok, %{tree: pushed}} ->
        {:ok, pushed == String.downcase(tree)}

      {:error, %{status: 404}} ->
        with {:ok, _facts} <- facts(client, key), do: {:ok, false}

      {:error, failure} ->
        {:error, failure}
    end
  end

  @doc "The commit a branch or a whole hash names, and its tree; the last one of the first branch for nil."
  @spec commit(Api.client(), String.t(), String.t() | nil) ::
          {:ok, %{sha: String.t(), tree: String.t()}} | {:error, Api.failure()}
  def commit(client, key, nil) do
    with {:ok, %{branch: branch}} <- facts(client, key), do: commit(client, key, branch)
  end

  def commit(client, key, ref) do
    case hash?(ref) do
      true ->
        hashed(client, key, ref)

      false ->
        with {:ok, branch} <- branch(client, key, ref), do: {:ok, Map.take(branch, [:sha, :tree])}
    end
  end

  @doc "Whether `text` is a whole git hash."
  @spec hash?(term()) :: boolean()
  def hash?(text),
    do: is_binary(text) and Regex.match?(~r/\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/, text)

  defp hashed(client, key, sha) do
    what =
      plain("default", gettext_noop("commit {$commit} of {$repository}"),
        commit: String.slice(sha, 0, 7),
        repository: key
      )

    with {:ok, path} <- path(key),
         {:ok, %{body: %{"sha" => sha, "tree" => %{"sha" => tree}}}} <-
           Api.get(client, path <> "/git/commits/" <> sha, what) do
      {:ok, %{sha: sha, tree: tree}}
    else
      other -> unread(other)
    end
  end

  @doc "What GitHub's checks say of a commit: the statuses, the ones a fine-grained token may read."
  @spec statuses(Api.client(), String.t(), String.t()) ::
          {:ok, [%{name: String.t(), state: :waits | :passed | :failed, url: String.t() | nil}]}
          | {:error, Api.failure()}
  def statuses(client, key, sha) do
    with {:ok, path} <- path(key),
         {:ok, %{body: %{"statuses" => statuses}}} when is_list(statuses) <-
           Api.get(client, path <> "/commits/" <> piece(sha) <> "/status", key, per_page: @read) do
      {:ok,
       for(
         %{"context" => name, "state" => state} = status <- statuses,
         do: %{name: name, state: state(state), url: status["target_url"]}
       )}
    else
      other -> unread(other)
    end
  end

  defp state("success"), do: :passed
  defp state("pending"), do: :waits
  defp state(_failure_or_error), do: :failed

  ## What is open

  @doc """
  The open issues and pull requests of a repository, the ones touched last first, at most 300 of them;
  `more?` when there may be others. `closes` holds the numbers of the issues a pull request says it
  closes.
  """
  @spec open_work(Api.client(), String.t()) ::
          {:ok, %{work: [Alike.work()], more?: boolean()}} | {:error, Api.failure()}
  def open_work(client, key) do
    with {:ok, path} <- path(key), do: open_pages(client, path <> "/issues", key, 1, [])
  end

  defp open_pages(client, path, key, page, read) do
    with {:ok, response} <-
           Api.get(client, path, key, state: "open", sort: "updated", per_page: @read, page: page) do
      listed = listed(response)
      work = read ++ Enum.flat_map(listed, &open/1)

      case {length(listed) < @read, page == @open_reads} do
        {true, _last} -> {:ok, %{work: work, more?: false}}
        {false, true} -> {:ok, %{work: work, more?: true}}
        {false, false} -> open_pages(client, path, key, page + 1, work)
      end
    end
  end

  # GitHub lists a pull request as an issue with a `pull_request`.
  defp open(%{"number" => number, "title" => title, "html_url" => url} = issue) do
    case issue do
      %{"pull_request" => %{}} ->
        [
          %{
            kind: :pull_request,
            number: number,
            title: title,
            url: url,
            closes: closes(issue["body"])
          }
        ]

      _issue ->
        [%{kind: :issue, number: number, title: title, url: url, closes: []}]
    end
  end

  defp open(_other), do: []

  defp closes(body) when is_binary(body) do
    ~r/(?<![a-z0-9])(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?):?\s+#([1-9][0-9]{0,9})(?![0-9])/i
    |> Regex.scan(body, capture: :all_but_first)
    |> List.flatten()
    |> Enum.map(&String.to_integer/1)
  end

  defp closes(_none), do: []

  ## The work of an issue

  @doc """
  An issue or a pull request as whoever wrote it left it, with no comment: its words, who wrote it and
  whether that is a person, whether it is open and whether it is a pull request. `seal` names its whole
  title and text, so other words have another one.
  """
  @spec opened(Api.client(), String.t(), pos_integer()) ::
          {:ok,
           %{
             number: pos_integer(),
             title: String.t(),
             body: String.t(),
             url: String.t(),
             by: String.t(),
             person?: boolean(),
             open?: boolean(),
             pull?: boolean(),
             seal: String.t()
           }}
          | {:error, Api.failure()}
  def opened(client, key, number) do
    with {:ok, path} <- path(key),
         {:ok, %{body: %{"title" => title, "html_url" => url, "state" => state} = issue}} <-
           Api.get(client, "#{path}/issues/#{number}", numbered(key, number)) do
      body = issue["body"] || ""

      {:ok,
       %{
         number: number,
         title: title,
         body: body,
         url: url,
         by: by(issue),
         person?: get_in(issue, ["user", "type"]) != "Bot",
         open?: state == "open",
         pull?: is_map(issue["pull_request"]),
         seal: :sha256 |> :crypto.hash([title, 0, body]) |> Base.encode16(case: :lower)
       }}
    else
      other -> unread(other)
    end
  end

  defp numbered(key, number),
    do:
      plain("default", gettext_noop("issue {$number} of {$repository}"),
        number: "##{number}",
        repository: key
      )

  @doc """
  What an issue or a pull request asks for: `reference` is its number (`12`, `#12`) or its address
  on GitHub, which must be of this repository. It holds the newest 200 comments. `outside?` when
  somebody who does not belong to the repository wrote it or a comment of it.
  """
  @spec work(Api.client(), String.t(), String.t()) :: {:ok, Host.work()} | {:error, Api.failure()}
  def work(client, key, reference) do
    with {:ok, path} <- path(key),
         {:ok, number} <- number(client.connection, key, reference),
         what = numbered(key, number),
         {:ok, %{body: %{"title" => title, "html_url" => url} = issue}} <-
           Api.get(client, path <> "/issues/" <> number, what),
         {:ok, comments} <-
           comments(client, path <> "/issues/" <> number, what, issue["comments"]) do
      {:ok,
       %{
         title: title,
         body: issue["body"] || "",
         url: url,
         comments: for(comment <- comments, do: %{by: by(comment), text: comment["body"] || ""}),
         outside?: Enum.any?([issue | comments], &(&1["author_association"] not in @inside))
       }}
    else
      other -> unread(other)
    end
  end

  defp comments(client, path, what, count) when is_integer(count) and count > 0 do
    last = div(count - 1, @read) + 1

    Enum.reduce_while(max(1, last - 1)..last, {:ok, []}, fn page, {:ok, read} ->
      case Api.get(client, path <> "/comments", what, per_page: @read, page: page) do
        {:ok, response} -> {:cont, {:ok, read ++ listed(response)}}
        {:error, failure} -> {:halt, {:error, failure}}
      end
    end)
  end

  defp comments(_client, _path, _what, _none), do: {:ok, []}

  # GitHub keeps what a person wrote who is gone, and names nobody.
  defp by(%{"user" => %{"login" => login}}) when is_binary(login), do: login
  defp by(_nobody), do: "ghost"

  @doc """
  The number of the issue `reference` names in the repository `key`: a number, with or without its
  `#`, or the address of an issue or a pull request of that repository on the connection's GitHub.
  """
  @spec number(map(), String.t(), term()) :: {:ok, String.t()} | {:error, Api.failure()}
  def number(connection, key, reference) do
    reference = reference |> to_string() |> String.trim()

    case Regex.run(~r/\A#?([1-9][0-9]{0,9})\z/, reference) do
      [_whole, number] -> {:ok, number}
      nil -> linked(URI.new(reference), web_host(connection), String.downcase(key))
    end
  end

  defp linked({:ok, %URI{scheme: "https", host: host, path: "/" <> path}}, host, key) do
    with [owner, name, kind, number | _more] when kind in ["issues", "pull"] <-
           String.split(path, "/"),
         ^key <- String.downcase(owner <> "/" <> name),
         true <- Regex.match?(~r/\A[1-9][0-9]{0,9}\z/, number) do
      {:ok, number}
    else
      _other -> not_an_issue()
    end
  end

  defp linked(_no_link, _host, _key), do: not_an_issue()

  defp not_an_issue,
    do:
      {:error,
       Api.final(gettext("Give the number of an issue of this repository, or its address."))}

  # A GitHub Enterprise Server has its API under its own name, github.com has it on another.
  defp web_host(%{base_url: base}) do
    case URI.parse(base).host do
      "api.github.com" -> "github.com"
      host -> host
    end
  end

  @doc "The failure of a call, or of an answer without what GitHub's page of it promises."
  @spec unread({:ok, term()} | {:error, Api.failure()}) :: {:error, Api.failure()}
  def unread({:error, failure}), do: {:error, failure}

  def unread({:ok, _response}),
    do: {:error, Api.final(gettext("GitHub answered something Automation does not know."))}
end
