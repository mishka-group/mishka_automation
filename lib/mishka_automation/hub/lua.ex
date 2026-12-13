# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Lua do
  @moduledoc """
  The MCP hub's code mode (#184): an agent writes one short Lua script that calls several tools,
  and pays one round trip for them (the fixed tools `lua_docs` and `lua_eval` of
  `MishkaAutomation.HubDoor`).

      Hub.Lua.eval(caller, ~S'''
      local a = hub.call("blog:blog_post:read", {})
      local b = hub.call("document:page:read", {})
      return { posts = #a.records, pages = #b.records }
      ''')
      #=> {:ok, %{result: %{"posts" => 3, "pages" => 8}, log: [], calls: [%{"tool" => …, "status" => "ok"}, …]}}

  The script runs in the sandbox every Automation script runs in (`MishkaAutomation.Script.run/2`,
  ADR 0013): its own process, the site's time and memory limits, 200 nested calls, no `os`, `io`,
  `load` or `require`. What differs is its surface: no Automation action and no
  `"automation:script_api"` module, only `hub.call(name, arguments)`
  (`MishkaAutomation.Hub.Lua.Api`), and each of those calls passes the door
  (`MishkaAutomation.Hub.Call.run/3`) as the script's caller, so its calls a minute, the
  catalogue, Never, the checks, Ask first, the action's own policies, the caller's site and the
  call log hold for every one, as they do for `call_tool`.

    * The script itself counts as one call (`Call.room/2`) and leaves one row in the call log,
      named `lua_eval`, with how many calls it made; each inner call has its own row.
    * A tool that asks a person first stops the script where it is: its card is open, the calls
      before it ran, nothing after it runs, and the answer is `{:asked, …}` with that call's id
      for `decision_status`.
    * A site that turned Lua off (`MishkaAutomation.Script.enabled?/1`) answers
      `{:refused, :off}`, and its agents do not see the two tools
      (`MishkaAutomation.Hub.Protocol.AshAi`).

  Every answer names the inner calls in order (`calls`: `tool`, `status` and, when refused, its
  `reason`), also when a limit stopped the script part way.

  `tools/1` is what a script may call: the caller's tools (`MishkaAutomation.Hub.Catalog.for/2`)
  that run without asking; `lua_docs` lists only those.

  ## Telemetry

  `[:mishka_cms, :automation_hub, :lua]` (`event/0`), a span around each script: `:start` and
  `:stop` with `:site_id`, `:client_id`, `:user_id` and `:group`; `:stop` adds `:outcome` (`:ok`,
  `:asked`, `:failed` or `:refused`) and `:calls` (how many inner calls it made). Each inner call
  is also its own `MishkaAutomation.Hub.Call.event/0` span.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Call, Caller, Catalog, Rules, Tool}
  alias MishkaAutomation.Script

  @event [:mishka_cms, :automation_hub, :lua]
  @name "lua_eval"
  @surface {__MODULE__, :surface}

  @typedoc "One inner call, as the answer names it."
  @type told :: %{required(String.t()) => String.t()}

  @type answer ::
          {:ok, %{result: term(), log: [String.t()], calls: [told()]}}
          | {:asked, %{call: String.t(), card: String.t(), tool: String.t(), calls: [told()]}}
          | {:failed, %{reason: atom(), message: String.t(), calls: [told()]}}
          | {:refused, :off | {:slow_down, pos_integer()}}

  @doc "The telemetry span of every script, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @event

  @doc "The tools a script of `caller` may call: its group's tools that run without asking."
  @spec tools(Caller.t()) :: [Tool.t()]
  def tools(%Caller{} = caller) do
    set = Rules.of(caller.site_id)

    caller
    |> Catalog.for(caller.group)
    |> Enum.filter(&(Rules.verdict(set, &1, caller).cap == :alone))
  end

  @doc "Runs the script `code` as `caller`, see the moduledoc."
  @spec eval(Caller.t(), String.t()) :: answer()
  def eval(%Caller{} = caller, code) when is_binary(code) do
    meta = %{
      site_id: caller.site_id,
      client_id: caller.client_id,
      user_id: Caller.user_id(caller),
      group: caller.group
    }

    :telemetry.span(@event, meta, fn ->
      answer = caller.site_id |> Script.enabled?() |> evaluated(caller, code)
      {answer, Map.merge(meta, %{outcome: elem(answer, 0), calls: calls(answer)})}
    end)
  end

  defp evaluated(false, caller, _code) do
    Call.log(caller, @name, :refused, %{reason: "off"})
    {:refused, :off}
  end

  defp evaluated(true, caller, code) do
    started = System.monotonic_time()

    with :ok <- Call.room(caller, @name) do
      ref = make_ref()

      ran =
        Script.run(code,
          site_id: caller.site_id,
          actor: caller.user,
          manifest: surface(),
          apis: [MishkaAutomation.Hub.Lua.Api],
          given: %{hub: %{caller: caller, to: self(), ref: ref}}
        )

      calls = drained(ref, [])
      answer = answered(ran, calls)
      Call.log(caller, @name, logged(answer), %{started: started, answer: facts(answer, calls)})
      answer
    end
  end

  # The script's process sent each call before it ended, and the end was told to this process
  # after them, so every one is in the mailbox when `Script.run/2` returns.
  defp drained(ref, calls) do
    receive do
      {^ref, :call, told} -> drained(ref, [told | calls])
    after
      0 -> Enum.reverse(calls)
    end
  end

  defp answered(ran, calls) do
    case Enum.find(calls, &(&1["status"] == "asked")) do
      %{"call" => call, "card" => card, "tool" => tool} ->
        {:asked, %{call: call, card: card, tool: tool, calls: calls}}

      nil ->
        finished(ran, calls)
    end
  end

  defp finished({:ok, %{result: result, log: log}}, calls),
    do: {:ok, %{result: result, log: log, calls: calls}}

  defp finished({:error, %{reason: reason, message: message}}, calls),
    do: {:failed, %{reason: reason, message: message, calls: calls}}

  defp logged({:ok, _done}), do: :ok
  defp logged({outcome, _facts}), do: outcome

  defp facts({:failed, %{reason: reason}}, calls),
    do: %{calls: length(calls), reason: Atom.to_string(reason)}

  defp facts(_answer, calls), do: %{calls: length(calls)}

  defp calls({_outcome, %{calls: calls}}), do: length(calls)
  defp calls(_refused), do: 0

  # A script of the hub reaches no Ash action through ash_lua: its one way to an action is
  # `hub.call`, through the door. The empty surface is built once per node.
  defp surface do
    case :persistent_term.get(@surface, nil) do
      nil ->
        surface = AshLua.Eval.manifest!(%Ash.Info.Manifest{})
        :persistent_term.put(@surface, surface)
        surface

      surface ->
        surface
    end
  end

  @doc """
  What `lua_docs` answers for `caller`: how a script calls a tool, and the tools it may call
  (`tools/1`), each by name, risk and summary.
  """
  @spec docs(Caller.t()) :: %{guide: String.t(), tools: [Tool.t()]}
  def docs(%Caller{} = caller), do: %{guide: guide(), tools: tools(caller)}

  defp guide,
    do:
      gettext("""
      Write one Lua script; it runs as you, on this site, within the site's time and memory limits.
      Call a tool with hub.call(name, arguments): arguments is a table, as call_tool takes them.
      It answers the tool's result as a table, or nil and an error table (status refused or failed, reason, message).
      A read answers records and more (true when there are more); limit and offset page it, filter and sort narrow it, result_type "count" counts.
      A tool that asks a person first stops the script there: the answer is asked, with the call id for decision_status, and the calls before it.
      print(...) lines come back in log. Return a value to answer it.
      There is no os, io, load or require. lua_docs with a name gives one tool's arguments.
      """)
end
