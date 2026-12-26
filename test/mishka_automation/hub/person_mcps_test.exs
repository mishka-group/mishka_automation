# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.PersonMcpsTest do
  @moduledoc """
  One rule, three shapes (owner item 5): whether a person may use an MCP is asked for one pair
  (`Hub.Auth.refusal/2`, and `refusal/3` with their lists known), as the people of one MCP
  (`who_may_use/4`), and as the MCPs of one person (`mcps_for/3`, and `groups_for/2` for the
  built-in ones). For every kind of person, every access of an MCP, on a list or not, paused or
  not, and the site's users let in or not, the three give the same answer.
  """
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Hub

  require Ash.Query

  alias MishkaAutomation.Hooks.HubMadeGroups
  alias MishkaAutomation.Hub.{Auth, Caller, Catalog, Group}
  alias MishkaAutomation.Hub.Page.McpPage
  alias MishkaAutomation.HubMcp
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @area "admin:dashboard:automation:project"
  @keys "admin:dashboard:automation:hub:keys"
  @manage "admin:dashboard:automation:hub:manage"
  @picked ["hub_test:project:read", "hub_test.my_projects"]

  setup :serve_localhost!

  setup %{site: site} do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    other = create_site!()
    admin = create_user_with_permissions!([@manage, @keys, @area], site_id: site.id)

    people = %{
      master: create_user_with_permissions!(["*"], []),
      admin: admin,
      staff: create_user_with_permissions!([@area], site_id: site.id),
      member: create_user_with_permissions!([], site_id: site.id),
      listed_member: create_user_with_permissions!([], site_id: site.id),
      other_staff: create_user_with_permissions!([@area], site_id: other.id)
    }

    mcps =
      for access <- [:staff, :people, :everyone, :open], paused? <- [false, true] do
        key = "#{access}#{if paused?, do: "-paused", else: ""}"
        mcp = mcp!(admin, site.id, key, access)

        if access == :people do
          for who <- [:staff, :listed_member], do: hub_mcp_person!(mcp, people[who], actor: admin)
        end

        if paused?,
          do: mcp |> Ash.Changeset.for_update(:pause, %{}, actor: admin) |> Ash.update!(),
          else: mcp
      end

    %{people: Map.new(people, fn {who, user} -> {who, loaded(user)} end), mcps: mcps}
  end

  defp mcp!(admin, site_id, key, :open),
    do:
      [key: key, tools: @picked, actor: admin, tenant: site_id]
      |> hub_mcp!()
      |> Ash.Seed.update!(%{access: :open})

  defp mcp!(admin, site_id, key, access),
    do: hub_mcp!(key: key, tools: @picked, access: access, actor: admin, tenant: site_id)

  defp loaded(user), do: Ash.load!(user, [permissions: [:name]], authorize?: false)

  defp group(%HubMcp{} = mcp) do
    {:ok, group} = mcp |> HubMadeGroups.group() |> Group.builder()
    group
  end

  defp may?(user, site_id, group) do
    {:ok, caller} = Caller.builder(%{user: user, site_id: site_id, group: group.key})
    Caller.on_own_site?(caller) and is_nil(Auth.refusal(caller, group))
  end

  defp among_people?(user, site_id, group),
    do:
      User
      |> Ash.Query.filter(id == ^user.id)
      |> Auth.who_may_use(group, site_id, true)
      |> Ash.exists?(authorize?: false)

  defp among_mcps?(user, site_id, mcp),
    do:
      HubMcp
      |> Ash.Query.filter(id == ^mcp.id)
      |> Auth.mcps_for(user, site_id)
      |> Ash.exists?(authorize?: false, tenant: site_id)

  defp listed(user, site_id),
    do:
      MishkaAutomation.HubMcpPerson
      |> Ash.Query.filter(user_id == ^user.id)
      |> Ash.read!(authorize?: false, tenant: site_id)
      |> MapSet.new(& &1.mcp_id)

  for site_users? <- [false, true] do
    @site_users site_users?
    test "the three shapes agree on every person and every made MCP, site users let in: #{site_users?}",
         ctx do
      :ok =
        if @site_users,
          do: open_to_site_users!(ctx.site.id),
          else: close_to_site_users!(ctx.site.id)

      for {who, user} <- ctx.people, mcp <- ctx.mcps do
        group = group(mcp)
        may? = may?(user, ctx.site.id, group)
        {:ok, caller} = Caller.builder(%{user: user, site_id: ctx.site.id, group: group.key})

        assert among_mcps?(user, ctx.site.id, mcp) == may?, "mcps_for: #{who} on #{mcp.key}"

        assert among_people?(user, ctx.site.id, group) == may?,
               "who_may_use: #{who} on #{mcp.key}"

        assert is_nil(Auth.refusal(caller, group, listed(user, ctx.site.id))) ==
                 is_nil(Auth.refusal(caller, group)),
               "refusal/3: #{who} on #{mcp.key}"
      end

      for {who, user} <- ctx.people, group <- Catalog.groups() do
        built_in = Enum.map(Auth.groups_for(user, ctx.site.id), & &1.key)

        assert group.key in built_in == may?(user, ctx.site.id, group),
               "groups_for: #{who} on #{group.key}"
      end
    end
  end

  test "a person on no list, a listed one and a master get the MCPs the door lets them use",
       ctx do
    keys = fn who ->
      HubMcp
      |> Auth.mcps_for(ctx.people[who], ctx.site.id)
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)
      |> Enum.map(& &1.key)
      |> Enum.sort()
    end

    assert keys.(:master) ==
             ~w(everyone everyone-paused people people-paused staff staff-paused)

    assert keys.(:staff) == ~w(everyone everyone-paused people people-paused staff staff-paused)
    assert keys.(:admin) == ~w(everyone everyone-paused staff staff-paused)
    assert keys.(:member) == []
    assert keys.(:other_staff) == []
  end

  describe "a list" do
    defp list(ctx, mcp, user, tenant \\ nil) do
      MishkaAutomation.HubMcpPerson
      |> Ash.Changeset.for_create(:add, %{mcp_id: mcp.id, user_id: user.id},
        actor: ctx.people.admin,
        tenant: tenant || ctx.site.id
      )
      |> Ash.create()
    end

    defp mcp(ctx, key), do: Enum.find(ctx.mcps, &(&1.key == key))

    test "takes a person of the site on an MCP of listed people", ctx do
      assert {:ok, _row} = list(ctx, mcp(ctx, "people"), ctx.people.member)
    end

    test "is refused on an MCP of staff, of everyone or open to anyone", ctx do
      for key <- ~w(staff everyone open) do
        assert {:error, error} = list(ctx, mcp(ctx, key), ctx.people.member)
        assert Exception.message(error) =~ "Only an MCP of the people you list takes a list", key
      end
    end

    test "is refused for another site's MCP, another site's person and a master", ctx do
      other = create_site!()
      :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")
      admin = create_user_with_permissions!([@manage], site_id: other.id)
      theirs = mcp!(admin, other.id, "theirs", :people)

      assert {:error, error} = list(ctx, theirs, ctx.people.member)
      assert Exception.message(error) =~ "This site has no such MCP"

      for who <- [:other_staff, :master] do
        assert {:error, error} = list(ctx, mcp(ctx, "people"), ctx.people[who])
        assert Exception.message(error) =~ "Pick a person of this site", "#{who}"
      end
    end
  end

  describe "the MCPs of one person (hub_list with person)" do
    defp for_person(ctx, who, opts \\ []) do
      HubMcp
      |> Ash.Query.for_read(:hub_list, %{person: ctx.people[who].id},
        actor: Keyword.get(opts, :actor, ctx.people.admin),
        tenant: ctx.site.id
      )
      |> Ash.read!(page: [limit: Keyword.get(opts, :limit, 20)])
      |> Map.fetch!(:results)
    end

    defp hows(rows), do: rows |> Map.new(&{&1.key, &1.person_on.how}) |> Enum.sort()

    test "say how each may be used, the list row to take off, and their keys and calls", ctx do
      hub_key!(
        user_id: ctx.people.staff.id,
        group: "people",
        actor: ctx.people.admin,
        tenant: ctx.site.id
      )

      rows = for_person(ctx, :staff)

      assert hows(rows) == [
               {"everyone", :everyone},
               {"everyone-paused", :everyone},
               {"people", :listed},
               {"people-paused", :listed},
               {"staff", :staff},
               {"staff-paused", :staff}
             ]

      people = Enum.find(rows, &(&1.key == "people"))

      assert %{keys: 1, agents: 0, calls: 0, refusal: nil, listed_id: listed_id} =
               people.person_on

      assert %{id: ^listed_id} =
               Ash.get!(MishkaAutomation.HubMcpPerson, listed_id,
                 authorize?: false,
                 tenant: ctx.site.id
               )

      assert Enum.all?(rows, &(&1.person_on.how != :listed or &1.person_on.listed_id))
    end

    test "say when the person last used one with a key that is revoked by now, no longer counted",
         ctx do
      user_id = ctx.people.staff.id
      made = [user_id: user_id, group: "people", actor: ctx.people.admin, tenant: ctx.site.id]

      %{last_used_at: %DateTime{} = used_at} =
        key =
        made
        |> hub_key!()
        |> Ash.Changeset.for_update(:touch, %{}, authorize?: false, tenant: ctx.site.id)
        |> Ash.update!()

      {:ok, _revoked} =
        MishkaAutomation.Scope.update(key, :revoke, %{why: "Lost"}, ctx.people.admin)

      on = &Enum.find(for_person(ctx, :staff), fn row -> row.key == "people" end).person_on[&1]

      assert %{keys: 0, last_used_at: ^used_at} = %{
               keys: on.(:keys),
               last_used_at: on.(:last_used_at)
             }

      view = %{key: "people", site_id: ctx.site.id}
      assert McpPage.users(view) == []

      hub_key!(made)
      assert [%{keys: 1, last_used_at: ^used_at}] = McpPage.users(view)

      assert %{keys: 1, last_used_at: ^used_at} = %{
               keys: on.(:keys),
               last_used_at: on.(:last_used_at)
             }
    end

    test "list a site user's MCPs only while the site lets them in, and what waits for them",
         ctx do
      :ok = close_to_site_users!(ctx.site.id)

      assert [{"people", :listed}, {"people-paused", :listed}] =
               hows(for_person(ctx, :listed_member))

      assert Enum.all?(
               for_person(ctx, :listed_member),
               &(&1.person_on.refusal == :site_users_off)
             )

      assert for_person(ctx, :member) == []

      :ok = open_to_site_users!(ctx.site.id)

      assert hows(for_person(ctx, :listed_member)) == [
               {"everyone", :everyone},
               {"everyone-paused", :everyone},
               {"people", :listed},
               {"people-paused", :listed}
             ]

      assert Enum.all?(for_person(ctx, :listed_member), &is_nil(&1.person_on.refusal))
    end

    test "a master's page lists every site's MCPs but open ones, each with its site", ctx do
      rows =
        HubMcp
        |> Ash.Query.for_read(:master_hub_list, %{person: ctx.people.master.id},
          actor: ctx.people.master
        )
        |> Ash.Query.filter(site_id == ^ctx.site.id)
        |> Ash.read!(page: [limit: 20])
        |> Map.fetch!(:results)

      assert length(rows) == 6
      assert Enum.all?(rows, &(&1.person_on.how == :master))
    end

    test "a master on All sites reads a site person's own site only", ctx do
      rows =
        HubMcp
        |> Ash.Query.for_read(:master_hub_list, %{person: ctx.people.staff.id},
          actor: ctx.people.master
        )
        |> Ash.read!(page: [limit: 20])
        |> Map.fetch!(:results)

      assert hows(rows) == hows(for_person(ctx, :staff))
    end

    test "find nothing for another site's person, and a site admin reads nothing of another site",
         ctx do
      assert for_person(ctx, :other_staff) == []

      other = create_site!()
      stranger = create_user_with_permissions!([@manage], site_id: other.id)

      assert {:ok, %{results: []}} =
               HubMcp
               |> Ash.Query.for_read(:hub_list, %{person: ctx.people.staff.id},
                 actor: stranger,
                 tenant: ctx.site.id
               )
               |> Ash.read(page: [limit: 20])
    end

    test "cost the same queries for one MCP and for forty", ctx do
      count = fn ->
        {_rows, queries} =
          MishkaAutomation.Test.Case.queries(fn -> for_person(ctx, :staff, limit: 40) end)

        length(queries)
      end

      few = count.()

      for n <- 1..34,
          do:
            mcp!(
              ctx.people.admin,
              ctx.site.id,
              "more#{n}",
              Enum.at([:staff, :everyone], rem(n, 2))
            )

      assert length(for_person(ctx, :staff, limit: 40)) == 40
      assert count.() == few
      assert few <= 6
    end
  end
end
