# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.AudienceReference do
  @moduledoc """
  Who may answer a card, worked out in memory on the rows of a world of
  `MishkaAutomation.Test.AudienceGen`: the frozen reference the property tests hold the database's
  rule (`MishkaAutomation.Decisions.Audience`) to. It is the behaviour the answer's validation had
  before the rule moved into SQL, written once more on plain rows:

    * `waits?/4`: whether the card waits for the person (the deck's question; an MCP hub card's
      lock apart), `only_named` keeping the cards that name them;
    * `lock/3`: what locks an MCP hub card for the person, and a card that asks to share a note:
      the people who decide read the note while it waits, once its owner asked by their own hand;
    * `answers?/3`: whether they may answer it, `waits?/4` and no lock;
    * `only_reads?/3`: whether a card that waits for them is one they can neither answer nor end.
  """

  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Knowledge.OwnCall
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @reads_all "admin:dashboard:automation:*"

  @doc "Whether `person` may answer `card` in `world`."
  @spec answers?(map(), map(), map()) :: boolean()
  def answers?(card, person, world),
    do: waits?(card, person, world) and lock(card, person, world) == :none

  @doc "Whether `card` waits for `person` in `world`."
  @spec waits?(map(), map(), map(), boolean()) :: boolean()
  def waits?(card, person, world, only_named \\ false) do
    named_or_all?(card, person, world, only_named) and not kept_from?(card, person)
  end

  defp named_or_all?(card, person, world, only_named),
    do: same_site?(card, person) and decides(card, person, world, only_named)

  @doc "Whether `card` waits for more than the owner of its note, so the site's number counts it."
  @spec asks?(map()) :: boolean()
  def asks?(card), do: not kept_from?(card, %{id: nil})

  # An open card about a note of somebody else's own, which they have not asked to share.
  defp kept_from?(%{purpose: :share, note: note} = card, person) do
    is_nil(note.archived_at) and asked_lock(card) == :owner_first and note.owner_id != person.id
  end

  defp kept_from?(_card, _person), do: false

  defp same_site?(_card, %{site_id: nil}), do: true
  defp same_site?(%{site_id: site_id}, %{site_id: site_id}), do: true
  defp same_site?(_card, _person), do: false

  defp decides(%{decision: %{"sandbox_for" => tried}}, person, _world, _only)
       when is_binary(tried),
       do: person.id == tried

  defp decides(card, person, world, true),
    do: card.purpose != :level and named?(card, person, world)

  defp decides(card, person, world, false) do
    reads_all?(person) or
      case card.purpose do
        :level -> raises?(card, person, world)
        _other -> named?(card, person, world)
      end
  end

  @doc "Whether `person` reads every card of their site."
  @spec reads_all?(map()) :: boolean()
  def reads_all?(%{site_id: nil}), do: true
  def reads_all?(person), do: Enum.any?(held(person), &AccessPermissions.covers?(&1, @reads_all))

  defp raises?(card, person, world) do
    to = (card.decision || %{})["to"] || 4

    Enum.any?(
      world.members,
      &(&1.user_id == person.id and &1.project_id == card.project_id and is_integer(&1.raise_to) and
          &1.raise_to >= to)
    )
  end

  defp named?(card, person, world), do: Enum.any?(card.asked, &names?(&1, card, person, world))

  defp names?("user:" <> id, _card, %{id: id}, _world), do: true

  defp names?("permission:" <> name, _card, person, _world) do
    case String.split(name, ":", parts: 3) do
      ["admin", "api", _area] -> false
      _counts -> Enum.any?(held(person), &AccessPermissions.covers?(&1, name))
    end
  end

  defp names?("role:" <> _role, %{run_id: nil}, _person, _world), do: false
  defp names?("role:" <> _role, _card, %{site_id: nil}, _world), do: false

  defp names?("role:" <> role, card, person, world) do
    roles = role |> Value.known_role() |> ProjectRole.answering(card.site_id)

    Enum.any?(
      world.members,
      &(&1.user_id == person.id and &1.project_id == card.project_id and &1.may_answer and
          &1.role in roles)
    )
  end

  defp names?(_name, _card, _person, _world), do: false

  @doc "What locks the MCP hub or share `card` for `person`, `:none` when nothing does."
  @spec lock(map(), map(), map()) :: atom()
  def lock(%{purpose: :hub, decision: decision} = card, person, world) do
    acts_as = decision["acts_as"]
    acting = Enum.find(world.people, &(&1.id == acts_as))

    free? = reaches?(person, acting) and covers?(person, card.acts_with, held(acting))

    cond do
      acts_as == person.id -> :none
      free? and OwnCall.own_card?(decision) -> :own
      free? -> :none
      is_nil(person.site_id) or match?(%{site_id: site} when is_binary(site), acting) -> :rights
      true -> :master_only
    end
  end

  def lock(%{purpose: :share, note: note} = card, person, world) do
    there? = is_nil(note.archived_at)

    cond do
      there? and note.scope == :personal and note.owner_id == person.id -> :none
      not named_or_all?(card, person, world, false) -> :not_yours
      not there? -> :gone
      true -> asked_lock(card)
    end
  end

  def lock(_card, _person, _world), do: :none

  defp asked_lock(%{note: %{scope: :personal}, request: %{owner_asked: false}}), do: :owner_first
  defp asked_lock(_card), do: :none

  @doc "Whether `person`, whom `card` waits for, can neither answer nor end it."
  @spec only_reads?(map(), map(), map()) :: boolean()
  def only_reads?(card, person, world),
    do:
      (card.decision || %{})["not_by"] == person.id or
        (card.purpose == :hub and lock(card, person, world) in [:rights, :master_only])

  @doc "Whether `card`, which waits for `person`, is their own and not one they see since they read them all."
  @spec own?(map(), map(), map()) :: boolean()
  def own?(%{given_to_id: "" <> id}, person, _world), do: id == person.id

  def own?(card, person, world),
    do:
      decides(card, person, world, true) or
        (card.purpose == :level and raises?(card, person, world))

  @doc "The last groups of the deck: 11 for a card `person` can only read, 10 for one they can only end, else nil."
  @spec stands_last(map(), map(), map()) :: 10 | 11 | nil
  def stands_last(card, person, world) do
    cond do
      only_reads?(card, person, world) -> 11
      lock(card, person, world) in [:own, :gone] -> 10
      true -> nil
    end
  end

  # The rights of then, when the card kept them; an older card's are those of now, and nobody but a
  # master knows them once they are none.
  defp covers?(%{site_id: site_id}, nil, []) when is_binary(site_id), do: false
  defp covers?(person, nil, now), do: AccessPermissions.beyond(person, now) == []
  defp covers?(person, held, _now), do: AccessPermissions.beyond(person, held) == []

  defp reaches?(%{site_id: nil}, _acting), do: true
  defp reaches?(%{site_id: site_id}, %{site_id: site_id}) when is_binary(site_id), do: true
  defp reaches?(_person, _acting), do: false

  defp held(%{permissions: permissions}) when is_list(permissions),
    do: for(%{name: name} <- permissions, do: name)

  defp held(_nobody), do: []
end
