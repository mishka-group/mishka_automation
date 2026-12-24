# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.HubDoor do
  @moduledoc """
  The work of `MishkaAutomation.HubDoor`'s actions: each reads the caller from the action's
  context (`:hub_caller`) and asks `MishkaAutomation.Hub.Catalog` or `MishkaAutomation.Hub.Call`.
  Each one counts against the caller's calls a minute (`MishkaAutomation.Hub.Call.room/2`), so a
  client in a tight loop of `find_tools` is told to wait as one of `call_tool` is.
  An answer that ran is a map with a `"status"`: `ok`, `asked` (a person decides first; its
  `"call"` is the id `decision_status` takes) or `done`. Anything the door did not run, and an
  action or a script that failed, is the action's error instead,
  `MishkaAutomation.Hub.Strict.Refused`, which Ash AI answers as a tool error (`isError: true`)
  whose text is the error table's JSON (`MishkaAutomation.Hub.Error`, ADR 0030): its `class`
  and, for each error, a stable `code`, the `fields` it is about and one sentence, the same table
  a Lua script gets (#201):

      {"class": "invalid", "errors": [{"code": "required", "fields": ["title"], "message": "Title is required."}]}

  Every answer and refusal is read by an agent as data, so none of its text keeps the bidi
  isolates (U+2066 to U+2069) a page's message wraps its values in (`MishkaCmsCore.Localized.unmark/1`).

  A refusal of a tool that is not open to the caller here (code `not_found`) says where its tools
  are, by how its group lists them (`MishkaAutomation.Hub.Group`'s `mode`): in `:search` mode
  find them with `find_tools`; in `:full` mode they are the ones `tools/list` names, read with
  `describe_tool`, or found with `find_tools` when the list over its budget
  (`MishkaAutomation.Hub.Protocol.Full.budget/1`) names only the fixed tools, as `find_tools`
  says in a `"message"` beside the tools it found.

  A tool the caller could reach that a rule says Never for (`MishkaAutomation.Hub.Call.never/3`)
  is refused with code `never` and a sentence naming whose rule it is, by `describe_tool` and
  `call_tool` alike, and `find_tools` with its exact name says so in its `"message"`.

  A call that sends `site` from a site user is refused with code `site` (ADR 0027).
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Hub.{
    AskedCard,
    Call,
    Caller,
    Catalog,
    Claims,
    DoorInput,
    Error,
    Group,
    Hints,
    Open,
    Tool
  }

  alias MishkaAutomation.Hub.Lua, as: CodeMode
  alias MishkaAutomation.Hub.Lua.Docs
  alias MishkaAutomation.Hub.Protocol.Full
  alias MishkaAutomation.Hub.Strict.Refused
  alias MishkaCmsCore.Localized

  @counted %{
    find: "find_tools",
    describe: "describe_tool",
    status: "decision_status",
    add_line: "decision_add_line",
    take_back: "decision_take_back",
    lua_docs: "lua_docs"
  }

  @impl true
  def run(input, opts, context) do
    case caller(context) do
      %Caller{} = caller ->
        opts[:op] |> counted(caller, input.arguments) |> done()

      nil ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  # An agent reads every answer as data, so no text of it keeps the bidi isolates a page's message
  # wraps its values in (`MishkaCmsCore.Localized.unmark/1`): an action's own answer, a record's
  # text, a refusal's table and sentence.
  defp done(%Refused{} = refused),
    do:
      {:error, %{refused | table: unmarked(refused.table), sentence: unmarked(refused.sentence)}}

  defp done(answer), do: {:ok, unmarked(answer)}

  defp unmarked(text) when is_binary(text), do: Localized.unmark(text)
  defp unmarked(list) when is_list(list), do: Enum.map(list, &unmarked/1)
  defp unmarked(%_struct{} = struct), do: struct
  defp unmarked(%{} = map), do: Map.new(map, fn {key, value} -> {key, unmarked(value)} end)
  defp unmarked(value), do: value

  # Every fixed tool counts against the caller's calls a minute, so a loop of finds or looks
  # waits like a loop of calls: `call_tool` and `lua_eval` count in the door itself.
  defp counted(op, caller, arguments) do
    case Map.fetch(@counted, op) do
      {:ok, name} ->
        case Call.room(caller, name) do
          :ok -> answer(op, caller, arguments)
          {:refused, reason} -> Refused.of({:refused, reason})
        end

      :error ->
        answer(op, caller, arguments)
    end
  end

  defp caller(%{source_context: %{hub_caller: %Caller{} = caller}}), do: caller
  defp caller(_context), do: nil

  defp answer(:find, caller, %{text: text}),
    do: caller |> listing() |> found(caller, text) |> never_named(caller, text)

  defp answer(:find, caller, _arguments), do: found(listing(caller), caller, nil)

  defp answer(:describe, caller, %{name: name}) do
    case Catalog.verdict_of(caller, caller.group, name) do
      {:ok, tool, _verdict} ->
        Map.merge(%{"status" => "ok"}, described(caller, tool))

      {:hidden, tool, verdict} ->
        caller |> Call.never(tool, verdict) |> unseen(caller)

      _not_here ->
        no_tool(caller)
    end
  end

  defp answer(:call, caller, %{name: name} = arguments) do
    key = Claims.of_client(caller, arguments[:key])

    case Call.run(caller, name, arguments[:arguments] || %{}, key: key) do
      {:refused, :not_found} -> no_tool(caller)
      answer -> said(answer)
    end
  end

  defp answer(:status, caller, %{call: call_id}), do: caller |> Call.status(call_id) |> said()

  defp answer(:add_line, caller, %{call: call_id, line: line}) do
    case AskedCard.add_line(caller, call_id, line) do
      {:ok, %{lines: lines, left: left}} ->
        %{
          "status" => "waiting",
          "call" => call_id,
          "lines" => lines,
          "message" =>
            plain(
              "default",
              gettext_noop(
                "The person reads your line under the request. It holds {$left} more. Ask decision_status with this call once they answer."
              ),
              left: left
            )
        }

      refused ->
        said(refused)
    end
  end

  defp answer(:take_back, caller, %{call: call_id, why: why}) do
    case AskedCard.take_back(caller, call_id, why) do
      {:ok, _taken_back} ->
        %{
          "status" => "taken_back",
          "call" => call_id,
          "message" => gettext("The question is taken back, and the call never runs.")
        }

      refused ->
        said(refused)
    end
  end

  defp answer(:lua_docs, caller, arguments) do
    asked =
      for {key, value} <- arguments,
          key in [:name, :search],
          value != nil,
          into: %{},
          do: {key, value}

    case DoorInput.check(:lua_docs, asked) do
      :ok -> caller |> Docs.answer(asked[:name], asked[:search]) |> documented()
      {:error, _kind, refused} -> refused
    end
  end

  defp answer(:lua_eval, caller, %{script: script}), do: caller |> CodeMode.eval(script) |> ran()

  defp unseen({kind, _sentence} = never, _caller) when kind in [:never, :blocked],
    do: Refused.of({:refused, never})

  defp unseen(:not_found, caller), do: no_tool(caller)

  # A text that is the exact name of a tool a rule says Never for is told so beside what was
  # found, so the agent does not take it for a tool that is not there. Only a name with no space
  # is looked up: one more verdict, no query beyond the catalogue's.
  defp never_named(%{"tools" => tools} = answer, caller, text) when is_binary(text) do
    name = String.trim(text)

    with false <- name == "" or String.contains?(name, " "),
         false <- Enum.any?(tools, &(&1["name"] == name)),
         {:hidden, tool, verdict} <- Catalog.verdict_of(caller, caller.group, name),
         {kind, sentence} when kind in [:never, :blocked] <- Call.never(caller, tool, verdict) do
      Map.update(answer, "message", sentence, &(&1 <> " " <> sentence))
    else
      _not_named -> answer
    end
  end

  defp never_named(answer, _caller, _text), do: answer

  defp documented({:refused, :not_found}),
    do:
      refusal(
        "not_found",
        "not_found",
        gettext(
          "No tool, namespace or topic of this name is open to you here. Call lua_docs with no argument for the index, or with search."
        )
      )

  defp documented(answer), do: answer

  defp listed(tool),
    do: %{"name" => tool.name, "summary" => tool.summary, "risk" => to_string(tool.risk)}

  # The arguments with the rules a schema cannot say and an example call (`Hints`).
  defp answered(tool, schema),
    do: tool |> listed() |> Map.put("arguments", schema) |> Hints.put(tool, schema)

  # Nobody is shown only what an open call takes (`MishkaAutomation.Hub.Open.schema/1`).
  defp described(%Caller{open: true}, tool), do: answered(tool, Open.schema(tool))

  defp described(_caller, tool), do: answered(tool, Tool.schema(tool))

  # A full group whose list is over its budget names only the fixed tools in tools/list
  # (`MishkaAutomation.Hub.Protocol.Full`): find_tools says so, from the one list it reads.
  defp found(:full, caller, text) do
    tools = Catalog.for(caller, caller.group)
    answer = shown(Catalog.search(caller, caller.group, text, tools))

    if tools == [] or Full.as_listed(caller.tool_group, tools, caller.site_id).mode == :full,
      do: answer,
      else: Map.put(answer, "message", over_budget(length(tools)))
  end

  defp found(_search, caller, text), do: shown(Catalog.search(caller, caller.group, text))

  defp shown(%{tools: tools, by: by}),
    do: %{"status" => "ok", "tools" => Enum.map(tools, &listed/1), "found_by" => to_string(by)}

  defp over_budget(count),
    do:
      gettext(
        "You may use {$count} tools here, more than tools/list can name in a small window, so it names only these fixed tools. Find yours with find_tools, read one with describe_tool and run it with call_tool.",
        count: count
      )

  defp ran({:ok, %{result: result, log: log, calls: calls}}),
    do: %{"status" => "ok", "result" => result, "log" => log, "calls" => calls}

  defp ran({:asked, %{call: call, card: card, tool: tool, calls: calls}}),
    do: %{
      "status" => "asked",
      "call" => call,
      "card" => card,
      "calls" => calls,
      "message" =>
        plain(
          "default",
          gettext_noop(
            "The script stopped at {$tool}: a person decides first. The calls before it ran; ask decision_status with this call once they answer."
          ),
          tool: tool
        )
    }

  # A script that failed: the class by what stopped it, the calls it made before, and for one a
  # limit stopped what they answered, said to be cut.
  defp ran({:failed, %{reason: reason, message: message, calls: calls, partial: partial}}) do
    message = message <> cut(partial)
    %Refused{table: table} = refused = refusal(stopped(reason), to_string(reason), message)
    %{refused | table: table |> Map.put("calls", calls) |> partly(partial)}
  end

  defp ran({:refused, :off}),
    do: refusal("forbidden", "off", gettext("Lua scripts are turned off on this site."))

  defp ran({:refused, reason}), do: Refused.of({:refused, reason})

  defp partly(table, %{of: 0}), do: table

  defp partly(table, %{answers: answers}),
    do: Map.merge(table, %{"cut" => true, "partial" => answers})

  defp cut(%{of: 0}), do: ""

  defp cut(%{answers: answers, of: all}),
    do:
      " " <>
        plain(
          "default",
          gettext_noop(
            "The script did not finish: partial holds what the first {$kept} of its {$all} answered calls gave. Read them, then go on from there in a new script with fewer calls."
          ),
          kept: Integer.to_string(length(answers)),
          all: Integer.to_string(all)
        )

  defp stopped(reason) when reason in [:compile, :script], do: "invalid"
  defp stopped(reason) when reason in [:memory, :time, :refused], do: "forbidden"
  defp stopped(_crashed), do: "unknown"

  defp said({:ok, result}), do: %{"status" => "ok", "result" => result}

  defp said({:asked, %{call: call, card: card}}),
    do: %{
      "status" => "asked",
      "call" => call,
      "card" => card,
      "message" =>
        gettext("A person decides first. Ask decision_status with this call once they answer.")
    }

  defp said({:done, outcome}), do: %{"status" => "done", "outcome" => to_string(outcome)}

  defp said({:refused, :call_not_found}),
    do:
      refusal(
        "not_found",
        "call_not_found",
        gettext("No call of this id is yours here. Use the call id call_tool answered.")
      )

  defp said(not_run), do: Refused.of(not_run)

  defp refusal(class, code, sentence),
    do:
      Refused.table(%{
        "class" => class,
        "errors" => [%{"code" => code, "fields" => [], "message" => sentence}]
      })

  # A tool not found here: where the caller's tools are, by how its group lists them. Only the
  # door's own refusal of the name is this; a record its action did not find is said as a record
  # (`MishkaAutomation.Hub.Error.failed/1`).
  defp no_tool(caller), do: refusal("not_found", "not_found", not_found(listing(caller)))

  defp not_found(:full),
    do:
      Error.no_tool() <>
        " " <>
        plain(
          "default",
          gettext_noop(
            "tools/list names them too, unless it names only the fixed tools. describe_tool says what one takes."
          ),
          []
        )

  defp not_found(_search), do: Error.no_tool()

  # The group the door read for this caller, else read now (one read for a made MCP).
  defp listing(%Caller{tool_group: %Group{mode: mode}}), do: mode

  defp listing(%Caller{site_id: site_id, group: key}) do
    case Catalog.group(site_id, key) do
      %Group{mode: mode} -> mode
      nil -> :search
    end
  end
end
