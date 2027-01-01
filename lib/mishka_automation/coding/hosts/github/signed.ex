# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.Signed do
  @moduledoc """
  What the steps that ask GitHub share (`MishkaAutomation.Coding.Hosts.GitHub.PullRequest`,
  `MishkaAutomation.Coding.Hosts.GitHub.OpenWork`): the connections they may name, why none of them
  runs now, and one question asked with the run's connection (`ask/3`), each call of it a line on the
  connection's page (`MishkaAutomation.Connection.Calls`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Coding.Hosts.GitHub.{Api, Repository, Token}
  alias MishkaAutomation.Coding.Repositories
  alias MishkaAutomation.{Connection, Plugins}
  alias MishkaAutomation.Connection.{Calls, Skips}

  @final [:not_here, :unattended, :other_host, :in_the_clear]

  @doc """
  The names of the GitHub connections of a site the person may pick, `{name, name}`; `context`
  holds the `:site_id` and the `:actor`. One query, none without a site.
  """
  @spec connections(map()) :: [{String.t(), String.t()}]
  def connections(context), do: Repositories.connections(context, ["github"])

  @doc """
  The Setup's keys of `settings`, its Connection the `choices/2` of the site: the last key, so what
  `need/1` says stands right under it.
  """
  @spec setup_keys(module(), map()) :: [keyword()]
  def setup_keys(settings, context) do
    connection = [
      name: :connection,
      type: :select,
      options: choices(context, context[:held]["connection"]),
      label: gettext("Connection"),
      required: true
    ]

    settings
    |> MishkaCmsCoreWeb.Forms.GuardedKeys.keys()
    |> Enum.reject(&(&1[:name] == :connection))
    |> Enum.concat([connection])
  end

  @doc """
  What the Connection of a Setup offers: `connections/1`, with the one the step holds (`held`) when it
  is none of them, so the box shows what is saved; `need/1` says what is wrong with it.
  """
  @spec choices(map(), String.t() | nil) :: [{String.t(), String.t()}]
  def choices(context, held) when held in [nil, ""], do: connections(context)
  def choices(context, held), do: Enum.uniq(connections(context) ++ [{held, held}])

  @doc """
  Why the Connection of a Setup has nothing to choose, or not what the step holds
  (`c:MishkaAutomation.StepType.setup_need/1`): the connection that is there, such as one the HTTP step
  takes, with its kind, and the only kind this step takes. One query.
  """
  @spec need(map()) :: {String.t(), String.t()} | nil
  def need(%{site_id: site_id, actor: actor} = context) when is_binary(site_id) do
    query = Ash.Query.select(Connection, [:name, :kind, :base_url])

    with {:ok, all} <-
           MishkaAutomation.list_sendable_connections(tenant: site_id, actor: actor, query: query),
         {ours, others} = Enum.split_with(all, &(&1.kind == "github")),
         sentence when is_binary(sentence) <- lacks(context[:held]["connection"], ours, others) do
      takes =
        gettext(
          "This step takes only the kind \"{$kind}\": pick one, or add it in Settings, Connections.",
          kind: Token.info().label
        )

      {"connection", sentence <> " " <> takes}
    else
      _nothing -> nil
    end
  end

  def need(_no_site), do: nil

  defp lacks(held, [], others) when held in [nil, ""],
    do: other(Enum.find(others, &github?/1)) || gettext("This site has no connection to GitHub.")

  defp lacks(held, _ours, _others) when held in [nil, ""], do: nil

  defp lacks(held, ours, others) do
    case named(ours, held) do
      nil ->
        other(named(others, held)) ||
          gettext("This site has no connection \"{$name}\".", name: held)

      _ours ->
        nil
    end
  end

  defp named(connections, name), do: Enum.find(connections, &(to_string(&1.name) == name))

  defp other(nil), do: nil

  defp other(%{name: name, kind: kind}) do
    label =
      case Plugins.fetch(:connection_kinds, kind) do
        {:ok, module} -> module.info().label
        :error -> kind
      end

    gettext(~s("{$name}" is a connection of the kind "{$kind}".),
      name: to_string(name),
      kind: label
    )
  end

  defp github?(%{base_url: base}),
    do: is_binary(base) and URI.parse(base).host in ["github.com", "api.github.com"]

  @doc "Why no step of the site asks GitHub now: the site switched its coding agents off."
  @spec cannot(map()) :: String.t() | nil
  def cannot(context) do
    case Coding.on?(context[:site_id]) do
      true -> nil
      false -> gettext("The coding agents of this site are switched off, in Settings, Plugins.")
    end
  end

  @doc "Refuses settings whose `repository` is not written as `owner/name`."
  @spec check_repository(map()) :: {:ok, map()} | {:error, map()}
  def check_repository(%{repository: repository} = attrs) when is_binary(repository) do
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

  def check_repository(attrs), do: {:ok, attrs}

  @doc """
  What `question` answers, given the client of the connection the step's `settings` name
  (`MishkaAutomation.Coding.Hosts.GitHub.Api`), or the failure of the step.
  """
  @spec ask(map(), map(), (Api.client() -> {:ok, term()} | {:error, Api.failure()})) ::
          {:ok, term()} | {:error, %{message: String.t(), retryable: boolean()}}
  def ask(settings, context, question) do
    with nil <- cannot(context),
         {:ok, signed} <- signed(settings, context) do
      signed.connection
      |> Api.client(signed.attach, &heard(&1, &2, signed, context))
      |> question.()
      |> used(signed, context)
      |> answered()
    else
      {:error, reason} -> {:error, reason}
      sentence -> {:error, %{message: sentence, retryable: false}}
    end
  end

  @doc """
  `answer`, what GitHub said about a thing of `repository`: in a try in the sandbox `{:ok, :not_there}`
  when the repository is there and the thing is not, since a sample names one by a number it made up, so
  the step takes a sample of its own. Any other answer is handed back as it is.
  """
  @spec in_a_try({:ok, term()} | {:error, Api.failure()}, Api.client(), String.t(), map()) ::
          {:ok, term()} | {:error, Api.failure()}
  def in_a_try({:error, %{status: status}} = answer, client, repository, %{sandbox: true})
      when status in [404, 410] do
    case Repository.facts(client, repository) do
      {:ok, _there} -> {:ok, :not_there}
      {:error, _not_there_either} -> answer
    end
  end

  def in_a_try(answer, _client, _repository, _context), do: answer

  @doc "Why a step of a try in the sandbox takes a sample: `number` is no issue of `repository`."
  @spec no_such(String.t(), String.t() | pos_integer()) :: String.t()
  def no_such(repository, number) do
    plain(
      "default",
      gettext_noop("A sample answer: {$repository} has no issue {$number}."),
      repository: repository,
      number: "#" <> to_string(number)
    )
  end

  defp answered({:ok, answer}), do: {:ok, answer}
  defp answered({:error, failure}), do: {:error, Map.take(failure, [:message, :retryable])}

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
    Calls.record(signed.connection, answer, taken(answer, call), %{
      run_id: context[:run_id],
      workflow_id: signed[:workflow_id],
      step_id: context[:step_id],
      method: call.method,
      url: call.url,
      ms: call.ms
    })
  end

  defp taken({:ok, %{status: status}}, _call) when status in 200..299, do: {:ok, %{}}
  defp taken({:ok, %{status: 404}}, %{may_miss?: true}), do: {:ok, %{}}
  defp taken({:ok, %{status: status}}, _call), do: {:error, %{message: to_string(status)}}
  defp taken({_refused_or_error, sentence}, _call), do: {:error, %{message: sentence}}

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

  defp status({:ok, _answer}), do: 200
  defp status({:error, %{status: status}}), do: status
end
