# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Step.Session do
  @moduledoc """
  The step type `agent.session`, "Coding agent" (#40): gives a piece of work to a coding agent on
  a paired machine, waits for it and hands on what the agent handed in, for any step after it.

  The step makes one coding task (`MishkaAutomation.CodingTask`, kind `:step`,
  `MishkaAutomation.Coding.Step.Job`) and waits outside the run (`MishkaAutomation.Engine.Outside`).
  Any machine of the workflow's project may take the task, or only the one `machine` names, with the
  tools every other task has.
  What it gets:

    * `task`: what is wanted, its `{{path}}` placeholders filled from the run;
    * `input`: named values. A value that is only a `{{path}}` stays what it is, a list or a map
      too. Keys and passwords in them are hidden;
    * `skills`: skills of the site's Library, by name, whose rules the agent follows
      (`MishkaAutomation.Coding.Tasks.Skills`): the versions that are live when the run starts;
    * `lessons`: whether it is told the approved lessons of this step, its workflow, its repository, its project and
      the site (`MishkaAutomation.Coding.Tasks.Lessons`): on as shipped. They are read when the task is made and when
      a later round asks anew;
    * `fields`: the values its answer must have (`MishkaAutomation.Schema`). An answer that does not
      fit goes back to the agent, `rounds` times at most;
    * `repository`: the code it works on, with the `connection` that reaches it. The site names a branch
      for the task, the agent hands its commits in, and the site's server runner checks them
      (`MishkaAutomation.Coding.Checks`): the work is done when every check of `checks` passed, or every
      one that needs no picking when none is named. Nothing is pushed. The step hands on the branch, the tree the
      checks ran on, the change as text and the evidence.

  | Outcome | When |
  |---|---|
  | `ok` | the agent handed its work in, and with a repository every check passed |
  | `late` | nobody took the task within `hours`, its agent did not end it in three days, or the machine it names takes no work of it any more |
  | `failed` | what it handed in did not fit, or a check failed, after the last round; or the checks could not say |
  | `stopped` | a person stopped the task |

  The hours count until an agent takes the task; while one works on it, the step goes on waiting.
  A round of a loop is the same task again on the same branch, with what sent it back as a message to the
  agent. Two steps side by side are two tasks, each on a branch of its own.

  A run somebody outside the site started may hold a stranger's words, so its task goes only to a
  machine with a strict sandbox (`MishkaAutomation.Coding.Box`), unless the author says with `trusted`
  that any machine may have it. So does the task whose `outside` a step before it answered with yes, such
  as an issue a stranger wrote (`MishkaAutomation.Coding.Hosts.GitHub.Issue`).

  `choices` lets the start of the run pick the agent, the machine, the rounds and the budget
  (`MishkaAutomation.Coding.Step.Choices`).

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

  alias MishkaAutomation.Coding.Checks
  alias MishkaAutomation.Coding.Checks.{Folder, Found}
  alias MishkaAutomation.Coding.Machines.Named
  alias MishkaAutomation.Coding.Step.{Choices, Job, SessionCard, SessionSetup}
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Learning.LessonReach
  alias MishkaAutomation.StepType.{Helpers, Made}
  alias MishkaAutomation.Tools.Handed
  alias MishkaAutomationWeb.Routes

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "Claude Code, Codex, OpenCode, programmer, repository, fix code"

  defmodule Settings do
    @moduledoc "What a Coding agent step gives its agent, and what it waits for."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :task, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=50000)",
        doc: "What is wanted, its `{{path}}` placeholders filled from the run."

      field :title, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=500])",
        doc: "What the task is called on the pages; the first line of `task` without it."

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

      field :skills, list(String.t()),
        default: [],
        derives: "sanitize(uniq) validate(list, max_len=20, each=[string, max_len=120])",
        doc: "The skills of the Library its agent follows, by name."

      field :lessons, boolean(),
        default: true,
        derives: "validate(boolean)",
        doc: "Whether its agent is told the approved lessons in its reach."

      field :connection, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=40])",
        doc: "The connection that reaches the repository."

      field :repository, String.t(),
        derives:
          "sanitize(trim) validate(optional=[string, max_len=200, regex=^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*$])",
        doc:
          "The repository it works on, such as `owner/name`; none for a task that changes no code."

      field :from, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=300])",
        doc:
          "The branch its work starts from, such as that of a pull request; the repository's first one without it."

      field :checks, list(String.t()),
        default: [],
        derives: "validate(list, max_len=20, each=[string, max_len=80])",
        doc:
          "The checks its commits must pass, by key; every one that needs no picking when none is named."

      field :js_folder, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=200])",
        validator: {Folder, :folder},
        doc:
          "Where the JavaScript project is, such as `assets`; the top of the repository without it."

      field :js_most_kb, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=100000])",
        doc: "The most the JavaScript of its build may weigh, compressed; 300 without it."

      field :agent, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=80])",
        doc: "The coding agent it is for (`MishkaAutomation.Coding.Agent`); any without it."

      field :machine, String.t(),
        derives: "sanitize(trim) validate(optional=[uuid])",
        doc:
          "The one machine that does it, by its id (`MishkaAutomation.Coding.Machines.Named`); any without it."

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
          "Whether a machine with no strict sandbox may have the task of a run somebody outside started."

      field :outside, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=300])",
        doc:
          "Whether its words come from outside the site: a yes or no of a step before, such as `{{steps.issue.output.outside}}`."

      field :choices, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=300])",
        doc:
          "Where the run holds what its start chose (agent, machine_id, rounds, budget), such as `{{input.how}}`."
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

      field :branch, String.t(),
        derives: "validate(optional=[string])",
        doc: "The branch the site named for its commits; none without a repository."

      field :tree, String.t(),
        derives: "validate(optional=[string])",
        doc: "The hash of the tree every check passed on."

      field :diff, String.t(),
        derives: "validate(optional=[string])",
        doc: "What its commits change, as text."

      field :changes, list(),
        derives: "validate(list)",
        doc: "The files its commits change, each with path, added and removed."

      field :evidence, map(),
        derives: "validate(map)",
        doc:
          "What the server saw: `first`, whether the tests failed on its first commit and pass now, `checks`, each with key, name, state, seconds, why and the places it `found`, and `text`, the same as a text."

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
  @doc "Its work is checked on the server runner once it has a repository."
  def place?(settings), do: settings["repository"] not in [nil, ""]

  @impl MishkaAutomation.StepType
  @doc "What the server runner said of its commits, a check at a time."
  def place_checks(settings, output),
    do:
      for(
        %{"key" => key} = one <- checks_of(output),
        do: {%{"check" => key, "pack" => Checks.pack(key)}, Found.answer(one, settings)}
      )

  @impl MishkaAutomation.StepType
  @doc "The files its commits change and those a check named: a problem in one is the same in every run."
  def records_of(settings, output) do
    changed = for %{"path" => path} <- List.wrap(output["changes"]), do: path
    named = for one <- checks_of(output), %{"file" => file} <- List.wrap(one["found"]), do: file

    for path <- Enum.uniq(changed ++ named),
        do: %{id: Found.record(settings["repository"], path), label: path, made_at: nil}
  end

  # A sample names no key.
  defp checks_of(%{"evidence" => %{"checks" => checks}}),
    do: for(%{"key" => _key} = one <- checks, do: one)

  defp checks_of(_none), do: []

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
      title: gettext("Name of the task"),
      input: gettext("Values it works with"),
      fields: gettext("The fields of its answer"),
      skills: gettext("Skills"),
      lessons: gettext("Read approved lessons"),
      connection: gettext("Connection"),
      repository: gettext("Repository"),
      from: gettext("Starts from the branch"),
      checks: gettext("Checks it must pass"),
      js_folder: gettext("Folder of the JavaScript project"),
      js_most_kb: gettext("Most its JavaScript may weigh, in KB"),
      agent: gettext("Agent"),
      machine: gettext("Where it runs"),
      rounds: gettext("Fix rounds"),
      hours: gettext("Waits for a machine"),
      trusted: gettext("Any machine may take it"),
      outside: gettext("Its words come from outside"),
      choices: gettext("What the start chose")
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
  @doc "Each name once, in the values it works with and in its answer, and a connection for its repository."
  def check_settings(settings) do
    once? =
      [settings.input, settings.fields]
      |> Enum.map(fn rows -> Enum.map(rows || [], & &1.name) end)
      |> Enum.all?(&(&1 == Enum.uniq(&1)))

    cond do
      not once? ->
        {:error, gettext("Two rows have one name.")}

      settings.repository not in [nil, ""] and settings.connection in [nil, ""] ->
        {:error, gettext("Pick the connection that reaches its repository.")}

      true ->
        :ok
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
    |> Map.merge(sample_of(settings))
  end

  defp sample_of(%{repository: repository, checks: checks}) when repository not in [nil, ""] do
    %{
      "branch" => "auto/sample",
      "tree" => String.duplicate("0", 40),
      "diff" => "--- a/README.md\n+++ b/README.md\n@@ -1 +1 @@\n-Before\n+After\n",
      "changes" => [%{"path" => "README.md", "added" => 1, "removed" => 1}],
      "evidence" => %{
        "first" => true,
        "checks" =>
          for(
            check <- Checks.wanted(%{checks: checks || []}),
            do: %{"name" => check.label, "state" => "passed"}
          ),
        "text" => gettext("The tests failed on the first commit and pass now.")
      }
    }
  end

  defp sample_of(_no_code), do: %{}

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
  @doc "What its agent would get, and who may take it."
  defdelegate card(settings, context), to: SessionCard

  @impl MishkaAutomation.StepType
  @doc "Why its agent's work came to nothing."
  def ended_text(outcome, %{"why" => why}) when outcome != "ok", do: why
  def ended_text(_outcome, _output), do: nil

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    opts = [trusted: settings.trusted, outside: outside?(settings, data)]

    with {:ok, chosen} <- chosen(settings, data),
         {:ok, task} <-
           settings |> work(data, context) |> chosen_over(chosen) |> Job.open(context, opts) do
      case Job.stand(task, settings.hours) do
        {:over, task, outcome} ->
          {:ok, %{outcome: outcome, output: handed_on(task), log: learned(task)}}

        {:waits, wait} ->
          {:ok, %{wait: %{outside: wait}, log: learned(task)}}
      end
    else
      # The machine the step names takes no work of it, so its path for nobody there is taken at once.
      {:gone, why} -> {:ok, %{outcome: "late", output: nothing(why)}}
      refused -> refused
    end
  end

  # Said where the lessons were read, as the task was made or asked anew, and not when the step looks again.
  defp learned(%{__metadata__: %{lessons: %{read: read, left: left} = found}} = task)
       when read != [] or left != [] do
    counted =
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{Its agent is told 1 approved lesson.}}\n* {{Its agent is told {$count} approved lessons.}}"
        ),
        count: length(read)
      )

    message = [counted, LessonReach.left_out(found)] |> Enum.reject(&is_nil/1) |> Enum.join(" ")
    [%{key: "lessons:#{task.id}:#{task.visit}", level: "info", message: message}]
  end

  defp learned(_looked_again), do: []

  defp nothing(why),
    do: %{"answer" => "", "output" => %{}, "files" => [], "rounds" => 0, "why" => why}

  # A start that picks the agent or the machine picks it in place of the machine the step names.
  defp chosen_over(work, chosen) do
    case Map.take(chosen, [:agent, :machine_id]) do
      none when none == %{} -> Map.merge(work, chosen)
      _picked -> work |> Map.drop([:machine_id, :only_machine_id]) |> Map.merge(chosen)
    end
  end

  # Anything but a plain no is a yes; a path the run does not have says nothing of its words.
  defp outside?(settings, data) do
    said = settings.outside |> Helpers.written(data) |> String.trim() |> String.downcase()
    said not in ["", "false", "no"]
  end

  defp chosen(%{choices: path}, data) do
    with {:error, why} <-
           %{"how" => path} |> Helpers.filled(data) |> Map.get("how") |> Choices.read(),
         do: {:error, %{message: why, retryable: false}}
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

  defp work(settings, data, context) do
    body = settings.task |> Helpers.written(data) |> Lines.received_text()

    %{
      title: title(settings, data, body),
      body: String.slice(body, 0, 50_000),
      input: input(settings.input, data),
      skills: settings.skills,
      lessons: settings.lessons != false,
      output_shape: Job.shape(settings.fields),
      agent: if(settings.machine in [nil, ""], do: settings.agent),
      rounds: settings.rounds,
      repository: settings.repository,
      from: settings.from |> Helpers.written(data) |> String.trim(),
      connection: settings.connection,
      checks: checks(settings, context),
      check_options: options(settings)
    }
    |> Map.merge(Named.work(settings.machine))
  end

  # The ones ticked in its Setup, and those its packs ask for.
  defp checks(settings, context),
    do:
      Enum.uniq((settings.checks || []) ++ Packs.placed(context[:checks] || [], context.site_id))

  defp options(settings) do
    %{"folder" => settings.js_folder, "most_kb" => settings.js_most_kb}
    |> Map.reject(fn {_name, value} -> value in [nil, ""] end)
    |> case do
      none when none == %{} -> %{}
      options -> %{"js" => options}
    end
  end

  defp title(settings, data, body) do
    case settings.title |> Helpers.written(data) |> Lines.received_text() |> String.trim() do
      "" -> Job.title(body)
      written -> Job.title(written)
    end
  end

  defp input(rows, data),
    do: rows |> Map.new(&{&1.name, &1.value}) |> Helpers.filled(data) |> Lines.received()

  @impl MishkaAutomation.StepType
  @doc "The work itself: the values it was asked for, its files, what its commits change, and its agent's words."
  def card_values(output) do
    files = for %{"name" => name, "text" => text} <- output["files"] || [], do: {name, text}

    changed =
      for %{"path" => path} = file <- output["changes"] || [],
          do: "#{path} (+#{file["added"] || 0} −#{file["removed"] || 0})"

    Handed.ordered(output["output"] || %{}) ++
      files ++
      [{"changes", changed}, {"answer", output["answer"]}, {"why", output["why"]}]
  end

  @impl MishkaAutomation.StepType
  @doc "Its run goes on without it, so its task is stopped and its agent hears that at its next call."
  def outside_closed(task_id, site_id), do: Job.drop(task_id, site_id)

  @impl MishkaAutomation.StepType
  @doc "Which machine has its task, and the task's page."
  defdelegate outside_told(task_ids, site_id), to: Job, as: :told
end
