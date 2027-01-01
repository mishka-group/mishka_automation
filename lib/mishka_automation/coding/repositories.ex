# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Repositories do
  @moduledoc """
  Where the repository of a coding task is (#24): the code host that keeps it, the site's connection
  to that host, the address a machine clones it from, and the commit the work starts from.

  The site names the commit, never an agent: a commit of somebody's copy can be reached through the
  repository it was copied from, and what it holds would be in no diff a person reads. A task that
  was made without one gets the last commit of the repository's first branch, once, and keeps it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Coding.{Host, Tasks}
  alias MishkaAutomation.{CodingTask, Connection, Plugins}
  alias MishkaAutomation.Engine.Lines

  # The letters of a text and of its comments that go on.
  @most 20_000

  @typedoc "A place work can start from. `url` holds no credential: a machine signs in with its own."
  @type place :: %{url: String.t(), base: String.t(), host: module(), connection: Connection.t()}

  @doc "The place of `task` with the task, which knows its commit from now on; or why there is none."
  @spec place(CodingTask.t()) :: {:ok, CodingTask.t(), place()} | {:error, String.t()}
  def place(%{repository: repository} = task) when is_binary(repository) do
    with {:ok, host, connection} <- host(task),
         {:ok, url} <- host.address(connection, repository),
         {:ok, task} <- based(task, host, connection) do
      {:ok, task, %{url: url, base: task.base, host: host, connection: connection}}
    end
  end

  def place(_no_repository), do: {:error, gettext("This task has no repository.")}

  defp based(%{base: base} = task, _host, _connection) when is_binary(base), do: {:ok, task}

  defp based(task, host, connection) do
    with {:ok, %{sha: sha}} <- host.commit(connection, task.repository, nil),
         do: Tasks.act(task, :start_from, %{base: sha})
  end

  @typedoc "The words of an issue as they go on: what reads like a key taken out, cut to what an agent is given."
  @type words :: %{
          title: String.t(),
          body: String.t(),
          comments: String.t(),
          url: String.t(),
          outside?: boolean()
        }

  @doc """
  What `reference`, an issue's number or its address, asks for in the repository of `task`, which may be
  one that is not made yet, read with the site's connection; `:unread` when the site has no connection to
  ask with. One query and the host's answer.
  """
  @spec work(map(), String.t()) :: {:ok, words()} | {:error, String.t()} | :unread
  def work(%{repository: repository} = task, reference) do
    case host(task) do
      {:ok, host, connection} ->
        with {:ok, work} <- host.work(connection, repository, reference), do: {:ok, words(work)}

      {:error, _no_connection} ->
        :unread
    end
  end

  @doc "The words of `work`, what a code host said an issue asks for. Of many comments the newest stay."
  @spec words(Host.work()) :: words()
  def words(work) do
    comments = Enum.map_join(work.comments, "\n\n", &"#{&1.by}:\n#{&1.text}")

    %{
      title: work.title |> Lines.received_text() |> String.slice(0, 300),
      body: work.body |> Lines.received_text() |> String.slice(0, @most),
      comments: comments |> Lines.received_text() |> String.slice(-@most..-1//1),
      url: work.url,
      outside?: work.outside?
    }
  end

  @doc "The code host `connection` signs in to, or that it signs in to none."
  @spec host_of(Connection.t()) :: {:ok, module()} | {:error, String.t()}
  def host_of(%{kind: kind, name: name}) do
    with :error <- Map.fetch(hosts(), kind) do
      {:error,
       plain(
         "default",
         gettext_noop("The connection \"{$name}\" leads to no place code is kept."),
         name: to_string(name)
       )}
    end
  end

  defp hosts, do: Map.new(Plugins.all(:coding_hosts), &{&1.info().connection_kind, &1})

  @doc "Whether connections of `kind` lead to a code host."
  @spec host_kind?(String.t()) :: boolean()
  def host_kind?(kind), do: Map.has_key?(hosts(), kind)

  @doc """
  The connections to a code host that a person may pick, `{name, name}`. The person is the `:actor` of
  `context`, on its `:site_id`; `kinds` narrows them to some hosts. One query, none without a site.
  """
  @spec connections(map(), [String.t()] | nil) :: [{String.t(), String.t()}]
  def connections(context, kinds \\ nil)

  def connections(%{site_id: site_id, actor: actor}, kinds) when is_binary(site_id) do
    query = Ash.Query.filter(Connection, kind in ^(kinds || Map.keys(hosts())))

    [tenant: site_id, actor: actor, query: query]
    |> MishkaAutomation.list_sendable_connections()
    |> case do
      {:ok, connections} -> Enum.map(connections, &{to_string(&1.name), to_string(&1.name)})
      {:error, _not_allowed} -> []
    end
  end

  def connections(_no_site, _kinds), do: []

  @doc """
  The connections a Setup form offers, with the one the step names when it is none of them, so the box
  shows what is saved.
  """
  @spec offered(map()) :: [{String.t(), String.t()}]
  def offered(%{defaults: %{site_id: _site_id, actor: _actor} = defaults}) do
    offered = connections(defaults)

    case Map.get(defaults, :connection) do
      name when is_binary(name) and name != "" ->
        gone =
          dgettext(
            "mishka_gervaz",
            "{$name} (no connection to a code host has this name here)",
            name: name
          )

        Enum.uniq_by(offered ++ [{gone, name}], &elem(&1, 1))

      _none ->
        offered
    end
  end

  def offered(_state), do: []

  @doc """
  The code host of `task`, which may be one that is not made yet, with the site's connection to it, or why there
  is none. One query.
  """
  @spec host(
          CodingTask.t()
          | %{
              site_id: String.t(),
              project_id: String.t(),
              connection_id: String.t() | nil
            }
        ) :: {:ok, module(), Connection.t()} | {:error, String.t()}
  def host(task) do
    hosts = hosts()

    Connection
    |> Ash.Query.filter(kind in ^Map.keys(hosts))
    # What is one person's own is nobody else's to use.
    |> Ash.Query.filter(who == :site or (who == :projects and ^task.project_id in project_ids))
    |> named(task.connection_id)
    |> Ash.Query.limit(2)
    |> Ash.read!(tenant: task.site_id, authorize?: false)
    |> case do
      [connection] -> {:ok, Map.fetch!(hosts, connection.kind), connection}
      none_or_more -> {:error, missing(none_or_more, task)}
    end
  end

  @doc """
  The key of `repository` among those of every code host: the name of the host, then the repository, such as
  `github.com/owner/name`. Two hosts may each have a repository of one name. Nil when the host gives it no address.
  """
  @spec key(module(), Connection.t(), String.t()) :: String.t() | nil
  def key(host, connection, repository) do
    with {:ok, url} <- host.address(connection, repository),
         %URI{host: name, port: port} when is_binary(name) <- URI.parse(url) do
      String.downcase(name) <>
        if(port in [nil, 443], do: "", else: ":#{port}") <> "/" <> repository
    else
      _no_address -> nil
    end
  end

  @doc """
  `key/3` of the repository of `task`, which may be one that is not made yet; nil for a task with none, and for one
  nobody can say the host of: the site has no connection to it, or several and the task names none. One query, none
  for a task without a repository.
  """
  @spec key_of(map()) :: String.t() | nil
  def key_of(%{repository: repository} = task) when is_binary(repository) and repository != "" do
    case host(task) do
      {:ok, host, connection} -> key(host, connection, repository)
      {:error, _nobody_knows} -> nil
    end
  end

  def key_of(_no_repository), do: nil

  @doc """
  `key/3` of each of `named`, a connection of `site_id` by its name and a repository, as steps name them. Those of no
  such connection are left out. One query, none for none.
  """
  @spec keys(String.t(), [{String.t(), String.t()}]) :: %{
          optional({String.t(), String.t()}) => String.t()
        }
  def keys(_site_id, []), do: %{}

  def keys(site_id, named) do
    hosts = hosts()
    names = for {name, _repository} <- named, uniq: true, do: name

    connections =
      Connection
      |> Ash.Query.filter(kind in ^Map.keys(hosts) and name in ^names)
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Map.new(&{folded(&1.name), &1})

    for {name, repository} = one <- named,
        connection = connections[folded(name)],
        key = key(hosts[connection.kind], connection, repository),
        into: %{},
        do: {one, key}
  end

  defp folded(name), do: name |> to_string() |> String.downcase()

  defp named(query, nil), do: query
  defp named(query, id), do: Ash.Query.filter(query, id == ^id)

  defp missing([], %{connection_id: id}) when is_binary(id),
    do:
      gettext(
        "The connection of this task is gone, or is not for its project any more. Make the task again with another one."
      )

  defp missing([], _task) do
    gettext(
      "This site has no connection to the place its code is kept. Add one in Connections, of the kind GitHub for example."
    )
  end

  defp missing(_more, _task) do
    gettext(
      "This site has more than one connection to the place its code is kept. Make the task again and pick one."
    )
  end
end
