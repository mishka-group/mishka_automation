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

  require Ash.Query

  alias MishkaAutomation.Coding.Tasks
  alias MishkaAutomation.{CodingTask, Connection, Plugins}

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

  @doc "The code host of `task` with the site's connection to it, or why there is none. One query."
  @spec host(CodingTask.t()) :: {:ok, module(), Connection.t()} | {:error, String.t()}
  def host(task) do
    hosts = Map.new(Plugins.all(:coding_hosts), &{&1.info().connection_kind, &1})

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
