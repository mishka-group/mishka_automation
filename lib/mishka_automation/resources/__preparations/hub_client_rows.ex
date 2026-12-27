# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.HubClientRows do
  @moduledoc """
  The reads of the MCP hub page's Clients (`MishkaAutomation.Resources.Fragments.HubClientAdmin`):
  the newest first, `connected: true` keeping only the clients connected now (not revoked, used in
  the last `MishkaAutomation.Resources.Fragments.HubClientAdmin.connected_minutes/0` minutes),
  `person` keeping one person's (whom they act as, One person's Agent access tab), `q` keeping
  those whose name or person every word of it finds, `first` reading only that many: the ones
  that still work first (not revoked, not ended), then the rest, each the most recently used
  first (the hub's Clients card), and what a row
  draws: whether it is connected now, whether its person is not on its MCP's list (`off_list`), how
  many calls it made today and whom it acts as, in one site as the reader may
  see them (`user_text`), on All sites (a master, no tenant) the account itself, since
  `user_text` reads in the site's tenant, which All sites has not.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  alias MishkaAutomation.Helpers.{Reads, Value}
  alias MishkaAutomation.HubClient
  alias MishkaAutomation.Resources.Fragments.HubClientAdmin

  @impl true
  def prepare(query, _opts, context) do
    query
    |> connected(Ash.Query.get_argument(query, :connected))
    |> person(Ash.Query.get_argument(query, :person))
    |> search(Ash.Query.get_argument(query, :q))
    |> newest(Ash.Query.get_argument(query, :first))
    |> Ash.Query.load([
      :connected_now,
      :off_list,
      :calls_today | who(query.tenant, context.actor)
    ])
  end

  @doc """
  `query` kept to the clients in `state`: `"connected"` (see the moduledoc), `"active"` (not
  revoked and not ended) or `"revoked"`; any other word keeps it as it is. A filter of the Clients
  table, so the table counts each state with its own filter.
  """
  @spec in_state(Ash.Query.t(), String.t() | nil) :: Ash.Query.t()
  def in_state(query, "connected"), do: connected(query, true)

  def in_state(query, "active"),
    do: Ash.Query.filter(query, is_nil(revoked_at) and ends_at > now())

  def in_state(query, "revoked"), do: Ash.Query.filter(query, not is_nil(revoked_at))
  def in_state(query, _all), do: query

  @doc """
  `query` kept to the clients of `kind`: `"key"` (access keys) or `"agent"` (agents signed in
  through OAuth); any other word keeps it as it is. The Clients table's hidden `kind` filter.
  """
  @spec of_kind(Ash.Query.t(), String.t() | nil) :: Ash.Query.t()
  def of_kind(query, "key"), do: Ash.Query.filter(query, kind == :key)
  def of_kind(query, "agent"), do: Ash.Query.filter(query, kind == :agent)
  def of_kind(query, _any), do: query

  @doc "`query` kept to the clients of the tool group `key`; no key keeps it as it is."
  @spec of_group(Ash.Query.t(), String.t() | nil) :: Ash.Query.t()
  def of_group(query, key) when is_binary(key) and key != "",
    do: Ash.Query.filter(query, group == ^key)

  def of_group(query, _none), do: query

  @counted [connected: "connected", active: "active", revoked: "revoked"]

  @doc """
  How many clients each chip of the Clients page shows, under the table's search: `""` for All and
  one for each state `in_state/2` knows, in one `Ash.aggregate/3` read. It is the State filter's
  `counts` function, which the table calls after each load and each burst of changes.
  """
  @spec state_counts(Ash.Query.t(), map()) :: %{String.t() => non_neg_integer()}
  def state_counts(query, %{current_user: user}) do
    aggregates = [
      {:all, :count}
      | Enum.map(@counted, fn {name, word} ->
          {name, :count, query: in_state(Ash.Query.new(HubClient), word)}
        end)
    ]

    counted =
      query
      |> Ash.Query.unset([:sort, :load])
      |> Ash.aggregate(aggregates, Reads.reader(user))
      |> Reads.counted()

    Map.new([
      {"", counted[:all] || 0}
      | Enum.map(@counted, fn {name, word} -> {word, counted[name] || 0} end)
    ])
  end

  defp connected(query, true) do
    since = DateTime.add(DateTime.utc_now(), -HubClientAdmin.connected_minutes() * 60, :second)
    Ash.Query.filter(query, is_nil(revoked_at) and last_used_at >= ^since)
  end

  defp connected(query, _all), do: query

  defp person(query, nil), do: query
  defp person(query, user_id), do: Ash.Query.filter(query, user_id == ^user_id)

  defp search(query, text), do: Reads.words(query, text, &word/2)

  defp word(word, query) do
    like = "%" <> Value.escape_like(word) <> "%"

    Ash.Query.filter(
      query,
      ilike(name, ^like) or ilike(user.email, ^like) or ilike(user.name, ^like)
    )
  end

  defp newest(query, first) when is_integer(first) and first > 0 do
    query
    |> Ash.Query.sort(
      works_now: :desc,
      last_used_at: :desc_nils_last,
      inserted_at: :desc,
      id: :desc
    )
    |> Ash.Query.limit(first)
    |> Ash.Query.after_action(fn _query, rows -> {:ok, Enum.take(rows, first)} end)
  end

  defp newest(query, _all), do: Ash.Query.sort(query, inserted_at: :desc, id: :desc)

  defp who(nil, %{site_id: nil}), do: [user: [:email, :name]]
  defp who(_site, _reader), do: [:user_text]
end
