# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Compare do
  @moduledoc """
  What a bundle would change on a site, item by item, with nothing written
  (`MishkaAutomation.Theme`, #215).

  `plan/4` reads the rows the items are about, writes each as an item of its own
  (`MishkaAutomation.Theme.Carry`) and says of every item of the bundle:

  | Change | When |
  |---|---|
  | `create` | the site has no row of that name |
  | `update` | it has one, and the named fields differ |
  | `same` | nothing differs |
  | `blocked` | it cannot be written, with the one sentence why |

  An item is blocked when the person may not write its part, when another row already holds its
  path, when a row or a file it names is neither here nor in the bundle, when it calls a component that
  is neither (a page would show an error in its place), when a new item it names or calls is blocked
  itself, and when the resource's own action refuses it: with `check: true` the changeset of each change is built as an agent's
  (`MishkaCmsCore.Runtime.AgentHeex`, no Elixir the row did not already hold), which runs the core's
  validations and writes nothing, and the part's own `c:MishkaAutomation.Theme.Part.refusal/2` and
  what the resource checks only as it writes (`MishkaAutomation.Theme.Late`) are asked.

  Beside the items it names the components the texts call that are nowhere to be found
  (`missing`), and the site settings the theme was made with next to this site's (`settings`):
  they are never written.

  ## Queries

  As `MishkaAutomation.Theme.Read`, whatever the number of items, plus one for the components
  called by name and what each validation of the resource reads.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Theme.{Carry, Late, Part, Read}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.{Component, Languages}

  @typedoc """
  One item as it stands: its `part`, `name` and `item`, the `row` it is about, the `change`, the
  names of the `fields` that differ, `why` it is blocked, and `seen`, a digest of what the site has
  now.
  """
  @type step :: %{
          part: map(),
          name: String.t(),
          item: map(),
          row: struct() | nil,
          change: :create | :update | :same | :blocked,
          fields: [String.t()],
          why: String.t() | nil,
          seen: String.t() | nil,
          kept: map()
        }

  @type t :: %{
          steps: [step()],
          ground: Carry.ground(),
          ids: %{optional({String.t(), String.t()}) => String.t()},
          missing: [String.t()],
          settings: [map()]
        }

  @doc """
  The plan of `bundle` (as `Bundle.read/1` gives it) on the site `site_id`, as `actor`. `opts`:
  `:check` builds each changeset, `:lock` holds the rows, and `:shared` is the call's shared
  context, handed to every changeset.
  """
  @spec plan(map(), String.t(), map(), keyword()) :: {:ok, t()} | {:error, String.t()}
  def plan(bundle, site_id, actor, opts \\ []) do
    with {:ok, parts} <- parts(bundle),
         {:ok, site} <- site(site_id) do
      read = for part <- parts, do: {part, found(part, bundle, site_id, actor, opts)}
      rows = for {part, {:ok, rows}} <- read, do: {part, rows}
      ground = Read.ground(site, rows, actor)
      paths = Read.paths(site_id, bundle["parts"] |> Carry.files())
      ground = %{ground | paths: paths}
      ids = linked(parts, bundle, rows, site_id, actor)

      facts = %{
        bundle: bundle,
        ground: ground,
        ids: ids,
        actor: actor,
        site_id: site_id,
        shared: opts[:shared],
        check: opts[:check] == true
      }

      called = Carry.called(bundle["parts"])
      standing = MapSet.new(components(called, site_id))
      missing = missing(bundle, called, standing)

      steps =
        read
        |> Enum.flat_map(fn {part, found} -> steps(part, found, facts) end)
        |> leaning(ids, standing, MapSet.new(missing, &{"components", &1}))

      {:ok,
       %{
         steps: steps,
         ground: ground,
         ids: ids,
         missing: missing,
         settings: settings(bundle, site_id)
       }}
    end
  end

  @doc "How many steps are of each change."
  @spec counts([step()]) :: %{String.t() => non_neg_integer()}
  def counts(steps) do
    counted = Enum.frequencies_by(steps, &Atom.to_string(&1.change))
    Map.merge(%{"create" => 0, "update" => 0, "same" => 0, "blocked" => 0}, counted)
  end

  @doc "A digest of what a site has of a row: the item it makes, nothing of its site in it."
  @spec digest(map()) :: String.t()
  def digest(item) do
    item
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.url_encode64(padding: false)
  end

  @doc "The items of the rows `read` on `ground`, by the row's id, and the ones that must stay."
  @spec here(map(), [struct()], Carry.ground()) :: %{String.t() => map()}
  def here(part, rows, ground) do
    Map.new(rows, fn row ->
      case Carry.item(part, row, ground) do
        {:ok, item, _left} ->
          {row.id, item}

        {:left, why} ->
          {row.id, %{"fields" => %{}, "links" => %{}, "left_out" => [], "why" => why}}
      end
    end)
  end

  defp parts(%{"parts" => parts}) do
    parts
    |> Enum.reject(fn {_key, items} -> items == [] end)
    |> Enum.map(&elem(&1, 0))
    |> case do
      [] ->
        {:error, gettext("The theme holds nothing.")}

      keys ->
        case Read.parts(keys) do
          {:ok, parts} ->
            {:ok, parts}

          {:error, gone} ->
            {:error,
             gettext(
               "This site has no part {$part}: the extension it belongs to is not installed.",
               part: Enum.join(gone, ", ")
             )}
        end
    end
  end

  defp site(site_id) do
    with :error <- Read.site(site_id), do: {:error, gettext("This site is gone.")}
  end

  defp found(part, bundle, site_id, actor, opts),
    do: Read.rows(part, site_id, actor, about: bundle["parts"][part.key], lock: opts[:lock])

  # The id of each row the links name, by the part and the name: one the bundle brings itself has
  # none yet (`:coming`).
  defp linked(parts, bundle, rows, site_id, actor) do
    here =
      Map.new(rows, fn {part, rows} ->
        {part.key, Map.new(rows, &{Carry.row_name(part, &1), &1.id})}
      end)

    wanted =
      for part <- parts,
          link <- part.links,
          item <- bundle["parts"][part.key],
          name = item["links"][link.as],
          uniq: true,
          do: {link.part, name}

    wanted
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn {key, names} ->
      known = here[key] || %{}
      coming = MapSet.new(bundle["parts"][key] || [], & &1["name"])
      left = Enum.reject(names, &(Map.has_key?(known, &1) or MapSet.member?(coming, &1)))
      known = Map.merge(known, Read.ids(key, left, site_id, actor))

      for name <- names,
          id = known[name] || (MapSet.member?(coming, name) && :coming),
          do: {{key, name}, id}
    end)
    |> Map.new()
  end

  defp steps(part, :forbidden, facts) do
    for item <- facts.bundle["parts"][part.key],
        do: blocked(step(part, item, nil), gettext("You may not read this part on this site."))
  end

  defp steps(part, {:ok, rows}, facts) do
    here = here(part, rows, facts.ground)
    by_name = Map.new(rows, &{Carry.row_name(part, &1), &1})
    items = facts.bundle["parts"][part.key]

    for item <- items do
      row = if part.single, do: List.first(rows), else: by_name[item["name"]]
      part |> step(item, row) |> judged(row && here[row.id], rows, facts)
    end
  end

  defp step(part, item, row),
    do: %{
      part: part,
      name: item["name"],
      item: item,
      row: row,
      change: :create,
      fields: [],
      why: nil,
      seen: nil,
      kept: %{}
    }

  defp judged(step, here, rows, facts) do
    step = differing(step, here)

    with true <- step.change != :same,
         nil <- clash(step, rows),
         nil <- unknown_link(step, facts),
         nil <- unknown_file(step, facts),
         nil <- refused(step, facts) do
      step
    else
      false -> step
      why -> blocked(step, why)
    end
  end

  # What names or calls a new item that cannot be written cannot be written either, and so on down;
  # `gone` holds what is nowhere to begin with.
  defp leaning(steps, ids, standing, gone) do
    lost =
      for %{change: :blocked, part: part, name: name} <- steps,
          ids[{part.key, name}] == :coming or
            (part.key == "components" and not MapSet.member?(standing, name)),
          into: gone,
          do: {part.key, name}

    next = Enum.map(steps, &with_lost(&1, lost))
    if next == steps, do: steps, else: leaning(next, ids, standing, gone)
  end

  defp with_lost(%{change: change} = step, _lost) when change in [:blocked, :same], do: step

  defp with_lost(%{part: part, item: item} = step, lost) do
    case Enum.find(part.links, &MapSet.member?(lost, {&1.part, item["links"][&1.as]})) do
      nil ->
        calling_lost(step, lost)

      link ->
        blocked(
          step,
          gettext("Its {$link} {$name} cannot be written here.",
            link: link.as,
            name: item["links"][link.as]
          )
        )
    end
  end

  defp calling_lost(step, lost) do
    called = Carry.called(step.item["fields"])

    case Enum.filter(called, &MapSet.member?(lost, {"components", &1})) do
      [] ->
        step

      names ->
        blocked(
          step,
          gettext("It calls {$names}, which is not on this site and is not copied.",
            names: Enum.join(names, ", ")
          )
        )
    end
  end

  defp blocked(step, why), do: %{step | change: :blocked, why: Localized.unmark(why)}

  # What the site has beside what comes, both with nothing of a site in them.
  defp differing(step, nil), do: %{step | fields: Map.keys(step.item["fields"])}

  defp differing(%{item: item} = step, here) do
    left = Enum.filter(item["left_out"] ++ here["left_out"], &String.contains?(&1, "."))
    ours = without(here["fields"], left)
    theirs = without(item["fields"], left)

    fields = for {key, value} <- theirs, Map.fetch(ours, key) != {:ok, value}, do: key
    links = for {as, name} <- item["links"], Map.fetch(here["links"], as) != {:ok, name}, do: as

    %{
      step
      | change: if(fields ++ links == [], do: :same, else: :update),
        fields: Enum.sort(fields ++ links),
        seen: digest(Map.take(here, ["fields", "links"])),
        kept: kept(step, left)
    }
  end

  # The entries of a map that one of the two sites could not say stay as this site has them.
  defp kept(step, left) do
    left
    |> Enum.map(&String.split(&1, ".", parts: 2))
    |> Enum.reduce(%{}, fn [field, entry], kept ->
      with %{} = part_field <- field_of(step, field),
           {:ok, value} <- Map.fetch(part_field, entry) do
        Map.update(kept, field, %{entry => value}, &Map.put(&1, entry, value))
      else
        _none -> kept
      end
    end)
  end

  defp field_of(%{part: part, row: row}, field) do
    case Enum.find(part.fields, &(Atom.to_string(&1) == field)) do
      nil -> nil
      name -> row |> Map.fetch!(name) |> Carry.plain()
    end
  end

  defp without(fields, left) do
    left
    |> Enum.map(&String.split(&1, ".", parts: 2))
    |> Enum.reduce(fields, fn [field, entry], fields ->
      case fields do
        %{^field => %{} = map} -> %{fields | field => Map.delete(map, entry)}
        _none -> fields
      end
    end)
  end

  defp clash(%{part: part, item: item, row: row}, rows) do
    Enum.find_value(part.unique, fn field ->
      value = item["fields"][Atom.to_string(field)]

      other =
        Enum.find(
          rows,
          &(Carry.plain(Map.fetch!(&1, field)) == value and &1.id != (row && row.id))
        )

      if value && other,
        do:
          gettext("{$name} already has the {$field} {$value} on this site.",
            name: Carry.row_name(part, other),
            field: Atom.to_string(field),
            value: value
          )
    end)
  end

  defp unknown_link(%{part: part, item: item}, facts) do
    Enum.find_value(part.links, fn link ->
      name = item["links"][link.as]

      if name && not Map.has_key?(facts.ids, {link.part, name}),
        do:
          gettext("Its {$link} {$name} is not on this site and not in the theme.",
            link: link.as,
            name: name
          )
    end)
  end

  defp unknown_file(%{item: item}, facts) do
    case item["fields"] |> Carry.files() |> Enum.reject(&Map.has_key?(facts.ground.paths, &1)) do
      [] ->
        nil

      names ->
        gettext(
          "Its files are not in this site's Media: {$names}. Upload each under the same name first (runtime:media:upload_content).",
          names: Enum.join(names, ", ")
        )
    end
  end

  defp refused(_step, %{check: false}), do: nil

  defp refused(step, facts) do
    changeset = changeset(step, facts.ground, facts.ids, facts)

    cond do
      not Ash.can?(changeset, facts.actor |> writer(step.part, facts.site_id),
        run_queries?: false
      ) ->
        gettext("You may not change this part on this site.")

      changeset.valid? ->
        Part.refusal(step.part.module, changeset, facts.site_id) || late(changeset)

      true ->
        AshAi.Tool.Errors.format(changeset.errors)
    end
  end

  defp late(changeset) do
    case Late.errors(changeset) do
      [] -> nil
      errors -> AshAi.Tool.Errors.format(errors)
    end
  end

  @doc """
  The changeset that writes `step`, as an agent's call of the resource's own action: the fields
  that differ, each with this site's files, address, name and ids in the place of their marks.
  """
  @spec changeset(step(), Carry.ground(), map(), map()) :: Ash.Changeset.t()
  def changeset(step, ground, ids, %{actor: actor, site_id: site_id} = facts) do
    params = params(step, ground, ids)
    opts = options(step.part, actor, site_id, facts[:shared])

    case {step.row, step.part.actions} do
      {nil, :site} ->
        Ash.Changeset.for_create(step.part.resource, :create, params, opts)

      {nil, :master} ->
        params = Map.put(params, "site_id", site_id)
        Ash.Changeset.for_create(step.part.resource, :master_create, params, opts)

      {row, :site} ->
        Ash.Changeset.for_update(row, :update, params, opts)

      {row, :master} ->
        row |> bare(step.part) |> Ash.Changeset.for_update(:master_update, params, opts)
    end
  end

  @doc "`row` without the tenant it was read in, which a master's own action refuses."
  @spec bare(struct(), map()) :: struct()
  def bare(row, %{actions: :master}), do: Ash.Resource.put_metadata(row, :tenant, nil)
  def bare(row, _part), do: row

  @doc "The options of a write of `part` on the site, always an agent's."
  @spec options(map(), map(), String.t(), map() | nil) :: keyword()
  def options(part, actor, site_id, shared) do
    shared = Map.update(shared || %{}, :hub, %{}, &(&1 || %{}))
    tenant = if part.actions == :site, do: site_id

    [
      actor: writer(actor, part, site_id),
      tenant: tenant,
      context: %{shared: shared, warn_on_transaction_hooks?: false}
    ]
  end

  # A master's own action takes the master, every other the person on the site.
  defp writer(actor, %{actions: :site}, site_id), do: Read.person(actor, site_id)

  defp writer(actor, %{actions: :master}, _site_id) do
    case MishkaCmsCore.Accounts.AdminSite.master?(actor) do
      true -> %{actor | site_id: nil}
      false -> actor
    end
  end

  defp params(step, ground, ids) do
    links = Map.new(step.part.links, &{&1.as, &1})

    Enum.reduce(step.fields, %{}, fn field, params ->
      case links[field] do
        nil ->
          value =
            step.item["fields"][field] |> Carry.restore(ground) |> with_kept(step.kept[field])

          Map.put(params, field, value)

        link ->
          linked(params, link, step, ids)
      end
    end)
    |> new_links(step, ids)
  end

  defp with_kept(%{} = value, %{} = kept), do: Map.merge(value, kept)
  defp with_kept(value, _none), do: value

  defp new_links(params, %{row: nil} = step, ids),
    do: Enum.reduce(step.part.links, params, &linked(&2, &1, step, ids))

  defp new_links(params, _step, _ids), do: params

  # A link to a row this import writes first is known once it is written.
  defp linked(params, link, step, ids) do
    case {step.item["links"][link.as], ids[{link.part, step.item["links"][link.as]}]} do
      {nil, _none} when step.row == nil -> params
      {nil, _none} -> Map.put(params, Atom.to_string(link.field), nil)
      {_name, id} when is_binary(id) -> Map.put(params, Atom.to_string(link.field), id)
      {_name, _coming} -> params
    end
  end

  # The components the texts call that this site, every site and the theme all lack.
  defp missing(bundle, called, standing) do
    brought = MapSet.new(bundle["parts"]["components"] || [], & &1["name"])
    Enum.reject(called, &(MapSet.member?(brought, &1) or MapSet.member?(standing, &1)))
  end

  defp components([], _site_id), do: []

  defp components(names, site_id) do
    Component
    |> Ash.Query.for_read(:read, %{}, authorize?: false)
    |> Ash.Query.filter(name in ^names and (site_id == ^site_id or is_nil(site_id)))
    |> Ash.Query.select([:name])
    |> Ash.read!(page: false)
    |> Enum.map(& &1.name)
  end

  @doc "The settings of the site a theme depends on, as a bundle carries them."
  @spec settings_of(String.t()) :: map()
  def settings_of(site_id),
    do: %{"languages" => Languages.site(site_id), "url_mode" => Languages.url_mode(site_id)}

  defp settings(%{"settings" => theirs}, site_id) do
    for {name, here} <- settings_of(site_id), there = said(theirs[name]), there != nil do
      %{"name" => name, "there" => there, "here" => here, "same" => there == here}
    end
  end

  defp said(list) when is_list(list),
    do: list |> Enum.filter(&is_binary/1) |> Enum.take(50) |> Enum.map(&String.slice(&1, 0, 20))

  defp said(text) when is_binary(text), do: String.slice(text, 0, 40)
  defp said(_none), do: nil
end
