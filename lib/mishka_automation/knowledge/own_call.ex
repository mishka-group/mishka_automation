# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.OwnCall do
  @moduledoc """
  Whether a hub call that asks first is about something only the person it acts as may read: a note
  in their own notebook, a memory of their own or what is in one. `MishkaAutomation.Hub.Call` keeps
  the answer in the card's `decision`:

    * `"own"`: true for such a call. Then only that person reads the card and says yes to it, whatever
      rights anyone else holds (`MishkaAutomation.Decisions.Audience.hub_lock/1`, `:own`);
    * `"own_of"`: their name as every reader of the site may read it
      (`MishkaAutomation.People.kept/1`), for the one sentence the others read
      (`MishkaAutomation.Hub.Asked.title_for_anyone/1`).

  Only a call of Knowledge's own tools is marked (`tool?/1`). A new note is the person's own when it
  lands in their notebook: it names no memory, or a personal one, or asks for the whole site without
  the right to share, so it is kept to themselves. Anything else is when the note, or the memory it is
  in, is one person's. What they search for is their own too, as the log of their searches is.

  The mark is of the moment the call asked. A note that became one person's own since is found by the
  lock itself, and one that was shared since stays closed: when in doubt, the card is its person's.
  """

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.{Agent, Share}
  alias MishkaAutomation.{KnowledgeCapture, KnowledgeMemory, KnowledgeNote, People}

  @tools "^(knowledge[.]|automation:knowledge)"

  @doc "The names of Knowledge's tools, as a pattern of the database's `~`."
  @spec tools() :: String.t()
  def tools, do: @tools

  @doc """
  Whether `tool` is one of Knowledge's.

      iex> MishkaAutomation.Knowledge.OwnCall.tool?("knowledge.save")
      true

      iex> MishkaAutomation.Knowledge.OwnCall.tool?("blog:blog_post:update")
      false
  """
  @spec tool?(String.t()) :: boolean()
  def tool?(name), do: String.starts_with?(name, ["knowledge.", "automation:knowledge"])

  @doc """
  What the card of a call of `tool` keeps, see the moduledoc: `built` is what its action made of the
  arguments (`MishkaAutomation.Hub.DryRun.check/3`), `user` the person it acts as, `tenant` its site.
  Empty for any other tool. At most one read, of the memory or the note the call names.
  """
  @spec mark(map(), tuple() | nil, map(), String.t()) :: map()
  def mark(%{name: name, resource: resource}, built, user, tenant) do
    cond do
      not tool?(name) -> %{}
      resource == Agent -> %{"own" => true}
      own?(built, user, tenant) -> %{"own" => true, "own_of" => People.kept(user)}
      true -> %{"own" => false}
    end
  end

  @doc """
  Whether a card's `decision` is about something only the person it acts as reads. An older card kept
  no answer, so any of Knowledge's is.
  """
  @spec own_card?(map() | nil) :: boolean()
  def own_card?(%{"own" => own}), do: own == true
  def own_card?(%{"tool" => "" <> tool}), do: tool?(tool)
  def own_card?(_decision), do: false

  defp own?({_action, %Changeset{resource: KnowledgeNote} = changeset, nil}, user, tenant) do
    scope = Changeset.get_attribute(changeset, :scope)

    case memory(Changeset.get_attribute(changeset, :memory_id), tenant) do
      %{kind: kind} when kind != :personal ->
        scope == :personal or
          Share.narrow(%{scope: scope, memory_kind: kind}, nil, user) != nil

      _their_own_or_none ->
        true
    end
  end

  defp own?({_action, %Changeset{resource: KnowledgeMemory} = changeset, nil}, _user, _tenant),
    do: Changeset.get_attribute(changeset, :kind) == :personal

  defp own?({_action, %Changeset{attributes: made}, nil}, _user, tenant), do: alone?(made, tenant)
  defp own?({_action, _subject, %{} = record}, _user, tenant), do: alone?(record, tenant)
  defp own?(_no_record, _user, _tenant), do: false

  defp alone?(%KnowledgeCapture{}, _tenant), do: true
  defp alone?(%KnowledgeMemory{kind: kind}, _tenant), do: kind == :personal
  defp alone?(%{scope: scope}, _tenant) when is_atom(scope), do: scope == :personal

  defp alone?(%{note_id: id}, tenant) when is_binary(id),
    do: match?({:ok, %{scope: :personal}}, read(KnowledgeNote, id, tenant))

  defp alone?(%{memory_id: id}, tenant) when is_binary(id),
    do: match?(%{kind: :personal}, memory(id, tenant))

  defp alone?(_nobodys, _tenant), do: false

  defp memory(nil, _tenant), do: nil

  defp memory(id, tenant) do
    case read(KnowledgeMemory, id, tenant) do
      {:ok, memory} -> memory
      _none -> nil
    end
  end

  defp read(resource, id, tenant),
    do: Ash.get(resource, id, tenant: tenant, authorize?: false)
end
