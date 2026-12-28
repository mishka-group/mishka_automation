# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.AudiencePropertyTest do
  use MishkaAutomation.Test.Case, async: true
  use ExUnitProperties

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Decisions.{Audience, People}
  alias MishkaAutomation.People.{Roster, Tiles}
  alias MishkaAutomation.Resources.Preparations.DeckOrder
  alias MishkaAutomation.Resources.Validations.MayAnswer
  alias MishkaAutomation.Test.{AudienceGen, AudienceReference}
  alias MishkaAutomation.Wait
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User

  @runs "AUDIENCE_RUNS" |> System.get_env("30") |> String.to_integer()

  setup do
    %{sites: [create_site!(), create_site!()]}
  end

  # The two last groups of the deck, else whether the card stands with the person's own.
  defp part(group) when group in [10, 11], do: group
  defp part(group), do: group <= 5

  defp part_of(card, person, world) do
    case AudienceReference.stands_last(card, person, world) do
      nil -> AudienceReference.own?(card, person, world)
      last -> last
    end
  end

  defp each_pair(world, fun) do
    for card <- world.cards, person <- world.people, do: fun.(card, person)
  end

  defp validation?(card, person) do
    card
    |> Map.delete(:project_id)
    |> Ash.Changeset.new()
    |> Ash.Changeset.set_tenant(card.site_id)
    |> MayAnswer.validate([], %{actor: person})
    |> then(&match?(:ok, &1))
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
    |> Ash.Query.load(deck_group: DeckOrder.args(person))
    |> Ash.read!(authorize?: false)
    |> Map.new(&{&1.id, &1.deck_group})
  end

  describe "the deck, the answer and the People rows read the reference" do
    property "the answer's check is the reference", ctx do
      check all(seed <- AudienceGen.seeds(), max_runs: @runs) do
        AudienceGen.in_world(fn ->
          world = AudienceGen.seed!(seed, ctx.sites)

          each_pair(world, fn card, person ->
            assert validation?(card, person) == AudienceReference.answers?(card, person, world),
                   "world #{seed}: #{inspect(card.asked)} #{card.purpose} for #{person.id}"
          end)

          AudienceGen.clean!(world)
        end)
      end
    end

    property "the deck reads the reference's cards", ctx do
      check all(seed <- AudienceGen.seeds(), only_mine <- StreamData.boolean(), max_runs: @runs) do
        AudienceGen.in_world(fn ->
          world = AudienceGen.seed!(seed, ctx.sites)

          for person <- world.people do
            read = deck(world, person, only_mine)

            for card <- world.cards do
              expected =
                AudienceReference.waits?(
                  card,
                  person,
                  world,
                  only_mine and AudienceReference.reads_all?(person)
                )

              assert is_map_key(read, card.id) == expected,
                     "world #{seed}: deck #{inspect(card.asked)} #{card.purpose} for #{person.id}"

              if expected do
                assert part(read[card.id]) == part_of(card, person, world),
                       "world #{seed}: group of #{card.purpose} for #{person.id}"
              end
            end
          end

          AudienceGen.clean!(world)
        end)
      end
    end

    property "the People rows count the reference's cards for each person", ctx do
      check all(seed <- AudienceGen.seeds(), max_runs: @runs) do
        AudienceGen.in_world(fn ->
          world = AudienceGen.seed!(seed, ctx.sites)

          for site_id <- [nil | world.sites] do
            people = Roster.page(site_id, %{}, 0, 500).people
            cards = Enum.filter(world.cards, &(is_nil(site_id) or &1.site_id == site_id))

            asking = Enum.filter(cards, &AudienceReference.asks?/1)

            waits? =
              &AudienceReference.waits?(
                &1,
                Enum.find(world.people, fn p -> p.id == &2.id end),
                world
              )

            only_read = fn person ->
              Enum.count(
                asking,
                &(waits?.(&1, person) and AudienceReference.only_reads?(&1, person.user, world))
              )
            end

            for person <- people do
              expected = Enum.count(asking, &waits?.(&1, person)) - only_read.(person)

              assert person.waiting == expected,
                     "world #{seed}: #{person.id} on #{inspect(site_id)} waits on #{person.waiting}"
            end

            # `one/2` is the page's read for one person: someone with cards and someone with none.
            for person <- both_sides(people, &(&1.waiting > 0)) do
              one = Roster.one(site_id, person.id)

              assert {one.waiting, one.only_read} == {person.waiting, only_read.(person)},
                     "world #{seed}: #{person.id} alone on #{inspect(site_id)}"
            end

            numbers = Tiles.compute(site_id)
            assert numbers.waiting == length(asking)
            assert numbers.all == length(people)

            assert numbers.on ==
                     Enum.count(
                       people,
                       &(not &1.owner? and Enum.any?(asking, fn card -> waits?.(card, &1) end))
                     ),
                   "world #{seed}: on #{inspect(site_id)}"

            for card <- numbers.cards do
              full = Enum.find(cards, &(&1.id == card.id))

              assert MapSet.new(card.who, & &1.id) ==
                       MapSet.new(for(person <- people, waits?.(full, person), do: person.id)),
                     "world #{seed}: who of #{inspect(full.asked)}"
            end
          end

          AudienceGen.clean!(world)
        end)
      end
    end
  end

  describe "the rule in the database" do
    property "a card's waits_for and hub_lock answer as the reference, read as each person",
             ctx do
      check all(seed <- AudienceGen.seeds(), max_runs: @runs) do
        AudienceGen.in_world(fn ->
          world = AudienceGen.seed!(seed, ctx.sites)
          ids = Enum.map(world.cards, & &1.id)

          for person <- world.people, tenant <- Enum.uniq([person.site_id, nil]) do
            args = Audience.args(person)

            # Both forms of `waits_for` in the one read, each under its own name.
            read =
              Wait
              |> Ash.Query.filter(id in ^ids)
              |> Ash.Query.load(
                waits_for: Map.put(args, :only_named, false),
                hub_lock: args
              )
              |> Ash.Query.load_calculation_as(
                :waits_for,
                :named_for,
                Map.put(args, :only_named, true)
              )
              |> Ash.read!(action: :engine_read, authorize?: false, tenant: tenant)
              |> Map.new(&{&1.id, &1})

            for card <- world.cards, Map.has_key?(read, card.id) do
              row = read[card.id]

              for {only_named, waits_for} <- [
                    {false, row.waits_for},
                    {true, row.calculations.named_for}
                  ] do
                assert waits_for == AudienceReference.waits?(card, person, world, only_named),
                       "world #{seed}: waits_for #{inspect(card.asked)} #{card.purpose} #{inspect(card.decision)} for #{inspect(Enum.map(person.permissions, & &1.name))} #{person.site_id} (tenant #{inspect(tenant)}, only #{only_named})"
              end

              assert row.hub_lock == AudienceReference.lock(card, person, world),
                     "world #{seed}: hub_lock #{inspect(card.decision)} for #{person.id}"
            end
          end

          AudienceGen.clean!(world)
        end)
      end
    end

    property "a read of people finds who a card waits for, and counts each one's cards", ctx do
      check all(seed <- AudienceGen.seeds(), max_runs: @runs) do
        AudienceGen.in_world(fn ->
          world = AudienceGen.seed!(seed, ctx.sites)
          ids = Enum.map(world.cards, & &1.id)
          people = Enum.map(world.people, & &1.id)
          rule = Audience.waits_for(Audience.parent_person(), false, :all)

          counted =
            User
            |> Ash.Query.filter(id in ^people)
            |> Ash.Query.aggregate(:waiting, :list, Wait,
              field: :id,
              query: [filter: Ash.Expr.expr(id in ^ids and ^rule)],
              authorize?: false,
              multitenancy: :bypass
            )
            |> Ash.read!(authorize?: false, tenant: nil)
            |> Map.new(&{&1.id, MapSet.new(&1.aggregates.waiting || [])})

          for person <- world.people do
            expected =
              for card <- world.cards,
                  AudienceReference.waits?(card, person, world),
                  into: MapSet.new(),
                  do: card.id

            assert counted[person.id] == expected, "world #{seed}: cards of #{person.id}"
          end

          for card <- Enum.take_random(world.cards, 3) do
            card_id = card.id

            found =
              User
              |> Ash.Query.filter(id in ^people and exists(Wait, id == ^card_id and ^rule))
              |> Ash.read!(authorize?: false, tenant: nil)
              |> MapSet.new(& &1.id)

            expected =
              for person <- world.people,
                  AudienceReference.waits?(card, person, world),
                  into: MapSet.new(),
                  do: person.id

            assert found == expected, "world #{seed}: people of #{inspect(card.asked)}"
          end

          AudienceGen.clean!(world)
        end)
      end
    end

    property "person first and card first find the same people, the reference's", ctx do
      check all(seed <- AudienceGen.seeds(), max_runs: @runs) do
        AudienceGen.in_world(fn ->
          world = AudienceGen.seed!(seed, ctx.sites)
          people = Enum.map(world.people, & &1.id)

          read = fn filter ->
            User
            |> Ash.Query.filter(id in ^people and ^filter)
            |> Ash.read!(authorize?: false, tenant: nil)
            |> MapSet.new(& &1.id)
          end

          waited = fn cards ->
            for person <- world.people,
                Enum.any?(cards, &AudienceReference.waits?(&1, person, world)),
                into: MapSet.new(),
                do: person.id
          end

          scopes =
            [{:all, world.cards}] ++
              for site <- ctx.sites,
                  do: {{:site, site.id}, Enum.filter(world.cards, &(&1.site_id == site.id))}

          for {sites, cards} <- scopes, cards != [] do
            ids = Enum.map(cards, & &1.id)
            card_first = Audience.waits_for(Audience.parent_person(), false, sites)
            person_first = read.(Audience.waited_by(Ash.Expr.expr(id in ^ids), sites))

            assert person_first == read.(Ash.Expr.expr(exists(Wait, id in ^ids and ^card_first))),
                   "world #{seed}: #{inspect(sites)} person first against card first"

            assert person_first == waited.(cards), "world #{seed}: #{inspect(sites)} people"

            for card <- cards do
              card_id = card.id

              assert read.(Audience.waited_by(Ash.Expr.expr(id == ^card_id), sites)) ==
                       waited.([card]),
                     "world #{seed}: people of #{inspect(card.asked)} #{card.purpose}"
            end
          end

          AudienceGen.clean!(world)
        end)
      end
    end

    property "the people who may answer a card are those the reference lets answer it", ctx do
      check all(seed <- AudienceGen.seeds(), max_runs: @runs) do
        AudienceGen.in_world(fn ->
          world = AudienceGen.seed!(seed, ctx.sites)

          for card <- world.cards do
            expected =
              for person <- world.people,
                  person.site_id == card.site_id,
                  candidate?(person, card, world),
                  AudienceReference.answers?(card, person, world),
                  into: MapSet.new(),
                  do: person.id

            found = card |> People.may_answer() |> MapSet.new(& &1.id)

            assert found == expected,
                   "world #{seed}: may answer #{inspect(card.asked)} #{card.purpose}"

            for person <- both_sides(world.people, &AudienceReference.answers?(card, &1, world)) do
              assert Audience.may?(card, person.id) ==
                       AudienceReference.answers?(card, person, world),
                     "world #{seed}: may? #{inspect(card.asked)} for #{person.id}"
            end
          end

          AudienceGen.clean!(world)
        end)
      end
    end
  end

  # One person the reference lets answer a card and one it does not, when the world has them,
  # picked by the world's seed: `may?/2` is one query a person, so a card checks both sides of
  # the rule in two queries instead of one for every person of the world.
  defp both_sides(people, answers?) do
    {yes, no} = Enum.split_with(people, answers?)
    for side <- [yes, no], side != [], do: Enum.random(side)
  end

  @areas ["admin:dashboard:automation:decision", "admin:dashboard:automation:workflow"]

  # Whom "Give it to someone else" asks at all: a holder of the decision or the workflow area, or a
  # member the project of the card's run sends its cards to.
  defp candidate?(person, card, world) do
    Enum.any?(
      person.permissions,
      &Enum.any?(@areas, fn area -> AccessPermissions.covers?(&1.name, area) end)
    ) or
      (is_binary(card.run_id) and
         Enum.any?(
           world.members,
           &(&1.user_id == person.id and &1.project_id == card.project_id and &1.may_answer)
         ))
  end
end
