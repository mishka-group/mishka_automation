# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Log do
  @moduledoc """
  Writes one line in the run: in its step's log and in the run's journal, at a level (`debug`,
  `info`, `warn` or `error`), then goes on as `ok`. The Control room's log filters it by that
  level like any line of the engine (`MishkaAutomation.Run.Log`).

  Its `message` may hold `{{path}}` placeholders, filled from the run as a signal's data is
  (`MishkaAutomation.StepType.Helpers.written/2`): `"Order {{input.id}} has no address"`. A
  secret in it is written as `[hidden]` (`MishkaAutomation.Engine.Lines.received_text/1`), as the
  run's page draws the line, a finished run's banner too.

  The step writes nothing itself: it answers its line under `log:`, and the engine writes it on
  the step's run (`MishkaAutomation.Engine.Lines.step_log/4`), so a step run again after a crash
  keeps one line. Its output is the line it wrote and the run's `input`, handed on as it came, so
  a step after it reads `steps.<id>.output.input` as it reads `input`.

  It changes nothing outside the run (`effect: :none`), so a sandbox run writes its line too. A
  step of a for-each's chunk lane writes no line of its own: the chunk's one line counts its items
  (`MishkaAutomation.Engine.Chunks`).
  """

  use MishkaAutomation.StepType,
    key: "flow.log",
    label: "Write to the log",
    summary: "Writes a line at a level in the run's journal, then goes on.",
    kind: :auto,
    effect: :none,
    repeat: :harmless,
    memory: true,
    outcomes: ["ok"],
    settings: MishkaAutomation.StepType.Log.Settings

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.StepType.Helpers

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "print, debug, trace, message"

  defmodule Settings do
    @moduledoc """
    The line a log step writes: its level (`info` when not set) and its text, where `{{path}}`
    takes a value of the run.
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :level, String.t(),
        default: "info",
        derives: "sanitize(trim, downcase) validate(enum=String[debug::info::warn::error])"

      field :message, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=1900)"
    end
  end

  defmodule Output do
    @moduledoc "What a log step hands on: the line it wrote and the run's input."
    use GuardedStruct

    guardedstruct do
      field :level, String.t(),
        derives: "validate(enum=String[debug::info::warn::error])",
        doc: "debug, info, warn or error."

      field :message, String.t(),
        derives: "validate(string)",
        doc: "The line as it was written, its placeholders filled."

      field :input, map(),
        derives: "validate(optional=[map])",
        doc: "The run's input, handed on as it came."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The line it wrote and the run's input."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels, do: %{level: gettext("Level"), message: gettext("Text it writes")}

  @impl Jido.Action
  def run(%{settings: settings, input: data}, _context) do
    message =
      case Helpers.written(settings.message, data) do
        "" -> gettext("(an empty line)")
        text -> Lines.received_text(text)
      end

    {:ok,
     %{
       outcome: "ok",
       output: %{"level" => settings.level, "message" => message, "input" => data["input"]},
       log: [%{level: settings.level, message: message}]
     }}
  end
end
