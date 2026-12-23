# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.EvalStandIn do
  @moduledoc """
  What the sample eval suites of a development site test (#329): a stand-in that asks no model and
  needs no key, and takes two seconds a case, so a person sees a run go on, stops it, and opens a
  case that passes, one that does not, one with no result and one that got worse.

  A case's input is its `question`, the `answer` it gets, and what it `does`:

  | `does` | |
  |---|---|
  | `"answers"` (when not given) | answers it |
  | `"breaks"` | answers it in the suite's first run, and says something else in every later one, so it got worse |
  | `"waits"` | gives no result |
  | `"stops"` | ends the run, as a provider that is down does |

  No site gets a suite of it by itself (`provided`), "New suite" does not list it, and a production
  build does not have it: its hooks (`Subjects`, `Checks`) add nothing there
  (`MishkaCmsCore.Install.Seeds.production_build?/0`). `MishkaAutomation.Dev.EvalSamples` makes its
  suites. `seconds:` in the app env `:eval_stand_in` changes how long a case takes.
  """

  use MishkaAutomation.Evals.Subject,
    key: "samples.stand_in",
    label: "Sample answers",
    summary: "Gives the answer its case says, with no model: for a development site.",
    part: :checks,
    work: "questions",
    at_once: 1,
    provided: false

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.EvalRun

  @impl true
  def suite, do: %{name: gettext("Sample answers")}

  @impl true
  def prepare(suite, _asked) do
    ran? =
      EvalRun
      |> Ash.Query.filter(suite_id == ^suite.id and state == :done)
      |> Ash.exists?(tenant: suite.site_id, authorize?: false)

    {:ok, %{state: %{ran?: ran?, ms: ms()}, version: "1"}}
  end

  defp ms do
    :mishka_automation
    |> Application.get_env(:eval_stand_in, [])
    |> Keyword.get(:seconds, 2)
    |> :timer.seconds()
  end

  @impl true
  def outcome(example, state) do
    took(state.ms)
    answered(example.input["does"], example.input["answer"], state)
  end

  defp took(ms) do
    receive do
    after
      ms -> :ok
    end
  end

  defp answered("waits", _answer, _state),
    do: {:no_result, said(gettext_noop("The sample gave no answer in time."))}

  defp answered("stops", _answer, _state),
    do: {:stop, said(gettext_noop("The sample stopped answering, as a provider that is down."))}

  defp answered("breaks", _answer, %{ran?: true}),
    do: {:ok, %{data: %{answer: "I do not know."}}}

  defp answered(_answers, answer, _state), do: {:ok, %{data: %{answer: answer}}}

  @impl true
  def asks(input), do: to_string(input["question"])

  defp said(sentence), do: plain("default", sentence, [])
end

defmodule MishkaAutomation.Dev.EvalStandIn.Says do
  @moduledoc """
  The check of the sample eval suites (`samples.says`, a `MishkaAutomation.Evals.Grader`): the
  answer has the words of `text`, in any case.
  """

  use MishkaAutomation.Evals.Grader,
    key: "samples.says",
    label: "The answer says",
    summary: "The answer has these words.",
    settings: MishkaAutomation.Dev.EvalStandIn.Says.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Verdict

  @impl true
  def grade(%{data: %{"answer" => answer}}, %{text: text}, _context) do
    said = gettext("It said: {$answer}", answer: answer)

    case String.contains?(String.downcase(answer), String.downcase(text)) do
      true -> Verdict.pass(said)
      false -> Verdict.fail(said)
    end
  end

  @impl true
  def expects(options), do: gettext("The answer says \"{$text}\"", text: options.text)
end

defmodule MishkaAutomation.Dev.EvalStandIn.Says.Options do
  @moduledoc "The option of `MishkaAutomation.Dev.EvalStandIn.Says`: the `text` the answer must have."

  use GuardedStruct

  guardedstruct do
    field :text, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=200)"
  end
end

defmodule MishkaAutomation.Dev.EvalStandIn.Subjects do
  @moduledoc """
  Adds `MishkaAutomation.Dev.EvalStandIn` on `"automation:eval:subjects"`, in a development or test
  build alone.
  """
  use MishkaInstaller.Event.Hook, event: "automation:eval:subjects", initial: %{priority: 90}

  alias MishkaAutomation.Dev.EvalStandIn
  alias MishkaAutomation.Plugins
  alias MishkaCmsCore.Install.Seeds

  @impl true
  def call(data) do
    if Seeds.production_build?(),
      do: {:reply, data},
      else: Plugins.append(data, :modules, [EvalStandIn])
  end
end

defmodule MishkaAutomation.Dev.EvalStandIn.Checks do
  @moduledoc """
  Adds `MishkaAutomation.Dev.EvalStandIn.Says` on `"automation:checks"`, in a development or test
  build alone.
  """
  use MishkaInstaller.Event.Hook, event: "automation:checks", initial: %{priority: 90}

  alias MishkaAutomation.Dev.EvalStandIn.Says
  alias MishkaAutomation.Plugins
  alias MishkaCmsCore.Install.Seeds

  @impl true
  def call(data) do
    if Seeds.production_build?(), do: {:reply, data}, else: Plugins.append(data, :modules, [Says])
  end
end
