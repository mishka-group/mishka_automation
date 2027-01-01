# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Script do
  @moduledoc """
  "Run a Lua script" (#94): runs the step's Lua code in a sandbox (`MishkaAutomation.Script`) with
  a time and a memory limit, as the run's actor on the run's site (the `:actor` and `:site_id`
  the engine hands every step, `MishkaAutomation.Engine.Step`), and hands on what the script
  returns as `result`, with the lines it logged as `log`.

      local data = input()
      log("status " .. data.steps.fetch.output.status)
      return { ok = data.steps.fetch.output.status == 200 }

  The script reads the run's data with `input()` (a copy: it changes nothing of the run; with
  `input`, `steps`, `trigger` and `round`, how many times the step has run, 1 the first time) and the
  step's settings with `settings()`, and may call the Automation actions labelled for scripts,
  which only read (`MishkaAutomation`'s `lua` surface), so its effect is `:none` and a sandbox run
  runs it for real: the Builder's try is its test run. A function a plugin adds that writes, such
  as Knowledge's `knowledge.save`, reads `sandbox` from `MishkaAutomation.Script.given/1` and only
  writes down what it would do in a sandbox run. An error, a script that runs past its time
  limit or uses more than its memory limit fails the step with one short sentence, and the step's
  failure path runs as it does for any step. Only an error the script raised is tried again by the
  step's retry rule: a script stopped by its limit, one that does not compile and one on a site
  with Lua off fail the same way every time, so the step says so (`retryable: false`, see
  `MishkaAutomation.StepType`) and takes its failure path at once.

  `time_limit_ms` and `memory_mb` may only lower the site's limits
  (`MishkaAutomation.Settings.Defaults.script_limits/1`, 1 s and 16 MB unless the site set them);
  empty, the step runs with the site's. The time limit is the script's own work: a call that waits
  outside it, such as `knowledge.search` on its provider, does not count, and the step's log says
  how long it waited (`MishkaAutomation.Script.uncounted/2`). A site that turned Lua off (`automation.scripts.enabled`)
  fails every script step with a sentence that says so.

  Writing or changing a script needs `admin:dashboard:automation:script`
  (`MishkaAutomation.Resources.Validations.ScriptWriter`), on top of editing the workflow.

  ## Telemetry

  `MishkaAutomation.Script`'s span and `:failed` event, with the run's `:run_id` and the step's
  `:step_id`.
  """

  use MishkaAutomation.StepType,
    key: "script.lua",
    label: "Run a Lua script",
    summary: "Runs a small Lua script in a sandbox with a time and a memory limit.",
    kind: :tool,
    effect: :none,
    repeat: :harmless,
    memory: true,
    outcomes: ["ok"],
    settings: MishkaAutomation.StepType.Script.Settings

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.{Script, ScriptLanguages}

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "code, function, program, custom code, JavaScript, Python"

  defmodule Settings do
    @moduledoc """
    The settings of a script step: its Lua code, and the time (ms) and memory (MB) it may use, at
    most 10 s and 64 MB, and never more than its site allows when it runs.
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :code, String.t(),
        enforce: true,
        derives: "validate(string, not_empty, max_len=20000)",
        doc:
          ~s[The Lua code; what it returns is the step's result. input is a function: input().input.amount is what the run started with, input().steps.read.output.count what a step before it handed on.]

      field :time_limit_ms, integer(),
        derives: "validate(optional=[integer, min_len=100, max_len=10000])",
        doc: "How long it may run, in milliseconds; the site's limit when empty."

      field :memory_mb, integer(),
        derives: "validate(optional=[integer, min_len=2, max_len=64])",
        doc: "How much memory it may use, in MB; the site's limit when empty."
    end
  end

  defmodule Output do
    @moduledoc "What a script step hands on: what the script returned, and what it logged."
    use GuardedStruct

    guardedstruct do
      field :result, any(), doc: "What the script returned, as plain data."

      field :log, list(String.t()),
        derives: "validate(list)",
        doc: "The lines the script logged with `log` or `print`, at most 100."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "What the script returned, and what it logged."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The Setup form with a code editor (`MishkaAutomation.Builder.ScriptSetup`)."
  def setup_form, do: MishkaAutomation.Builder.ScriptSetup

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      code: gettext("Code"),
      time_limit_ms: gettext("Time limit (ms)"),
      memory_mb: gettext("Memory limit (MB)")
    }

  @impl MishkaAutomation.StepType
  @doc "A new script step starts with a script that hands on the run's input."
  def seed,
    do: %{
      "code" => """
      local data = input()
      return { received = data.input }
      """
    }

  @impl MishkaAutomation.StepType
  @doc "A sandbox try of a script on a site that turned Lua off would only fail: it says so."
  def sandbox_warnings(_settings, %{site_id: site_id}) when is_binary(site_id) do
    case Script.enabled?(site_id) do
      true -> []
      false -> [gettext("Lua scripts are turned off on this site, so this step fails.")]
    end
  end

  def sandbox_warnings(_settings, _context), do: []

  @impl MishkaAutomation.StepType
  @doc """
  Its code compiled once for memory runs (`MishkaAutomation.Script.prepare/1`). A memory run runs
  it in its own task, within the site's script limits and the run's time left.
  """
  def prepared(%{code: code}), do: Script.prepare(code)

  @impl Jido.Action
  def run(
        %{settings: settings, input: input, prepared: {:lua, _chunk} = ready},
        %{memory: true} = context
      ) do
    opts = [
      input: input,
      settings: given(settings),
      ms:
        Enum.min([settings.time_limit_ms || context.script_ms, context.script_ms, left(context)]),
      mb: min(settings.memory_mb || context.script_mb, context.script_mb)
    ]

    ready |> Script.run_prepared(opts) |> answered()
  end

  def run(%{settings: settings, input: input}, %{run_id: run_id, site_id: site_id} = context)
      when is_binary(run_id) and is_binary(site_id) do
    opts = [
      site_id: site_id,
      actor: context.actor,
      input: input,
      settings: given(settings),
      time_ms: settings.time_limit_ms,
      memory_mb: settings.memory_mb,
      run_id: run_id,
      step_id: context[:step_id],
      given:
        context
        |> Map.take([
          :step_run_id,
          :scope,
          :visit,
          :attempt,
          :started_by_kind,
          :group_budgets
        ])
        |> Map.put(:sandbox, context[:sandbox] == true)
    ]

    case ScriptLanguages.fetch(ScriptLanguages.default()) do
      {:ok, lua} -> settings.code |> lua.run(opts) |> answered()
      :error -> {:error, %{message: gettext("Lua is not installed."), retryable: false}}
    end
  end

  def run(_params, _context), do: {:error, gettext("A script runs only in a run.")}

  defp left(%{deadline: deadline}) when is_integer(deadline),
    do: max(deadline - System.monotonic_time(:millisecond), 1)

  defp left(context), do: context.script_ms

  defp answered({:ok, done}),
    do:
      {:ok,
       Map.merge(Map.take(done, [:from_outside]), %{
         outcome: "ok",
         output: %{"result" => done.result, "log" => Enum.map(done.log, &Lines.received_text/1)}
       })}

  defp answered({:error, failure}),
    do: {:error, %{message: failure.message, retryable: Script.retry?(failure)}}

  defp given(settings),
    do: %{"time_limit_ms" => settings.time_limit_ms, "memory_mb" => settings.memory_mb}
end
