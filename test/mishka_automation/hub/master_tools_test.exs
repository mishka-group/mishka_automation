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
  alias MishkaAutomation.Hub.{Call, Catalog, Error, Tool}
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
  @version "automation:skill:new_version"
  @calls "automation:hub_call:numbers"
  # Every tool whose twin reads with `multitenancy :bypass_all`: what it loads skips the tenant too,
  # so a new one is looked at before it is named here.
  @bypass_all ~w(
    automation:coding_line:list
    automation:coding_machine:list
    automation:coding_message:list
    automation:coding_task:list
    automation:coding_task:on_machine
    automation:eval_full_run:newest
    automation:eval_full_run:newest_trial
    automation:knowledge_item:list
    automation:knowledge_memory:cards
    automation:knowledge_note:board
    automation:knowledge_note:with_archived
    automation:knowledge_search:runs_today
    automation:knowledge_share_request:open_list
    automation:knowledge_source:list
  )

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

    test "runs a twin only where the door holds it to one site", ctx do
      caller = hub(ctx.master, ctx.site)

      loose =
        for %Tool{server_id: nil} = tool <- Catalog.tools(),
            tool = Tool.for_caller(tool, caller),
            Tool.twin?(tool),
            action = Info.action(tool.resource, tool.action),
            action.type != :read,
            not held?(action.type, tool, Info.multitenancy_attribute(tool.resource)),
            do: {tool.name, action.name}

      assert loose == []
    end

    test "reads a twin only for the call's site, whichever way it skips the tenant", ctx do
      caller = hub(ctx.master, ctx.site)

      reads =
        for %Tool{server_id: nil} = tool <- Catalog.tools(),
            tool = Tool.for_caller(tool, caller),
            Tool.site_twin?(tool),
            do: tool

      loose =
        for tool <- reads,
            {nil, args} = Tool.on_site(tool, ctx.site.id, %{}),
            not (JSON.encode!(args) =~ ctx.site.id),
            do: tool.name

      assert length(reads) > 20
      assert loose == []

      named =
        for tool <- reads,
            match?(%{multitenancy: :bypass_all}, Info.action(tool.resource, tool.action)),
            do: tool.name

      assert Enum.sort(named) == @bypass_all
    end

    # A record the door reads first to see its site, or a new one whose site field it fills.
    defp held?(_type, _tool, nil), do: false

    defp held?(type, tool, _attribute) when type in [:update, :destroy],
      do: not is_nil(Tool.read_action(tool))

    defp held?(:create, tool, attribute),
      do: attribute in Info.action_inputs(tool.resource, tool.action)

    defp held?(_generic, _tool, _attribute), do: false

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

  describe "a read of every site's rows at once" do
    test "answers a master the rows of the call's site only", ctx do
      %{id: theirs} = note!(ctx.other)
      args = %{"id" => theirs, "input" => %{"why" => "x"}}
      ctx.stranger |> hub(ctx.other) |> call_tool(@old, args) |> assert_allowed()

      changed = fn caller, args ->
        %{"records" => calls} = caller |> call_tool(@calls, args) |> assert_allowed()
        for %{"args" => %{"id" => id}} <- calls, do: id
      end

      for called <- [&hub/2, &in_run/2],
          do: assert(ctx.master |> called.(ctx.site) |> changed.(%{}) == [])

      assert ctx.master |> hub(ctx.site) |> changed.(on_site(%{}, ctx.other)) == [theirs]
    end
  end

  describe "a twin whose record a plain read finds on any site" do
    defp folder(text),
      do: [
        %{
          "path" => "SKILL.md",
          "text" => "---\nname: house-style\ndescription: A step writes a post.\n---\n#{text}"
        }
      ]

    defp skill!(actor, site),
      do:
        MishkaAutomation.create_skill!(
          %{title: "House style", category: "writing", files: folder("Write short.")},
          actor: actor,
          tenant: site && site.id
        )

    # As an agent step runs a call its own card approved.
    defp approved(caller, args), do: Call.run(caller, @version, args, asked: true)

    # Its one draft: its id, and the text it holds.
    defp draft(skill) do
      skill = Ash.load!(skill, [versions: :files], tenant: skill.site_id, authorize?: false)
      assert [%{state: :draft, files: [file]} = version] = skill.versions
      %{id: version.id, text: file.text}
    end

    test "changes a skill of the run's site, or of the site a call names, and no other", ctx do
      theirs = skill!(ctx.stranger, ctx.other)

      change = fn skill ->
        input = %{"files" => folder("Write long."), "opened" => draft(skill).id}
        %{"id" => skill.id, "input" => input}
      end

      calls = [
        {in_run(ctx.master, ctx.site), change.(theirs)},
        {hub(ctx.master, ctx.site), on_site(change.(theirs), ctx.site)}
      ]

      for {caller, args} <- calls do
        answer = approved(caller, args)
        assert %{"errors" => [%{"code" => "not_found", "fields" => ["id"]}]} = Error.of(answer)
      end

      assert draft(theirs).text =~ "Write short."

      there = on_site(change.(theirs), ctx.other)
      ctx.master |> hub(ctx.site) |> approved(there) |> assert_allowed()
      assert draft(theirs).text =~ "Write long."

      mine = skill!(ctx.admin, ctx.site)
      ctx.master |> in_run(ctx.site) |> approved(change.(mine)) |> assert_allowed()
      assert draft(mine).text =~ "Write long."
    end

    test "writes over a draft that waits only when the call names it", ctx do
      mine = skill!(ctx.admin, ctx.site)
      args = %{"id" => mine.id, "input" => %{"files" => folder("Write long.")}}
      waits = draft(mine)

      answer = ctx.admin |> hub(ctx.site) |> approved(args)
      assert inspect(answer) =~ waits.id
      assert draft(mine) == waits

      args = put_in(args, ["input", "opened"], waits.id)
      ctx.admin |> hub(ctx.site) |> approved(args) |> assert_allowed()
      assert draft(mine).text =~ "Write long."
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
