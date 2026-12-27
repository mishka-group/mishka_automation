# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Lua do
  @moduledoc """
  The MCP hub's code mode (#184): an agent writes one short Lua script that calls several tools,
  and pays one round trip for them (the fixed tools `lua_docs` and `lua_eval` of
  `MishkaAutomation.HubDoor`).

      Hub.Lua.eval(caller, ~S'''
      local posts = assert(cms.blog.blog_post.read({ limit = 5, fields = { "title" } }))
      local pages, err = cms.document.page.read({})
      if not pages then return err.errors[1].code end
      return { posts = #posts.records, pages = #pages.records }
      ''')
      #=> {:ok, %{result: %{"posts" => 3, "pages" => 8}, log: [], calls: [%{"tool" => …, "status" => "ok"}, …]}}

  The script runs in the sandbox every Automation script runs in (`MishkaAutomation.Script.run/2`,
  ADR 0013): its own process, the site's time and memory limits, 200 nested calls, no `os`, `io`,
  `load` or `require`. What differs is its surface: no Automation action and no
  `"automation:script_api"` module, only `hub.call(name, arguments)` and the namespaces under
  `cms` that call it by a tool's path (`cms.blog.blog_post.read(arguments)`, built from the
  caller's surface, `MishkaAutomation.Hub.Lua.Docs.surface/1`; both in
  `MishkaAutomation.Hub.Lua.Api`), and each of those calls passes the door
  (`MishkaAutomation.Hub.Call.run/3`) as the script's caller, so its calls a minute, the
  catalogue, Never, the checks, Ask first, the action's own policies, the caller's site and the
  call log hold for every one, as they do for `call_tool`.

    * The script itself counts as one call (`Call.room/2`) and leaves one row in the call log,
      named `lua_eval`, with how many calls it made and the script itself (sealed, with every key
      and address written over); each inner call has its own row with the same `script_id`.
    * A tool that asks a person first stops the script where it is: its card is open, the calls
      before it ran, nothing after it runs, and the answer is `{:asked, …}` with that call's id
      for `decision_status`.
    * A site that turned Lua off (`MishkaAutomation.Script.enabled?/1`) answers
      `{:refused, :off}`, and its agents do not see the two tools
      (`MishkaAutomation.Hub.Protocol.AshAi`).

  Every answer names the inner calls in order (`calls`: `tool`, `status` and, when refused, its
  `reason`), also when a limit stopped the script part way. Such a script returned nothing, so its
  answer also holds what its calls answered up to there (`partial`: each `tool` with its `result`,
  and `of` how many there were), marked as cut: an agent keeps what it read, and its next script
  does the rest.

  A call that did not run answers `nil` and the error table of `MishkaAutomation.Hub.Error`
  (`class`, and `errors` each with a stable `code`, its `fields` and a `message`), so
  `assert(...)` raises it and a script may branch on `err.errors[1].code`.

  A call of a name `cms` does not hold ends the script with the sentence a direct call of it gets,
  and the name as written (`MishkaAutomation.Hub.Lua.Unknown`).

  `tools/1` is what a script may call: the caller's tools (`MishkaAutomation.Hub.Catalog.for/2`)
  that run without asking; `lua_docs` (`MishkaAutomation.Hub.Lua.Docs`) and the namespaces name
  only those, and `hub.call` still reaches a tool that asks first, which stops the script.

  ## Telemetry

  `[:mishka_cms, :automation_hub, :lua]` (`event/0`), a span around each script: `:start` and
  `:stop` with `:site_id`, `:client_id`, `:user_id` and `:group`; `:stop` adds `:outcome` (`:ok`,
  `:asked`, `:failed` or `:refused`) and `:calls` (how many inner calls it made). Each inner call
  is also its own `MishkaAutomation.Hub.Call.event/0` span.
  """

  alias MishkaAutomation.Hub.{AnswerSize, Call, Caller, Catalog, Rules, Tool}
  alias MishkaAutomation.Hub.Lua.{Docs, Unknown}
  alias MishkaAutomation.Script

  @event [:mishka_cms, :automation_hub, :lua]
  @name "lua_eval"
  @surface {__MODULE__, :surface}
  # A call's wait of a second or more is worth a line in the script's log.
  @waits_from 1_000

  @typedoc "One inner call, as the answer names it."
  @type told :: %{required(String.t()) => String.t()}

  @type answer ::
          {:ok, %{result: term(), log: [String.t()], calls: [told()]}}
          | {:asked, %{call: String.t(), card: String.t(), tool: String.t(), calls: [told()]}}
          | {:failed,
             %{
               reason: atom(),
               message: String.t(),
               calls: [told()],
               partial: %{answers: [map()], of: non_neg_integer()}
             }}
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
    caller = %{caller | script: Ash.UUIDv7.generate()}

    with :ok <- Call.room(caller, @name) do
      ref = make_ref()
      spaces = Docs.surface(caller).spaces

      ran =
        Script.run(code,
          site_id: caller.site_id,
          actor: caller.user,
          manifest: surface(),
          waits_from: @waits_from,
          apis: [MishkaAutomation.Hub.Lua.Api],
          given: %{hub: %{caller: caller, to: self(), ref: ref, spaces: spaces}},
          raised: &Unknown.sentence(&1, code, spaces, caller)
        )

      told = drained(ref, [])
      calls = Enum.map(told, &elem(&1, 0))
      answer = answered(ran, calls, told, caller.site_id)

      Call.log(
        caller,
        @name,
        logged(answer),
        Map.merge(
          %{started: started, script: code, answer: facts(answer, calls)},
          failure(answer)
        )
      )

      answer
    end
  end

  # The script's process sent each call before it ended, and the end was told to this process
  # after them, so every one is in the mailbox when `Script.run/2` returns.
  defp drained(ref, calls) do
    receive do
      {^ref, :call, told, result} -> drained(ref, [{told, result} | calls])
    after
      0 -> Enum.reverse(calls)
    end
  end

  defp answered(ran, calls, told, site_id) do
    case Enum.find(calls, &(&1["status"] == "asked")) do
      %{"call" => call, "card" => card, "tool" => tool} ->
        {:asked, %{call: call, card: card, tool: tool, calls: calls}}

      nil ->
        finished(ran, calls, told, site_id)
    end
  end

  defp finished({:ok, %{result: result, log: log}}, calls, _told, _site_id),
    do: {:ok, %{result: result, log: log, calls: calls}}

  # A script a limit stopped returned nothing, so what its calls answered is handed on, from the
  # first, as much of it as one answer holds (`MishkaAutomation.Hub.AnswerSize`).
  defp finished({:error, %{reason: reason, message: message} = failure}, calls, told, site_id),
    do:
      {:failed,
       %{reason: reason, message: message, calls: calls, partial: partial(failure, told, site_id)}}

  defp partial(%{limit: limit}, told, site_id) when not is_nil(limit) do
    answers =
      for {%{"tool" => tool}, result} <- told,
          not is_nil(result),
          do: %{"tool" => tool, "result" => result}

    {kept, _cut} = AnswerSize.fitted(answers, AnswerSize.of(site_id)[:bytes], [])
    %{answers: kept, of: length(answers)}
  end

  defp partial(_failure, _told, _site_id), do: %{answers: [], of: 0}

  defp logged({:ok, _done}), do: :ok
  defp logged({outcome, _facts}), do: outcome

  defp facts({:failed, %{reason: reason}}, calls),
    do: %{calls: length(calls), reason: Atom.to_string(reason)}

  defp facts(_answer, calls), do: %{calls: length(calls)}

  # A failed script's row says what stopped it and the sentence the agent read.
  defp failure({:failed, %{reason: reason, message: message}}),
    do: %{reason: Atom.to_string(reason), failed: message}

  defp failure(_answer), do: %{}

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
end
