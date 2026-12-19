# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.AudiencePropertyTest do
  # The worlds put role tables in the node's settings cache.
  use MishkaAutomation.Test.Case, async: false
  use ExUnitProperties

  require Ash.Query

  alias MishkaAutomation.People.Roster
  alias MishkaAutomation.Resources.Validations.MayAnswer
  alias MishkaAutomation.Test.{AudienceGen, AudienceReference}
  alias MishkaAutomation.Wait

  setup do
    %{sites: [create_site!(), create_site!()]}
  end

  defp each_pair(world, fun) do
    for card <- world.cards, person <- world.people, do: fun.(card, person)
  end

  defp validation?(card, person) do
    card
    |> Map.delete(:project_id)
    |> Ash.Changeset.new()
    |> Ash.Changeset.set_tenant(card.site_id)
    |> MayAnswer.may?(person)
  end

  defp deck(world, person, only_mine) do
    ids = Enum.map(world.cards, & &1.id)

    Wait
    |> Ash.Query.for_read(:deck_waiting, %{only_mine: only_mine},
      actor: person,
      authorize?: false,
      tenant: person.site_id
    )
    |> Ash.Query.filter(id in ^ids)
    |> Ash.read!(authorize?: false)
    |> MapSet.new(& &1.id)
  end

  # The cards the deck reads by a held permission's name, a role name it does not know or a
  # level card a site's holder of all of Automation may raise: where it read differently from the
  # answer's validation.
  defp deck_drift?(card, person, only_mine) do
    Enum.any?(card.asked, &(String.starts_with?(&1, "permission:") or &1 == "role:boss")) or
      (only_mine and card.purpose == :level and not is_nil(person.site_id))
  end

  describe "the three copies of the rule before it moved into SQL" do
    property "the answer's validation is the reference", ctx do
      check all(seed <- AudienceGen.seeds(), max_runs: 60) do
        AudienceGen.in_world(fn ->
          world = AudienceGen.seed!(seed, ctx.sites)

          each_pair(world, fn
            card, %{site_id: site_id} = person when site_id in [nil, card.site_id] ->
              assert validation?(card, person) == AudienceReference.answers?(card, person, world),
                     "world #{seed}: #{inspect(card.asked)} #{card.purpose} for #{person.id}"

            _card, _other_site ->
              :tenancy
          end)

          AudienceGen.clean!(world)
        end)
      end
    end

    property "the deck reads the reference's cards but where it drifted", ctx do
      check all(seed <- AudienceGen.seeds(), only_mine <- StreamData.boolean(), max_runs: 60) do
        AudienceGen.in_world(fn ->
          world = AudienceGen.seed!(seed, ctx.sites)

          for person <- world.people do
            read = deck(world, person, only_mine)

            for card <- world.cards,
                expected =
                  AudienceReference.waits?(
                    card,
                    person,
                    world,
                    only_mine and AudienceReference.reads_all?(person)
                  ),
                MapSet.member?(read, card.id) != expected do
              assert deck_drift?(card, person, only_mine),
                     "world #{seed}: deck #{inspect(card.asked)} #{card.purpose} for #{person.id}"
            end
          end

          AudienceGen.clean!(world)
        end)
      end
    end

    property "the People page's count reads the reference's cards", ctx do
      check all(seed <- AudienceGen.seeds(), max_runs: 60) do
        AudienceGen.in_world(fn ->
          world = AudienceGen.seed!(seed, ctx.sites)

          for site_id <- world.sites do
            members = Roster.members(site_id)
            cards = Roster.waiting(site_id)

            for card <- cards,
                person <- world.people,
                full = Enum.find(world.cards, &(&1.id == card.id)) do
              shown = %{
                id: person.id,
                site_id: person.site_id,
                owner?: Roster.owner?(person),
                user: person
              }

              assert Roster.waits_for?(card, shown, members) ==
                       AudienceReference.waits?(full, person, world),
                     "world #{seed}: roster #{inspect(card.asked)} for #{person.id}"
            end
          end

          AudienceGen.clean!(world)
        end)
      end
    end
  end
end
