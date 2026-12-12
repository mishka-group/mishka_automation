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
      `needs`);
    * every `group` it names is a group of the hub (`MishkaAutomation.Hub.Catalog.groups/0`).
  """

  use ExUnit.CaseTemplate

  using opts do
    module = Keyword.fetch!(opts, :module)

    quote do
      @hub_tools unquote(module)

      test "#{inspect(@hub_tools)} keeps the hub:tools contract" do
        MishkaAutomation.Test.HubToolCase.check!(@hub_tools)
      end
    end
  end

  import ExUnit.Assertions

  alias MishkaAutomation.Hub.{Catalog, Tool}
  alias MishkaCmsCore.Agent.Operation

  @facts [:name, :group, :open_to, :summary, :needs]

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

    fields = Map.merge(%{risk: :change}, Map.take(entry, [:name, :resource, :action] ++ @facts))
    assert {:ok, %Tool{}} = Tool.builder(fields)
  end

  defp check_entry!(entry, _operation) do
    extra = entry |> Map.keys() |> Enum.reject(&(&1 in @facts))
    assert extra == [], "#{entry.name} is an operation; a plugin may add only #{inspect(@facts)}"
  end
end
