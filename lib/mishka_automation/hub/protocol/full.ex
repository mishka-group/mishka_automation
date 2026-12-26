# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Protocol.Full do
  @moduledoc """
  Full mode (#185): a group whose `mode` is `:full` lists every tool its caller may use, so an
  agent sees them without a search. It wraps search mode (`MishkaAutomation.Hub.Protocol.AshAi`):
  Ash AI still answers every message, and the fixed tools stay in the list, so `find_tools` and
  `decision_status` work as before.

    * `tools/list`: Ash AI answers its fixed tools, and before the answer is sent
      (`Plug.Conn.register_before_send/2`) the caller's own tools are added
      (`MishkaAutomation.Hub.Catalog.for/2`), each with its wire name, summary and input schema
      (`definitions/1`), sorted by name. The list is read again on every request, and Ash AI's
      `ttlMs` (2026-07-28 revision) tells a client when to read it again, so a tool turned off
      leaves it without a pushed `notifications/tools/list_changed`.
    * `tools/call` with a name that is not a fixed tool: the name is looked up in the caller's own
      list by its wire name, and the message becomes a `call_tool` of the real tool before Ash AI
      reads it, so the call passes the same door (`MishkaAutomation.Hub.Call.run/4`) with one log
      row under the real name. A name not in that list goes to the door as it came, which refuses
      and logs it.
    * A batch body (2025-03-26 only) is answered as search mode: the fixed tools.

  ## A list that stays bounded

  A caller's list may not take more than `budget/1` tokens of its site (#200): the CMS's derived tools
  (ADR 0026) can make a full group hold hundreds. A list over it is not added: `tools/list` names
  only the fixed tools, as search mode does (ADR 0021), and `find_tools` says why in its
  `"message"`, so the agent searches instead. The tokens are counted as the hub page counts them
  (`tokens/1`: the definitions' JSON bytes over four).

  ## Names on the wire

  A tool's name is written `:` as `__` and `.` as `-` (`wire_name/1`, ADR 0021 point 7), the
  letters every client takes (`^[a-zA-Z0-9_-]{1,64}$`). The real name is never rebuilt from the
  wire name: it is found in the caller's own list. A tool whose wire name passes 64 letters, or
  that two tools share, is left out of the list and stays reachable through `call_tool`.

  ## A key

  A call of a listed tool that must run once carries `"_meta": {"#{"mishka.tools/key"}": "…"}`
  beside its `arguments`: it becomes `call_tool`'s `key` (`MishkaAutomation.Hub.Claims`).

  ## Queries

  A `tools/list` reads what a `find_tools` reads (the catalogue's outside servers, one query, two
  when a server needs each person's sign-in), and a `tools/call` by wire name the same once more
  before the door's own reads.
  """

  @behaviour MishkaAutomation.Hub.Protocol

  alias MishkaAutomation.Hub.{Caller, Catalog, Group, Tool}
  alias MishkaAutomation.Hub.Protocol.AshAi

  @fixed ~w(find_tools describe_tool call_tool decision_status decision_add_line decision_take_back lua_docs lua_eval)
  @key "mishka.tools/key"
  @wire ~r/^[a-zA-Z0-9_-]{1,64}$/
  @budget 32_000
  @budget_key "automation.hub.full_budget"

  @impl true
  def handle(conn, %Caller{} = caller, group) do
    case conn.body_params do
      %{"method" => "tools/list"} ->
        # TODO: drop this once Ash AI takes `tools:` as a function of the request (#185).
        conn
        |> Plug.Conn.register_before_send(&listed(&1, caller, group))
        |> AshAi.handle(caller, group)

      %{"method" => "tools/call", "params" => %{"name" => name} = params} = message
      when is_binary(name) and name not in @fixed ->
        conn
        |> called(message, params, real_name(caller, name))
        |> AshAi.handle(caller, group)

      _batch_or_other ->
        AshAi.handle(conn, caller, group)
    end
  end

  @doc """
  The list definitions of `tools`: each `%{"name", "description", "inputSchema"}`, its wire name,
  its summary (its name when it has none) and `MishkaAutomation.Hub.Tool.listed_schema/1`, sorted
  by name. A tool whose wire name is not one every client takes, or that two tools share, is left
  out. The hub page counts the same definitions (`MishkaAutomation.Hub.Page.Facts`).
  """
  @spec definitions([Tool.t()]) :: [map()]
  def definitions(tools) when is_list(tools), do: definitions(tools, &Tool.listed_schema/1)

  @doc """
  The list definitions of the tools `caller` may use in the group `key`, as `tools/list` adds
  them (see `definitions/1`); or of `tools` with the input schema `schema` gives each (an open
  MCP hands `MishkaAutomation.Hub.Open.schema/1`).
  """
  @spec definitions(Caller.t(), String.t()) :: [map()]
  @spec definitions([Tool.t()], (Tool.t() -> map())) :: [map()]
  def definitions(%Caller{} = caller, key), do: caller |> Catalog.for(key) |> definitions()

  def definitions(tools, schema) when is_list(tools) and is_function(schema, 1) do
    tools
    |> listable()
    |> Enum.map(fn {wire, tool} ->
      %{
        "name" => wire,
        "description" => tool.summary || tool.name,
        "inputSchema" => schema.(tool)
      }
    end)
  end

  @doc """
  The real name of the tool whose wire name is `wire`: one `caller` may use on its group, else one of
  the site's, so the record of a refused call names the tool as every other one does. `wire` as it came
  when the site has none: the door refuses both the same way.
  """
  @spec real_name(Caller.t(), String.t()) :: String.t()
  def real_name(%Caller{} = caller, wire) when is_binary(wire) do
    named_in(Catalog.for(caller, caller.group), wire) ||
      named_in(Catalog.site_known(caller.site_id), wire) || wire
  end

  defp named_in(tools, wire) do
    tools
    |> listable()
    |> Enum.find_value(fn
      {^wire, tool} -> tool.name
      _other -> nil
    end)
  end

  @doc """
  The name of `tool` on the wire: `:` written as `__`, `.` as `-`.

      Full.wire_name(%Hub.Tool{name: "blog:blog_post:read"})  #=> "blog__blog_post__read"
  """
  @spec wire_name(Tool.t() | String.t()) :: String.t()
  def wire_name(%Tool{name: name}), do: wire_name(name)

  def wire_name(name) when is_binary(name),
    do: name |> String.replace(":", "__") |> String.replace(".", "-")

  @doc """
  The tools of `tools` the list names, each with its wire name, by it: not one whose wire name no
  client takes or two tools share. No query, no schema.
  """
  @spec listable([Tool.t()]) :: [{String.t(), Tool.t()}]
  def listable(tools) do
    tools
    |> Enum.map(&{wire_name(&1), &1})
    |> Enum.filter(fn {wire, _tool} -> Regex.match?(@wire, wire) end)
    |> Enum.group_by(&elem(&1, 0))
    |> Enum.flat_map(fn
      {_wire, [one]} -> [one]
      {_wire, _shared} -> []
    end)
    |> Enum.sort_by(&elem(&1, 0))
  end

  defp called(conn, message, params, name) do
    call =
      params
      |> Map.take(["_meta"])
      |> Map.merge(%{
        "name" => "call_tool",
        "arguments" => %{
          "input" => keyed(%{"name" => name, "arguments" => params["arguments"] || %{}}, params)
        }
      })

    %{conn | body_params: Map.put(message, "params", call)}
    |> named(params["name"])
  end

  # A tool's own arguments have no room for the call's key, so its client sends it in `_meta`.
  defp keyed(input, %{"_meta" => %{@key => key}}), do: Map.put(input, "key", key)
  defp keyed(input, _params), do: input

  # The 2026-07-28 revision asks for an `Mcp-Name` header equal to the body's name: it is moved
  # with the body when it named the tool the agent called, and left as it came otherwise.
  defp named(conn, wire) do
    case Plug.Conn.get_req_header(conn, "mcp-name") do
      [^wire] -> Plug.Conn.put_req_header(conn, "mcp-name", "call_tool")
      _none_or_other -> conn
    end
  end

  @doc """
  The most tokens a caller's list of a full group may take on `site_id`, nil for no limit: the
  site's own value of `budget_key/0` (every site's when it sets none; `0` there is no limit), else
  `config :mishka_automation, :hub_full_budget`, #{@budget} unless set (the window of a small
  model, the tightest an agent is likely to run in; `nil` there is no limit). The settings cache,
  no query.
  """
  @spec budget(String.t() | nil) :: pos_integer() | nil
  def budget(site_id \\ nil) do
    case MishkaCmsCore.Settings.get(@budget_key, nil, site_id) do
      0 -> nil
      set when is_integer(set) and set > 0 -> set
      _unset -> host_budget()
    end
  end

  @doc """
  The host's list budget: `config :mishka_automation, :hub_full_budget`, #{@budget} unless set,
  nil for no limit. What a site's budget starts at (`budget/1`).
  """
  @spec host_budget() :: pos_integer() | nil
  def host_budget, do: Application.get_env(:mishka_automation, :hub_full_budget, @budget)

  @doc "The settings key of a site's list budget (`budget/1`), a row of the Limits page."
  @spec budget_key() :: String.t()
  def budget_key, do: @budget_key

  @doc "The tokens `definitions` take in a list: their JSON bytes over four, at least one."
  @spec tokens([map()]) :: pos_integer()
  def tokens(definitions) when is_list(definitions),
    do: definitions |> JSON.encode!() |> byte_size() |> div(4) |> max(1)

  @doc """
  `group` as it really lists `tools`, the tools a person there may use on `site_id`, chosen in
  this order: the MCP's own choice (`MishkaAutomation.Hub.Group`'s `list`: `:search` always
  searched, `:full` always the full list), then the site's budget and the host's
  (`budget/1`): an `:auto` group of `:full` mode whose list does not fit names only the fixed
  tools, so it reads as `:search`. The hub page, an MCP's page, `tools/list` and `find_tools`
  read this mode. No query.
  """
  @spec as_listed(Group.t(), [Tool.t() | map()], String.t() | nil) :: Group.t()
  def as_listed(group, tools, site_id \\ nil)
  def as_listed(%Group{list: :search} = group, _tools, _site_id), do: %{group | mode: :search}
  def as_listed(%Group{list: :full} = group, _tools, _site_id), do: %{group | mode: :full}

  def as_listed(%Group{mode: :full} = group, tools, site_id) do
    case fits?(tools, site_id) do
      true -> group
      false -> %{group | mode: :search}
    end
  end

  def as_listed(group, _tools, _site_id), do: group

  @doc "Whether the list of `tools` (or of their definitions) fits in `budget/1` of `site_id`. No query."
  @spec fits?([Tool.t() | map()], String.t() | nil) :: boolean()
  def fits?(tools, site_id \\ nil)
  def fits?([%Tool{} | _rest] = tools, site_id), do: tools |> definitions() |> fits?(site_id)

  def fits?(definitions, site_id) when is_list(definitions),
    do: within?(tokens(definitions), budget(site_id))

  defp within?(_tokens, nil), do: true
  defp within?(tokens, budget), do: tokens <= budget

  defp listed(%Plug.Conn{status: 200} = conn, caller, group) do
    case Jason.decode(IO.iodata_to_binary(conn.resp_body)) do
      {:ok, %{"result" => %{"tools" => fixed} = result} = answer} when is_list(fixed) ->
        own = definitions(caller, caller.group)
        sent = (as_listed(group, own, caller.site_id).mode == :full && own) || []
        tools = Enum.sort_by(fixed ++ sent, & &1["name"])
        %{conn | resp_body: Jason.encode!(%{answer | "result" => %{result | "tools" => tools}})}

      _not_a_list ->
        conn
    end
  end

  defp listed(conn, _caller, _group), do: conn
end
