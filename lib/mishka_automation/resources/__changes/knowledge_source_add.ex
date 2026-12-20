# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeSourceAdd do
  @moduledoc """
  What `MishkaAutomation.KnowledgeSource :add` (and `:master_add`, `:edit`) checks and fills
  before a source is kept, nothing fetched:

    * its kind is a source that captures by itself (`MishkaAutomation.Knowledge.Source.running/0`)
      and the source's own `check_source/1` takes it (an `https://` address that names a site, a
      folder);
    * its memory is one the person may add notes to on the site
      (`MishkaAutomation.Knowledge.NoteForm.writable/2`), and its folder is of the site: one read
      each, only when they are given or change;
    * on add, its name (the site and path of its address, or `Media · <folder>`), its person
      (`by`) and its first time (`MishkaAutomation.Knowledge.Sources.next_run/3`); on an edit
      that changes `every`, the next time again.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.{NoteForm, Source, Sources}
  alias MishkaCmsCore.Runtime.MediaCategory

  @impl true
  def change(changeset, _opts, %{actor: %{id: actor_id} = actor}) do
    changeset
    |> trimmed()
    |> early(actor_id)
    |> Changeset.before_action(fn changeset ->
      site_id = changeset.tenant || Changeset.get_attribute(changeset, :site_id)

      with {:ok, source} <- running(changeset),
           :ok <- checked(changeset, source),
           :ok <- memory(changeset, actor, site_id),
           {:ok, folder} <- folder(changeset, actor, site_id) do
        filled(changeset, source, folder, actor_id, site_id)
      else
        {:error, field, sentence} ->
          Changeset.add_error(changeset, field: field, message: sentence)
      end
    end)
  end

  def change(changeset, _opts, _context),
    do: Changeset.add_error(changeset, field: :kind, message: gettext("Sign in to add a source."))

  # What a create needs before its checks run, so its required fields are there: its person and a
  # first name, which a folder's name replaces once the folder is read.
  defp early(%{action_type: :create} = changeset, actor_id) do
    changeset
    |> Changeset.force_change_attribute(:by_id, actor_id)
    |> Changeset.force_change_attribute(:name, name(changeset, nil, nil))
  end

  defp early(changeset, _actor_id), do: changeset

  defp trimmed(changeset) do
    case Changeset.get_attribute(changeset, :address) do
      address when is_binary(address) ->
        Changeset.force_change_attribute(changeset, :address, String.trim(address))

      _none ->
        changeset
    end
  end

  defp running(changeset) do
    kind = Changeset.get_attribute(changeset, :kind)

    case Enum.find(Source.running(), &(&1.source.key == kind)) do
      nil -> {:error, :kind, gettext("Pick what it is.")}
      source -> {:ok, source}
    end
  end

  defp checked(changeset, %{module: module, source: source}) do
    facts = %{
      kind: source.key,
      address: Changeset.get_attribute(changeset, :address),
      folder_id: Changeset.get_attribute(changeset, :folder_id),
      depth: Changeset.get_attribute(changeset, :depth),
      other_sites: Changeset.get_attribute(changeset, :other_sites)
    }

    case function_exported?(module, :check_source, 1) and module.check_source(facts) do
      {:error, sentence} ->
        {:error, if(facts.folder_id || source.key == "folder", do: :folder_id, else: :address),
         sentence}

      _ok ->
        :ok
    end
  end

  defp memory(changeset, actor, site_id) do
    case Changeset.changing_attribute?(changeset, :memory_id) do
      false ->
        :ok

      true ->
        id = Changeset.get_attribute(changeset, :memory_id)

        case Enum.any?(NoteForm.writable(actor, site_id), &(&1.id == id)) do
          true -> :ok
          false -> {:error, :memory_id, gettext("Pick a memory you may add notes to.")}
        end
    end
  end

  defp folder(changeset, actor, site_id) do
    case {Changeset.get_attribute(changeset, :folder_id), changeset.action_type} do
      {nil, _type} ->
        {:ok, nil}

      {_id, :update} ->
        {:ok, nil}

      {id, :create} ->
        case Ash.get(MediaCategory, id, actor: actor, tenant: site_id, load: [:path_label]) do
          {:ok, folder} -> {:ok, folder}
          {:error, _gone} -> {:error, :folder_id, gettext("Pick a folder of this site.")}
        end
    end
  end

  defp filled(%{action_type: :create} = changeset, %{source: source}, folder, actor_id, site_id) do
    every = Changeset.get_attribute(changeset, :every)

    changeset
    |> Changeset.force_change_attribute(:by_id, actor_id)
    |> Changeset.force_change_attribute(:name, name(changeset, source.label, folder))
    |> Changeset.force_change_attribute(:next_run_at, Sources.next_run(every, site_id))
  end

  defp filled(changeset, _source, _folder, _actor_id, site_id) do
    case Changeset.changing_attribute?(changeset, :every) do
      true ->
        every = Changeset.get_attribute(changeset, :every)

        Changeset.force_change_attribute(
          changeset,
          :next_run_at,
          Sources.next_run(every, site_id)
        )

      false ->
        changeset
    end
  end

  defp name(_changeset, _source, %{} = folder),
    do: String.slice("Media · " <> (folder.path_label || folder.name), 0, 200)

  defp name(changeset, label, nil) do
    case Changeset.get_attribute(changeset, :address) do
      address when is_binary(address) and address != "" ->
        address
        |> String.replace_prefix("https://", "")
        |> String.trim_trailing("/")
        |> String.slice(0, 200)

      _none ->
        label || gettext("A source")
    end
  end
end
