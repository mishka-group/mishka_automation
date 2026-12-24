# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Step.Session do
  @moduledoc """
  The step type `agent.session`, "Coding agent" (#40): gives a piece of work to a coding agent on
  a paired machine, waits for it and hands on what the agent handed in, for any step after it.

  The step makes one coding task (`MishkaAutomation.CodingTask`, kind `:step`,
  `MishkaAutomation.Coding.Step.Job`) and waits outside the run (`MishkaAutomation.Engine.Outside`).
  Any machine of the workflow's project may take the task, with the tools every other task has.
  What it gets:

    * `task`: what is wanted, its `{{path}}` placeholders filled from the run;
    * `input`: named values. A value that is only a `{{path}}` stays what it is, a list or a map
      too. Keys and passwords in them are hidden;
    * `fields`: the values its answer must have (`MishkaAutomation.Schema`). An answer that does not
      fit goes back to the agent, `rounds` times at most.

  | Outcome | When |
  |---|---|
  | `ok` | the agent handed its work in |
  | `late` | nobody took the task within `hours`, or its agent did not end it in three days |
  | `failed` | what it handed in did not fit after the last round |
  | `stopped` | a person stopped the task |

  The hours count until an agent takes the task; while one works on it, the step goes on waiting.
  A round of a loop is the same task again, with what sent it back as a message to the agent.

  A run somebody outside the site started may hold a stranger's words, so its task goes only to a
  machine with a strict box (`MishkaAutomation.Coding.Box`), unless the author says with `trusted`
  that any machine may have it.

  A try in the sandbox takes a sample, unless "Run it for real" is picked.
  """

  use MishkaAutomation.StepType,
    key: "agent.session",
    label: "Coding agent",
    summary:
      "Gives a task to Claude Code, Codex or OpenCode on a paired machine and waits for its answer.",
    kind: :agent,
    effect: :none,
    repeat: :keyed,
    waits: true,
    sandbox_runs: true,
    family: "ai",
    outcomes: ["ok", "late", "failed", "stopped"],
    failures: ["late", "failed", "stopped"],
    settings: MishkaAutomation.Coding.Step.Session.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Coding.Step.{Job, SessionSetup}
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.StepType.{Helpers, Made}
  alias MishkaAutomationWeb.Routes

  defmodule Settings do
    @moduledoc "What a Coding agent step gives its agent, and what it waits for."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :task, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=50000)",
        doc: "What is wanted, its `{{path}}` placeholders filled from the run."

      sub_field :input, list(struct()),
        structs: true,
        default: [],
        authorized_fields: true,
        derives: "validate(list, max_len=50)" do
        field :name, String.t(),
          enforce: true,
          derives: "sanitize(trim) validate(string, max_len=60, regex=^[a-z][a-z0-9_]*$)"

        field :value, String.t(),
          default: "",
          derives: "validate(string, max_len=20000)",
          doc: "A text, or a `{{path}}` of the run."
      end

      sub_field :fields, list(struct()),
        structs: true,
        default: [],
        authorized_fields: true,
        derives: "validate(list, max_len=50)" do
        field :name, String.t(),
          enforce: true,
          derives: "sanitize(trim) validate(string, max_len=60, regex=^[a-z][a-z0-9_]*$)"

        field :kind, String.t(),
          default: "text",
          derives:
            "sanitize(trim, downcase) validate(enum=String[text::number::whole_number::yes_no::date])"

        field :needed, boolean(), default: true, derives: "validate(boolean)"

        field :help, String.t(),
          default: "",
          derives: "sanitize(trim) validate(string, max_len=300)"
      end

      field :agent, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=80])",
        doc: "The coding agent it is for (`MishkaAutomation.Coding.Agent`); any without it."

      field :rounds, integer(),
        derives: "validate(optional=[integer, min_len=0, max_len=5])",
        doc: "How often an answer that does not fit goes back; the site's own number without it."

      field :hours, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=72])",
        doc: "How long it waits for a machine; the site's own number without it."

      field :trusted, boolean(),
        default: false,
        derives: "validate(boolean)",
        doc:
          "Whether a machine with no strict box may have the task of a run somebody outside started."
    end
  end

  defmodule Output do
    @moduledoc "What a Coding agent step hands on."
    use GuardedStruct

    guardedstruct do
      field :answer, String.t(), derives: "validate(string)", doc: "The agent's final words."

      field :output, map(),
        derives: "validate(map)",
        doc: "The values the step asked for, each by its name."

      field :files, list(),
        derives: "validate(list)",
        doc: "The files it handed in, each with name and text."

      field :rounds, integer(),
        derives: "validate(integer)",
        doc: "How often its answer went back."

      field :agent, String.t(),
        derives: "validate(optional=[string])",
        doc: "The agent that did it."

      field :machine, String.t(),
        derives: "validate(optional=[string])",
        doc: "The machine it ran on."

      field :task_id, String.t(), derives: "validate(string)", doc: "The coding task."

      field :why, String.t(),
        derives: "validate(optional=[string])",
        doc: "Why it did not end well."

      field :made, list(), derives: "validate(list)", doc: "The line a finished run lists."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "Its answer, its values and its files."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The values its author asked for, under `output`."
  def outputs_of(settings),
    do:
      settings["fields"]
      |> Helpers.field_values()
      |> Enum.map(&%{&1 | name: "output." <> &1.name})

  @impl MishkaAutomation.StepType
  @doc "Its Setup in the Builder."
  def setup_form, do: SessionSetup

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      task: gettext("Task"),
      input: gettext("Values it works with"),
      fields: gettext("The fields of its answer"),
      agent: gettext("Agent"),
      rounds: gettext("Fix rounds"),
      hours: gettext("Waits for a machine"),
      trusted: gettext("Any machine may have it")
    }

  @impl MishkaAutomation.StepType
  @doc "What a row of its lists must hold."
  def row_words do
    names =
      gettext(
        "Each needs a name of small letters, digits and _ that starts with a letter, at most 60 long."
      )

    %{input: names, fields: names}
  end

  @impl MishkaAutomation.StepType
  @doc "Each name once, in the values it works with and in its answer."
  def check_settings(settings) do
    [settings.input, settings.fields]
    |> Enum.map(fn rows -> Enum.map(rows || [], & &1.name) end)
    |> Enum.all?(&(&1 == Enum.uniq(&1)))
    |> case do
      true -> :ok
      false -> {:error, gettext("Two rows have one name.")}
    end
  end

  @impl MishkaAutomation.StepType
  @doc "A sample of the answer: each field with a value of its kind."
  def sample(settings, _context) do
    %{
      "answer" => gettext("A sample answer."),
      "output" => Map.new((settings && settings.fields) || [], &{&1.name, example(&1.kind)}),
      "files" => [],
      "rounds" => 0
    }
  end

  defp example(kind) when kind in ["number", "whole_number"], do: 1
  defp example("yes_no"), do: true
  defp example("date"), do: Date.to_iso8601(Date.utc_today())
  defp example(_text), do: gettext("Sample")

  @impl MishkaAutomation.StepType
  @doc "What its author reads before a try for real."
  def sandbox_warnings(_settings, %{sandbox: "run"}),
    do: [gettext("Run it for real waits for an agent on a paired machine.")]

  def sandbox_warnings(_settings, _context), do: []

  @impl MishkaAutomation.StepType
  @doc "Why its agent's work came to nothing."
  def ended_text(outcome, %{"why" => why}) when outcome != "ok", do: why
  def ended_text(_outcome, _output), do: nil

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    with {:ok, task} <- settings |> work(data) |> Job.open(context, trusted: settings.trusted) do
      case Job.stand(task, settings.hours) do
        {:over, task, outcome} -> {:ok, %{outcome: outcome, output: handed_on(task)}}
        {:waits, wait} -> {:ok, %{wait: %{outside: wait}}}
      end
    end
  end

  # Its line under "What it produced" opens the task.
  defp handed_on(task) do
    line =
      Made.line(
        plain("default", gettext_noop("The coding task: {$title}"), title: task.title),
        task.machine && to_string(task.machine.name),
        Routes.coding_job_path(task.id)
      )

    task |> Job.given() |> Map.put("made", [line])
  end

  defp work(settings, data) do
    body = settings.task |> Helpers.written(data) |> Lines.received_text()

    %{
      title: Job.title(body),
      body: String.slice(body, 0, 50_000),
      input: input(settings.input, data),
      output_shape: Job.shape(settings.fields),
      agent: settings.agent,
      rounds: settings.rounds
    }
  end

  defp input(rows, data),
    do: rows |> Map.new(&{&1.name, &1.value}) |> Helpers.filled(data) |> Lines.received()

  @impl MishkaAutomation.StepType
  @doc "Its run goes on without it, so its task is stopped and its agent hears that at its next call."
  def outside_closed(task_id, site_id), do: Job.drop(task_id, site_id)

  @impl MishkaAutomation.StepType
  @doc "Which machine has its task, and the task's page."
  defdelegate outside_told(task_ids, site_id), to: Job, as: :told
end
