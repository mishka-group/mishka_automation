# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HubToolCase do
  @moduledoc """
  The contract of a `"hub:tools"` plugin (`MishkaAutomation.Hub.Tool`) as one `use` line in a
  developer's own suite:

      defmodule MyShop.HubToolsTest do
        use MishkaAutomation.Test.HubToolCase, module: MyShop.Hub.Tools
      end

  It hands the plugin's `call/1` an empty list and checks what it answers, with no database query:

    * it answers `{:reply, %{tools: [...]}}`, each entry a map with a `name`;
    * a new tool (not an operation of `"agent:operations"`) builds into a hub tool and names an
      Ash resource and an action that exist;
    * facts about an operation name only what a plugin may add (`group`, `open_to`, `summary`,
      `needs`, and for a tool open to anyone `open_fields` and `open_args`, checked by
      `MishkaAutomation.Test.HubOpenCase`); a new tool may also name `get_by`, `fixed` and `default`, and its `fixed` inputs
      are inputs of its action;
    * every `group` it names is a group of the hub (`MishkaAutomation.Hub.Catalog.groups/0`).

  The same `use` imports what calls a tool through the hub's door, as the MCP server does
  (`MishkaAutomation.Hub.Call`), so a test proves who may use it in a few lines: `people!/2`
  makes a site, its admin, a master and a user of another site, `caller/3` (from
  `MishkaAutomation.Test.HubLua`) makes each a caller, and `assert_allowed/1` and
  `assert_denied/1` read what the door answered:

      defmodule MyShop.HubToolsTest do
        use MishkaAutomation.Test.Case, async: false
        use MishkaAutomation.Test.HubToolCase, module: MyShop.Hub.Tools

        setup do
          :ok = plug_in("hub:tools", MyShop.Hub.Tools)
          people!(["admin:dashboard:shop:order"], apps: [:my_shop])
        end

        test "an order is its own site's", %{site: site, other: other} = people do
          order = MyShop.Factory.order!(site_id: site.id)

          for user <- [people.admin, people.master] do
            answer = user |> caller(site.id) |> call_tool("shop.orders") |> assert_allowed()
            assert order.id in record_ids(answer)
          end

          answer = people.stranger |> caller(other.id) |> call_tool("shop.orders") |> assert_allowed()
          refute order.id in record_ids(answer)

          people.stranger
          |> caller(site.id, read_only: false)
          |> call_tool("shop.cancel_order", %{"id" => order.id})
          |> assert_denied()
        end
      end

  A master's call runs your action's `master_` twin, on the site of the address unless it names
  another with the `site` option (ADR 0027). `on_site/2` adds that option, and
  `assert_site_refused/1` reads the refusal a site user gets for sending it:

      test "a master reads another site's orders; a site user may not ask", %{site: site, other: other} = people do
        theirs = MyShop.Factory.order!(site_id: other.id)

        answer =
          people.master
          |> caller(site.id)
          |> call_tool("shop.orders", on_site(%{}, other))
          |> assert_allowed()

        assert theirs.id in record_ids(answer)

        people.admin |> caller(site.id) |> call_tool("shop.orders", on_site(%{}, other)) |> assert_site_refused()
      end

  Use your own records, made through your actions (`Ash.Generator`), and assert on what is in an
  answer, not on its sentences, which are translated. Without `module:` the `use` line only
  imports the helpers.
  """

  use ExUnit.CaseTemplate

  using opts do
    module = Keyword.get(opts, :module)

    contract =
      if module do
        quote do
          @hub_tools unquote(module)

          test "#{inspect(@hub_tools)} keeps the hub:tools contract" do
            MishkaAutomation.Test.HubToolCase.check!(@hub_tools)
          end
        end
      end

    quote do
      import MishkaAutomation.Test.HubToolCase,
        only: [
          people!: 1,
          people!: 2,
          call_tool: 2,
          call_tool: 3,
          assert_allowed: 1,
          assert_denied: 1,
          assert_site_refused: 1,
          on_site: 2,
          record_ids: 1,
          sections_mcp!: 2
        ]

      import MishkaAutomation.Test.HubLua, only: [caller: 2, caller: 3]

      unquote(contract)
    end
  end

  import ExUnit.Assertions

  alias MishkaAutomation.Hub.{Call, Caller, Catalog, Tool}
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Test.Factory

  @facts [:name, :group, :open_to, :summary, :needs, :open_fields, :open_args]
  @own [:get_by, :fixed, :default]

  @doc false
  def check!(module) do
    assert {:reply, %{tools: tools}} = module.call(%{tools: []})
    assert is_list(tools) and tools != [], "#{inspect(module)} declares no tool"

    operations = Map.new(Operation.all(), &{&1.name, &1})
    groups = MapSet.new(Catalog.groups(), & &1.key)

    for entry <- tools do
      assert %{name: name} = entry
      assert is_binary(name), "a hub tool needs a name: #{inspect(entry)}"
      check_entry!(entry, Map.get(operations, name))

      if group = entry[:group],
        do:
          assert(
            MapSet.member?(groups, group),
            "#{name} names the group #{group}, which no plugin declares"
          )
    end

    :ok
  end

  defp check_entry!(entry, nil) do
    assert Ash.Resource.Info.resource?(entry[:resource]),
           "#{entry.name} names no Ash resource: #{inspect(entry[:resource])}"

    assert Ash.Resource.Info.action(entry.resource, entry[:action]),
           "#{entry.name} names an action #{inspect(entry.resource)} has not: #{inspect(entry[:action])}"

    fields =
      Map.merge(%{risk: :change}, Map.take(entry, [:name, :resource, :action] ++ @facts ++ @own))

    assert {:ok, %Tool{} = tool} = Tool.builder(fields)
    inputs = tool |> Tool.ash_tool() |> AshAi.Tools.parameter_schema(strict: false)
    takes = get_in(inputs, ["properties", "input", "properties"]) || %{}

    for key <- tool |> Tool.fixed() |> Map.keys(),
        do:
          assert(
            Map.has_key?(takes, key),
            "#{tool.name} fixes #{key}, which its action does not take"
          )
  end

  defp check_entry!(entry, _operation) do
    extra = entry |> Map.keys() |> Enum.reject(&(&1 in @facts))
    assert extra == [], "#{entry.name} is an operation; a plugin may add only #{inspect(@facts)}"
  end

  @doc """
  A site and another, both with Automation and `opts[:apps]` installed, and who calls: `admin`,
  a user of the site holding `permissions`; `master`, a master; `stranger`, a user of the other
  site holding the same `permissions`. Answers `%{site:, other:, admin:, master:, stranger:}`, to
  return from a `setup`.
  """
  @spec people!([String.t()], keyword()) :: map()
  def people!(permissions, opts \\ []) do
    site = Factory.create_site!()
    other = Factory.create_site!()

    for %{id: id} <- [site, other],
        app <- [:mishka_automation | Keyword.get(opts, :apps, [])],
        do: :ok = Extensions.mark_installed!(id, app, "0.0.1")

    %{
      site: site,
      other: other,
      admin: Factory.create_user_with_permissions!(permissions, site_id: site.id),
      master: Factory.create_user_with_permissions!(["*"], []),
      stranger: Factory.create_user_with_permissions!(permissions, site_id: other.id)
    }
  end

  @doc """
  An MCP of whole sections and a caller on it, `{mcp, caller}`: your extension's tools in one MCP
  and not in another, with no tool picked by name (`MishkaAutomation.Test.HubLua.mcp!/2`).

      {_mcp, caller} = sections_mcp!(admin, site_id: site.id, apps: [:my_shop], reads_only: false)
      assert_allowed(call_tool(caller, "shop.my_orders"))
  """
  @spec sections_mcp!(struct(), keyword()) :: {Ash.Resource.Record.t(), Caller.t()}
  defdelegate sections_mcp!(user, attrs), to: MishkaAutomation.Test.HubLua, as: :mcp!

  @doc "Calls the tool `name` with `args` as `caller`, through the hub's door, as an agent does."
  @spec call_tool(Caller.t(), String.t(), map()) :: Call.answer()
  def call_tool(%Caller{} = caller, name, args \\ %{}), do: Call.run(caller, name, args)

  @doc """
  Asserts the door ran the call, and answers what the tool answered: a read's `"records"` and
  `"more"`, one record's `"record"`, or the record a change made.
  """
  @spec assert_allowed(Call.answer()) :: map()
  def assert_allowed(answer) do
    assert {:ok, result} = answer, "the call did not run: #{inspect(answer)}"
    result
  end

  @doc """
  Asserts the door did not run the call for the caller: not offered to them (`not_found`),
  set to Never, or refused by the action's own policy or tenancy (`failed`). Answers the reason.
  """
  @spec assert_denied(Call.answer()) :: term()
  def assert_denied(answer) do
    assert {outcome, reason} = answer
    assert outcome in [:refused, :failed], "the call was not denied: #{inspect(answer)}"
    reason
  end

  @doc """
  `args` with the `site` option naming `site` (a site, or its id or host as a text): a master's
  call then acts on that site (ADR 0027).
  """
  @spec on_site(map(), map() | String.t()) :: map()
  def on_site(args, %{id: id}), do: Map.put(args, "site", id)
  def on_site(args, site) when is_binary(site), do: Map.put(args, "site", site)

  @doc "Asserts the door refused a call for naming a site the caller may not name: a site user's."
  @spec assert_site_refused(Call.answer()) :: :site
  def assert_site_refused(answer) do
    assert {:refused, :site} = answer, "the site was not refused: #{inspect(answer)}"
    :site
  end

  @doc "The ids of the records a read answered."
  @spec record_ids(map()) :: [String.t()]
  def record_ids(%{"records" => records}), do: for(%{"id" => id} <- records, do: id)
  def record_ids(%{"record" => %{"id" => id}}), do: [id]
  def record_ids(_answer), do: []
end
