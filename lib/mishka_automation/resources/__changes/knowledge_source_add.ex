# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeSourceAdd do
  @moduledoc """
  What `MishkaAutomation.KnowledgeSource :add` (and `:master_add`, `:edit`) checks and fills
  before a source is kept, nothing fetched:

    * its kind is a source that captures by itself (`MishkaAutomation.Knowledge.Source.running/0`)
      and the source's own `check_source/1` takes it (an `https://` address that names a site and
      is not, or does not resolve to, an address inside a private network; a folder);
    * its memory is one the person may add notes to on the site
      (`MishkaAutomation.Knowledge.NoteForm.writable/2`), and its folder is of the site: one read
      each, only when they are given or change;
    * a chat room is one a source may keep from, as the person may read it
      (`MishkaAutomation.Knowledge.Source.ChatRoom.room/3`), and its memory is no personal one: people who are told
      that a room is kept are not told that one person keeps it;
    * the memory does not follow the same address (or folder) already, a removed source aside
      ("This memory already follows that address."): one read on an add, and on an edit that
      moves it to another memory;
    * on add, its name (the site and path of its address, or `Media · <folder>`), its person
      (`by`) and its first time (`MishkaAutomation.Knowledge.Sources.next_run/3`, a room's at once, since it is told
      first); on an edit that changes `every`, the next time again, and one that changes what of a room is kept has it
      told again.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  import Ash.Expr

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.{NoteForm, Source, Sources}
  alias MishkaAutomation.Knowledge.Source.ChatRoom
  alias MishkaAutomation.KnowledgeSource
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
           :ok <- followed(changeset, site_id),
           {:ok, room} <- room(changeset, actor, site_id),
           {:ok, folder} <- folder(changeset, actor, site_id) do
        changeset |> filled(source, folder, actor_id, site_id) |> of_room(room)
      else
        {:error, field, sentence} ->
          Changeset.add_error(changeset, field: field, message: sentence)
      end
    end)
  end

  def change(changeset, _opts, _context),
    do: Changeset.add_error(changeset, field: :kind, message: gettext("Sign in to add a source."))

  @doc """
  What the source's own check (`check_source/1`) answers for the kind and the address or folder
  of `changeset`, as the add refuses it (`"address: The address points inside a private
  network."`), or `nil` when it takes them: the hub's prechecks say it before a person is asked
  (`MishkaAutomation.Hooks.KnowledgePrechecks`). Nothing is read from the database.
  """
  @spec refusal(Changeset.t()) :: String.t() | nil
  def refusal(changeset) do
    with {:ok, source} <- running(changeset),
         :ok <- checked(changeset, source) do
      nil
    else
      {:error, field, sentence} -> "#{field}: #{sentence}"
    end
  end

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
      other_sites: Changeset.get_attribute(changeset, :other_sites),
      room_id: Changeset.get_attribute(changeset, :room_id),
      keeps: Changeset.get_attribute(changeset, :keeps)
    }

    case function_exported?(module, :check_source, 1) and module.check_source(facts) do
      {:error, sentence} ->
        {:error, asked(facts), sentence}

      _ok ->
        :ok
    end
  end

  defp asked(%{kind: "chat_room"}), do: :room_id
  defp asked(%{kind: "folder"}), do: :folder_id
  defp asked(%{folder_id: id}) when is_binary(id), do: :folder_id
  defp asked(_facts), do: :address

  defp memory(changeset, actor, site_id) do
    case Changeset.changing_attribute?(changeset, :memory_id) do
      false ->
        :ok

      true ->
        id = Changeset.get_attribute(changeset, :memory_id)

        room? = Changeset.get_attribute(changeset, :kind) == "chat_room"

        case Enum.find(NoteForm.writable(actor, site_id), &(&1.id == id)) do
          nil ->
            {:error, :memory_id, gettext("Pick a memory you may add notes to.")}

          %{kind: :personal} when room? ->
            {:error, :memory_id,
             gettext(
               "A chat room goes into the memory of a project or of the site, not your own."
             )}

          _writable ->
            :ok
        end
    end
  end

  # One source per address (or folder) of a memory, a removed one aside: checked on an add and on
  # an edit that moves it to another memory, one read; the identities keep a race out.
  defp followed(%{action_type: :update} = changeset, site_id) do
    case Changeset.changing_attribute?(changeset, :memory_id) do
      true -> taken(changeset, site_id, changeset.data.id)
      false -> :ok
    end
  end

  defp followed(changeset, site_id), do: taken(changeset, site_id, nil)

  defp taken(changeset, site_id, id) do
    memory_id = Changeset.get_attribute(changeset, :memory_id)
    kind = Changeset.get_attribute(changeset, :kind)

    field =
      Enum.find([:folder_id, :room_id], :address, &Changeset.get_attribute(changeset, &1))

    value = Changeset.get_attribute(changeset, field)

    KnowledgeSource
    |> Ash.Query.filter(memory_id == ^memory_id and kind == ^kind and is_nil(archived_at))
    |> Ash.Query.filter(^ref(field) == ^value)
    |> then(&if(id, do: Ash.Query.filter(&1, id != ^id), else: &1))
    |> Ash.exists?(tenant: site_id, authorize?: false)
    |> case do
      false ->
        :ok

      true when field == :address ->
        {:error, :address, gettext("This memory already follows that address.")}

      true when field == :room_id ->
        {:error, :room_id, gettext("This memory already follows that room.")}

      true ->
        {:error, :folder_id, gettext("This memory already follows that folder.")}
    end
  end

  # A room is picked once; what is kept of it may change, and is told again then.
  defp room(%{action_type: :update}, _actor, _site_id), do: {:ok, nil}

  defp room(changeset, actor, site_id) do
    with id when is_binary(id) <- Changeset.get_attribute(changeset, :room_id),
         {:error, sentence} <- ChatRoom.room(id, actor, site_id) do
      {:error, :room_id, sentence}
    else
      nil -> {:ok, nil}
      {:ok, room} -> {:ok, room}
    end
  end

  defp of_room(changeset, %{} = room),
    do:
      Changeset.force_change_attributes(changeset, %{
        name: ChatRoom.name(room),
        next_run_at: DateTime.utc_now()
      })

  defp of_room(%{action_type: :update} = changeset, nil) do
    case Enum.any?([:keeps, :whose], &Changeset.changing_attribute?(changeset, &1)) do
      true ->
        Changeset.force_change_attributes(changeset, %{
          told_at: nil,
          next_run_at: DateTime.utc_now()
        })

      false ->
        changeset
    end
  end

  defp of_room(changeset, nil), do: changeset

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
