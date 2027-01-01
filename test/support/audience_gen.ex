# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.AudienceGen do
  @moduledoc """
  Random worlds for the property tests of who may answer a card
  (`MishkaAutomation.Decisions.Audience`): two sites, their people and masters with permissions
  from a pool of wildcards, projects with members (role, "May answer", `raise_to`), a roles table
  overridden on some sites, and open cards of every kind (a step's with `asked` of every sort, a
  level card, an alert's, an MCP hub card acting as a person of its site, a master or someone
  gone, a sandbox try's, one that asks to share a note: a person's own, a project's or the
  site's, there or archived, asked by its owner's own hand or not).

  `seed!/2` writes one world with `Ash.Seed` (no action runs) from an integer, so a failing world is
  found again from its number; run it inside `in_world/1`, which rolls it back. The site role
  tables go into the settings cache only (`SettingsState.put/3`), taken out again after.
  `MishkaAutomation.Test.AudienceReference` answers the rule on the world's rows in memory.
  """

  require Ash.Query

  alias MishkaAutomation.Settings.Roles
  alias MishkaCmsCore.Accounts.{Permission, User, UserPermission}
  alias MishkaCmsCore.Runtime.States.SettingsState

  @held ~w(
    * admin:* admin:dashboard:* admin:api:* admin:dashboard:automation:* admin:api:automation:*
    admin:dashboard:automation:decision admin:dashboard:automation:workflow x:*:z x:y:z x:y a_b:c
    x:*
  )
  @asked_permissions ~w(
    admin:dashboard:automation:decision admin:api:automation:decision admin:dashboard:automation:*
    x:a:z x:a:b:z x:y:z x:y a_b:c axb:c admin:dashboard:automation:workflow x:y:z:w
  )
  @roles ~w(viewer runner editor publisher boss)

  @doc "The integers a property draws worlds from."
  @spec seeds() :: StreamData.t(pos_integer())
  def seeds, do: StreamData.integer(1..2_000_000_000)

  @doc "Runs `fun` in a savepoint of the test's transaction and rolls back what it wrote."
  @spec in_world((-> term())) :: term()
  def in_world(fun) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    {:error, {:world, result}} = repo.transaction(fn -> repo.rollback({:world, fun.()}) end)
    result
  end

  @doc """
  Writes the world numbered `seed` on `sites` (two site rows) and answers it: `%{users:, masters:,
  people:, members:, cards:, sites:, roles:}`, each user with its permissions loaded and each card
  with `project_id` (its run's project, or its workflow's for a level card) and a share card's
  `note` and `request`.
  """
  @spec seed!(pos_integer(), [map()]) :: map()
  def seed!(seed, sites) do
    :rand.seed(:exsss, {seed, seed * 7 + 1, seed * 13 + 5})
    site_ids = Enum.map(sites, & &1.id)

    site_users =
      for site_id <- site_ids, _ <- 1..between(3, 6), do: person!(site_id)

    masters = for _ <- 1..between(1, 2), do: person!(nil)
    people = site_users ++ masters

    projects =
      for site_id <- site_ids, _ <- 1..between(1, 2) do
        project =
          Ash.Seed.seed!(MishkaAutomation.Project, %{
            site_id: site_id,
            name: "P#{unique()}",
            slug: "p#{unique()}"
          })

        workflow =
          Ash.Seed.seed!(MishkaAutomation.Workflow, %{
            site_id: site_id,
            project_id: project.id,
            name: "W#{unique()}"
          })

        run =
          Ash.Seed.seed!(MishkaAutomation.Run, %{
            site_id: site_id,
            workflow_id: workflow.id,
            number: unique()
          })

        %{site_id: site_id, project: project.id, workflow: workflow.id, run: run.id}
      end

    members =
      for user <- site_users,
          project <- Enum.filter(projects, &(&1.site_id == user.site_id)),
          :rand.uniform() < 0.5 do
        Ash.Seed.seed!(MishkaAutomation.ProjectMember, %{
          site_id: user.site_id,
          project_id: project.project,
          user_id: user.id,
          role: Enum.random([:viewer, :runner, :editor, :publisher]),
          may_answer: :rand.uniform() < 0.8,
          raise_to: Enum.random([nil, 2, 3, 4])
        })
      end

    roles = Map.new(site_ids, &{&1, table!(&1)})

    cards =
      for site_id <- site_ids, _ <- 1..between(4, 8) do
        card!(site_id, Enum.filter(projects, &(&1.site_id == site_id)), people, site_users)
      end

    %{
      users: site_users,
      masters: masters,
      people: people,
      members: members,
      cards: cards,
      sites: site_ids,
      roles: roles
    }
  end

  @doc "Takes the world's role tables out of the settings cache again."
  @spec clean!(map()) :: :ok
  def clean!(world) do
    Enum.each(world.sites, &SettingsState.delete(&1, Roles.key()))
  end

  defp between(low, high), do: low + :rand.uniform(high - low + 1) - 1

  defp unique, do: System.unique_integer([:positive])

  defp person!(site_id) do
    user =
      Ash.Seed.seed!(User, %{email: "aud#{unique()}@example.com", site_id: site_id})

    for name <- Enum.take_random(@held, between(0, 2)) do
      Ash.Seed.seed!(UserPermission, %{user_id: user.id, permission_id: permission!(name).id})
    end

    Ash.load!(user, [permissions: [:name]], authorize?: false, tenant: nil)
  end

  defp permission!(name) do
    Permission
    |> Ash.Query.filter(name == ^name)
    |> Ash.read_one!(authorize?: false)
    |> case do
      nil -> Ash.Seed.seed!(Permission, %{name: name})
      found -> found
    end
  end

  # A site's own roles table, two in three sites keeping none.
  defp table!(site_id) do
    case :rand.uniform(3) do
      1 ->
        table =
          Map.new(Roles.roles(), fn role ->
            {role, Enum.filter(~w(see run answer), &(&1 == "see" or :rand.uniform() < 0.5))}
          end)

        :ok = SettingsState.put(site_id, Roles.key(), %{"value" => table})
        table

      _none ->
        :ok = SettingsState.delete(site_id, Roles.key())
        nil
    end
  end

  defp card!(site_id, projects, people, site_users) do
    project = Enum.random(projects)
    here = Enum.filter(site_users, &(&1.site_id == site_id))

    {attrs, decision} =
      [:step, :step, :review, :level, :alert, :hub, :sandbox, :share, :share]
      |> Enum.random()
      |> about(project, here, people)

    asked =
      case attrs do
        %{sandbox: tryer} -> ["user:" <> tryer]
        _other -> for _ <- 1..between(0, 3)//1, do: asked(people)
      end

    wait =
      Ash.Seed.seed!(
        MishkaAutomation.Wait,
        attrs
        |> Map.drop([:sandbox, :note])
        |> Map.merge(%{
          site_id: site_id,
          step_id: "ask",
          kind: :decision,
          state: :open,
          asked: asked,
          given_to_id: given(attrs, here),
          decision: Map.put(decision, "answered_by", asked)
        })
      )

    Map.merge(wait, %{
      project_id: project.project,
      acts_with: attrs[:acts_with],
      note: attrs[:note],
      request: attrs[:note] && request!(wait, attrs[:note])
    })
  end

  # Every third card was given to somebody of the site, one a sandbox try opened to nobody.
  defp given(%{sandbox: _tryer}, _here), do: nil
  defp given(_attrs, []), do: nil
  defp given(_attrs, here), do: if(between(1, 3) == 1, do: Enum.random(here).id)

  # What a card of the kind is about: its row's own fields, and its `decision`.
  defp about(kind, project, _here, _people) when kind in [:step, :review],
    do: {%{run_id: project.run, purpose: kind}, %{}}

  defp about(:level, project, _here, _people) do
    to = Enum.random([nil, 2, 3, 4])
    {%{workflow_id: project.workflow, purpose: :level}, compact(%{"to" => to})}
  end

  defp about(:alert, _project, _here, _people), do: {%{purpose: :alert}, %{}}

  defp about(:share, project, here, _people) do
    note = note!(project.site_id, project.project, here)
    {%{purpose: :share, note: note}, %{"note_id" => note.id}}
  end

  defp about(:hub, _project, here, people) do
    acts_as =
      Enum.random([nil, Ecto.UUID.generate() | Enum.map(masters(people) ++ here, & &1.id)])

    # About something of the person's own, or not, as its call said, or an older one's tool says it.
    own = %{
      "own" => Enum.random([nil, true, false]),
      "tool" =>
        Enum.random(["knowledge.save", "automation:knowledge_note:edit", "blog:post:read"])
    }

    {%{purpose: :hub, acts_with: then_held(people, acts_as)},
     compact(Map.put(own, "acts_as", acts_as))}
  end

  defp about(:sandbox, project, here, _people) do
    tryer = Enum.random(here)
    {%{run_id: project.run, purpose: :step, sandbox: tryer.id}, %{"sandbox_for" => tryer.id}}
  end

  defp note!(site_id, project_id, here) do
    memory =
      Ash.Seed.seed!(MishkaAutomation.KnowledgeMemory, %{
        site_id: site_id,
        name: "M#{unique()}",
        kind: :shared,
        origin: :made
      })

    where =
      case Enum.random([:personal, :personal, :project, :site]) do
        :personal -> %{scope: :personal, owner_id: Enum.random(here).id}
        :project -> %{scope: :project, project_id: project_id}
        :site -> %{scope: :site}
      end

    Ash.Seed.seed!(
      MishkaAutomation.KnowledgeNote,
      Map.merge(where, %{
        site_id: site_id,
        memory_id: memory.id,
        title: "N#{unique()}",
        archived_at: if(:rand.uniform(4) == 1, do: DateTime.utc_now())
      })
    )
  end

  defp request!(wait, note) do
    Ash.Seed.seed!(MishkaAutomation.KnowledgeShareRequest, %{
      site_id: wait.site_id,
      note_id: note.id,
      to_memory_id: note.memory_id,
      to_scope: :site,
      card_id: wait.id,
      owner_asked: :rand.uniform(2) == 1
    })
  end

  # What the person the card acts as held when it was asked: as now, something else, nothing, or
  # a card older than the list.
  defp then_held(people, acts_as) do
    names = fn person -> Enum.map(person.permissions, & &1.name) end

    case :rand.uniform(4) do
      1 -> nil
      2 -> people |> Enum.random() |> names.()
      3 -> []
      4 -> people |> Enum.filter(&(&1.id == acts_as)) |> Enum.flat_map(names)
    end
  end

  defp masters(people), do: Enum.filter(people, &is_nil(&1.site_id))

  defp asked(people) do
    case :rand.uniform(3) do
      1 -> "user:" <> Enum.random(people).id
      2 -> "role:" <> Enum.random(@roles)
      3 -> "permission:" <> Enum.random(@asked_permissions)
    end
  end

  defp compact(map), do: map |> Enum.reject(&is_nil(elem(&1, 1))) |> Map.new()
end
