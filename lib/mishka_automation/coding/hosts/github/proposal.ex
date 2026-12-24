# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.Proposal do
  @moduledoc """
  Opens a pull request on GitHub, in one way whoever asks: the step `github.pull_request` and the
  code host both come through `open/3`.

  Before it, these are read from GitHub and must hold:

    * the token does not show that it may push, or its connection says it may
      (`MishkaAutomation.Coding.Hosts.GitHub.Token`);
    * the branch has a plain name, and is neither the one it goes into, nor the repository's own
      first branch, nor one GitHub protects;
    * its last commit holds `tree`, the tree the checks ran on.

  An open pull request of the same branch is answered instead of a second one, so asking twice
  makes one. The title and the body are quiet (`MishkaAutomation.Coding.Hosts.GitHub.Words`); the
  one line that closes something names `issue` and is written here.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Coding.Host
  alias MishkaAutomation.Coding.Hosts.GitHub.{Api, Repository, Token, Words}

  @never ~w(main master)

  @typedoc "An open pull request, and the commit it was opened on."
  @type opened :: %{number: pos_integer(), url: String.t(), sha: String.t(), new?: boolean()}

  @doc "Opens the pull request `proposal` asks for in the repository `key`, or answers the open one."
  @spec open(Api.client(), String.t(), Host.proposal()) ::
          {:ok, opened()} | {:error, Api.failure()}
  def open(client, key, proposal) do
    with {:ok, proposal} <- written(client, key, proposal),
         {:ok, facts} <- Repository.facts(client, key),
         :ok <- writable(client.connection, key, facts),
         {:ok, base} <- into(proposal, facts),
         {:ok, pushed} <- Repository.branch(client, key, proposal.branch),
         :ok <- unprotected(pushed, proposal),
         :ok <- checked(pushed, proposal),
         {:ok, opened} <- one(client, key, %{proposal | base: base}) do
      same(opened, pushed)
    end
  end

  # What the proposal says, before anything is asked.
  defp written(client, key, proposal) do
    title = Words.title(proposal.title)
    tree = proposal.tree |> to_string() |> String.trim() |> String.downcase()

    with :ok <- held(named?(proposal.branch), branch_name()),
         :ok <- held(Repository.hash?(tree), no_tree()),
         :ok <- held(title != "", gettext("A pull request needs a title.")),
         {:ok, issue} <- issue(client.connection, key, proposal[:issue]) do
      {:ok, Map.merge(proposal, %{title: title, tree: tree, body: body(proposal.body, issue)})}
    end
  end

  # The names git and GitHub both take, with nothing a shell or an address would read.
  defp named?(name) when is_binary(name) do
    Regex.match?(~r/\A[A-Za-z0-9][A-Za-z0-9._-]*(?:\/[A-Za-z0-9][A-Za-z0-9._-]*)*\z/, name) and
      byte_size(name) <= 200 and not String.contains?(name, "..") and
      not String.ends_with?(name, [".", ".lock"])
  end

  defp named?(_other), do: false

  defp issue(_connection, _key, none) when none in [nil, ""], do: {:ok, nil}
  defp issue(connection, key, reference), do: Repository.number(connection, key, reference)

  defp body(text, nil), do: Words.quiet(text)
  defp body(text, number), do: String.trim(Words.quiet(text) <> "\n\nCloses #" <> number)

  defp writable(_connection, key, %{archived?: true}),
    do:
      {:error,
       Api.final(
         plain("default", gettext_noop("{$repository} is archived and takes no pull request."),
           repository: key
         )
       )}

  defp writable(connection, key, %{pushes?: pushes?}),
    do: held(not pushes? or Token.may_push?(connection), Token.refusal(key))

  defp into(%{base: base, branch: branch}, %{branch: first}) do
    into = if base in [nil, ""], do: first, else: base

    cond do
      not named?(into) -> {:error, Api.final(branch_name())}
      branch in [into, first | @never] -> {:error, Api.final(own_branch(branch))}
      true -> {:ok, into}
    end
  end

  defp unprotected(%{protected?: protected?}, %{branch: branch}),
    do: held(not protected?, own_branch(branch))

  defp checked(%{tree: tree}, %{tree: tree}), do: :ok

  defp checked(_pushed, %{branch: branch}) do
    {:error,
     Api.final(
       plain(
         "default",
         gettext_noop(
           "What was pushed to {$branch} is not what the checks ran on, so no pull request was opened. Check it again, then try the step once more."
         ),
         branch: branch
       )
     )}
  end

  defp one(client, key, proposal) do
    case already(client, key, proposal) do
      {:ok, nil} -> made(client, key, proposal)
      answer -> answer
    end
  end

  defp made(client, key, %{branch: branch} = proposal) do
    body = %{
      title: proposal.title,
      head: branch,
      base: proposal.base,
      body: proposal.body,
      draft: proposal.draft?
    }

    case Api.post(client, "/repos/" <> key <> "/pulls", key, body) do
      {:ok, %{body: pull}} ->
        opened(pull, true)

      {:error, %{status: 422} = failure} ->
        # Somebody opened it between the question and the answer.
        case already(client, key, proposal) do
          {:ok, %{} = opened} -> {:ok, opened}
          _none -> {:error, failure}
        end

      {:error, failure} ->
        {:error, failure}
    end
  end

  # The branch is compared here too: GitHub lists every open one for a head it cannot read.
  defp already(client, key, %{branch: branch, base: base}) do
    [owner, _name] = String.split(key, "/")
    params = [state: "open", head: owner <> ":" <> branch, base: base]

    with {:ok, %{body: pulls}} <- Api.get(client, "/repos/" <> key <> "/pulls", key, params) do
      case Enum.find(List.wrap(pulls), &of_branch?(&1, key, branch)) do
        nil -> {:ok, nil}
        pull -> opened(pull, false)
      end
    end
  end

  defp of_branch?(%{"head" => %{"ref" => ref, "repo" => %{"full_name" => of}}}, key, branch),
    do: ref == branch and String.downcase(of) == String.downcase(key)

  defp of_branch?(_other, _key, _branch), do: false

  defp opened(%{"number" => number, "html_url" => url, "head" => %{"sha" => sha}}, new?),
    do: {:ok, %{number: number, url: url, sha: sha, new?: new?}}

  defp opened(_other, _new?),
    do: {:error, Api.final(gettext("GitHub answered something Automation does not know."))}

  # The commit that was compared is the one the pull request holds.
  defp same(%{sha: sha} = opened, %{sha: sha}), do: {:ok, opened}

  defp same(%{url: url}, _pushed) do
    {:error,
     Api.final(
       plain(
         "default",
         gettext_noop(
           "The branch changed while its pull request was opened, so nobody checked what it holds now. Look at it first: {$url}"
         ),
         url: url
       )
     )}
  end

  defp held(true, _sentence), do: :ok
  defp held(false, sentence), do: {:error, Api.final(sentence)}

  defp branch_name,
    do: gettext("A branch is named with letters, digits, dots, dashes and slashes.")

  defp no_tree,
    do:
      gettext(
        "The tree the checks ran on is missing: without it nobody knows that what was checked is what was pushed."
      )

  defp own_branch(branch),
    do:
      plain(
        "default",
        gettext_noop(
          "{$branch} is a branch the repository keeps for itself. Push the work to a branch of its own."
        ),
        branch: branch
      )
end
