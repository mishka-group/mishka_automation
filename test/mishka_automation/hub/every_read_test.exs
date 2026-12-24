# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.EveryReadTest do
  @moduledoc """
  No read tool of the hub fails in its own code: each is called with no arguments and with every
  field it says it answers, by a site admin and by a master, on a site that has records, and answers
  its records or a refusal that says what to send.
  """
  # The catalogue is the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.{AnswerData, Catalog, Error, Tool}
  alias MishkaAutomation.Test.HubRows
  alias MishkaCmsCore.Runtime.PageDraft
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @moduletag :capture_log
  @moduletag timeout: 240_000

  # A row of each resource on both sites, whatever a new one is made of.
  setup do
    people = people!(["*"])
    named = for %{server_id: nil, resource: resource} <- Catalog.tools(), uniq: true, do: resource
    HubRows.rows!(named, people.site.id, people.other.id)
    people
  end

  # A master's action that names no site is not offered: every call of it would be refused (#352).
  test "no tool is above the one site a key works for", ctx do
    master = caller(ctx.master, ctx.site.id, group: "all")
    names = for tool <- Catalog.for(master, "all"), do: tool.name

    for name <- ~w(archived get_archived create update destroy permanent_destroy) do
      refute "runtime:site:#{name}" in names
    end

    assert "runtime:site:read" in names

    above =
      for tool <- Catalog.for(master, "all"),
          is_nil(tool.server_id),
          mine = Tool.for_caller(tool, master),
          not Tool.twin?(mine),
          TenantContext.requires_master?(mine.resource, mine.action),
          do: tool.name

    assert above == []
  end

  # `args` answers the arguments of each call of a tool. Each call has an agent of its own, so none
  # waits for the next minute.
  defp crashed(ctx, args) do
    for user <- [ctx.admin, ctx.master],
        hub = caller(user, ctx.site.id, group: "all"),
        %Tool{risk: :read, server_id: nil} = tool <- Catalog.for(hub, "all"),
        given <- args.(Tool.for_caller(tool, hub)),
        answer = call_tool(another(hub), tool.name, given),
        broke?(answer),
        do: {(user == ctx.admin && :admin) || :master, tool.name, given["fields"], answer}
  end

  defp another(hub), do: %{hub | client_id: Ash.UUID.generate()}

  defp draft!(title, people),
    do:
      PageDraft
      |> Ash.Changeset.for_create(
        :create,
        %{name: title, title: title, path: "/#{title}", template: "<div><p>Hello</p></div>"},
        actor: people.admin,
        tenant: people.site.id
      )
      |> Ash.create!()

  defp broke?({:ok, _answer}), do: false
  defp broke?({:asked, _card}), do: false

  defp broke?({:refused, {:slow_down, _ms}}), do: true

  defp broke?(refused_or_failed),
    do: Enum.any?(Error.of(refused_or_failed)["errors"], &(&1["code"] == "unknown"))

  # A calculation with arguments is refused until they are sent, which other tests check.
  defp plain?(tool, name),
    do: not match?(%{arguments: [_ | _]}, Info.calculation(tool.resource, name))

  test "with no arguments", ctx do
    assert crashed(ctx, fn _tool -> [%{}] end) == []
  end

  # No query is built for it: the read's own code would compare a field with nothing.
  test "a read that needs an argument says which one is missing", ctx do
    hub = caller(ctx.admin, ctx.site.id, group: "all")

    needs =
      for %{risk: :read, server_id: nil} = tool <- Catalog.for(hub, "all"),
          %{type: :read} = action <- [Info.action(tool.resource, tool.action)],
          names = for(%{allow_nil?: false, default: nil} = arg <- action.arguments, do: arg.name),
          names != [],
          do: {tool.name, Enum.map(names, &to_string/1)}

    assert needs != []

    for {name, names} <- needs do
      %{"errors" => errors} = hub |> another() |> call_tool(name, %{}) |> Error.of()
      assert Enum.map(errors, & &1["code"]) == Enum.map(names, fn _name -> "required" end), name
      assert Enum.flat_map(errors, & &1["fields"]) == names, name
    end
  end

  test "with every field, and with one field beside each related record", ctx do
    assert crashed(ctx, fn tool ->
             names = for name <- Tool.field_names(tool), plain?(tool, name), do: to_string(name)
             paths = for path <- Tool.include_paths(tool), do: Enum.join(path, ".")

             whole = if names == [], do: [], else: [%{"fields" => names}]

             whole ++
               for path <- paths, do: %{"fields" => Enum.take(names, 1), "include" => [path]}
           end) == []
  end

  test "counted, and asked whether there is one, with a filter where it takes one", ctx do
    assert crashed(ctx, fn tool ->
             %{"properties" => options} = Tool.schema(tool)

             for "result_type" <- Map.keys(options),
                 kind <- ["count", "exists"],
                 filter <- [%{}, id_filter(tool, options)],
                 do: Map.merge(%{"result_type" => kind}, filter)
           end) == []
  end

  defp id_filter(%{resource: resource}, %{"filter" => _takes}) do
    case Info.primary_key(resource) do
      [:id] -> %{"filter" => %{"id" => %{"eq" => Ash.UUID.generate()}}}
      _another -> %{}
    end
  end

  defp id_filter(_tool, _options), do: %{}

  test "the activity log says that it takes no filter and no count, and answers without", ctx do
    name = "activity:activity_entry:read"

    for user <- [ctx.admin, ctx.master], hub = caller(user, ctx.site.id, group: "all") do
      {:ok, tool} = Catalog.describe(hub, "all", name)
      offered = tool |> Tool.for_caller(hub) |> Tool.schema() |> Map.fetch!("properties")
      assert Map.keys(offered) -- ~w(filter sort result_type) == Map.keys(offered)
      assert {:ok, %{"records" => [_one | _more]}} = call_tool(hub, name, %{"limit" => 2})

      for args <- [%{"result_type" => "count"}, %{"filter" => %{"severity" => "error"}}] do
        assert {:refused, {:invalid, said, %{"errors" => [%{"code" => "unknown_key"}]}}} =
                 call_tool(hub, name, args)

        assert said =~ hd(Map.keys(args))
      end
    end
  end

  # A field may need another one the call did not name.
  test "each field of a workflow alone, and each related record of it", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    project = create_project!([name: "Digests"] ++ opts)
    draft = trigger_draft(%{"type" => "manual"})
    live = published_workflow!([name: "Live", project_id: project.id, draft: draft] ++ opts)
    start_run!(%{workflow_id: live.id}, opts)

    for user <- [ctx.admin, ctx.master],
        hub = caller(user, ctx.site.id, group: "all"),
        name <- ["automation:workflow:read", "workflows.list"],
        {:ok, tool} = Catalog.describe(hub, "all", name),
        tool = Tool.for_caller(tool, hub) do
      names = for field <- Tool.field_names(tool), plain?(tool, field), do: to_string(field)
      paths = for path <- Tool.include_paths(tool), do: Enum.join(path, ".")

      for args <-
            Enum.map(names, &%{"fields" => [&1]}) ++
              Enum.map(paths, &%{"fields" => ["name"], "include" => [&1]}) do
        assert {:ok, %{"records" => [_one | _more]}} = call_tool(another(hub), name, args),
               inspect(args)
      end
    end
  end

  test "a read of one record that names none says which one to name", ctx do
    for title <- ["one", "two"], do: draft!(title, ctx)

    for user <- [ctx.admin, ctx.master],
        hub = caller(user, ctx.site.id, group: "all"),
        %{resource: PageDraft} = tool <- Catalog.for(hub, "all"),
        one?(Tool.for_caller(tool, hub)) do
      assert {:failed, said} = call_tool(hub, tool.name)
      assert said =~ "more than one is here" and said =~ "filter"
      send(self(), {:asked, tool.name})
    end

    assert_received {:asked, _name}
  end

  defp one?(tool),
    do: match?(%{type: :read, get?: true, arguments: []}, Info.action(tool.resource, tool.action))

  test "a value JSON has no word for becomes the nearest one it has" do
    assert AnswerData.plain(%{
             at: {:ok, ~D[2026-01-31]},
             of: [name: "a", n: Decimal.new("1.5")],
             set: MapSet.new([1]),
             text: <<255, "a">>,
             fun: &Function.identity/1
           }) == %{
             "at" => ["ok", "2026-01-31"],
             "of" => %{"name" => "a", "n" => "1.5"},
             "set" => [1],
             "text" => "�a",
             "fun" => nil
           }
  end
end
