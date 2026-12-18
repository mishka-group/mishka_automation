# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Protocol.Open do
  @moduledoc """
  The MCP an open MCP speaks to nobody (#188 stage 7, ADR 0024): a small JSON-RPC answer of its
  own, not Ash AI's server, so a stranger reaches only what is written here.

    * the body is `application/json` (else `415`), JSON (else the Parse error `-32700` with
      `400`, `MishkaAutomationWeb.Hub.BodyParser`), one message, never a batch (else `400`), and
      #{16} KB at most (else `413`), and a message the hub takes (`MishkaAutomation.Hub.Message`:
      a key the spec does not name, a wrong type or an open object too big is a JSON-RPC error
      with `400` that names it, logged once as a warning);
    * `initialize` answers the server's name and the tools capability, with no session;
      `notifications/initialized` and any other notification are `202` with no body; `ping`
      answers an empty result;
    * `tools/list` answers the three fixed tools `find_tools`, `describe_tool` and `call_tool`
      and the MCP's own tools that nobody may call, each by its wire name
      (`MishkaAutomation.Hub.Protocol.Full.definitions/2`), at most #{50}, so always the full list,
      each with the input schema a stranger may send (`MishkaAutomation.Hub.Open.schema/1`);
    * `tools/call` runs a fixed tool, or an own tool by its wire name as `call_tool` of its real
      name, through `MishkaAutomation.HubDoor` and so the door (`MishkaAutomation.Hub.Call`);
      `call_tool` and `describe_tool` take a tool's wire name as well as its real name; a fixed
      tool's arguments are checked first (`MishkaAutomation.Hub.DoorInput.check/3`), and a key it
      does not take, a wrong type or a text over #{200} letters is a tool error (`isError: true`)
      counted in the MCP's minute as refused, and so is anything else the door does not run or
      that fails, and each such call counts two against the caller's address
      (`MishkaAutomation.Hub.OpenLimits.refused/2`): its text and its `structuredContent` the error table
      (`MishkaAutomation.Hub.Error`, a code and the fields of each error, one sentence each);
      `decision_status`, `lua_docs` and `lua_eval` are not here, and a name that is no tool of the
      list goes to the door as it came, which refuses it as `not_found`;
    * any other method is the JSON-RPC error `-32601`.

  No answer carries `access-control-allow-origin`, `www-authenticate` or `mcp-session-id`.
  """

  @behaviour MishkaAutomation.Hub.Protocol

  alias MishkaAutomation.Hub.{
    Call,
    Caller,
    Catalog,
    DoorInput,
    Error,
    Message,
    Open,
    OpenLimits,
    Strict
  }

  alias MishkaAutomation.Hub.Protocol.Full
  alias MishkaAutomation.Hub.Strict.Refused
  alias MishkaAutomation.HubDoor

  @biggest 16_384
  @fixed ~w(find_tools describe_tool call_tool)
  @versions ~w(2025-11-25 2025-06-18 2025-03-26)
  @latest "2025-06-18"

  @doc "The biggest body a stranger may send, in bytes."
  @spec biggest() :: pos_integer()
  def biggest, do: @biggest

  @doc "The fixed tools an open MCP lists."
  @spec fixed() :: [String.t()]
  def fixed, do: @fixed

  @impl true
  def handle(conn, %Caller{open: true} = caller, group) do
    with :ok <- json?(conn),
         :ok <- read(conn),
         :ok <- small?(conn),
         {:ok, message} <- one(conn.body_params),
         :ok <- Message.check(message) do
      answer(conn, message, caller, group)
    else
      {:refused, status, text} ->
        Strict.warn("open MCP message", text, %{site_id: caller.site_id, group: group.key})
        refused(conn, status, text)

      {:refused, id, code, sentence} ->
        Strict.warn("open MCP message", sentence, %{site_id: caller.site_id, group: group.key})
        MishkaAutomation.Hub.Protocol.refused(conn, id, code, sentence)
    end
  end

  defp json?(conn) do
    case Plug.Conn.get_req_header(conn, "content-type") do
      ["application/json" <> _rest] -> :ok
      _other -> {:refused, 415, "Send application/json."}
    end
  end

  # What the hub's own parser found (`MishkaAutomationWeb.Hub.BodyParser`): JSON, not JSON or
  # over the signed-in limit, which is over a stranger's too.
  defp read(conn) do
    case MishkaAutomationWeb.Hub.BodyParser.read(conn) do
      :ok -> :ok
      :unreadable -> Message.unreadable()
      :too_big -> {:refused, 413, "The message is too big."}
    end
  end

  defp small?(conn) do
    case Message.fits?(conn, @biggest) do
      true -> :ok
      false -> {:refused, 413, "The message is too big."}
    end
  end

  defp one(%{"_json" => _batch}), do: {:refused, 400, "Send one message, not a batch."}

  defp one(%{"jsonrpc" => "2.0", "method" => method} = message) when is_binary(method),
    do: {:ok, message}

  defp one(_other), do: {:refused, 400, "Send one JSON-RPC message."}

  defp answer(conn, %{"method" => "initialize", "id" => id} = message, _caller, group) do
    asked = get_in(message, ["params", "protocolVersion"])

    result(conn, id, %{
      "protocolVersion" => if(asked in @versions, do: asked, else: @latest),
      "capabilities" => %{"tools" => %{"listChanged" => false}},
      "serverInfo" => %{"name" => "Mishka #{group.label}", "version" => "0.0.1"},
      "instructions" =>
        "Anyone may call these tools with no sign-in. They read only what the site's public pages show. Call a tool by its name; find_tools and describe_tool help."
    })
  end

  defp answer(conn, %{"method" => "ping", "id" => id}, _caller, _group), do: result(conn, id, %{})

  defp answer(conn, %{"method" => "tools/list", "id" => id}, caller, _group) do
    own = caller |> Catalog.for(caller.group) |> Full.definitions(&Open.schema/1)
    result(conn, id, %{"tools" => fixed_tools() ++ own})
  end

  defp answer(conn, %{"method" => "tools/call", "id" => id, "params" => params}, caller, group)
       when is_map(params) do
    name = params["name"]
    arguments = if is_map(params["arguments"]), do: params["arguments"], else: %{}

    answer =
      case fixed_checked(name, arguments) do
        :ok ->
          ran(name, arguments, caller)

        {:error, kind, %Refused{sentence: sentence} = refused} ->
          Strict.warn("open " <> name, sentence, %{site_id: caller.site_id, group: caller.group})
          Call.refused_input(caller, name, kind, sentence)
          refused
      end

    with %Refused{} <- answer, do: OpenLimits.refused(conn, group)
    result(conn, id, tool_result(answer))
  end

  defp answer(conn, %{"id" => id}, _caller, _group) when not is_nil(id),
    do: error(conn, id, -32_601, "This method is not served here.")

  defp answer(conn, _notification, _caller, _group) do
    new_conn = Plug.Conn.send_resp(conn, 202, "")
    new_conn
  end

  # Anything the door did not run is a tool error whose text is the error table's JSON, as the
  # signed-in door answers it, with the table as its structured content; any other answer is the
  # door's map.
  defp tool_result(%Refused{} = refused) do
    table = Refused.table_of(refused)

    %{
      "content" => [%{"type" => "text", "text" => Error.text(table)}],
      "structuredContent" => table,
      "isError" => true
    }
  end

  defp tool_result(answer),
    do: %{
      "content" => [%{"type" => "text", "text" => JSON.encode!(answer)}],
      "structuredContent" => answer,
      "isError" => false
    }

  defp ran(name, arguments, caller) do
    case name do
      "find_tools" -> door(:find_tools, %{text: text(arguments["text"])}, caller)
      "describe_tool" -> door(:describe_tool, %{name: named(caller, arguments)}, caller)
      "call_tool" -> door(:call_tool, called(caller, arguments), caller)
      wire -> door(:call_tool, %{name: real_name(caller, wire), arguments: arguments}, caller)
    end
  end

  # A fixed tool's arguments are its flat schema's (`schema/1`), checked before it runs; an own
  # tool's are the door's (`MishkaAutomation.Hub.Open.arranged/2`).
  defp fixed_checked(name, arguments) when name in @fixed,
    do: DoorInput.check(String.to_existing_atom(name), arguments)

  defp fixed_checked(_name, _arguments), do: :ok

  defp called(caller, arguments),
    do: %{
      name: named(caller, arguments),
      arguments: if(is_map(arguments["arguments"]), do: arguments["arguments"], else: %{})
    }

  # A fixed tool's `name` is a tool's real name or its name on the wire, as `tools/list` showed it.
  defp named(caller, %{"name" => name}) when is_binary(name), do: real_name(caller, name)
  defp named(_caller, _arguments), do: ""

  defp text(value) when is_binary(value), do: String.slice(value, 0, 200)
  defp text(_value), do: ""

  # The real name of an own tool by its wire name; any other name goes on as it came.
  defp real_name(caller, wire) when is_binary(wire),
    do: caller |> Catalog.for(caller.group) |> Full.real_name(String.slice(wire, 0, 200))

  defp real_name(_caller, _wire), do: ""

  defp door(action, arguments, caller) do
    HubDoor
    |> Ash.ActionInput.for_action(action, arguments, context: %{hub_caller: caller})
    |> Ash.run_action()
    |> case do
      {:ok, answer} -> answer
      {:error, %{errors: [%Refused{} = refused | _rest]}} -> refused
      {:error, _error} -> Refused.of({:refused, :not_found})
    end
  end

  defp fixed_tools do
    for name <- @fixed do
      action = Ash.Resource.Info.action(HubDoor, String.to_existing_atom(name))
      %{"name" => name, "description" => action.description, "inputSchema" => schema(name)}
    end
  end

  defp schema("find_tools"),
    do: %{"type" => "object", "properties" => %{"text" => %{"type" => "string"}}}

  defp schema("describe_tool"),
    do: %{
      "type" => "object",
      "properties" => %{"name" => %{"type" => "string"}},
      "required" => ["name"]
    }

  defp schema("call_tool"),
    do: %{
      "type" => "object",
      "properties" => %{"name" => %{"type" => "string"}, "arguments" => %{"type" => "object"}},
      "required" => ["name"]
    }

  defp result(conn, id, result) do
    new_conn =
      Phoenix.Controller.json(conn, %{"jsonrpc" => "2.0", "id" => id, "result" => result})

    new_conn
  end

  defp error(conn, id, code, message) do
    new_conn =
      Phoenix.Controller.json(conn, %{
        "jsonrpc" => "2.0",
        "id" => id,
        "error" => %{"code" => code, "message" => message}
      })

    new_conn
  end

  defp refused(conn, status, text) do
    new_conn = Plug.Conn.put_status(conn, status)
    Phoenix.Controller.json(new_conn, %{"error" => text})
  end
end
