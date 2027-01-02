# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.Reads do
  @moduledoc """
  Small pure functions for reading Ash data the way every page of the project does: who reads, and
  what a read gives back when it fails.
  """

  require Ash.Expr
  require Ash.Query

  alias Ash.Query.Operator.{Eq, In}
  alias Ash.Query.Ref

  @doc """
  The options of a read for one user: the user as actor and their site as tenant. A master's
  `site_id` is `nil`, which reads across sites.
  """
  @spec reader(%{site_id: term()}) :: [actor: term(), tenant: term()]
  def reader(user), do: [actor: user, tenant: user.site_id]

  @doc """
  A read of `resource` as the system, of the site `site_id` or of every site (nil), with the options its
  read takes: what a page counts for its reader, who was asked before whether they may open it. `every` is
  the resource's own read of every site.
  """
  @spec system(Ash.Resource.t(), String.t() | nil, atom()) :: {Ash.Query.t(), keyword()}
  def system(resource, site_id, every \\ :every_site)

  def system(resource, nil, every),
    do: {Ash.Query.for_read(resource, every, %{}, authorize?: false), [authorize?: false]}

  def system(resource, site_id, _every),
    do: {Ash.Query.new(resource), [tenant: site_id, authorize?: false]}

  @doc "`query` over every site, with what it loads of each row's own: a read that says who reads, as a master on All sites."
  @spec every_site(Ash.Query.t() | Ash.Resource.t()) :: Ash.Query.t()
  def every_site(query),
    do: Ash.Query.set_context(query, %{shared: %{private: %{multitenancy: :bypass_all}}})

  @doc """
  The counts an aggregate read gave, or an empty map when it failed.

      iex> MishkaAutomation.Helpers.Reads.counted({:ok, %{total: 3}})
      %{total: 3}
      iex> MishkaAutomation.Helpers.Reads.counted({:error, :nope})
      %{}
  """
  @spec counted({:ok, map()} | {:error, term()}) :: map()
  def counted({:ok, counts}), do: counts
  def counted({:error, _error}), do: %{}

  @doc """
  An aggregate's number as a whole number, as a person reads it: Postgres answers an average or a
  median as a `Decimal`; `nil` when there were no rows.

      iex> MishkaAutomation.Helpers.Reads.whole(Decimal.new("41.6"))
      42
      iex> MishkaAutomation.Helpers.Reads.whole(nil)
      nil
  """
  @spec whole(number() | Decimal.t() | nil) :: integer() | nil
  def whole(nil), do: nil
  def whole(number) when is_number(number), do: round(number)
  def whole(%Decimal{} = number), do: number |> Decimal.round() |> Decimal.to_integer()

  @doc """
  `query` kept to the rows whose time `field` is from `since` to `until`, each a `DateTime` or
  `nil` for no bound.
  """
  @spec within(Ash.Query.t(), atom(), DateTime.t() | nil, DateTime.t() | nil) :: Ash.Query.t()
  def within(query, field, since, until), do: query |> from(field, since) |> to(field, until)

  defp from(query, field, %DateTime{} = since),
    do: Ash.Query.filter(query, ^Ash.Expr.ref(field) >= ^since)

  defp from(query, _field, _since), do: query

  defp to(query, field, %DateTime{} = until),
    do: Ash.Query.filter(query, ^Ash.Expr.ref(field) <= ^until)

  defp to(query, _field, _until), do: query

  @doc """
  `query` kept by each of the first eight words of `text` in turn (`word.(word, query)`), as a
  search box reads what a person typed; no text keeps it as it is.
  """
  @spec words(Ash.Query.t(), String.t() | nil, (String.t(), Ash.Query.t() -> Ash.Query.t())) ::
          Ash.Query.t()
  def words(query, text, word) when is_binary(text),
    do: text |> String.split() |> Enum.take(8) |> Enum.reduce(query, word)

  def words(query, _text, _word), do: query

  @doc """
  The ids `query` names its rows by, nil when it names none: how a table over
  `Ash.DataLayer.Simple` reads single rows again.
  """
  @spec ids(Ash.Query.t()) :: [term()] | nil
  def ids(%{filter: nil}), do: nil

  def ids(%{filter: filter}) do
    Ash.Filter.find_value(filter, fn
      %In{left: %Ref{attribute: %{name: :id}}, right: ids} -> Enum.to_list(ids)
      %Eq{left: %Ref{attribute: %{name: :id}}, right: id} -> [id]
      _other -> nil
    end)
  end

  @doc """
  `query`, a read over `Ash.DataLayer.Simple`, with the rows of the page it asks for: `read` is called once
  with the page's offset and a limit, one row more than the page, which tells whether another follows
  (`most` of them where the query names no page). Call it in a `before_action`, where the page is known. The
  rows keep the order they were read in only by a field the query sorts by.
  """
  @spec page_rows(Ash.Query.t(), pos_integer(), (non_neg_integer(), pos_integer() -> [struct()])) ::
          Ash.Query.t()
  def page_rows(query, most, read) do
    page = query.page || []
    rows = read.(page[:offset] || 0, (page[:limit] || most) + 1)

    query
    |> Ash.DataLayer.Simple.set_data(rows)
    |> from_first(page)
  end

  # The rows handed over start at the page that was asked for.
  defp from_first(query, []), do: query
  defp from_first(query, page), do: Ash.Query.page(query, Keyword.put(page, :offset, 0))

  @doc """
  How many rows of `resource` an aggregate read finds `filter` true of, as a sum of 1 for each (nil
  of no rows). It is one of the read's own numbers whatever `filter` asks: a `:count` whose filter
  holds an `exists` is a query of its own.
  """
  @spec share(Ash.Resource.t(), atom(), Ash.Expr.t()) :: Ash.Query.Aggregate.t()
  def share(resource, name, filter),
    do: total(resource, name, Ash.Expr.expr(if ^filter, do: 1, else: 0))

  @doc "What the whole number `value`, an expression, sums up to over the rows of `resource` an aggregate read finds (nil of no rows)."
  @spec total(Ash.Resource.t(), atom(), Ash.Expr.t()) :: Ash.Query.Aggregate.t()
  def total(resource, name, value) do
    {:ok, one} =
      Ash.Query.Calculation.new(
        name,
        Ash.Resource.Calculation.Expression,
        [expr: value],
        :integer,
        []
      )

    Ash.Query.Aggregate.new!(resource, name, :sum, field: one)
  end

  @doc """
  The name of one count of an aggregate read, which `Ash.aggregate/3` takes only as an atom:
  `prefix` and `part` joined by `_`. `part` is a value the code itself lists (a state, a level, a
  kind) or a position in a list it read, never text a person typed, so the atoms it makes are as
  few as those values; that is why the one interpolation here is Sobelow's to skip, and every
  count's name is made here.

      iex> MishkaAutomation.Helpers.Reads.key(:level, :error)
      :level_error
      iex> MishkaAutomation.Helpers.Reads.key(:alert, 2)
      :alert_2
  """
  @spec key(atom(), atom() | non_neg_integer()) :: atom()
  # sobelow_skip ["DOS.BinToAtom"]
  def key(prefix, part)
      when is_atom(prefix) and (is_atom(part) or (is_integer(part) and part >= 0)),
      do: :"#{prefix}_#{part}"
end
