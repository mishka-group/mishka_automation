# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Numbers do
  @moduledoc """
  How much the MCP hub is used on one site, read from its call log (`MishkaAutomation.HubCall`)
  in one query: the calls today, how many were answered (`ok`), how many asked a person first,
  how many were refused or failed, and the calls in each of the last 24 hours. The shape is
  `MishkaAutomation.Tools.Use.numbers/3`'s, so a tool's page adds its hub calls to its step calls.

      Hub.Numbers.of(site.id)                         #=> every call of the site
      Hub.Numbers.of(site.id, tool: "blog:blog_post:read")
      Hub.Numbers.of(site.id, client_id: client.id)

  The day is UTC. A site of nil (a master on All sites) has nothing to count.
  """

  require Ash.Query

  alias MishkaAutomation.HubCall

  @type numbers :: %{
          calls: non_neg_integer(),
          answered: non_neg_integer(),
          asked: non_neg_integer(),
          refused: non_neg_integer(),
          bars: [non_neg_integer()]
        }

  @doc "The numbers of a hub nobody called."
  @spec none() :: numbers()
  def none, do: %{calls: 0, answered: 0, asked: 0, refused: 0, bars: List.duplicate(0, 24)}

  @doc "The numbers of `site_id`'s calls, of one `tool:` or one `client_id:` when given. One query."
  @spec of(String.t() | nil, keyword(), DateTime.t()) :: {:ok, numbers()} | {:error, term()}
  def of(site_id, by \\ [], now \\ DateTime.utc_now())
  def of(nil, _by, _now), do: {:ok, none()}

  def of(site_id, by, now) do
    today = %{now | hour: 0, minute: 0, second: 0, microsecond: {0, 6}}
    first = %{now | minute: 0, second: 0, microsecond: {0, 6}} |> DateTime.add(-23, :hour)
    from = if DateTime.before?(first, today), do: first, else: today

    HubCall
    |> Ash.Query.filter(inserted_at >= ^from)
    |> narrowed(by)
    |> Ash.aggregate(aggregates(today, first), tenant: site_id, authorize?: false)
    |> case do
      {:ok, counts} -> {:ok, numbers(counts)}
      {:error, error} -> {:error, error}
    end
  end

  defp narrowed(query, tool: tool), do: Ash.Query.filter(query, tool == ^tool)
  defp narrowed(query, client_id: id), do: Ash.Query.filter(query, client_id == ^id)
  defp narrowed(query, _all), do: query

  defp aggregates(today, first) do
    of_today = Ash.Query.filter(HubCall, inserted_at >= ^today)

    [
      {:calls, :count, query: of_today},
      {:answered, :count, query: Ash.Query.filter(of_today, outcome == :ok)},
      {:asked, :count, query: Ash.Query.filter(of_today, not is_nil(card_id))},
      {:refused, :count, query: Ash.Query.filter(of_today, outcome in [:refused, :failed])}
    ] ++ for(hour <- 0..23, do: bar(first, hour))
  end

  defp bar(first, hour) do
    from = DateTime.add(first, hour, :hour)
    to = DateTime.add(from, 1, :hour)

    {{:hour, hour}, :count,
     query: Ash.Query.filter(HubCall, inserted_at >= ^from and inserted_at < ^to)}
  end

  defp numbers(counts),
    do: %{
      calls: counts[:calls] || 0,
      answered: counts[:answered] || 0,
      asked: counts[:asked] || 0,
      refused: counts[:refused] || 0,
      bars: for(hour <- 0..23, do: Map.get(counts, {:hour, hour}) || 0)
    }
end
