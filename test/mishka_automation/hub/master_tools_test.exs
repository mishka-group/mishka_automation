# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.MasterToolsTest do
  @moduledoc """
  Every tool that changes something runs for a master too (ADR 0027): the whole catalogue is
  walked for a changing tool whose action or whose record a master could never reach, and one of
  each kind is called through the door as a master and as a site's admin, from outside and from
  inside a run, which stays on its own site.
  """
  # The catalogue and the installer's plugins are the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  import ExUnit.CaptureLog

  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.{Catalog, Error, Tool}
  alias MishkaAutomation.KnowledgeNote
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Knowledge
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Runtime.Component

  require Ash.Query

  @old "automation:knowledge_note:make_old"
  @copy "runtime:component:duplicate"
  @settings "runtime:site_setting:read"

  setup do
    people = people!(["admin:dashboard:automation:*"])

    for {owner, site} <- [{people.admin, people.site}, {people.stranger, people.other}],
        tool <- [@old, @copy],
        do: {:ok, _} = StandIns.set_tool_policy(owner, site.id, Tools.of(tool), :alone)

    people
  end

  defp hub(user, site, opts \\ []), do: caller(user, site.id, [read_only: false] ++ opts)

  # A caller as an agent step of a run on the site makes it.
  defp in_run(user, site),
    do:
      hub(user, site,
        origin: %{run_id: Ecto.UUID.generate(), workflow_id: Ecto.UUID.generate(), depth: 0}
      )

  defp note!(site), do: site |> Knowledge.memory!() |> Knowledge.note!(authorize?: false)

  defp state(%{id: id, site_id: site_id}),
    do: Ash.get!(KnowledgeNote, id, tenant: site_id, authorize?: false).state

  describe "every changing tool of the catalogue" do
    test "runs an action a master may run and finds its record on the call's site", ctx do
      caller = hub(ctx.master, ctx.site)

      changing =
        for %Tool{server_id: nil} = tool <- Catalog.tools(),
            tool = Tool.for_caller(tool, caller),
            action = Info.action(tool.resource, tool.action),
            action.type != :read,
            do: {tool, action}

      assert length(changing) > 100

      cannot =
        for {tool, action} <- changing,
            why = cannot(tool, action, caller),
            do: {tool.name, action.name, why}

      assert cannot == []
    end

    # Why a master can never run `tool`, or nil: its action, or the read that finds the record
    # it changes, asks for a site the door does not give it.
    defp cannot(tool, action, caller) do
      {tenant, args} = Tool.on_site(tool, caller.site_id, %{})

      cond do
        is_nil(tenant) and bound?(tool.resource) and Map.get(action, :multitenancy) == :enforce and
            not takes_site?(tool, args["input"], caller) ->
          "its action needs a site"

        action.type in [:update, :destroy] and not finds?(tool, tenant, caller) ->
          "its record cannot be read"

        true ->
          nil
      end
    end

    # A twin that makes a record gets its site from the site field the door fills.
    defp takes_site?(tool, %{} = input, %{user: master, site_id: site_id}),
      do:
        match?(
          %{tenant: ^site_id},
          Ash.Changeset.for_create(tool.resource, tool.action, input, actor: master)
        )

    defp takes_site?(_tool, _no_input, _caller), do: false

    defp bound?(resource),
      do:
        not is_nil(Info.multitenancy_strategy(resource)) and
          not Info.multitenancy_global?(resource)

    # A read of an id nobody has: not found, unless the read itself has no site to look in.
    defp finds?(tool, tenant, caller) do
      actor = if tenant, do: AdminSite.acting(caller.user, tenant), else: caller.user
      read = Tool.read_action(tool) || Info.primary_action(tool.resource, :read).name
      opts = [action: read, tenant: tenant, actor: actor, not_found_error?: false]
      id = Map.new(Info.primary_key(tool.resource), &{&1, Ecto.UUID.generate()})

      case Ash.get(tool.resource, id, opts) do
        {:ok, nil} -> true
        {:error, error} -> not (inspect(error) =~ "TenantRequired")
      end
    end
  end

  describe "a tool whose record only its site reads" do
    test "changes the note of the call's site for a master and for a site admin, from outside and in a run",
         ctx do
      for user <- [ctx.master, ctx.admin], called <- [&hub/2, &in_run/2] do
        note = note!(ctx.site)

        log =
          capture_log(fn ->
            user
            |> called.(ctx.site)
            |> call_tool(@old, %{"id" => note.id, "input" => %{"why" => "Prices changed"}})
            |> assert_allowed()
          end)

        assert state(note) == :old
        refute log =~ "TenantRequired"
      end
    end

    test "costs a master, and a run, the queries it costs a site admin", ctx do
      change = fn caller ->
        note = note!(ctx.site)

        {_answer, sources} =
          queries(fn ->
            caller
            |> call_tool(@old, %{"id" => note.id, "input" => %{"why" => "Old"}})
            |> assert_allowed()
          end)

        length(sources)
      end

      callers = [
        hub(ctx.admin, ctx.site),
        hub(ctx.master, ctx.site),
        in_run(ctx.master, ctx.site)
      ]

      _warm = Enum.each(callers, change)
      assert [count, count, count] = Enum.map(callers, change)
    end

    test "asks nobody about a record that is not on the call's site", ctx do
      {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@old), :ask)
      theirs = note!(ctx.other)
      args = %{"id" => theirs.id, "input" => %{"why" => "Not ours"}}

      for user <- [ctx.master, ctx.admin] do
        answer = user |> hub(ctx.site) |> call_tool(@old, args)
        assert {:refused, {:check, said}} = answer
        assert said =~ "No record of this id is here"
      end

      mine = note!(ctx.site)
      asked = ctx.master |> hub(ctx.site) |> call_tool(@old, %{args | "id" => mine.id})
      assert {:asked, _card} = asked
    end

    test "never reaches another site's note by its id; a master names that site, from outside only",
         ctx do
      theirs = note!(ctx.other)
      args = %{"id" => theirs.id, "input" => %{"why" => "Not ours"}}

      for user <- [ctx.master, ctx.admin], called <- [&hub/2, &in_run/2] do
        answer = user |> called.(ctx.site) |> call_tool(@old, args)
        assert %{"errors" => [%{"code" => "not_found", "message" => said}]} = Error.of(answer)
        assert said =~ "No record of this id is here"
      end

      assert {:refused, {:invalid, said, _table}} =
               ctx.master |> in_run(ctx.site) |> call_tool(@old, on_site(args, ctx.other))

      assert said =~ "A run acts on its own site only"
      assert state(theirs) != :old

      ctx.master |> hub(ctx.site) |> call_tool(@old, on_site(args, ctx.other)) |> assert_allowed()
      assert state(theirs) == :old
    end
  end

  describe "a tool that is no change of one record by its id" do
    # What the tool wrote on `site` beside `component`, by the core's own mark of a copy.
    defp copies(site, component),
      do:
        Component
        |> Ash.Query.filter(site_id == ^site.id and extra["copied_from"] == ^component.id)
        |> Ash.read!(action: :read_any, page: [limit: 5], authorize?: false)
        |> Map.fetch!(:results)

    test "finds a record its arguments name on the call's site only, in a run and from outside",
         ctx do
      theirs = create_component!(site_id: ctx.other.id)
      mine = create_component!(site_id: ctx.site.id)
      copy = &%{"input" => %{"component_id" => &1.id}}

      for called <- [&hub/2, &in_run/2] do
        answer = ctx.master |> called.(ctx.site) |> call_tool(@copy, copy.(theirs))
        assert %{"errors" => [%{"code" => "not_found"}]} = Error.of(answer)
      end

      named = on_site(copy.(theirs), ctx.site)
      answer = ctx.master |> hub(ctx.site) |> call_tool(@copy, named)
      assert %{"errors" => [%{"code" => "not_found"}]} = Error.of(answer)
      assert copies(ctx.other, theirs) == []

      ctx.master |> in_run(ctx.site) |> call_tool(@copy, copy.(mine)) |> assert_allowed()
      assert [_copy] = copies(ctx.site, mine)

      there = on_site(copy.(theirs), ctx.other)
      ctx.master |> hub(ctx.site) |> call_tool(@copy, there) |> assert_allowed()
      assert [_copy] = copies(ctx.other, theirs)
    end

    test "acts on the call's site and never on every site's settings", ctx do
      for called <- [&hub/2, &in_run/2] do
        answer = ctx.master |> called.(ctx.site) |> call_tool(@settings) |> assert_allowed()
        assert answer["site_id"] == ctx.site.id
      end

      there = on_site(%{}, ctx.other)
      answer = ctx.master |> hub(ctx.site) |> call_tool(@settings, there) |> assert_allowed()
      assert answer["site_id"] == ctx.other.id

      assert {:refused, {:invalid, said, _table}} =
               ctx.master
               |> in_run(ctx.site)
               |> call_tool(@settings, %{"input" => %{"site_id" => ctx.other.id}})

      assert said =~ "site_id"
    end
  end
end
