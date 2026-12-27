# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.ProbeEvals do
  @moduledoc """
  A suite whose every outcome, version and verdict a test decides, for the tests of the runner
  itself (`MishkaAutomation.Evals.Runner`): `play/1` keeps a function that is asked for each try, and
  `version/1` what is tested. `Search` runs each example three times, at most one second each;
  `Once` one time, and is repeatable; `Priced` one time, and says before it that an example may cost
  what its `"worst"` names; `Slow` does too, asks two at a time, may be answered `{:later, seconds}`, and tells
  the process of `tell/1` when nobody waits for a run any more. `Says` passes an outcome whose `"good"` is true. `Change` is a gate on a
  run asked for a `"version"`. `Subjects`, `Checks` and `Gates` are the hooks that add them.
  """

  alias MishkaAutomation.Evals.Verdict

  @doc "Answers every try with `fun.(example)` from now on."
  @spec play((map() -> term())) :: :ok
  def play(fun), do: :persistent_term.put({__MODULE__, :play}, fun)

  @doc "What is tested from now on."
  @spec version(String.t()) :: :ok
  def version(version), do: :persistent_term.put({__MODULE__, :version}, version)

  @doc "The version of the check from now on."
  @spec check_version(String.t()) :: :ok
  def check_version(version), do: :persistent_term.put({__MODULE__, :check}, version)

  @doc "Who is told what the gate `Change` settled."
  @spec tell(pid()) :: :ok
  def tell(pid), do: :persistent_term.put({__MODULE__, :told}, pid)

  @doc "The suite of `subject` cannot run from now on, with why."
  @spec refuse(String.t(), String.t()) :: :ok
  def refuse(subject, why), do: :persistent_term.put({__MODULE__, :refused}, {subject, why})

  @doc "Forgets all of it."
  @spec reset() :: :ok
  def reset do
    for key <- [:play, :version, :check, :told, :refused],
        do: :persistent_term.erase({__MODULE__, key})

    :ok
  end

  @doc false
  def asked(example), do: :persistent_term.get({__MODULE__, :play}, &answers/1).(example)

  @doc false
  def answers(example), do: {:ok, %{data: example.input}}

  @doc false
  def kept(key), do: :persistent_term.get({__MODULE__, key}, "1")

  defmodule Search do
    @moduledoc false
    use MishkaAutomation.Evals.Subject,
      key: "probe.search",
      label: "Probe search",
      summary: "Answers what the test says, three times.",
      part: :tools,
      tries: 3,
      seconds: 1

    alias MishkaAutomation.Test.ProbeEvals

    @impl true
    def suite, do: %{name: "Probe", proves: "It does what the test says."}

    @impl true
    def prepare(_suite, asked) do
      case ProbeEvals.kept(:refused) do
        {"probe.search", why} -> {:error, why}
        _runs -> {:ok, %{state: nil, version: asked["version"] || ProbeEvals.kept(:version)}}
      end
    end

    @impl true
    def outcome(example, _state), do: ProbeEvals.asked(example)

    @impl true
    def input(input, _context), do: {:ok, input}
  end

  defmodule Once do
    @moduledoc false
    use MishkaAutomation.Evals.Subject,
      key: "probe.once",
      label: "Probe once",
      summary: "Answers what the test says, once, and the same each time.",
      part: :checks,
      repeatable: true

    alias MishkaAutomation.Test.ProbeEvals

    @impl true
    def suite, do: %{name: "Probe once"}

    @impl true
    def prepare(_suite, _asked), do: {:ok, %{state: nil, version: ProbeEvals.kept(:version)}}

    @impl true
    def outcome(example, _state), do: ProbeEvals.asked(example)
  end

  defmodule Priced do
    @moduledoc false
    use MishkaAutomation.Evals.Subject,
      key: "probe.priced",
      label: "Probe priced",
      summary: "Answers what the test says, at the price the example names.",
      part: :tools

    alias MishkaAutomation.Test.ProbeEvals

    @impl true
    def suite, do: %{name: "Probe priced"}

    @impl true
    def prepare(_suite, _asked), do: {:ok, %{state: nil, version: ProbeEvals.kept(:version)}}

    @impl true
    def outcome(example, _state), do: ProbeEvals.asked(example)

    @impl true
    def worst(%{input: %{"worst" => worst}}, _state), do: Decimal.new(worst)
  end

  defmodule Slow do
    @moduledoc false
    use MishkaAutomation.Evals.Subject,
      key: "probe.slow",
      label: "Probe slow",
      summary: "Answers what the test says, later.",
      part: :tools,
      at_once: 2,
      waits: true

    alias MishkaAutomation.Test.ProbeEvals

    @impl true
    def suite, do: %{name: "Probe slow"}

    @impl true
    def prepare(_suite, _asked), do: {:ok, %{state: nil, version: ProbeEvals.kept(:version)}}

    @impl true
    def outcome(example, _state), do: ProbeEvals.asked(example)

    @impl true
    def worst(%{input: input}, _state), do: Decimal.new(input["worst"] || "0")

    @impl true
    def dropped(run) do
      send(ProbeEvals.kept(:told), {:dropped, run.id})
      :ok
    end
  end

  defmodule Says do
    @moduledoc false
    use MishkaAutomation.Evals.Grader,
      key: "probe.says",
      label: "It says good",
      summary: "The outcome says it is good."

    alias MishkaAutomation.Test.ProbeEvals

    @impl true
    def version(_options), do: ProbeEvals.kept(:check)

    @impl true
    def grade(%{data: %{"raise" => why}}, _options, _context), do: raise(why)
    def grade(%{data: %{"odd" => odd}}, _options, _context), do: odd
    def grade(%{data: %{"none" => why}}, _options, _context), do: Verdict.no_result(why)

    def grade(%{data: %{"good" => true}}, _options, _context),
      do: Verdict.pass("It passed.", cost: Decimal.new("0.01"))

    def grade(_outcome, _options, _context),
      do: Verdict.fail("It did not pass.", cost: Decimal.new("0.01"))
  end

  defmodule Change do
    @moduledoc false
    use MishkaAutomation.Evals.Gate,
      key: "probe.change",
      label: "A change",
      summary: "A change waits for its run.",
      subjects: ["probe.search", "probe.once"]

    alias MishkaAutomation.Evals.Gate
    alias MishkaAutomation.Test.ProbeEvals

    @impl true
    def decide(%{asked_for: %{"version" => _version}} = run),
      do: {Gate.at_bar(run), "The bar was read."}

    def decide(_run), do: :not_mine

    @impl true
    def settle(run, said), do: send(ProbeEvals.kept(:told), {:settled, run.state, said})
  end

  defmodule Subjects do
    @moduledoc false
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [Search, Once, Priced, Slow]}}
  end

  defmodule Checks do
    @moduledoc false
    def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [Says]}}
  end

  defmodule Gates do
    @moduledoc false
    def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [Change]}}
  end
end
