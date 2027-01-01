# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.FlakyTests do
  @moduledoc """
  The step type `github.flaky_tests`: lists the tests of a GitHub repository that failed and passed on
  the same code in its last builds (`MishkaAutomation.Coding.Hosts.GitHub.Builds`). It asks no model
  and writes nothing.

  | Outcome | When |
  |---|---|
  | `found` | a test failed and passed on the same commit |
  | `none` | none did |

  It signs in with a connection of the kind `github`
  (`MishkaAutomation.Coding.Hosts.GitHub.Token`) whose token may also read Actions, and each call is
  kept on the connection's page. A try in the sandbox looks for real, and takes a sample while the
  connection is not there.
  """

  use MishkaAutomation.StepType,
    key: "github.flaky_tests",
    label: "Look for flaky tests",
    summary: "Lists the tests that failed and passed on the same code in the last builds.",
    kind: :check,
    effect: :none,
    repeat: :harmless,
    outcomes: ["found", "none"],
    settings: MishkaAutomation.Coding.Hosts.GitHub.FlakyTests.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Coding.Hosts.GitHub.{Builds, Signed, Words}
  alias MishkaAutomation.Connection.Missing
  alias MishkaAutomation.StepType

  @shown 50

  defmodule Settings do
    @moduledoc "The connection, the repository, and how far back it looks."
    use GuardedStruct

    alias MishkaAutomation.Coding.Hosts.GitHub.Signed

    guardedstruct authorized_fields: true, main_validator: {Signed, :check_repository} do
      field :connection, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=40)"

      field :repository, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=140)",
        doc: "The repository, as `owner/name`."

      field :hours, integer(),
        default: 24,
        derives: "validate(integer, min_len=1, max_len=720)",
        doc: "How many hours back it reads the builds."
    end
  end

  defmodule Output do
    @moduledoc "What a Look for flaky tests step hands on: the tests it found."
    use GuardedStruct

    guardedstruct do
      field :count, integer(), derives: "validate(integer)", doc: "How many it found."

      field :found, list(),
        derives: "validate(list)",
        doc:
          "The #{50} that failed most, each with test (empty when the log names none), job, step, workflow, failed, tries, commits and url."

      field :lines, String.t(),
        derives: "validate(string)",
        doc:
          "The same as a text, one a line. On GitHub it tells nobody and closes nothing, whatever a test is called."

      field :builds, integer(), derives: "validate(integer)", doc: "How many builds it read."

      field :all, boolean(),
        derives: "validate(boolean)",
        doc: "Whether every build of the time was looked at; false when there were too many."
    end
  end

  @impl StepType
  @doc "What it found."
  def output, do: Output

  @impl StepType
  def asked_by, do: "flaky, unstable test, CI, builds, GitHub Actions, test report"

  @impl StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      connection: gettext("Connection"),
      repository: gettext("Repository"),
      hours: gettext("Hours to look back")
    }

  @impl StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl StepType
  @doc "The fields a record of `found` has."
  def lists(_settings), do: %{"found" => ~w(test job step workflow failed tries commits url)}

  @impl StepType
  @doc "The Setup's keys: Connection a choice of the site's GitHub connections."
  def setup_keys(context), do: Signed.setup_keys(Settings, context)

  @impl StepType
  @doc "The connection the site has instead, when none of them is of the kind it takes."
  defdelegate setup_need(context), to: Signed, as: :need

  @impl StepType
  @doc "Why it cannot run now: the site switched its coding agents off."
  def cannot(_settings, context), do: Signed.cannot(context)

  @impl Jido.Action
  def run(%{settings: settings}, context) do
    case context[:sandbox] == true and
           Missing.missing?(settings.connection, context[:site_id]) do
      true -> {:ok, sampled(settings)}
      false -> look(settings, context)
    end
  end

  defp look(%{repository: repository, hours: hours} = settings, context) do
    since = DateTime.add(DateTime.utc_now(), -hours, :hour)

    with {:ok, read} <- Signed.ask(settings, context, &Builds.flaky(&1, repository, since)),
         do: {:ok, answer(read)}
  end

  defp sampled(%{connection: name, repository: repository}) do
    sample = %{
      found: [
        %{
          test: gettext("A sample test"),
          job: "test",
          step: nil,
          workflow: "CI",
          failed: 1,
          tries: 2,
          commits: [String.duplicate("a", 40)],
          url: "https://github.com/" <> repository <> "/actions"
        }
      ],
      builds: 2,
      all?: true
    }

    said =
      plain("default", gettext_noop("A sample answer: \"{$name}\" is not connected yet."),
        name: name
      )

    sample
    |> answer()
    |> put_in([:output, "sample"], true)
    |> Map.put(:log, [%{level: "warn", message: said}])
  end

  defp answer(%{found: found, builds: builds, all?: all?}) do
    shown = Enum.take(found, @shown)

    %{
      outcome: if(found == [], do: "none", else: "found"),
      output: %{
        "count" => length(found),
        "found" => Enum.map(shown, &record/1),
        "lines" => Enum.map_join(shown, "\n", &line/1),
        "builds" => builds,
        "all" => all?
      }
    }
  end

  defp record(found) do
    found
    |> Map.new(fn {name, value} -> {Atom.to_string(name), value} end)
    |> Map.update!("test", &(&1 || ""))
    |> Map.update!("step", &(&1 || ""))
  end

  defp line(%{failed: failed, tries: tries, url: url} = found) do
    said =
      plain(
        "default",
        gettext_noop("{$what}: failed {$failed} of {$tries} builds of the same code"),
        what: what(found),
        failed: failed,
        tries: tries
      )

    "- #{said}, #{url}"
  end

  defp what(%{test: nil, job: job, step: step, workflow: workflow}),
    do: [workflow, job, step] |> Enum.reject(&(&1 in [nil, ""])) |> quiet()

  defp what(%{test: test, job: job, workflow: workflow}),
    do: quiet([test]) <> " (" <> quiet([workflow, job]) <> ")"

  defp quiet(words), do: words |> Enum.join(", ") |> Words.title()
end
