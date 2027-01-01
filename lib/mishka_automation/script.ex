# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Script do
  @moduledoc """
  Runs one Lua script in a sandbox (#94): the `lua` VM with its own sandbox kept on (no `io`,
  `file`, `os.execute`, `load` or `require`), in a process of its own, as the run's actor on the
  run's site. A script step (`MishkaAutomation.StepType.Script`) and the Builder's try run it here,
  and the Builder's Test run of one script (`test_run/2`), which keeps nothing it wrote.

  ## What a script may call

    * the actions of the Automation domain labelled `:script` (`AshLua.Domain`, see
      `MishkaAutomation`), through `ash_lua`, with the actor and the site it is given, so every
      policy holds. One that a site's "Never allowed" names is not among them there (`never/1`),
      and a script that calls it is refused before it runs, with the rule's why (`:refused`);
    * Automation's own `Lua.API`, `MishkaAutomation.Script.Api`: `input()`, `settings()` and
      `log(text)`;
    * every `Lua.API` module another extension adds on `"automation:script_api"`, handed
      `%{site_id: site_id, modules: []}` and answering the modules to add. A site that switched
      that extension's package off on the Settings page (`MishkaAutomation.Settings.Installed.off/1`)
      runs its scripts without them. A function that writes or reaches outside the database reads
      `given(lua).try?` and does nothing on a Test run, which only rolls the database back.

  What each of these is, for a person writing a script, is `MishkaAutomation.Script.Help`.
  `refused_calls/2` reads a script's code, before it runs, for a call outside them that the
  Builder's Audit names, and `typed_keys/1` for a key typed into it.

  Nothing else: no HTTP (a script that needs it sits after an HTTP step), no other workflow.

  ## The limits

  Three bounds, the first one reached stops the script, and the step fails with one short
  sentence; the whole error goes to the log. A script stopped by a bound would fail the same way
  again, as would one that does not compile (`:compile`, told apart from an error it raised by
  parsing it once it failed) or one on a site with Lua off: `retry?/1` says not to try them again.

  The bounds:

    * **time**: the process is killed once it ran longer than its time limit, and the VM counts
      the instructions it runs (`max_instructions`, 20,000 a millisecond of the limit), so a busy
      loop stops on its own. The limit is for the script's own work: a script API function that
      waits on something outside it, such as Knowledge's search on its provider, waits with the
      clock stopped (`uncounted/2`), and the step's log says how long. Those waits together have
      a bound of their own, 60 s unless the app env names another
      (`config :mishka_automation, MishkaAutomation.Script, wait_ms: 60_000`), past which the
      script is stopped; each wait is also bounded by its own timeouts (the provider's, the
      database's);
    * **memory**: the process has a `max_heap_size` of its memory limit, and no one string may
      grow past a quarter of it (`max_string_bytes`). A script API function's own heavy work, such
      as Knowledge's search, runs with the limit set aside (`uncounted/2`), so the limit counts what
      the script holds;
    * **depth**: no more than 200 nested calls.

  The limits of a site are `scripts.max_ms` and `scripts.max_mb`
  (`MishkaAutomation.Settings.Defaults.script_limits/1`, 1 s and 16 MB, at most 10 s and 64 MB);
  a step may ask for less. A site turns Lua off under `automation.scripts.enabled` (`false`);
  every script there fails at once.

  The process is a task of `MishkaAutomation.Script.Tasks`, watched with a monitor, so a script
  killed for its time or its memory is a message, never an exception, and nothing is rescued.

  ## A Test run

  `test_run/2` runs a script the person is writing, before it is saved, on sample input: only for
  a person who may write Lua (`MishkaAutomation.Resources.Validations.ScriptWriter.writer?/2`), as
  them, on their site, with the step's limits under the site's. It runs `dry`: the script runs in
  a database transaction that is always rolled back, with the notifications of what it wrote
  dropped, so a script that calls an action that writes leaves nothing behind. A script stopped
  by its time or its memory ends its process, and the database drops the open transaction with it.

  ## Telemetry

    * `[:mishka_cms, :automation_script, :start | :stop]`, a span around each script, with
      `:site_id`, `:run_id`, `:step_id`, `:time_ms` and `:memory_mb`; `:stop` adds `:outcome`
      (`:ok` or `:failed`), `:limit` (`:time`, `:instructions`, `:wait`, `:memory` or nil) and
      `:waited_ms`, how long its host calls waited outside its clock.
    * `[:mishka_cms, :automation_script, :failed]` when a script failed, with the measurement
      `:duration` and the span's metadata plus `:reason` (`:off`, `:time`, `:memory`, `:compile`,
      `:script`, `:crashed` or `:refused`) and `:limit`.
    * `[:mishka_cms, :automation_script, :tried]` after each Test run (`test_run/2`), with the
      measurement `:duration` and `:site_id`, `:workflow_id`, `:step_id`, `:outcome` (`:ok`,
      `:failed` or `:refused`), `:reason` and `:limit`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Logger

  alias Lua.AST.{Expr, Walker}
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Hub.{Call, Rules}
  alias MishkaAutomation.Knowledge.Enricher.PrivateShapes
  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaAutomation.Script.Help
  alias MishkaAutomation.Settings.{Defaults, Installed}
  alias MishkaCmsCore.Settings

  @on "automation.scripts.enabled"
  @event MishkaAutomation.Events.script_api()
  @span [:mishka_cms, :automation_script]
  @failed [:mishka_cms, :automation_script, :failed]
  @tried [:mishka_cms, :automation_script, :tried]
  @manifest {__MODULE__, :manifest}
  @warm {__MODULE__, :warm}
  @tasks MishkaAutomation.Script.Tasks
  @private __MODULE__
  @clock {__MODULE__, :clock}
  @outside {__MODULE__, :from_outside}
  @wait_ms 60_000
  @instructions_per_ms 20_000
  @call_depth 200
  @lines 100
  @line_bytes 1000
  @message_bytes 300
  @sandboxed {__MODULE__, :sandboxed}
  @standard {__MODULE__, :standard}
  @globals """
  local found = {}
  for name, value in pairs(_G) do
    if type(name) == "string" then
      found[name] = true
      if type(value) == "table" and name ~= "_G" then
        for field in pairs(value) do
          if type(field) == "string" then found[name .. "." .. field] = true end
        end
      end
    end
  end
  return found
  """

  # A text of the code in quotes or `[[ ]]`, and one given to a name (`name = "…"`, `["name"] = "…"`).
  @literal ~r/"([^"\n]*)"|'([^'\n]*)'|\[\[(.*?)\]\]/s
  @given ~r/([\w-]+)(?:["']\])?\s*=\s*("(?:(?:Bearer|Basic) +)?[^\s"']+"|'(?:(?:Bearer|Basic) +)?[^\s"']+')/i

  @typedoc "Why a script failed."
  @type reason :: :off | :time | :memory | :compile | :script | :crashed | :refused

  @typedoc "A failed script: why, the limit it hit, and the sentence the step fails with."
  @type failure :: %{
          reason: reason(),
          limit: :time | :instructions | :wait | :memory | nil,
          message: String.t()
        }

  @typedoc "What a script answered: its result as plain data, and the lines it logged."
  @type done :: %{
          required(:result) => term(),
          required(:log) => [String.t()],
          optional(:from_outside) => true
        }

  @typedoc """
  A call in a script's code it may not make (`refused_calls/2`): the dotted name as written, the
  line it is on, and why: `:sandbox` for a function the `lua` sandbox refuses (`sandboxed/0`),
  `:action` for an action name a script may not call.
  """
  @type refused_call :: %{call: String.t(), line: pos_integer() | nil, kind: :sandbox | :action}

  @doc """
  Whether another try of a script that failed for `failure` may answer otherwise: only after an
  error the script raised or a crash. A bound it hit, code that does not compile and Lua turned
  off fail the same way every time.
  """
  @spec retry?(failure()) :: boolean()
  def retry?(%{reason: reason}), do: reason in [:script, :crashed]

  @doc "The task supervisor every script runs under."
  @spec tasks() :: module()
  def tasks, do: @tasks

  @doc "The settings key that turns Lua off on a site (`false`)."
  @spec enabled_key() :: String.t()
  def enabled_key, do: @on

  @doc "Whether `site_id` runs Lua scripts; on unless the site, or every site, turned it off."
  @spec enabled?(String.t() | nil) :: boolean()
  def enabled?(site_id), do: Settings.get(@on, nil, site_id) != false

  @doc """
  The time (ms) and memory (MB) a script of `site_id` runs with: what the step asks for, never
  above the site's (`MishkaAutomation.Settings.Defaults.script_limits/1`); the site's when it asks
  for nothing.
  """
  @spec limits(String.t() | nil, pos_integer() | nil, pos_integer() | nil) :: %{
          ms: pos_integer(),
          mb: pos_integer()
        }
  def limits(site_id, asked_ms, asked_mb) do
    site = Defaults.script_limits(site_id)
    %{ms: within(asked_ms, site.ms), mb: within(asked_mb, site.mb)}
  end

  defp within(asked, most) when is_integer(asked) and asked > 0, do: min(asked, most)
  defp within(_asked, most), do: most

  @doc """
  Runs `code` and answers `{:ok, %{result:, log:}}` or `{:error, failure}`. A script answers one
  value: a second beside it is read by the VM as its error, so `return 1, 2` (or
  `return collectgarbage("count")`, which answers two) fails with a sentence that says so.

  `opts`:

    * `:site_id`: the site it runs on, its tenant;
    * `:actor`: who it runs as (the run's actor), or nil;
    * `:input`: what `input()` hands the script, `:settings` what `settings()` hands it;
    * `:time_ms`, `:memory_mb`: what the step asks for (`limits/3`);
    * `:run_id`, `:step_id`: for the telemetry and the log;
    * `:instructions`: the VM's instruction budget, `:infinity` to leave only the clock (a test
      of the time limit); 20,000 a millisecond of the limit when not given;
    * `:dry`: `true` rolls back whatever the script wrote (a Test run, `test_run/2`);
    * `:wait_ms`: how long its host calls may wait outside its clock in all (`uncounted/2`), the
      app env's `wait_ms` (60 s) when not given;
    * `:waits_from`: the shortest wait outside its clock, in ms, that gets a line in its log (every
      one when not given);
    * `:manifest` and `:apis`: the actions and the `Lua.API` modules the script may call, when a
      caller hands it another surface than a script step's (`manifest/0`, `api_modules/1`), as
      the MCP hub's code mode does (`MishkaAutomation.Hub.Lua`);
    * `:given`: more data for the VM's private storage, read back with `given/1`;
    * `:raised`: a function of the VM's own error of a script that failed (`error_kind`, `line`,
      `message`), which answers the sentence to say in its place, or nil to keep the VM's.
  """
  @spec run(String.t(), keyword()) :: {:ok, done()} | {:error, failure()}
  def run(code, opts) when is_binary(code) do
    site_id = opts[:site_id]
    limits = limits(site_id, opts[:time_ms], opts[:memory_mb])

    meta = %{
      site_id: site_id,
      run_id: opts[:run_id],
      step_id: opts[:step_id],
      time_ms: limits.ms,
      memory_mb: limits.mb
    }

    :telemetry.span(@span, meta, fn ->
      started = System.monotonic_time()
      {answer, waits} = site_id |> enabled?() |> answer(code, opts, limits)
      told(answer, meta, System.monotonic_time() - started)

      {answer,
       Map.merge(meta, %{
         outcome: outcome(answer),
         limit: limit(answer),
         waited_ms: waits |> Map.values() |> Enum.sum_by(&elem(&1, 0))
       })}
    end)
  end

  defp answer(false, _code, _opts, _limits),
    do:
      {{:error,
        %{
          reason: :off,
          limit: nil,
          message: gettext("Lua scripts are turned off on this site.")
        }}, %{}}

  defp answer(true, code, opts, limits) do
    :ok = warm()
    never = if opts[:manifest], do: %{}, else: never(opts[:site_id])

    case never_called(code, never, opts[:site_id]) do
      nil ->
        evaluated(code, Keyword.put_new_lazy(opts, :manifest, fn -> without(never) end), limits)

      sentence ->
        {{:error, %{reason: :refused, limit: nil, message: sentence}}, %{}}
    end
  end

  defp without(never) when map_size(never) == 0, do: manifest()

  defp without(never),
    do:
      Map.update!(manifest(), :entrypoints, fn entrypoints ->
        Enum.reject(entrypoints, &is_map_key(never, AshLua.Surface.path_string(&1)))
      end)

  defp never_called(_code, never, _site_id) when map_size(never) == 0, do: nil

  defp never_called(code, never, site_id) do
    case refused_calls(code, Help.callable(:script, site_id)) do
      {:ok, calls} ->
        Enum.find_value(calls, fn %{call: call} ->
          never[call] && Call.blocked_text(%{name: call}, never[call])
        end)

      :error ->
        nil
    end
  end

  defp evaluated(code, opts, limits) do
    apis = Keyword.get_lazy(opts, :apis, fn -> api_modules(opts[:site_id]) end)
    clock = {self(), make_ref()}
    limits = Map.put(limits, :wait, opts[:wait_ms] || wait_ms())

    task =
      Task.Supervisor.async_nolink(@tasks, fn ->
        Process.put(@clock, clock)
        code |> evaluate(opts, limits, apis) |> outside_kept()
      end)

    {answered, waits} = awaited(task, clock, limits.ms, limits.wait, %{})
    flushed(clock)
    told = Map.filter(waits, fn {_call, {ms, _count}} -> ms >= (opts[:waits_from] || 0) end)
    ended = answered |> ended(limits) |> raised(answered, opts[:raised])
    {ended |> compiled(code) |> waited(told), waits}
  end

  defp outside_kept({:ok, %{} = done}) when not is_map_key(done, :from_outside),
    do: {:ok, if(from_outside?(), do: Map.put(done, :from_outside, true), else: done)}

  defp outside_kept(failed), do: failed

  # A caller that hands the script its own surface may say an error of it in its own words.
  defp raised(
         {:error, %{reason: :script} = failure},
         {:ok, {:ok, %{result: nil, error: %{"errors" => [%{"vars" => %{} = vars} | _more]}}}},
         say
       )
       when is_function(say, 1) do
    case say.(vars) do
      sentence when is_binary(sentence) -> {:error, %{failure | message: sentence}}
      nil -> {:error, failure}
    end
  end

  defp raised(answer, _answered, _say), do: answer

  defp wait_ms,
    do:
      :mishka_automation |> Application.get_env(__MODULE__, []) |> Keyword.get(:wait_ms, @wait_ms)

  # The script's clock (`left`, its time limit) runs only while it does its own work. A host call
  # that waits outside it (`uncounted/2`) tells this process when it starts and ends; meanwhile
  # the clock is stopped and the wait counts against `wait`, every host call's share together.
  # The script's answer and its end are the task's own messages (`Task`'s reply and monitor).
  defp awaited(%Task{ref: ref} = task, {_waiter, tag} = clock, left, wait, waits) do
    started = now()

    receive do
      {@private, ^tag, :paused, call} ->
        waiting(task, clock, left - (now() - started), wait, waits, call)

      {^ref, reply} ->
        Process.demonitor(ref, [:flush])
        {{:ok, reply}, waits}

      {:DOWN, ^ref, :process, _pid, reason} ->
        {{:exit, reason}, waits}
    after
      max(left, 0) -> {Task.shutdown(task, :brutal_kill), waits}
    end
  end

  defp waiting(%Task{ref: ref} = task, {_waiter, tag} = clock, left, wait, waits, call) do
    started = now()

    receive do
      {@private, ^tag, :resumed, ^call} ->
        took = now() - started
        waits = Map.update(waits, call, {took, 1}, fn {ms, count} -> {ms + took, count + 1} end)
        awaited(task, clock, left, wait - took, waits)

      {:DOWN, ^ref, :process, _pid, reason} ->
        {{:exit, reason}, waits}
    after
      max(wait, 0) -> {Task.shutdown(task, :brutal_kill) || {:waited, call}, waits}
    end
  end

  defp now, do: System.monotonic_time(:millisecond)

  # What a script killed mid-wait told this process before it ended.
  defp flushed({_waiter, tag} = clock) do
    receive do
      {@private, ^tag, _event, _call} -> flushed(clock)
    after
      0 -> :ok
    end
  end

  # The step's log says how long each host call waited outside the script's clock, after the
  # lines the script logged.
  defp waited({:ok, done}, waits) when map_size(waits) > 0 do
    lines =
      waits
      |> Enum.sort()
      |> Enum.map(fn {call, {ms, count}} -> waited_line(call, ms, count) end)

    {:ok, %{done | log: done.log ++ lines}}
  end

  defp waited(answer, _waits), do: answer

  defp waited_line(call, ms, 1),
    do:
      plain("default", gettext_noop("{$call} waited {$ms} ms, outside the script's time limit."),
        call: call,
        ms: ms
      )

  defp waited_line(call, ms, count),
    do:
      plain(
        "default",
        gettext_noop(
          "{$call} waited {$ms} ms in {$count} calls, outside the script's time limit."
        ),
        call: call,
        ms: ms,
        count: count
      )

  @doc """
  Readies the VM once per node, outside any script's time: builds the manifest and runs two tiny
  chunks (one that answers, one that raises), so the code of the VM, its compiler and its error
  path is loaded before a script's clock starts. Without it the first script after a boot paid
  that loading inside its own time limit, and on a busy node it was stopped for time it never
  used. Two first scripts at once both warm it; it is the same work twice, never a wrong answer.
  """
  @spec warm() :: :ok
  def warm do
    case :persistent_term.get(@warm, false) do
      true ->
        :ok

      false ->
        lua = Lua.new(max_instructions: 10_000, max_call_depth: @call_depth)

        for chunk <- ["return 1", "error('warm')"],
            do: AshLua.Eval.run(chunk, manifest: manifest(), lua: lua, source: "warm.lua")

        :persistent_term.put(@warm, true)
    end
  end

  defp evaluate(code, opts, limits, apis) do
    Process.flag(:max_heap_size, %{size: words(limits.mb), kill: true, error_logger: false})

    lua =
      [
        max_instructions: instructions(opts[:instructions], limits.ms),
        max_string_bytes: div(limits.mb * 1_048_576, 4),
        max_call_depth: @call_depth
      ]
      |> Lua.new()
      |> Lua.put_private(
        @private,
        Map.merge(opts[:given] || %{}, %{
          input: opts[:input] || %{},
          settings: opts[:settings] || %{},
          try?: opts[:dry] == true,
          site_id: opts[:site_id],
          actor: opts[:actor],
          run_id: opts[:run_id],
          step_id: opts[:step_id]
        })
      )

    lua = Enum.reduce(apis, lua, &Lua.load_api(&2, &1))

    eval = fn ->
      AshLua.Eval.run(code,
        manifest: opts[:manifest],
        actor: opts[:actor],
        tenant: opts[:site_id],
        context: context(opts[:dry]),
        lua: lua,
        source: "script.lua"
      )
    end

    dry(opts[:dry], eval)
  end

  # A Test run's actions run inside its own transaction on purpose.
  defp context(true), do: %{warn_on_transaction_hooks?: false}
  defp context(_wet), do: %{}

  # The script's answer is sent to this same process before the transaction is rolled back, so
  # it is in the mailbox when the transaction returns. Every resource writes through the CMS's
  # one repo, so one resource's transaction covers them all.
  defp dry(true, eval) do
    Ash.transact(MishkaAutomation.Run, fn ->
      send(self(), {@private, eval.()})
      {:error, :rolled_back}
    end)

    receive do
      {@private, answer} -> answer
    end
  end

  defp dry(_wet, eval), do: eval.()

  @doc """
  The script `code` made ready once for memory runs (#142, ADR 0017): `{:lua, chunk}`, the code
  compiled as the body of a function (`return function(...) <code> end`, on its first line, so its
  lines keep their numbers) through `chunk/1`, or `nil` when it does not compile (the run then
  says so).
  """
  @spec prepare(String.t()) :: {:lua, Lua.Chunk.t()} | nil
  def prepare(code) when is_binary(code) do
    case chunk("return function(...) " <> code <> "\nend") do
      {:ok, chunk} -> {:lua, chunk}
      {:error, _not_lua} -> nil
    end
  end

  @doc """
  Runs a script `prepare/1` made ready, in the calling process: a memory run's task, whose heap
  cap holds its memory. No task of its own, no database and no other API than
  `MishkaAutomation.Script.Api` (a memory run's script calls no action). `opts`: `:input`,
  `:settings`, `:ms` (its time, as an instruction budget) and `:mb`. Answers as `run/2` does.
  Its error is caught at `Lua.call_function/3`, the VM's own protected call, so nothing is
  rescued here.
  """
  @spec run_prepared({:lua, Lua.Chunk.t()}, keyword()) :: {:ok, done()} | {:error, failure()}
  def run_prepared({:lua, chunk}, opts) do
    limits = %{ms: opts[:ms], mb: opts[:mb]}

    lua =
      [
        max_instructions: instructions(nil, limits.ms),
        max_string_bytes: div(limits.mb * 1_048_576, 4),
        max_call_depth: @call_depth
      ]
      |> Lua.new()
      |> Lua.put_private(@private, %{
        input: opts[:input] || %{},
        settings: opts[:settings] || %{},
        try?: false,
        printed: []
      })
      |> Lua.set!([:print], &printed/2)
      |> Lua.load_api(MishkaAutomation.Script.Api)

    {[body], lua} = Lua.eval!(lua, chunk, decode: false)

    case Lua.call_function(lua, body, []) do
      {:ok, values, lua} ->
        {:ok,
         %{result: AshLua.Encoder.encode_result(List.first(values)), log: lines(printed(lua))}}

      {:error, exception, _lua} ->
        {:error, script_failure(%{"message" => Exception.message(exception)}, limits)}
    end
  end

  defp printed(args, lua) do
    given = given(lua)
    line = Enum.map_join(args, "\t", &print_arg/1)
    {[], Lua.put_private(lua, @private, Map.update(given, :printed, [line], &[line | &1]))}
  end

  defp printed(lua), do: lua |> given() |> Map.get(:printed, []) |> Enum.reverse()

  defp print_arg(nil), do: "nil"

  defp print_arg(value) when is_binary(value) or is_number(value) or is_boolean(value),
    do: to_string(value)

  defp print_arg(_value), do: "<value>"

  @doc """
  The Builder's Test run of a script (`MishkaAutomation.Builder.ScriptTry`): runs `code` as
  `run/2` does, dry, so nothing it writes is kept, and only for an `:actor` who may write Lua;
  anyone else is refused (`reason: :refused`) and nothing runs. `opts` are `run/2`'s, plus
  `:workflow_id` for the telemetry.
  """
  @spec test_run(String.t(), keyword()) :: {:ok, done()} | {:error, failure()}
  def test_run(code, opts) when is_binary(code) do
    started = System.monotonic_time()

    answer =
      case ScriptWriter.writer?(opts[:actor]) do
        true -> run(code, Keyword.put(opts, :dry, true))
        false -> {:error, %{reason: :refused, limit: nil, message: ScriptWriter.try_refusal()}}
      end

    :telemetry.execute(@tried, %{duration: System.monotonic_time() - started}, %{
      site_id: opts[:site_id],
      workflow_id: opts[:workflow_id],
      step_id: opts[:step_id],
      outcome: tried(answer),
      reason: reason(answer),
      limit: limit(answer)
    })

    answer
  end

  defp tried({:ok, _done}), do: :ok
  defp tried({:error, %{reason: :refused}}), do: :refused
  defp tried({:error, _failure}), do: :failed

  defp reason({:error, %{reason: reason}}), do: reason
  defp reason(_answer), do: nil

  defp compiled({:error, %{reason: :script} = failure} = failed, code) do
    case chunk(code) do
      {:ok, _chunk} ->
        failed

      {:error, error} ->
        line = error |> Exception.message() |> first_line()

        {:error,
         %{
           failure
           | reason: :compile,
             message:
               plain("default", gettext_noop("The script does not compile: {$message}"),
                 message: line
               )
         }}
    end
  end

  defp compiled(answer, _code), do: answer

  defp words(mb), do: div(mb * 1_048_576, :erlang.system_info(:wordsize))

  defp instructions(:infinity, _ms), do: :infinity
  defp instructions(count, _ms) when is_integer(count) and count > 0, do: count
  defp instructions(_none, ms), do: ms * @instructions_per_ms

  defp ended({:ok, {:ok, %{error: nil} = done}}, _limits),
    do:
      {:ok,
       done
       |> Map.take([:from_outside])
       |> Map.merge(%{result: done.result, log: lines(done.print_output)})}

  defp ended({:ok, {:ok, %{result: result, error: error}}}, _limits) when not is_nil(result),
    do: {:error, second_value(error)}

  defp ended({:ok, {:ok, %{error: error}}}, limits), do: {:error, script_failure(error, limits)}

  defp ended({:ok, {:error, reason}}, _limits), do: {:error, crashed(reason)}
  defp ended(nil, limits), do: {:error, time(:time, limits)}

  defp ended({:waited, call}, limits),
    do:
      {:error,
       %{
         reason: :time,
         limit: :wait,
         message:
           plain(
             "default",
             gettext_noop("The script waited on {$call} past {$time} and was stopped."),
             call: call,
             time: duration(limits.wait)
           )
       }}

  defp ended({:exit, :killed}, limits),
    do:
      {:error,
       %{
         reason: :memory,
         limit: :memory,
         message:
           plain(
             "default",
             gettext_noop("The script used more than its {$mb} MB of memory and was stopped."),
             mb: limits.mb
           )
       }}

  defp ended({:exit, reason}, _limits), do: {:error, crashed(reason)}

  defp time(limit, limits),
    do: %{
      reason: :time,
      limit: limit,
      message:
        plain(
          "default",
          gettext_noop("The script ran past its limit of {$time} and was stopped."),
          time: duration(limits.ms)
        )
    }

  defp crashed(reason) do
    Logger.warning("a Lua script stopped unexpectedly: #{stopped_by(reason)}")

    %{
      reason: :crashed,
      limit: nil,
      message: gettext("The script stopped unexpectedly.")
    }
  end

  # What kind of exit it was, never its values: a script's words may be a person's.
  defp stopped_by({%module{}, _stack}), do: inspect(module)
  defp stopped_by(%module{}), do: inspect(module)
  defp stopped_by(reason) when is_atom(reason), do: inspect(reason)
  defp stopped_by(_reason), do: "an unexpected error"

  # The kind of a script's error and the line it is on; its sentence is the run's alone.
  defp logged(%{"errors" => [%{} = error | _more]}), do: logged(error)

  defp logged(%{"vars" => %{"line" => line}}) when is_integer(line),
    do: "lua_error on line #{line}"

  defp logged(_error), do: "lua_error"

  # The VM's own words for its limits (`Lua.new/1`): the instruction budget is the time limit's,
  # an oversized string the memory limit's.
  defp script_failure(%{"message" => message} = error, limits) when is_binary(message) do
    cond do
      String.contains?(message, "instruction budget exceeded") ->
        time(:instructions, limits)

      String.contains?(message, "resulting string too large") ->
        %{
          reason: :memory,
          limit: :memory,
          message:
            plain(
              "default",
              gettext_noop("The script built a text too large for its {$mb} MB of memory."),
              mb: limits.mb
            )
        }

      true ->
        failed_script(message, error)
    end
  end

  defp script_failure(%{"errors" => [%{"message" => message} | _]} = error, _limits)
       when is_binary(message),
       do: failed_script(message, error)

  defp script_failure(error, _limits), do: failed_script(nil, error)

  defp failed_script(message, error) do
    Logger.warning("a Lua script failed: #{logged(error)}")

    %{
      reason: :script,
      limit: nil,
      message: script_sentence(first_line(message))
    }
  end

  # A value and a second one beside it (`return collectgarbage("count")` answers two): the VM reads
  # the second as the script's error, so the script is told to return one.
  defp second_value(error) do
    Logger.warning("a Lua script returned a second value")

    %{
      reason: :script,
      limit: nil,
      message:
        plain(
          "default",
          gettext_noop(
            "The script returned more than one value, and a second one is read as its error ({$message}). Return one value, or a table that holds them all."
          ),
          message: error |> said_error() |> first_line() |> Kernel.||("-")
        )
    }
  end

  defp said_error(%{"message" => message}) when is_binary(message), do: message

  defp said_error(%{"errors" => [%{"message" => message} | _]}) when is_binary(message),
    do: message

  defp said_error(_error), do: nil

  defp script_sentence(nil), do: gettext("The script answered an error.")

  defp script_sentence(line),
    do: plain("default", gettext_noop("The script failed: {$message}"), message: line)

  defp first_line(nil), do: nil

  defp first_line(message) do
    message
    |> String.split("\n", parts: 2)
    |> hd()
    |> String.trim()
    |> String.slice(0, @message_bytes)
  end

  defp lines(printed) do
    printed
    |> Enum.take(@lines)
    |> Enum.map(&String.slice(&1, 0, @line_bytes))
  end

  defp duration(ms) when rem(ms, 1000) == 0,
    do: plain("default", gettext_noop("{$n} s"), n: div(ms, 1000))

  defp duration(ms), do: plain("default", gettext_noop("{$n} ms"), n: ms)

  defp outcome({:ok, _done}), do: :ok
  defp outcome({:error, _failure}), do: :failed

  defp limit({:error, %{limit: limit}}), do: limit
  defp limit(_answer), do: nil

  defp told({:ok, _done}, _meta, _duration), do: :ok

  defp told({:error, failure}, meta, duration) do
    :telemetry.execute(
      @failed,
      %{duration: duration},
      Map.merge(meta, %{reason: failure.reason, limit: failure.limit})
    )
  end

  @doc """
  `code` parsed and compiled, as `Lua.parse_chunk/1` does, or the `Lua.CompilerException` that
  says why not. The `lua` library's parser reads a `#` between two values (`0 # note`, a `#`
  typed as a comment) as a binary operation with no operator, which its compiler raises on; that
  is answered here as code that does not compile, so a check of what a person types never
  raises. Every check and compile of a script or an expression goes through it.
  """
  @spec chunk(String.t()) :: {:ok, Lua.Chunk.t()} | {:error, Lua.CompilerException.t()}
  def chunk(code) when is_binary(code) do
    with {:ok, ast} <- Lua.Parser.parse_structured(code),
         :ok <- operators(ast),
         {:ok, prototype} <- Lua.Compiler.compile(ast) do
      {:ok, %Lua.Chunk{prototype: prototype}}
    else
      {:error, %Lua.CompilerException{} = error} ->
        {:error, error}

      {:error, [_ | _] = errors} ->
        {:error, Lua.CompilerException.exception({:parse_errors, errors, code})}

      {:error, message} ->
        {:error, Lua.CompilerException.exception(message)}
    end
  end

  defp operators(ast) do
    case Walker.reduce(ast, 0, &no_operator/2) do
      0 ->
        :ok

      _some ->
        {:error,
         Lua.CompilerException.exception(
           gettext("An operator is missing or not one Lua has, such as # between two values.")
         )}
    end
  end

  defp no_operator(%Expr.BinOp{op: nil}, count), do: count + 1
  defp no_operator(%Expr.UnOp{op: nil}, count), do: count + 1
  defp no_operator(_node, count), do: count

  @doc """
  The lines of `code` that hold what looks like a key typed into it, never the key itself: a text
  given to a name that reads like a secret, by the rule that hides it from a step's log
  (`MishkaAutomation.Engine.Lines.received_text/1`), or one with a key's own shape
  (`MishkaAutomation.Knowledge.Enricher.PrivateShapes.shapes/1`). A text with spaces under such a
  name is a sentence, not a key. Reads the code as text, so one that does not parse is judged too.

      iex> MishkaAutomation.Script.typed_keys("local api_key = 'abc123'")
      [1]
      iex> MishkaAutomation.Script.typed_keys("local token = input().token")
      []
  """
  @spec typed_keys(String.t()) :: [pos_integer()]
  def typed_keys(code) when is_binary(code) do
    named =
      for [{at, _size} | _] = found <- Regex.scan(@given, code, return: :index),
          [_all, name, value] = Enum.map(found, &part(code, &1)),
          given = name <> "=" <> value,
          Lines.received_text(given) != given,
          do: at

    shaped =
      for [{at, _size} | _] = found <- Regex.scan(@literal, code, return: :index),
          :key in PrivateShapes.shapes(part(code, List.last(found))),
          do: at

    (named ++ shaped)
    |> Enum.map(&line_at(code, &1))
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp part(code, {at, size}), do: binary_part(code, at, size)

  defp line_at(code, at),
    do: code |> binary_part(0, at) |> :binary.matches("\n") |> length() |> Kernel.+(1)

  @doc """
  The calls in `code` a script may not make, in the order they are written, read from the code
  without running it (`Lua.Parser.parse_structured/1`, `Lua.AST.Walker`):

    * a call the `lua` sandbox refuses, such as `os.execute`, `io.open` or `require`, or one
      into a table it refuses whole (`sandboxed/0`) (`:sandbox`); `os.time`, `os.clock` and
      `os.date` run, so they are not named;
    * a dotted call under a namespace of the script actions (`automation.…`) that is not in
      `callable`, the dotted names the script may call (`MishkaAutomation.Script.Help.callable/2`)
      (`:action`).

  A plain call such as `log(text)` or a function of the script's own is not judged. `:error` when
  the code does not parse: the run says that itself.
  """
  @spec refused_calls(String.t(), [String.t()]) :: {:ok, [refused_call()]} | :error
  def refused_calls(code, callable) when is_binary(code) do
    case Lua.Parser.parse_structured(code) do
      {:ok, chunk} ->
        names = %{
          allowed: MapSet.new(callable),
          roots: MapSet.new(manifest().entrypoints, &hd(AshLua.Surface.path(&1))),
          sandboxed: sandboxed()
        }

        found =
          chunk
          |> Walker.reduce([], &called/2)
          |> Enum.reverse()
          |> Enum.flat_map(&refused(&1, names))
          |> Enum.uniq()

        {:ok, found}

      {:error, _errors} ->
        :error
    end
  end

  defp called(%Expr.Call{func: func}, acc), do: [dotted(func) | acc]

  defp called(%Expr.MethodCall{object: object, method: method}, acc),
    do: [object |> dotted() |> deeper(method) | acc]

  defp called(_node, acc), do: acc

  # A call's name, `{["os", "execute"], line}`, for a name or a chain of fields on one; nil for a
  # call on anything else. The line is the name's: the parser puts none on the call.
  defp dotted(%Expr.Var{name: name, meta: meta}), do: {[name], line(meta)}
  defp dotted(%Expr.Property{table: table, field: field}), do: table |> dotted() |> deeper(field)

  defp dotted(%Expr.Index{table: table, key: %Expr.String{value: key}}),
    do: table |> dotted() |> deeper(key)

  defp dotted(_other), do: nil

  defp deeper({path, line}, name), do: {path ++ [name], line}
  defp deeper(nil, _name), do: nil

  defp line(%{start: %{line: line}}), do: line
  defp line(_meta), do: nil

  defp refused(nil, _names), do: []

  defp refused({path, line}, names) do
    call = Enum.join(path, ".")

    case refused_kind(path, call, names) do
      nil -> []
      kind -> [%{call: call, line: line, kind: kind}]
    end
  end

  defp refused_kind(path, call, %{allowed: allowed, roots: roots, sandboxed: sandboxed}) do
    cond do
      path |> Enum.scan(&(&2 <> "." <> &1)) |> Enum.any?(&MapSet.member?(sandboxed, &1)) ->
        :sandbox

      match?([_root, _name | _rest], path) and MapSet.member?(roots, hd(path)) and
          not MapSet.member?(allowed, call) ->
        :action

      true ->
        nil
    end
  end

  @doc """
  What the `lua` sandbox refuses, by dotted name (`"os.execute"`, `"io"`, `"require"`): each
  global, and each field of a global table, that a VM built with the dep's default sandbox
  (`Lua.new/0`, the one every script runs in) holds otherwise than, or apart from, a VM with no
  sandbox (`Lua.new(sandboxed: [])`). Read from the dep once and kept in `:persistent_term`, so
  it follows the dep's own list as it changes.
  """
  @spec sandboxed() :: MapSet.t(String.t())
  def sandboxed do
    case :persistent_term.get(@sandboxed, nil) do
      nil ->
        sandboxed = read_sandboxed()
        :persistent_term.put(@sandboxed, sandboxed)
        sandboxed

      sandboxed ->
        sandboxed
    end
  end

  @doc """
  The global names a fresh VM of the dep holds (`Lua.new/0`: `math`, `string`, `table`,
  `tostring`, `type`, `pairs`, `os`…), the ones its sandbox refuses among them: what a script or
  an expression may read without being handed it. Read from the dep once and kept in
  `:persistent_term`, as `sandboxed/0` is.
  """
  @spec standard_names() :: MapSet.t(String.t())
  def standard_names do
    case :persistent_term.get(@standard, nil) do
      nil ->
        standard =
          for name <- globals(Lua.new()),
              not String.contains?(name, "."),
              into: MapSet.new(),
              do: name

        :persistent_term.put(@standard, standard)
        standard

      standard ->
        standard
    end
  end

  defp read_sandboxed do
    closed = Lua.new()
    open = Lua.new(sandboxed: [])
    opened = globals(open)

    for path <- globals(closed),
        not MapSet.member?(opened, path) or changed?(closed, open, path),
        into: MapSet.new(),
        do: path
  end

  defp globals(lua) do
    {[found], _lua} = Lua.eval!(lua, @globals)
    MapSet.new(found, &elem(&1, 0))
  end

  defp changed?(closed, open, path) do
    keys = String.split(path, ".")
    Lua.get!(closed, keys, decode: false) != Lua.get!(open, keys, decode: false)
  end

  @doc """
  What `input()` and `settings()` read inside a script: the data this module put in the VM's
  private storage before the script ran, `try?`, whether it is a Test run (`test_run/2`), the
  `site_id`, `actor`, `run_id` and `step_id` `run/2` was given (each nil when not given), so an
  `"automation:script_api"` function acts as the run, with what `run/2`'s `:given` added.
  """
  @spec given(Lua.t()) :: %{
          :input => map(),
          :settings => map(),
          :try? => boolean(),
          optional(atom()) => term()
        }
  def given(lua) do
    case Lua.get_private(lua, @private) do
      {:ok, %{} = given} -> given
      :error -> %{input: %{}, settings: %{}, try?: false}
    end
  end

  @doc """
  Runs `work` (a function of no argument) inside a script's process outside the script's limits,
  and answers what it answered, for an `"automation:script_api"` function `call` (its name, as
  the step's log shows it) whose own work is heavy or waits on something outside the script: a
  Knowledge search embeds the question at its provider and reads vectors of thousands of numbers.

    * **memory** (#251): the limit is set aside; once the work answers, the process is collected
      and its limit is put back before the answer goes into the VM, so the limit counts what the
      script holds, never the work done for it;
    * **time** (#252): the script's clock stops while the work runs, so a search that waits a
      second on its provider does not stop a script with a 1 s limit. The wait counts against
      the bound of every host call's waits together (`run/2`'s `:wait_ms`), is bounded by the
      work's own timeouts, and the step's log says how long `call` waited.

  No Lua runs meanwhile, so a busy loop is never set free: the clock runs again the moment the
  work answers. A call inside another's work tells the clock nothing more.

  The work runs in the script's own process, so a Test run's search reads and writes inside the
  Test run's transaction and keeps nothing, as the rest of it. Outside a script (no limit, no
  clock) it only runs `work`.

      deflua search(question), lua do
        fn -> my_search(question) end |> Script.uncounted("my_extension.search") |> answered(lua)
      end
  """
  @spec uncounted((-> answer), String.t()) :: answer when answer: term()
  def uncounted(work, call \\ "a host call") when is_function(work, 0) and is_binary(call) do
    limit = Process.flag(:max_heap_size, 0)
    clock = paused(call)

    # The limit and the clock go back even when the work raises, before the VM's protected call
    # turns the error into the script's: a script never runs on without them.
    try do
      work.()
    after
      resumed(clock, call)
      :erlang.garbage_collect()
      Process.flag(:max_heap_size, limit)
    end
  end

  @doc """
  Told by an `"automation:script_api"` function that what it hands the script holds words from outside the site
  (`MishkaAutomation.Guard.Words`): the script's answer then counts as such words, and its `t:done/0` says so.
  """
  @spec heard_outside() :: :ok
  def heard_outside do
    Process.put(@outside, true)
    :ok
  end

  @doc "Whether the script of this process was handed such words (`heard_outside/0`)."
  @spec from_outside?() :: boolean()
  def from_outside?, do: Process.get(@outside, false)

  # The clock is taken off the process while the work runs, so a call inside it tells nothing.
  defp paused(call) do
    case Process.delete(@clock) do
      {waiter, tag} = clock ->
        send(waiter, {@private, tag, :paused, call})
        clock

      nil ->
        nil
    end
  end

  defp resumed(nil, _call), do: :ok

  defp resumed({waiter, tag} = clock, call) do
    send(waiter, {@private, tag, :resumed, call})
    Process.put(@clock, clock)
  end

  @doc """
  The `Lua.API` modules a script of `site_id` loads: `MishkaAutomation.Script.Api`, then each one
  a plugin adds on `"automation:script_api"` whose package the site did not switch off. A module
  that is not a `Lua.API` is dropped.
  """
  @spec api_modules(String.t() | nil) :: [module()]
  def api_modules(site_id) do
    added =
      case MishkaInstaller.Event.Hook.call(@event, %{site_id: site_id, modules: []}) do
        %{modules: modules} when is_list(modules) -> modules
        _nothing -> []
      end

    off = Installed.off(site_id)

    kept =
      added
      |> Enum.uniq()
      |> Enum.filter(&(lua_api?(&1) and not switched_off?(&1, off)))

    [MishkaAutomation.Script.Api | kept]
  end

  defp lua_api?(module) when is_atom(module) do
    Code.ensure_loaded?(module) and
      Lua.API in (module.module_info(:attributes)
                  |> Keyword.get_values(:behaviour)
                  |> List.flatten())
  end

  defp lua_api?(_module), do: false

  defp switched_off?(module, off),
    do: MapSet.member?(off, to_string(Application.get_application(module)))

  @doc """
  The script actions a rule under "Never allowed, at any level" of `site_id` keeps from every
  workflow (`MishkaAutomation.BlockRule`), by dotted name, each with its rule: a script that calls
  one is not run, its step says the rule and its why, and the help does not list it. No query once
  the rules are kept (`MishkaAutomation.Hub.Rules.Kept.never/1`).
  """
  @spec never(String.t() | nil) :: %{String.t() => MishkaAutomation.Hub.Rule.t()}
  def never(nil), do: %{}

  def never(site_id) do
    for entrypoint <- manifest().entrypoints,
        name = AshLua.Surface.path_string(entrypoint),
        rule = Rules.never_allowed(%Rules{site_id: site_id}, %{name: name}),
        into: %{},
        do: {name, rule}
  end

  @doc """
  The surface of the Automation actions a script may call: the domain's `lua` namespaces
  labelled `:script`, built once and kept in `:persistent_term`.
  """
  @spec manifest() :: Ash.Info.Manifest.t()
  def manifest do
    case :persistent_term.get(@manifest, nil) do
      nil ->
        manifest = build_manifest()
        :persistent_term.put(@manifest, manifest)
        manifest

      manifest ->
        manifest
    end
  end

  defp build_manifest do
    entrypoints =
      for namespace <- AshLua.Domain.Info.namespaces(MishkaAutomation),
          action <- namespace.actions,
          :script in (List.wrap(namespace.labels) ++ action.labels),
          do: {action.resource, action.action}

    {:ok, manifest} =
      Ash.Info.Manifest.generate(otp_app: :mishka_automation, action_entrypoints: entrypoints)

    AshLua.Eval.manifest!(manifest)
  end
end
