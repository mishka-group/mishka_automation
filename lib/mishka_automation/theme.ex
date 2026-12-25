# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme do
  @moduledoc """
  Copies a theme from one site to another (#215, ADR 0054): its stylesheets, components, layouts,
  pages and the rest (`MishkaAutomation.Theme.Part`, one plugin a part), as one bundle in which
  every link is a name.

  An agent connected to the MCP of both sites does it with five tools
  (`MishkaAutomation.Theme.Agent`), and the two sites may be on two servers:

    1. `export/3` on the first site: the bundle (`MishkaAutomation.Theme.Bundle`), with what was
       left out and why. It writes nothing.
    2. `compare/4` on the second: what the bundle would create, change, leave and cannot write,
       item by item (`MishkaAutomation.Theme.Compare`). It writes nothing.
    3. `bring/4`: the same check, and the bundle is held (`MishkaAutomation.ThemeImport`). Nothing
       of it is on the site. A large theme comes in more than one call, each added to the same
       import.
    4. `publish/4`: always asks a person first, on a card that names every change (`card/2`). All
       of it is written in one transaction, or nothing (`MishkaAutomation.Theme.Write`).
    5. `undo/4`: asks a person first and takes all of it back, or nothing.

  Everything is done as the person the agent works for, by the CMS's own actions: a part they may
  not read is not in the bundle and is named, one they may not write is blocked and named. A master
  works on the site the call names.

  ## What never travels

  Ids, people, preview addresses, code signatures and timestamps; a value that looks like a secret,
  and a value that holds an id of the site (`MishkaAutomation.Theme.Carry`), each left out and
  named; the bytes of a file (its name travels, and the import asks for it in the other site's
  Media); drafts; and the site's settings, of which the languages and the way addresses are written
  are only compared.

  A bundle is data from outside: its size, depth, parts and fields are checked
  (`MishkaAutomation.Theme.Bundle`), and its rows are written as an agent's, so the core's own rule
  holds: an agent brings no Elixir and only the HEEx the core allows it
  (`MishkaCmsCore.Runtime.AgentHeex`). A part that has some is blocked, and a person copies it.

  ## Telemetry

  `[:mishka_cms, :automation_theme, :export | :compare | :import | :publish | :undo]`, a span each
  (`:start`, `:stop`, `:exception`) with the metadata `:site_id`, and on `:stop` `:result` (`:ok` or
  `:error`) and `:items`, how many items it held.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Theme.{Bundle, Carry, Compare, Cut, Part, Read, Write}
  alias MishkaAutomation.ThemeImport
  alias MishkaCmsCore.Localized

  @telemetry [:mishka_cms, :automation_theme]
  # The names one line of an answer or a refusal spells out.
  @spelled 20

  @doc "The telemetry prefix (see the moduledoc)."
  @spec telemetry_event() :: [atom()]
  def telemetry_event, do: @telemetry

  @doc """
  The theme of the site `site_id` as `actor` may read it. `opts`: `:parts`, the keys of the parts
  (every one when none), `:names`, only the rows of these names, and `:most`, the bytes its reader
  can take. A bundle over it or over the limits is refused with the way to take it in pieces, never
  cut: half a bundle would write half a theme.

  With `:after` it answers `{bundle, next}`, one piece of at most `:most` bytes: `""` for the first,
  then the `next` of the one before, nil after the last (`MishkaAutomation.Theme.Cut`).
  """
  @spec export(String.t(), map(), keyword()) ::
          {:ok, map()} | {:ok, {map(), String.t() | nil}} | {:error, String.t()}
  def export(site_id, actor, opts \\ []) do
    measured(:export, site_id, fn ->
      with {:ok, parts} <- asked(opts[:parts]),
           {:ok, site} <- found(Read.site(site_id)) do
        parts
        |> Enum.map(&{&1, Read.rows(&1, site_id, actor, names: opts[:names])})
        |> bundled(site, actor)
        |> taken(opts[:after], opts[:most])
      end
    end)
  end

  defp bundled(read, site, actor) do
    forbidden = for {part, :forbidden} <- read, do: left(part, nil, nil, not_yours())
    rows = for {part, {:ok, rows}} <- read, do: {part, rows}
    carried(site, rows, forbidden, Read.ground(site, rows, actor))
  end

  defp taken(bundle, nil, most), do: bundle |> fits() |> readable(most)

  defp taken(bundle, last, most) do
    with {:ok, piece, next} <- Cut.piece(bundle, last, most || Bundle.limits()[:call_bytes]),
         {:ok, piece} <- fits(piece),
         do: {:ok, {piece, next}}
  end

  @doc """
  What `bundle` would change on the site `site_id`, written by `actor`: `items` (each `create`,
  `update` with its fields, or `blocked` with why), the names that are the `same`, the `counts`,
  the `missing` components, and the `settings` next to this site's.
  """
  @spec compare(String.t(), map(), map(), map() | nil) :: {:ok, map()} | {:error, String.t()}
  def compare(site_id, actor, bundle, shared \\ nil) do
    measured(:compare, site_id, fn ->
      with {:ok, bundle} <- Bundle.read(bundle),
           {:ok, plan} <- Compare.plan(bundle, site_id, actor, check: true, shared: shared),
           do: {:ok, said(plan)}
    end)
  end

  @doc """
  Checks `bundle` as `compare/4` and holds what it changes, to be published as one import. `opts`:
  `:import_id` names an import of the same person that is still held: the new one holds both and
  takes its place, under a new id, so what a person approved is never added to; and `:leave_blocked`
  leaves the blocked items out, each named, those of the calls before with them, and the card says
  which; without it one blocked item refuses all of it.
  """
  @spec bring(String.t(), map(), map(), keyword()) :: {:ok, map()} | {:error, String.t()}
  def bring(site_id, actor, bundle, opts \\ []) do
    measured(:import, site_id, fn ->
      with {:ok, held} <- held(site_id, actor, opts[:import_id]),
           {:ok, bundle} <- Bundle.read(bundle),
           {:ok, bundle} <- added(held, bundle),
           plan = [check: true, shared: opts[:shared]],
           {:ok, plan} <- Compare.plan(bundle, site_id, actor, plan),
           :ok <- open(plan, opts[:leave_blocked]),
           earlier = earlier(held, plan),
           {:ok, kept} <- hold(held, bundle, plan, earlier, {site_id, actor}) do
        {:ok, plan |> said() |> with_earlier(earlier) |> Map.put("import_id", kept && kept.id)}
      end
    end)
  end

  # What the calls before left out and this one does not bring again.
  defp earlier(nil, _plan), do: []

  defp earlier(held, plan) do
    again = MapSet.new(plan.steps, &{&1.part.key, &1.name})

    Enum.reject(
      held.bundle["blocked"] || [],
      &MapSet.member?(again, {&1["part"], &1["name"]})
    )
  end

  defp with_earlier(said, earlier) do
    said
    |> Map.update!("items", &(earlier ++ &1))
    |> update_in(["counts", "blocked"], &(&1 + length(earlier)))
  end

  @doc "Writes the held import `id` on the site, all of it or nothing (`Write.publish/3`)."
  @spec publish(String.t(), map(), String.t(), map() | nil) ::
          {:ok, map()} | {:error, String.t()}
  def publish(site_id, actor, id, shared \\ nil),
    do: measured(:publish, site_id, fn -> done(site_id, actor, id, shared, &Write.publish/3) end)

  @doc "Takes the published import `id` back, all of it or nothing (`Write.undo/3`)."
  @spec undo(String.t(), map(), String.t(), map() | nil) :: {:ok, map()} | {:error, String.t()}
  def undo(site_id, actor, id, shared \\ nil),
    do: measured(:undo, site_id, fn -> done(site_id, actor, id, shared, &Write.undo/3) end)

  @doc """
  Whether `actor` could publish (`:publish`) or take back (`:undo`) the import `id` now: `:ok`, or the
  sentence it would be refused with, for asking before a person is. An import whose rows changed on
  the site since it was imported cannot be published (`Write.publishable/2`).
  """
  @spec doable(String.t(), map(), String.t(), :publish | :undo) :: :ok | {:error, String.t()}
  def doable(site_id, actor, id, what) do
    with {:ok, brought} <- fetch(site_id, actor, id) do
      case what do
        :publish -> Write.publishable(brought, actor)
        :undo -> Write.in_state(brought, :published)
      end
    end
  end

  @doc "The import `id` of the site, when `actor` may read it."
  @spec fetch(String.t(), map(), String.t()) :: {:ok, struct()} | {:error, String.t()}
  def fetch(site_id, actor, id) do
    case Ash.get(ThemeImport, id, tenant: site_id, actor: actor, error?: false) do
      {:ok, %ThemeImport{} = brought} -> {:ok, brought}
      _none -> {:error, gettext("This site has no such import.")}
    end
  end

  @doc """
  What a decision card says before a person publishes `brought` (`:publish`) or takes it back
  (`:undo`): where it came from, what stays behind and why, then every change by name, part by part,
  the code that will run in visitors' browsers in a line of its own. In the site's default language, as every card.
  """
  @spec card(struct(), :publish | :undo) :: String.t()
  def card(brought, what) do
    parts = Map.new(Part.all(), &{&1.key, &1})

    lines =
      for {{key, change}, items} <- grouped(brought.items),
          do: card_line(what, change, parts[key], key, items)

    runs =
      for item <- brought.items,
          (parts[item["part"]] || %{runs: false}).runs,
          do: one_line(item["name"])

    [
      from_line(brought),
      left_lines(what, brought.bundle["blocked"] || []),
      lines,
      runs_line(what, runs)
    ]
    |> List.flatten()
    |> Enum.join("\n")
  end

  # One line a reason: many pages stay behind for the same component.
  defp left_lines(:publish, [_one | _more] = blocked) do
    reasons = Enum.group_by(blocked, & &1["why"])
    more = map_size(reasons) - @spelled

    lines =
      for {why, items} <- Enum.take(reasons, @spelled),
          do: "#{names(items)}: #{one_line(why)}"

    [
      words(gettext_noop("Left out, and not on the site after it: {$count}."),
        count: length(blocked)
      ),
      lines,
      if(more > 0, do: words(gettext_noop("And {$count} more reasons."), count: more), else: [])
    ]
  end

  defp left_lines(_what, _blocked), do: []

  defp grouped(items) do
    items
    |> Enum.group_by(&{&1["part"], &1["change"]})
    |> Enum.sort_by(fn {{part, change}, _items} -> {place(part), change} end)
  end

  defp place(key), do: Enum.find_index(Part.all(), &(&1.key == key)) || 1000

  defp from_line(brought),
    do:
      words(gettext_noop("A theme from {$site}: {$count} changes."),
        site: one_line(brought.from || "?"),
        count: length(brought.items)
      )

  defp card_line(:publish, "create", part, key, items),
    do: words(gettext_noop("{$part}, new: {$names}"), part: label(part, key), names: names(items))

  defp card_line(:publish, _update, part, key, items) do
    names =
      Enum.map_join(items, ", ", &"#{one_line(&1["name"])} (#{Enum.join(&1["fields"], ", ")})")

    words(gettext_noop("{$part}, changed: {$names}"), part: label(part, key), names: names)
  end

  defp card_line(:undo, "create", part, key, items),
    do:
      words(gettext_noop("{$part}, removed again: {$names}"),
        part: label(part, key),
        names: names(items)
      )

  defp card_line(:undo, _update, part, key, items),
    do:
      words(gettext_noop("{$part}, back as before: {$names}"),
        part: label(part, key),
        names: names(items)
      )

  defp runs_line(:publish, [_one | _more] = names),
    do: [
      words(gettext_noop("Code that will run in every visitor's browser: {$names}"),
        names: Enum.join(names, ", ")
      )
    ]

  defp runs_line(_undo, _names), do: []

  defp label(nil, key), do: key
  defp label(part, _key), do: part.label
  defp names(items), do: Enum.map_join(items, ", ", &one_line(&1["name"]))

  # A name comes from outside: one that breaks the line could write a line of the card itself.
  defp one_line(text), do: text |> String.replace(~r/[\s\p{C}]+/u, " ") |> String.slice(0, 200)
  defp words(text, bindings), do: Localized.plain("default", text, bindings)

  defp asked(keys) do
    with {:error, unknown} <- Read.parts(keys) do
      {:error,
       gettext("There is no part {$names}. The parts are {$parts}.",
         names: unknown |> Enum.map_join(", ", &String.slice(&1, 0, 80)),
         parts: Enum.map_join(Part.all(), ", ", & &1.key)
       )}
    end
  end

  defp found({:ok, site}), do: {:ok, site}
  defp found(:error), do: {:error, gettext("This site is gone.")}

  defp carried(site, rows, forbidden, ground) do
    {parts, left} =
      Enum.reduce(rows, {%{}, forbidden}, fn {part, rows}, {parts, left} ->
        {items, stays} = items(part, rows, ground)
        {Map.put(parts, part.key, items), left ++ stays}
      end)

    %{
      "format" => Bundle.format(),
      "version" => Bundle.version(),
      "from" => %{
        "site" => site.name,
        "made_at" => DateTime.utc_now(:second) |> DateTime.to_iso8601()
      },
      "settings" => Compare.settings_of(site.id),
      "parts" => parts,
      "media" => Carry.files(parts),
      "left_out" => left
    }
  end

  defp items(part, rows, ground) do
    Enum.reduce(rows, {[], []}, fn row, {items, left} ->
      name = Carry.row_name(part, row)

      case Carry.item(part, row, ground) do
        {:ok, item, some} ->
          {items ++ [item], left ++ Enum.map(some, &left(part, name, &1.field, &1.why))}

        {:left, why} ->
          {items, left ++ [left(part, name, nil, why)]}
      end
    end)
  end

  defp left(part, name, field, why) do
    for {key, value} <- [{"part", part.key}, {"name", name}, {"field", field}, {"why", why}],
        value,
        into: %{},
        do: {key, value}
  end

  defp not_yours, do: gettext("You may not read this part on this site.")

  defp fits(bundle) do
    case Bundle.read(bundle) do
      {:ok, _read} -> {:ok, bundle}
      {:error, sentence} -> {:error, sentence <> " " <> sizes(bundle)}
    end
  end

  defp readable({:ok, bundle}, most) when is_integer(most) do
    size = bundle |> JSON.encode_to_iodata!() |> IO.iodata_length()

    case size > most do
      true ->
        {:error,
         gettext(
           "This theme is {$size} KiB, and one answer holds {$most} KiB. Take it in pieces: send after \"\", then after with each answer's next. A program that hands it on without a model sends whole: true too. {$sizes}",
           size: div(size, 1024),
           most: div(most, 1024),
           sizes: sizes(bundle)
         )}

      false ->
        {:ok, bundle}
    end
  end

  defp readable(exported, _most), do: exported

  defp sizes(bundle) do
    Enum.map_join(bundle["parts"], ", ", fn {key, items} ->
      "#{key} #{length(items)} (#{div(:erlang.external_size(items), 1024)} KiB)"
    end)
  end

  defp said(plan) do
    {same, rest} = Enum.split_with(plan.steps, &(&1.change == :same))

    %{
      "counts" => Compare.counts(plan.steps),
      "items" => Enum.map(rest, &said_item/1),
      "same" => Enum.group_by(same, & &1.part.key, & &1.name),
      "missing_components" => plan.missing,
      "settings" => plan.settings
    }
  end

  defp said_item(step) do
    said = %{
      "part" => step.part.key,
      "name" => step.name,
      "change" => Atom.to_string(step.change)
    }

    case step.change do
      :blocked -> Map.put(said, "why", step.why)
      :update -> Map.put(said, "fields", step.fields)
      _create -> said
    end
  end

  defp held(_site_id, _actor, nil), do: {:ok, nil}

  defp held(site_id, actor, id) do
    with {:ok, brought} <- fetch(site_id, actor, id),
         :ok <- Write.in_state(brought, :held),
         do: {:ok, brought}
  end

  defp added(nil, bundle), do: {:ok, bundle}
  defp added(%{bundle: first}, bundle), do: Bundle.merge(first, bundle)

  defp open(_plan, true), do: :ok

  defp open(plan, _none) do
    case Enum.filter(plan.steps, &(&1.change == :blocked)) do
      [] ->
        :ok

      blocked ->
        {:error,
         gettext(
           "Nothing was imported: {$count} items cannot be written here. {$names} Repair them, or send leave_blocked: true to import the rest.",
           count: length(blocked),
           names:
             blocked
             |> Enum.take(@spelled)
             |> Enum.map_join(" ", &"#{&1.part.label} #{&1.name}: #{&1.why}")
         )}
    end
  end

  # Only what changes is held: a row that is the same is left alone, and a blocked one was named.
  defp hold(held, bundle, plan, earlier, {site_id, actor}) do
    case Enum.filter(plan.steps, &(&1.change in [:create, :update])) do
      [] when is_nil(held) ->
        {:ok, nil}

      steps ->
        parts = Enum.group_by(steps, & &1.part.key, & &1.item)
        blocked = for %{change: :blocked} = step <- plan.steps, do: said_item(step)

        params = %{
          from: bundle["from"]["site"],
          bundle: bundle |> Map.put("parts", parts) |> Map.put("blocked", earlier ++ blocked),
          items: Enum.map(steps, &held_item/1)
        }

        in_place_of(held, params, tenant: site_id, authorize?: false, actor: actor)
    end
  end

  # One published or replaced in the meantime is refused, and the new one with it.
  defp in_place_of(held, params, opts) do
    ThemeImport
    |> Ash.transact(fn ->
      with :ok <- replaced(held, opts),
           do: Ash.create(ThemeImport, params, [action: :hold] ++ opts)
    end)
    |> case do
      {:ok, {:ok, brought}} -> {:ok, brought}
      {:error, error} -> {:error, Exception.message(error)}
    end
  end

  defp replaced(nil, _opts), do: :ok
  defp replaced(held, opts), do: Ash.destroy(held, [action: :replaced] ++ opts)

  defp held_item(step),
    do: %{
      "part" => step.part.key,
      "name" => step.name,
      "change" => Atom.to_string(step.change),
      "fields" => if(step.change == :update, do: step.fields, else: []),
      "seen" => step.seen
    }

  defp done(site_id, actor, id, shared, fun) do
    with {:ok, brought} <- fetch(site_id, actor, id),
         {:ok, brought} <- fun.(brought, actor, shared) do
      {:ok,
       %{
         "import_id" => brought.id,
         "state" => Atom.to_string(brought.state),
         "items" => Enum.map(brought.items, &Map.take(&1, ~w(part name change)))
       }}
    end
  end

  defp measured(what, site_id, fun) do
    :telemetry.span(@telemetry ++ [what], %{site_id: site_id}, fn ->
      result = fun.()
      {result, %{site_id: site_id, result: elem(result, 0), items: size(result)}}
    end)
  end

  defp size({:ok, {bundle, _next}}), do: Bundle.count(bundle)
  defp size({:ok, %{"parts" => _parts} = bundle}), do: Bundle.count(bundle)
  defp size({:ok, %{"items" => items}}), do: length(items)
  defp size(_refused), do: 0
end
