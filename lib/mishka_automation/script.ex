# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Script do
  @moduledoc """
  Runs one Lua script in a sandbox (#94): the `lua` VM with its own sandbox kept on (no `io`,
  `file`, `os.execute`, `load` or `require`), in a process of its own, as the run's actor on the
  run's site. A script step (`MishkaAutomation.StepType.Script`) and the Builder's try run it here.

  ## What a script may call

    * the actions of the Automation domain labelled `:script` (`AshLua.Domain`, see
      `MishkaAutomation`), through `ash_lua`, with the actor and the site it is given, so every
      policy holds;
    * Automation's own `Lua.API`, `MishkaAutomation.Script.Api`: `input()`, `settings()` and
      `log(text)`;
    * every `Lua.API` module another extension adds on `"automation:script_api"`, handed
      `%{site_id: site_id, modules: []}` and answering the modules to add. A site that switched
      that extension's package off on the Settings page (`MishkaAutomation.Settings.Installed.off/1`)
      runs its scripts without them.

  What each of these is, for a person writing a script, is `MishkaAutomation.Script.Help`.

  Nothing else: no HTTP (a script that needs it sits after an HTTP step), no other workflow.

  ## The limits

  Three bounds, the first one reached stops the script, and the step fails with one short
  sentence; the whole error goes to the log. A script stopped by a bound would fail the same way
  again, as would one that does not compile (`:compile`, told apart from an error it raised by
  parsing it once it failed) or one on a site with Lua off: `retry?/1` says not to try them again.

  The bounds:

    * **time**: the process is killed once it ran longer than its time limit, and the VM counts
      the instructions it runs (`max_instructions`, 20,000 a millisecond of the limit), so a busy
      loop stops on its own;
    * **memory**: the process has a `max_heap_size` of its memory limit, and no one string may
      grow past a quarter of it (`max_string_bytes`);
    * **depth**: no more than 200 nested calls.

  The limits of a site are `scripts.max_ms` and `scripts.max_mb`
  (`MishkaAutomation.Settings.Defaults.script_limits/1`, 1 s and 16 MB, at most 10 s and 64 MB);
  a step may ask for less. A site turns Lua off under `automation.scripts.enabled` (`false`);
  every script there fails at once.

  The process is a task of `MishkaAutomation.Script.Tasks`, watched with a monitor, so a script
  killed for its time or its memory is a message, never an exception, and nothing is rescued.

  ## Telemetry

    * `[:mishka_cms, :automation_script, :start | :stop]`, a span around each script, with
      `:site_id`, `:run_id`, `:step_id`, `:time_ms` and `:memory_mb`; `:stop` adds `:outcome`
      (`:ok` or `:failed`) and `:limit` (`:time`, `:instructions`, `:memory` or nil).
    * `[:mishka_cms, :automation_script, :failed]` when a script failed, with the measurement
      `:duration` and the span's metadata plus `:reason` (`:off`, `:time`, `:memory`, `:compile`,
      `:script` or `:crashed`) and `:limit`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaAutomation.Settings.{Defaults, Installed}
  alias MishkaCmsCore.Settings

  @on "automation.scripts.enabled"
  @event MishkaAutomation.Events.script_api()
  @span [:mishka_cms, :automation_script]
  @failed [:mishka_cms, :automation_script, :failed]
  @manifest {__MODULE__, :manifest}
  @tasks MishkaAutomation.Script.Tasks
  @private __MODULE__
  @instructions_per_ms 20_000
  @call_depth 200
  @lines 100
  @line_bytes 1000
  @message_bytes 300

  @typedoc "Why a script failed."
  @type reason :: :off | :time | :memory | :compile | :script | :crashed

  @typedoc "A failed script: why, the limit it hit, and the sentence the step fails with."
  @type failure :: %{
          reason: reason(),
          limit: :time | :instructions | :memory | nil,
          message: String.t()
        }

  @typedoc "What a script answered: its result as plain data, and the lines it logged."
  @type done :: %{result: term(), log: [String.t()]}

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
  Runs `code` and answers `{:ok, %{result:, log:}}` or `{:error, failure}`.

  `opts`:

    * `:site_id`: the site it runs on, its tenant;
    * `:actor`: who it runs as (the run's actor), or nil;
    * `:input`: what `input()` hands the script, `:settings` what `settings()` hands it;
    * `:time_ms`, `:memory_mb`: what the step asks for (`limits/3`);
    * `:run_id`, `:step_id`: for the telemetry and the log;
    * `:instructions`: the VM's instruction budget, `:infinity` to leave only the clock (a test
      of the time limit); 20,000 a millisecond of the limit when not given.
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
      answer = site_id |> enabled?() |> answer(code, opts, limits)
      told(answer, meta, System.monotonic_time() - started)
      {answer, Map.merge(meta, %{outcome: outcome(answer), limit: limit(answer)})}
    end)
  end

  defp answer(false, _code, _opts, _limits),
    do:
      {:error,
       %{
         reason: :off,
         limit: nil,
         message: gettext("Lua scripts are turned off on this site.")
       }}

  defp answer(true, code, opts, limits) do
    apis = api_modules(opts[:site_id])
    task = Task.Supervisor.async_nolink(@tasks, fn -> evaluate(code, opts, limits, apis) end)

    answered = Task.yield(task, limits.ms) || Task.shutdown(task, :brutal_kill)
    answered |> ended(limits) |> compiled(code)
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
      |> Lua.put_private(@private, %{
        input: opts[:input] || %{},
        settings: opts[:settings] || %{}
      })

    lua = Enum.reduce(apis, lua, &Lua.load_api(&2, &1))

    AshLua.Eval.run(code,
      manifest: manifest(),
      actor: opts[:actor],
      tenant: opts[:site_id],
      lua: lua,
      source: "script.lua"
    )
  end

  defp compiled({:error, %{reason: :script} = failure} = failed, code) do
    case Lua.parse_chunk(code) do
      {:ok, _chunk} ->
        failed

      {:error, error} ->
        line = error |> Exception.message() |> first_line()

        {:error,
         %{
           failure
           | reason: :compile,
             message: gettext("The script does not compile: %{message}", message: line)
         }}
    end
  end

  defp compiled(answer, _code), do: answer

  defp words(mb), do: div(mb * 1_048_576, :erlang.system_info(:wordsize))

  defp instructions(:infinity, _ms), do: :infinity
  defp instructions(count, _ms) when is_integer(count) and count > 0, do: count
  defp instructions(_none, ms), do: ms * @instructions_per_ms

  defp ended({:ok, {:ok, %{error: nil} = done}}, _limits),
    do: {:ok, %{result: done.result, log: lines(done.print_output)}}

  defp ended({:ok, {:ok, %{error: error}}}, limits), do: {:error, script_failure(error, limits)}

  defp ended({:ok, {:error, reason}}, _limits), do: {:error, crashed(reason)}
  defp ended(nil, limits), do: {:error, time(:time, limits)}

  defp ended({:exit, :killed}, limits),
    do:
      {:error,
       %{
         reason: :memory,
         limit: :memory,
         message:
           gettext("The script used more than its %{mb} MB of memory and was stopped.",
             mb: limits.mb
           )
       }}

  defp ended({:exit, reason}, _limits), do: {:error, crashed(reason)}

  defp time(limit, limits),
    do: %{
      reason: :time,
      limit: limit,
      message:
        gettext("The script ran past its limit of %{time} and was stopped.",
          time: duration(limits.ms)
        )
    }

  defp crashed(reason) do
    Logger.warning("a Lua script stopped unexpectedly: #{inspect(reason)}")

    %{
      reason: :crashed,
      limit: nil,
      message: gettext("The script stopped unexpectedly.")
    }
  end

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
            gettext("The script built a text too large for its %{mb} MB of memory.",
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
    Logger.warning("a Lua script failed: #{inspect(error)}")

    %{
      reason: :script,
      limit: nil,
      message: script_sentence(first_line(message))
    }
  end

  defp script_sentence(nil), do: gettext("The script answered an error.")

  defp script_sentence(line),
    do: gettext("The script failed: %{message}", message: line)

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

  defp duration(ms) when rem(ms, 1000) == 0, do: gettext("%{n} s", n: div(ms, 1000))
  defp duration(ms), do: gettext("%{n} ms", n: ms)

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
  What `input()` and `settings()` read inside a script: the data this module put in the VM's
  private storage before the script ran.
  """
  @spec given(Lua.t()) :: %{input: map(), settings: map()}
  def given(lua) do
    case Lua.get_private(lua, @private) do
      {:ok, %{} = given} -> given
      :error -> %{input: %{}, settings: %{}}
    end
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
