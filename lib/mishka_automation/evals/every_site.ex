# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.EverySite do
  @moduledoc """
  The packs of checks of every site (#420), for a master who shows them all: what each site changed on the
  packs plugins bring, the packs sites made, and the checks that need a look, each with its site.

  Everything is read as the system, so a caller asks first whether the reader is a master. The number of
  queries never grows with the number of sites.
  """

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias MishkaAutomation.{CheckPack, Finding, Plugins, StepCheck}
  alias MishkaAutomation.Evals.{CheckHealth, Packs}
  alias MishkaAutomation.Helpers.Reads
  alias MishkaCmsCore.Runtime.States.SiteState

  # How many checks are counted by one read, of the 1,664 numbers Postgres lists at most.
  @at_once 500
  # How many checks of sites one look reads, and how many of them it opens the packs of.
  @groups 10_000
  @cared 200

  @typedoc """
  Of a pack a plugin brings: how many active `sites` there are, on how many it is `off`, on how many it has
  checks of their own (`added`), and for each of its checks on how many sites it is not on in Light and in
  Standard though its pack has it there, and on how many it only writes down (`note`).
  """
  @type spread :: %{
          sites: non_neg_integer(),
          off: non_neg_integer(),
          added: non_neg_integer(),
          checks: %{String.t() => %{atom() => non_neg_integer()}}
        }

  @typedoc "A pack of one site."
  @type own :: %{pack: Packs.t(), site_id: String.t()}

  @typedoc "A check that needs a look, with its site."
  @type care :: %{
          site_id: String.t(),
          pack: Packs.t(),
          check: Packs.check(),
          flag: CheckHealth.flag(),
          numbers: CheckHealth.numbers()
        }

  @doc "How the sites changed each pack of `packs`, by its key: one query for the first #{@at_once} checks."
  @spec spread([Packs.t()]) :: %{String.t() => spread()}
  def spread(packs) do
    sites = length(SiteState.get_active_sites())
    checks = for pack <- packs, check <- pack.checks, do: {pack.key, check.id}
    of_packs = packs |> Enum.with_index() |> Enum.flat_map(&of_pack/1) |> changed(packs)

    of_checks =
      for some <- Enum.chunk_every(checks, @at_once),
          some = Enum.with_index(some),
          counts = some |> Enum.flat_map(&of_check/1) |> changed(packs),
          {check, n} <- some,
          into: %{},
          do: {check, Map.new([:light, :standard, :note], &{&1, counts[Reads.key(&1, n)]})}

    for {pack, n} <- Enum.with_index(packs), into: %{} do
      {pack.key,
       %{
         sites: sites,
         off: of_packs[Reads.key(:off, n)],
         added: of_packs[Reads.key(:added, n)],
         checks: Map.new(pack.checks, &{&1.id, of_checks[{pack.key, &1.id}]})
       }}
    end
  end

  defp changed(aggregates, packs) do
    keys = Enum.map(packs, & &1.key)
    {rows, opts} = Reads.system(CheckPack, nil)

    rows
    |> Ash.Query.filter(key in ^keys and site.active == true)
    |> Ash.aggregate!(aggregates, opts)
  end

  defp of_pack({%{key: key}, n}) do
    of = Ash.Query.filter(CheckPack, key == ^key)

    [
      {Reads.key(:off, n), :count, query: Ash.Query.filter(of, not is_nil(off_at))},
      {Reads.key(:added, n), :count,
       query: Ash.Query.filter(of, fragment("cardinality(?) > 0", checks))}
    ]
  end

  defp of_check({{key, id}, n}) do
    of = Ash.Query.filter(CheckPack, key == ^key)
    from = expr(fragment("?->?->>'from'", overrides, ^id))

    [
      {Reads.key(:light, n), :count,
       query: Ash.Query.filter(of, not is_nil(off_at) or ^from in ["standard", "strict"])},
      {Reads.key(:standard, n), :count,
       query: Ash.Query.filter(of, not is_nil(off_at) or ^from == "strict")},
      {Reads.key(:note, n), :count,
       query: Ash.Query.filter(of, not is_nil(fragment("?->?->>'when_fails'", overrides, ^id)))}
    ]
  end

  @doc """
  On how many sites `check` is on in `profile`, of a pack with this `spread`.

      iex> spread = %{sites: 46, off: 2, added: 0, checks: %{"text.links" => %{light: 9, standard: 5, note: 0}}}
      iex> MishkaAutomation.Evals.EverySite.on(spread, %{id: "text.links", from: :light}, :standard)
      41
      iex> MishkaAutomation.Evals.EverySite.on(spread, %{id: "text.links", from: :light}, :strict)
      44
      iex> MishkaAutomation.Evals.EverySite.on(spread, %{id: "text.links", from: :strict}, :light)
      0
  """
  @spec on(spread(), %{:id => String.t(), :from => atom(), optional(atom()) => term()}, atom()) ::
          non_neg_integer()
  def on(%{sites: sites, off: off, checks: checks}, %{id: id} = check, profile) do
    case {Packs.on?(check, profile), profile} do
      {false, _profile} -> 0
      {true, :strict} -> max(sites - off, 0)
      {true, _earlier} -> max(sites - checks[id][profile], 0)
    end
  end

  @doc "How many checks the sites added to packs and to their own: one query."
  @spec added() :: non_neg_integer()
  def added do
    {rows, opts} = Reads.system(CheckPack, nil)
    sum = Reads.total(CheckPack, :added, expr(fragment("cardinality(?)", checks)))
    Ash.aggregate!(rows, [sum], opts).added || 0
  end

  @doc """
  The page `page` of the packs sites made, the newest first, `size` at a time, of those whose name or a
  check of theirs holds each word of `q`, and how many there are: one read with its count.
  """
  @spec made(String.t() | nil, pos_integer(), pos_integer()) :: %{
          rows: [own()],
          count: non_neg_integer()
        }
  def made(q, page, size) do
    {rows, opts} = Reads.system(CheckPack, nil)

    %{results: rows, count: count} =
      rows
      |> Ash.Query.filter(not is_nil(name))
      |> Reads.words(q, &holds/2)
      |> Ash.Query.sort(inserted_at: :desc, id: :desc)
      |> Ash.read!([page: [limit: size, offset: (page - 1) * size, count: true]] ++ opts)

    %{rows: Enum.map(rows, &%{pack: Packs.of_row(&1), site_id: &1.site_id}), count: count}
  end

  defp holds(word, query) do
    like = "%" <> String.replace(word, ["\\", "%", "_"], &("\\" <> &1)) <> "%"
    said = String.downcase(word)

    named =
      for grader <- Plugins.all(:checks),
          String.contains?(String.downcase(grader.info().label), said),
          do: Plugins.key(grader)

    Ash.Query.filter(
      query,
      ilike(name, ^like) or
        fragment(
          "EXISTS (SELECT 1 FROM unnest(?) AS one WHERE one->>'name' ILIKE ? OR one->>'check' = ANY(?::text[]))",
          checks,
          ^like,
          ^named
        )
    )
  end

  @doc "The pack `key` as each site of `site_ids` has it, by its site: one query, none for no site."
  @spec at(String.t(), [String.t()]) :: %{String.t() => Packs.t()}
  def at(_key, []), do: %{}

  def at(key, site_ids) do
    rows = Map.new(rows([key], site_ids), &{&1.site_id, Packs.of_row(&1)})
    brought = Packs.brought([key])[key]
    for id <- site_ids, pack = rows[id] || brought, into: %{}, do: {id, pack}
  end

  @doc "The packs `keys` by their key, whichever site made them, and those plugins bring as they bring them; one that is gone is left out. One query."
  @spec fetch([String.t()]) :: %{String.t() => Packs.t()}
  def fetch(keys) do
    {rows, opts} = Reads.system(CheckPack, nil)

    rows
    |> Ash.Query.filter(key in ^keys and not is_nil(name))
    |> Ash.read!(opts)
    |> Map.new(&{&1.key, Packs.of_row(&1)})
    |> Map.merge(Packs.brought(keys))
  end

  @doc "The site the pack `key` was made on, or nil. One query."
  @spec site_of(String.t()) :: String.t() | nil
  def site_of(key) do
    {rows, opts} = Reads.system(CheckPack, nil)

    rows
    |> Ash.Query.filter(key == ^key and not is_nil(name))
    |> Ash.Query.select([:id, :site_id])
    |> Ash.read_first!(opts)
    |> then(&(&1 && &1.site_id))
  end

  defp rows(keys, site_ids) do
    {rows, opts} = Reads.system(CheckPack, nil)
    rows |> Ash.Query.filter(key in ^keys and site_id in ^site_ids) |> Ash.read!(opts)
  end

  @doc """
  The checks of every site that need a look (`MishkaAutomation.Evals.CheckHealth.flag/3`), by what weighs most, the
  first #{@cared}: four queries, over the last 30 days.
  """
  @spec care() :: [care()]
  def care do
    since = DateTime.add(DateTime.utc_now(), -CheckHealth.days(), :day)
    unsteady = unsteady(since)

    asked(since)
    |> Map.merge(found(since), fn _check, asked, found -> Map.merge(asked, found) end)
    |> Enum.map(fn {check, counts} ->
      {check, Map.merge(CheckHealth.none(), counts), MapSet.member?(unsteady, check)}
    end)
    |> stand_out()
  end

  # The packs of those that stand out by their numbers alone are read, and then asked again with what the
  # site has set on the check.
  defp stand_out(counted) do
    some =
      for(
        {check, numbers, unsteady?} <- counted,
        flag = CheckHealth.flag(numbers, %{when_fails: "hold"}, unsteady?),
        do: {{check, numbers, unsteady?}, flag}
      )
      |> Enum.sort_by(fn {{_check, numbers, _unsteady?}, flag} -> weight(flag, numbers) end)
      |> Enum.take(@cared)
      |> Enum.map(&elem(&1, 0))

    packs = packs(some)

    for(
      {{site_id, entry}, numbers, unsteady?} <- some,
      {key, id} = Packs.of_entry(entry),
      %{off: nil} = pack <- [packs[{site_id, key}]],
      check <- pack.checks,
      check.id == id,
      flag = CheckHealth.flag(numbers, check, unsteady?),
      do: %{site_id: site_id, pack: pack, check: check, flag: flag, numbers: numbers}
    )
    |> Enum.sort_by(&weight(&1.flag, &1.numbers))
  end

  defp weight(flag, numbers), do: {CheckHealth.rank(flag), -numbers.asked}

  defp packs([]), do: %{}

  defp packs(some) do
    of =
      for {{site_id, entry}, _numbers, _unsteady?} <- some, uniq: true, do: {site_id, key(entry)}

    {site_ids, keys} = Enum.unzip(of)
    rows = Map.new(rows(keys, site_ids), &{{&1.site_id, &1.key}, Packs.of_row(&1)})
    brought = Packs.brought(keys)
    Map.new(of, fn {_site_id, key} = one -> {one, rows[one] || brought[key]} end)
  end

  defp key(entry), do: entry |> Packs.of_entry() |> elem(0)

  # One row for each site and what its checks were asked in, with the numbers of all of them.
  defp asked(since) do
    since
    |> answers()
    |> Ash.Query.calculate(
      :asked,
      :integer,
      expr(fragment("count(*) OVER (PARTITION BY ?, ?)", site_id, asked_in))
    )
    |> Ash.Query.calculate(
      :failed,
      :integer,
      expr(
        fragment(
          "count(*) FILTER (WHERE ? = 'fail' AND ? = 1) OVER (PARTITION BY ?, ?)",
          status,
          round,
          site_id,
          asked_in
        )
      )
    )
    |> Ash.Query.calculate(
      :unknown,
      :integer,
      expr(
        fragment(
          "count(*) FILTER (WHERE ? = 'no_result') OVER (PARTITION BY ?, ?)",
          status,
          site_id,
          asked_in
        )
      )
    )
    |> Ash.Query.calculate(
      :ms,
      :integer,
      expr(fragment("coalesce(sum(?) OVER (PARTITION BY ?, ?), 0)", ms, site_id, asked_in))
    )
    |> Ash.Query.calculate(
      :cost,
      :decimal,
      expr(fragment("sum(?) OVER (PARTITION BY ?, ?)", cost, site_id, asked_in))
    )
    |> together([:asked, :failed, :unknown, :ms, :cost])
  end

  defp answers(since) do
    {rows, _opts} = Reads.system(StepCheck, nil)

    Ash.Query.filter(
      rows,
      not is_nil(pack) and inserted_at >= ^since and run.sandbox == false and status != :skipped
    )
  end

  defp found(since) do
    {rows, _opts} = Reads.system(Finding, nil)

    rows
    |> Ash.Query.filter(not is_nil(pack) and last_at >= ^since)
    |> Ash.Query.calculate(
      :found,
      :integer,
      expr(fragment("count(*) OVER (PARTITION BY ?, ?)", site_id, asked_in))
    )
    |> Ash.Query.calculate(
      :overruled,
      :integer,
      expr(
        fragment(
          "count(*) FILTER (WHERE ? IS NOT NULL OR ? = 'let_through') OVER (PARTITION BY ?, ?)",
          known_at,
          over_why,
          site_id,
          asked_in
        )
      )
    )
    |> together([:found, :overruled])
  end

  # A check asked in two packs at once counts for both, and again with the rows of each alone.
  defp together(query, names) do
    for row <- groups(query),
        entry <- row.asked_in,
        Packs.of_entry(entry) != nil,
        reduce: %{} do
      all ->
        counts = Map.take(row.calculations, names)
        Map.update(all, {row.site_id, entry}, counts, &plus(&1, counts))
    end
  end

  defp plus(a, b), do: Map.merge(a, b, fn _name, a, b -> add(a, b) end)

  defp add(nil, b), do: b
  defp add(a, nil), do: a
  defp add(%Decimal{} = a, b), do: Decimal.add(a, b)
  defp add(a, b), do: a + b

  # The same version of it said yes and no of the same work.
  defp unsteady(since) do
    rows =
      since
      |> answers()
      |> Ash.Query.filter(status == :fail and not is_nil(work))
      |> Ash.Query.filter(^said_yes(since))
      |> groups()

    for row <- rows, entry <- row.asked_in, into: MapSet.new(), do: {row.site_id, entry}
  end

  defp said_yes(since) do
    expr(
      exists(
        StepCheck,
        site_id == parent(site_id) and check == parent(check) and status == :pass and
          inserted_at >= ^since and work == parent(work) and
          check_version == parent(check_version) and asked_in == parent(asked_in) and
          run.sandbox == false
      )
    )
  end

  defp groups(query) do
    query
    |> Ash.Query.select([:id, :site_id, :asked_in])
    |> Ash.Query.distinct([:site_id, :asked_in])
    |> Ash.Query.limit(@groups)
    |> Ash.read!(authorize?: false, page: false)
  end
end
