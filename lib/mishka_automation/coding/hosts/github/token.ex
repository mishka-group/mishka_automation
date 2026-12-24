# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.Token do
  @moduledoc """
  The connection kind `github`: a token of GitHub that reads code and opens pull requests. The
  one to make is a fine-grained token for chosen repositories with Contents, Issues and Commit
  statuses set to read, and Pull requests to write. Its address is `https://api.github.com`, or
  the one of a GitHub Enterprise Server (`https://github.example/api/v3`).

  It is not the token that pushes: the push is the machine's. One that may push is taken only when
  the connection says so ("It may push", `may_push`, off until a person switches it on), at
  "Test it" (`check/2`) and again before each pull request.

  What a token may do is read from two signs (`pushes?/1`), and GitHub hides both at times. "Test
  it" then says that it can't tell, and never that the token only reads.
  """

  defmodule Settings do
    @moduledoc "What a GitHub connection keeps beside its token: whether a token that may push is taken."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :may_push, boolean(),
        default: false,
        derives: "validate(boolean)",
        doc: "Whether a token that may push is taken."
    end
  end

  use MishkaAutomation.ConnectionKind,
    key: "github",
    label: "A GitHub token",
    summary: "Reads code and issues on GitHub and opens pull requests.",
    settings: Settings,
    sends?: true,
    token?: true

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Coding.Hosts.GitHub.{Api, Repository}
  alias MishkaAutomation.{Connection, ConnectionKind}

  # How many of the token's repositories "Test it" reads.
  @looked 3

  # A fine-grained token is shown these of a repository only when it may write its contents.
  @merge ~w(allow_merge_commit allow_squash_merge allow_rebase_merge allow_auto_merge)
  @scopes ~w(repo public_repo)

  @impl ConnectionKind
  def attach(req, _settings, secret), do: Req.merge(req, auth: {:bearer, secret})

  @impl ConnectionKind
  @doc "The words of its switch."
  def labels, do: %{may_push: gettext("It may push")}

  @impl ConnectionKind
  @doc "What the switch means, under it."
  def setup_note do
    gettext(
      "Leave it off for a token that only reads code and opens pull requests: with it on, a token that can change the code itself is taken too."
    )
  end

  @doc "Whether a person said that the token of `connection` may push."
  @spec may_push?(Connection.t()) :: boolean()
  def may_push?(%Connection{options: options}),
    do: match?({:ok, %{may_push: true}}, Settings.builder(options || %{}))

  @doc """
  Whether an answer shows that its token may push: a classic token names its scopes in each
  answer, and a repository read with a fine-grained one holds its merge settings. False says
  nothing: GitHub may have hidden them.
  """
  @spec pushes?(Req.Response.t()) :: boolean()
  def pushes?(%{body: body} = response), do: scoped?(response) or merges?(body)

  defp scoped?(response) do
    response
    |> Req.Response.get_header("x-oauth-scopes")
    |> Enum.flat_map(&String.split(&1, [",", " "], trim: true))
    |> Enum.any?(&(&1 in @scopes))
  end

  defp merges?(%{} = repository), do: Enum.any?(@merge, &is_map_key(repository, &1))
  defp merges?(_list), do: false

  @doc "What a person reads when a token may push to `where` and its connection does not say so."
  @spec refusal(String.t()) :: String.t()
  def refusal(where) do
    plain(
      "default",
      gettext_noop(
        "This token may push to {$where}. Give the connection one that only reads its contents, or switch on \"It may push\" there."
      ),
      where: where
    )
  end

  @impl ConnectionKind
  @doc """
  "Test it": whether GitHub takes the token, and what is known of what it may do, from the list of
  its repositories and, when that does not say, the last few of them.
  """
  def check(connection, attach) do
    client = Api.client(connection, attach)

    case Repository.latest(client, @looked) do
      {:ok, %{pushes?: true}} -> judged("GitHub", may_push?(connection))
      {:ok, %{keys: keys}} -> client |> pushing(keys) |> judged(may_push?(connection))
      {:error, failure} -> refused(failure)
    end
  end

  defp pushing(client, keys),
    do: Enum.find(keys, &match?({:ok, %{pushes?: true}}, Repository.facts(client, &1)))

  defp judged(nil, _may_push?),
    do: answered(gettext("GitHub takes it. We can't tell whether this token may push."))

  defp judged(where, true) do
    answered(
      plain("default", gettext_noop("It may push to {$where}, as the connection says."),
        where: where
      )
    )
  end

  defp judged(where, false), do: %{outcome: :failed, status: 200, message: refusal(where)}

  defp answered(message), do: %{outcome: :answered, status: 200, message: message}

  defp refused(%{status: status, message: message}) when status in [401, 403],
    do: %{outcome: :refused, status: status, message: message}

  defp refused(%{status: status, message: message}),
    do: %{outcome: :failed, status: status, message: message}
end
