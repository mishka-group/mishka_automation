# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Write do
  @moduledoc """
  Writes a held import on its site and takes it back (`MishkaAutomation.Theme`, #215).

  `publish/4` is one transaction: it compares again with the rows locked, and refuses, naming them,
  when one of them is not as it was when the theme was imported. Then it writes the parts in their
  order (`MishkaAutomation.Theme.Part`), a row that names another of its own part after it, each
  through its resource's own action as an agent's write. The first one refused undoes all of it and
  is named. What the core does after a save, a compile job among it, is part of the same
  transaction, so nothing of a refused import ever runs.

  `undo/4` is one transaction too: every row still as the import left it goes back, in the opposite
  order: a row it made is removed the way the admin removes it, and a row it changed gets the
  version it had, or the values it had. When one was changed since, or another row now uses one it
  made, nothing goes back and each is named.

  ## Queries

  For each part: one to read and lock its rows, one for the versions they have, and one to read
  them back; then what each write of its resource costs.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Error.Action.InvalidArgument
  alias MishkaAutomation.Theme.{Carry, Compare, Part, Read}
  alias MishkaAutomation.ThemeImport

  @named [rollback_on_error?: false]

  @doc "Writes the held import `brought` as `actor`; `{:ok, brought}` published, or the sentence why not."
  @spec publish(struct(), map(), map() | nil) :: {:ok, struct()} | {:error, String.t()}
  def publish(brought, actor, shared) do
    one_transaction(brought, fn brought ->
      opts = [lock: true, shared: shared]

      with :ok <- in_state(brought, :held),
           {:ok, plan} <- Compare.plan(brought.bundle, brought.site_id, actor, opts),
           :ok <- unmoved(brought, plan),
           :ok <- unblocked(plan),
           facts = %{actor: actor, site_id: brought.site_id, shared: shared},
           {:ok, written} <- written(plan, facts),
           {:ok, items} <- read_back(written, facts) do
        change(brought, :published, %{items: items, published_by_id: actor.id})
      end
    end)
  end

  @doc """
  Whether the held import `brought` could be written now, asked before a person is: `:ok`, or the
  sentence `publish/3` would refuse with. It writes and locks nothing, and costs one comparison.
  """
  @spec publishable(struct(), map()) :: :ok | {:error, String.t()}
  def publishable(brought, actor) do
    with :ok <- in_state(brought, :held),
         {:ok, plan} <- Compare.plan(brought.bundle, brought.site_id, actor, []),
         :ok <- unmoved(brought, plan),
         do: unblocked(plan)
  end

  @doc "Takes the published import `brought` back as `actor`; `{:ok, brought}` undone, or the sentence why not."
  @spec undo(struct(), map(), map() | nil) :: {:ok, struct()} | {:error, String.t()}
  def undo(brought, actor, shared) do
    one_transaction(brought, fn brought ->
      facts = %{actor: actor, site_id: brought.site_id, shared: shared}

      with :ok <- in_state(brought, :published),
           {:ok, parts} <- by_part(brought.items),
           {:ok, rows} <- standing(parts, facts),
           :ok <- untouched(parts, rows),
           :ok <- unused(parts, facts),
           :ok <- each(Enum.reverse(parts), &put_back(&1, rows, facts)) do
        change(brought, :undone, %{undone_by_id: actor.id})
      end
    end)
  end

  # The row of the import is locked first, so a publish and an undo of it wait for each other.
  defp one_transaction(brought, fun) do
    resources = [ThemeImport | Enum.map(Part.all(), & &1.resource)]

    resources
    |> Ash.transact(fn ->
      ThemeImport
      |> Ash.Query.filter(id == ^brought.id)
      |> Ash.Query.lock(:for_update)
      |> Ash.read_one!(tenant: brought.site_id, authorize?: false)
      |> then(&((&1 && fun.(&1)) || {:error, gone()}))
      |> rolled_back()
    end)
    |> case do
      {:ok, {:ok, _brought} = done} ->
        done

      {:error, %InvalidArgument{field: :import_id, message: sentence}} ->
        {:error, sentence}

      {:error, error} ->
        {:error, sentence(error)}
    end
  end

  # An error ends the transaction, and Ash hands it back as one of its own.
  defp rolled_back({:error, sentence}) when is_binary(sentence),
    do: {:error, InvalidArgument.exception(field: :import_id, message: sentence)}

  defp rolled_back(done), do: done

  @doc "`:ok` for an import in the state `wanted`, else the sentence why it cannot be published (`:held`) or undone (`:published`)."
  @spec in_state(struct(), :held | :published) :: :ok | {:error, String.t()}
  def in_state(%{state: state}, state), do: :ok

  def in_state(%{state: :held}, _published),
    do: {:error, gettext("This import is not published yet, so there is nothing to undo.")}

  def in_state(%{state: :published}, _held),
    do: {:error, gettext("This import is published already.")}

  def in_state(%{state: :undone}, :published),
    do: {:error, gettext("This import was undone already.")}

  def in_state(%{state: :undone}, _held),
    do:
      {:error,
       gettext(
         "This import was undone, so it cannot be published again. Import the theme again: it is compared with the site as it is now."
       )}

  defp gone, do: gettext("This site has no such import.")

  defp change(brought, action, params) do
    brought
    |> Ash.Changeset.for_update(action, params, tenant: brought.site_id, authorize?: false)
    |> Ash.update()
  end

  defp unmoved(brought, plan) do
    seen = Map.new(brought.items, &{{&1["part"], &1["name"]}, &1["seen"]})

    plan.steps
    |> Enum.reject(&(seen[{&1.part.key, &1.name}] == &1.seen))
    |> named(fn names ->
      gettext(
        "Changed on this site since the theme was imported, so nothing was written: {$names}. Import the theme again to see the changes as they are now.",
        names: names
      )
    end)
  end

  defp unblocked(plan) do
    case Enum.find(plan.steps, &(&1.change == :blocked)) do
      nil -> :ok
      step -> {:error, failed(step.part, step.name, step.why)}
    end
  end

  defp named([], _sentence), do: :ok

  defp named(steps, sentence),
    do: {:error, steps |> Enum.map_join(", ", &"#{&1.name} (#{&1.part.label})") |> sentence.()}

  defp written(plan, facts) do
    versions = versions(plan.steps)
    steps = plan.steps |> Enum.reject(&(&1.change == :same)) |> ordered()

    Enum.reduce_while(steps, {:ok, {[], plan.ids}}, fn step, {:ok, {done, ids}} ->
      changeset = Compare.changeset(step, plan.ground, ids, facts)

      case save(changeset, step.row) do
        {:ok, row} ->
          ids = Map.put(ids, {step.part.key, step.name}, row.id)
          {:cont, {:ok, {[{step, row, versions[row.id]} | done], ids}}}

        {:error, error} ->
          {:halt, {:error, failed(step.part, step.name, sentence(error))}}
      end
    end)
    |> case do
      {:ok, {done, _ids}} -> {:ok, Enum.reverse(done)}
      error -> error
    end
  end

  # The error comes back here, so its item is named before all of it is undone.
  defp save(changeset, nil), do: Ash.create(changeset, @named)
  defp save(changeset, _row), do: Ash.update(changeset, @named)

  # Of one part, a row that names another of it comes after it: a page after the page it is a
  # language of.
  defp ordered(steps) do
    steps
    |> Enum.chunk_by(& &1.part.key)
    |> Enum.flat_map(fn steps ->
      {named, first} =
        Enum.split_with(steps, fn %{part: part, item: item} ->
          Enum.any?(part.links, &(&1.part == part.key and not is_nil(item["links"][&1.as])))
        end)

      first ++ named
    end)
  end

  # The version each row to change has now, by the row's id: one read for each part.
  defp versions(steps) do
    steps
    |> Enum.filter(&(&1.change == :update and &1.part.undo == :version))
    |> Enum.group_by(& &1.part.resource, & &1.row.id)
    |> Enum.flat_map(fn {resource, ids} ->
      resource
      |> AshPaperTrail.Resource.Info.version_resource()
      |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
      |> Ash.Query.filter(version_source_id in ^ids)
      |> Ash.Query.distinct(:version_source_id)
      |> Ash.Query.distinct_sort(version_inserted_at: :desc, id: :desc)
      |> Ash.Query.select([:id, :version_source_id])
      |> Ash.read!(page: false)
      |> Enum.map(&{&1.version_source_id, &1.id})
    end)
    |> Map.new()
  end

  # Each row as it is stored now: what an undo compares with, so it never takes back a later change.
  defp read_back(written, facts) do
    parts =
      written
      |> Enum.group_by(fn {step, _row, _version} -> step.part.key end)
      |> Enum.map(fn {_key, [{step, _row, _version} | _rest] = done} ->
        {step.part, Enum.map(done, fn {_step, row, _version} -> %{"row" => row.id} end)}
      end)

    with {:ok, rows} <- standing(parts, facts) do
      each_item(written, fn {step, row, version} -> stored(step, row, version, rows[row.id]) end)
    end
  end

  defp stored(%{name: name} = step, row, version, {_row, name, digest}),
    do:
      {:ok,
       %{
         "part" => step.part.key,
         "name" => name,
         "change" => Atom.to_string(step.change),
         "fields" => step.fields,
         "row" => row.id,
         "version" => version,
         "before" => before(step, version),
         "seen" => digest
       }}

  defp stored(step, _row, _version, _renamed),
    do:
      {:error,
       failed(step.part, step.name, gettext("The site would store it under another name."))}

  defp each_item(list, fun) do
    Enum.reduce_while(list, {:ok, []}, fn entry, {:ok, items} ->
      case fun.(entry) do
        {:ok, item} -> {:cont, {:ok, items ++ [item]}}
        error -> {:halt, error}
      end
    end)
  end

  # What a row without a version to go back to had in the fields that changed.
  defp before(%{change: :update, row: row, part: part, fields: fields}, nil) do
    links = Map.new(part.links, &{&1.as, &1.field})

    Map.new(fields, fn field ->
      name = links[field] || String.to_existing_atom(field)
      {Atom.to_string(name), row |> Map.fetch!(name) |> Carry.plain()}
    end)
  end

  defp before(_made_or_versioned, _version), do: nil

  # The items of an import by part, in the order of a publish.
  defp by_part(items) do
    installed = Map.new(Part.all(), &{&1.key, &1})

    case Enum.find(items, &(not Map.has_key?(installed, &1["part"]))) do
      nil ->
        {:ok, items |> Enum.chunk_by(& &1["part"]) |> Enum.map(&{installed[hd(&1)["part"]], &1})}

      %{"part" => part} ->
        {:error,
         gettext("This site has no part {$part}: the extension it belongs to is not installed.",
           part: part
         )}
    end
  end

  # The rows of `parts` as they stand, locked: each with its name and digest, by id.
  defp standing(parts, %{actor: actor, site_id: site_id}) do
    with {:ok, site} <- Read.site(site_id),
         {:ok, read} <-
           each_item(parts, fn {part, items} ->
             opts = [ids: Enum.map(items, & &1["row"]), lock: true]

             part |> Read.rows(site_id, actor, opts) |> locked(part)
           end) do
      ground = Read.ground(site, read, actor)

      {:ok,
       for {part, rows} <- read,
           here = Compare.here(part, rows, ground),
           row <- rows,
           into: %{} do
         item = here[row.id]

         {row.id,
          {row, Carry.row_name(part, row), Compare.digest(Map.take(item, ["fields", "links"]))}}
       end}
    else
      :error -> {:error, gone()}
      error -> error
    end
  end

  defp locked({:ok, rows}, part), do: {:ok, {part, rows}}

  defp locked(:forbidden, part),
    do: {:error, failed(part, "", gettext("You may not read this part on this site."))}

  defp untouched(parts, rows) do
    for {part, items} <- parts,
        item <- items,
        seen = item["seen"],
        not match?({_row, _name, ^seen}, rows[item["row"]]) do
      %{name: item["name"], part: part}
    end
    |> named(fn names ->
      gettext(
        "Changed since the theme was published, so nothing was taken back: {$names}. Restore each from its own history.",
        names: names
      )
    end)
  end

  # Another row that names one the import made would be left without it.
  defp unused(parts, %{site_id: site_id}) do
    made =
      for {part, items} <- parts,
          %{"change" => "create", "row" => id} <- items,
          do: {part.key, id}

    ours = for {_part, items} <- parts, item <- items, do: item["row"]

    for part <- Part.all(),
        link <- part.links,
        ids = for({key, id} <- made, key == link.part, do: id),
        ids != [],
        row <- users(part, link, ids, ours, site_id) do
      %{name: Carry.row_name(part, row), part: part}
    end
    |> named(fn names ->
      gettext("These use a part the theme brought, so nothing was taken back: {$names}.",
        names: names
      )
    end)
  end

  defp users(part, link, ids, ours, site_id) do
    part.resource
    |> Ash.Query.for_read(:read, %{}, tenant: site_id, authorize?: false)
    |> Ash.Query.filter_input([{link.field, [in: ids]}])
    |> Ash.Query.filter(id not in ^ours)
    |> Ash.Query.limit(20)
    |> Ash.read!(page: false)
  end

  defp put_back({part, items}, rows, facts) do
    opts = Compare.options(part, facts.actor, facts.site_id, facts.shared)

    items
    |> Enum.reverse()
    |> each(fn item ->
      {row, _name, _digest} = rows[item["row"]]

      case back(part, item, row, opts) do
        {:error, error} -> {:error, failed(part, item["name"], sentence(error))}
        _done -> :ok
      end
    end)
  end

  defp back(part, %{"change" => "create"}, row, opts) do
    action = if part.actions == :master, do: :master_destroy, else: :destroy

    row
    |> Compare.bare(part)
    |> Ash.Changeset.for_destroy(action, %{}, opts)
    |> Ash.destroy(@named)
  end

  defp back(part, %{"before" => %{} = before}, row, opts) do
    action = if part.actions == :master, do: :master_update, else: :update

    row
    |> Compare.bare(part)
    |> Ash.Changeset.for_update(action, before, opts)
    |> Ash.update(@named)
  end

  defp back(part, %{"version" => version}, row, opts) do
    part.resource
    |> Ash.ActionInput.for_action(:restore_version_api, %{id: row.id, version_id: version}, opts)
    |> Ash.run_action()
  end

  defp each(list, fun) do
    Enum.reduce_while(list, :ok, fn entry, :ok ->
      case fun.(entry) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp failed(part, name, why),
    do:
      gettext("{$part} {$name}: {$why} Nothing was changed.",
        part: part.label,
        name: name,
        why: why
      )

  defp sentence(error),
    do: error |> Ash.Error.to_error_class() |> Map.get(:errors) |> AshAi.Tool.Errors.format()
end
