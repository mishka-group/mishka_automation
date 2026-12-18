# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HubLua do
  @moduledoc """
  Runs a code-mode script of the MCP hub (`lua_eval`, `MishkaAutomation.Hub.Lua`) in a
  developer's own suite, as a given caller, against the developer's own hub tools, and asserts
  what the script's calls did. The script runs through the same `HubDoor` action an agent calls,
  so the door, the sandbox and the call log are the real ones.

      defmodule MyShop.HubLuaTest do
        use MishkaAutomation.Test.Case, async: false

        import MishkaAutomation.Test.HubLua

        setup do
          :ok = plug_in("hub:tools", MyShop.Hub.Tools)
          site = create_site!()
          :ok = MishkaCmsCore.Install.Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
          buyer = create_user_with_permissions!([], site_id: site.id)
          %{caller: caller(buyer, site.id, group: "account")}
        end

        test "a buyer counts their orders in one script", %{caller: caller} do
          answer = lua_eval(caller, ~S'''
          local orders = hub.call("shop.my_orders", {})
          return #orders.records
          ''')

          assert_ran(answer, "shop.my_orders")
          assert %{"status" => "ok", "result" => 0} = answer
        end

        test "a read-only buyer's script cannot write", %{caller: caller} do
          answer = lua_eval(caller, ~S'return hub.call("shop.cancel_order", {id = "x"})')
          assert_refused(answer, "shop.cancel_order", "not_found")
        end
      end

  The answer is the map an agent reads: `"status"` (`ok`, `asked`, `failed`, `refused`) and
  `"calls"`, each inner call in order with its `"tool"`, `"status"` and, when refused, its
  `"reason"`. Assert on those, not on the sentences, which are translated.

  Your tools and the hub's groups are plugins on global events, and the settings cache belongs to
  the node, so a test that plugs them in runs in a module with `async: false`.
  """

  import ExUnit.Assertions

  alias MishkaAutomation.Hub.Caller
  alias MishkaAutomation.Hub.Strict.Refused
  alias MishkaAutomation.HubDoor

  @doc """
  A caller of the hub: `user` on `site_id`. `opts`: `:group` (`"all"` unless given),
  `:read_only` (`true`, as a new key is), `:calls_a_minute` (60), `:client_id` and
  `:client_name` (none: the calls are logged as the user's), `:origin`, the run a call comes
  from (`MishkaAutomation.Engine.Origin.of_run/1`; none for an agent outside), and `:rules`, the
  rules kept on its key (`MishkaAutomation.Hub.Rule` structs, source `:key`; none).
  """
  @spec caller(struct(), String.t(), keyword()) :: Caller.t()
  def caller(user, site_id, opts \\ []) do
    {:ok, caller} =
      Caller.builder(%{
        user: user,
        site_id: site_id,
        group: Keyword.get(opts, :group, "all"),
        read_only: Keyword.get(opts, :read_only, true),
        calls_a_minute: Keyword.get(opts, :calls_a_minute, 60),
        client_id: opts[:client_id],
        client_name: opts[:client_name],
        origin: opts[:origin],
        rules: Keyword.get(opts, :rules, [])
      })

    caller
  end

  @doc """
  An MCP of whole sections on `site_id`, made by `user` (`MishkaAutomation.Test.Hub.hub_mcp!/1`),
  and a caller on it: `{mcp, caller}`. `attrs` are the MCP's (`apps`, `tool_groups`, `excludes`,
  `master_tools`, `tools`, `reads_only`, `key`), the caller read only as the MCP is. It proves
  your extension is in one MCP's `cms.*` tree and not in another's:

      {_mcp, caller} = mcp!(admin, site_id: site.id, key: "shop", apps: [:my_shop])
      assert %{"namespaces" => spaces} = lua_docs(caller)
      assert Enum.any?(spaces, &(&1["name"] == "cms.shop"))
  """
  @spec mcp!(struct(), keyword()) :: {Ash.Resource.Record.t(), Caller.t()}
  def mcp!(user, attrs) do
    {site_id, attrs} = Keyword.pop!(attrs, :site_id)

    mcp =
      [key: "mcp-#{System.unique_integer([:positive])}", tools: [], reads_only: true]
      |> Keyword.merge(attrs)
      |> Keyword.merge(actor: user, tenant: site_id)
      |> MishkaAutomation.Test.Hub.hub_mcp!()

    {mcp, caller(user, site_id, group: mcp.key, read_only: mcp.reads_only)}
  end

  @doc "Runs `code` as `caller` through the hub's `lua_eval` and answers what an agent reads."
  @spec lua_eval(Caller.t(), String.t()) :: map()
  def lua_eval(%Caller{} = caller, code), do: door(caller, :lua_eval, %{script: code})

  @doc """
  What `lua_docs` answers `caller` (`MishkaAutomation.Hub.Lua.Docs`): with no `name`, the index;
  with a `name`, one namespace (`"cms.shop"`), one tool by its name or namespace, or one topic.
  """
  @spec lua_docs(Caller.t(), String.t() | nil) :: map()
  def lua_docs(%Caller{} = caller, name \\ nil), do: door(caller, :lua_docs, %{name: name})

  @doc "What `lua_docs` with `search` answers `caller`: the tools that match the words, the best first."
  @spec lua_search(Caller.t(), String.t()) :: map()
  def lua_search(%Caller{} = caller, text), do: door(caller, :lua_docs, %{search: text})

  @doc "The names of the tools a `lua_docs` answer lists (a namespace's, a search's, or the one tool's)."
  @spec docs_tools(map()) :: [String.t()]
  def docs_tools(%{"tools" => tools}), do: Enum.map(tools, & &1["name"])
  def docs_tools(%{"name" => name, "arguments" => _arguments}), do: [name]
  def docs_tools(_answer), do: []

  @doc """
  Asserts `tool` is out of `caller`'s code mode: in none of the docs modes (the index's
  namespaces, its own namespace's page, a search by its words, its own page) and absent from
  `cms` in a script, so a script that names its path finds nil. Answers the caller.
  """
  @spec assert_hidden(Caller.t(), String.t()) :: Caller.t()
  def assert_hidden(%Caller{} = caller, tool) do
    path = MishkaAutomation.Hub.Lua.Docs.path(tool)
    space = path |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")
    words = tool |> String.split([":", ".", "_"]) |> Enum.join(" ")

    refute tool in docs_tools(lua_docs(caller, space)), "#{tool} is listed in #{space}"
    refute tool in docs_tools(lua_search(caller, words)), "a search finds #{tool}"
    assert %{"class" => "not_found"} = lua_docs(caller, tool)
    assert %{"class" => "not_found"} = lua_docs(caller, path)

    assert %{"status" => "ok", "result" => true} =
             lua_eval(caller, "return #{lookup(path)} == nil"),
           "a script finds #{path}"

    caller
  end

  # `cms.a.b` read one key at a time, so a missing namespace answers nil rather than raising.
  defp lookup(path) do
    [root | keys] = String.split(path, ".")
    Enum.reduce(keys, root, fn key, read -> "(#{read} or {})[#{inspect(key)}]" end)
  end

  @doc """
  Asserts a script's answer returned an error table (`MishkaAutomation.Hub.Error`) whose first
  error has `code`, as `return err` hands it back; answers the table.
  """
  @spec assert_error_code(map(), String.t()) :: map()
  def assert_error_code(answer, code) do
    assert %{
             "status" => "ok",
             "result" => %{"class" => _class, "errors" => [first | _rest]} = err
           } =
             answer,
           "the script returned no error table: #{inspect(answer)}"

    assert first["code"] == code, "the error's code is #{first["code"]}, not #{code}"
    err
  end

  @doc "The names of the tools the script called that ran, in order."
  @spec ran(map()) :: [String.t()]
  def ran(%{"calls" => calls}), do: for(%{"status" => "ok", "tool" => tool} <- calls, do: tool)
  def ran(_answer), do: []

  @doc "Asserts the script called `tool` and it ran."
  @spec assert_ran(map(), String.t()) :: map()
  def assert_ran(answer, tool) do
    assert tool in ran(answer),
           "#{tool} did not run; the calls were #{inspect(answer["calls"])}"

    answer
  end

  @doc "Asserts the script called `tool` and the door refused it, for `reason` when given."
  @spec assert_refused(map(), String.t(), String.t() | nil) :: map()
  def assert_refused(answer, tool, reason \\ nil) do
    refused =
      for %{"status" => "refused", "tool" => ^tool} = call <- Map.get(answer, "calls", []),
          reason in [nil, call["reason"]],
          do: call

    assert refused != [],
           "#{tool} was not refused#{reason && " for #{reason}"}; the calls were #{inspect(answer["calls"])}"

    answer
  end

  # What the door answers: its map when it ran, else the error table an agent reads
  # (`MishkaAutomation.Hub.Error`), as the tool error's text carries it.
  defp door(caller, action, arguments) do
    HubDoor
    |> Ash.ActionInput.for_action(action, arguments,
      actor: caller.user,
      tenant: caller.site_id,
      context: %{hub_caller: caller}
    )
    |> Ash.run_action()
    |> case do
      {:ok, answer} -> answer
      {:error, %{errors: [%Refused{} = refused | _rest]}} -> Refused.table_of(refused)
    end
  end
end
