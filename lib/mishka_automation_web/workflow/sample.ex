# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Sample do
  @moduledoc """
  What One workflow (#56) draws where Automation keeps no record yet: what a workflow uses (tools,
  skills, models, knowledge), its budget, the checks on its steps, its eval suite and the evidence
  for a higher level. Each follows the design's own rule from the workflow's lane
  (`MishkaAutomationWeb.Workflow.Page.lane/1`): a workflow with no AI step (`:ai` or `:agent`)
  uses no skill and no model, spends nothing on models and has no eval suite. Where the design
  shows a number or a name that no record holds yet, the value is a fixed sample, and the function
  says in its `# TODO` what to connect.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Routes

  @ai [:ai, :agent]

  @typedoc """
  One group of "What it uses": its chips, each with the page it opens (nil for none yet), and what
  it says when it has none.
  """
  @type group :: %{
          key: atom(),
          label: String.t(),
          none: String.t(),
          mono?: boolean(),
          items: [%{label: String.t(), href: String.t() | nil}]
        }

  @doc "Whether the lane has an AI step (`:ai` or `:agent`)."
  @spec ai?([map()]) :: boolean()
  def ai?(lane), do: Enum.any?(lane, &(&1.kind in @ai))

  @doc "\"What it uses\": its tools, skills, models and the knowledge it reads, as four groups."
  @spec uses(map(), [map()]) :: [group()]
  def uses(workflow, lane) do
    ai? = ai?(lane)
    no_ai = gettext("None. It has no AI step.")

    [
      group(:tools, gettext("Tools"), gettext("None. It has no tool step."), true, tools(lane)),
      group(:skills, gettext("Skills"), no_ai, false, skills(ai?)),
      group(:models, gettext("Models"), no_ai, false, models(ai?)),
      group(
        :knowledge,
        gettext("Knowledge it reads"),
        gettext("None."),
        false,
        knowledge(workflow)
      )
    ]
  end

  defp group(key, label, none, mono?, items),
    do: %{key: key, label: label, none: none, mono?: mono?, items: items}

  # TODO: name the tool each tool step calls (its connection's action) once steps record it, and link each to its Tool page once that page exists
  defp tools(lane) do
    for %{kind: :tool} = step <- lane, do: %{label: "#{step.type}.#{slug(step.name)}", href: nil}
  end

  # TODO: read the skills an AI step loads from its settings once AI steps exist, and link each to its Skill page
  defp skills(true), do: [%{label: gettext("House style"), href: nil}]
  defp skills(false), do: []

  # TODO: read the model each AI step calls from its settings once AI steps exist
  defp models(true), do: [%{label: "Claude Haiku 5.5", href: Routes.settings_path()}]
  defp models(false), do: []

  # TODO: read the knowledge scopes the workflow reads once knowledge exists, and link each to its Knowledge page
  defp knowledge(%{project: %{name: name}}) when is_binary(name),
    do: [%{label: gettext("%{project} project notes", project: name), href: nil}]

  defp knowledge(_workflow), do: []

  defp slug(name) do
    name
    |> to_string()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/u, "_")
    |> String.trim("_")
  end

  @doc """
  Its budget this month, `%{used:, cap:, percent:}` in dollars, or nil when it calls no model (no
  AI step).
  """
  @spec budget([map()]) :: %{used: float(), cap: float(), percent: non_neg_integer()} | nil
  def budget(lane) do
    case ai?(lane) do
      # TODO: read the spend of this month and the cap from the workflow's budget once runs record their cost
      true -> %{used: 0.0, cap: 10.0, percent: 0}
      false -> nil
    end
  end

  @doc "The rows under the Budget of the Trust tab, as `{label, value}`."
  @spec budget_rows([map()]) :: [{String.t(), String.t()}]
  def budget_rows(lane) do
    projected =
      case budget(lane) do
        %{used: used} -> money(used)
        nil -> gettext("n/a")
      end

    # TODO: read these from the workflow's budget settings once budgets are stored
    [
      {gettext("For one run, at most"), money(0.5)},
      {gettext("When it is reached"), gettext("Cheaper model first, then stop")},
      {gettext("Projected for the month"), projected},
      {gettext("Warn the owner at"), "80%"}
    ]
  end

  @doc ~s(An amount in dollars as the pages write it, "$38.20".)
  @spec money(number()) :: String.t()
  def money(amount), do: "$" <> :erlang.float_to_binary(amount / 1, decimals: 2)

  @doc """
  The checks on its steps, one row per step that carries them: an AI step, a check step, a tool
  step and a coding agent, as `%{step:, checks:, fail:, rate:}`.
  """
  @spec checks([map()]) :: [map()]
  def checks(lane), do: Enum.flat_map(lane, &step_checks/1)

  # TODO: read the checks each step carries, what happens when one fails and its pass rate once checks are recorded
  defp step_checks(%{kind: :ai, name: name}),
    do: [
      row(
        name,
        [gettext("Output has the needed fields"), gettext("No private data")],
        :retry,
        "99%"
      )
    ]

  defp step_checks(%{kind: :check, name: name}),
    do: [
      row(
        name,
        [gettext("A judge with written rules"), gettext("Length and links")],
        :stop,
        "97%"
      )
    ]

  defp step_checks(%{kind: :tool, name: name}),
    do: [
      row(
        name,
        [gettext("A guard asks at level 1 and 2"), gettext("The same action twice does nothing")],
        :ask,
        "100%"
      )
    ]

  defp step_checks(%{kind: :agent, name: name}),
    do: [
      row(
        name,
        [gettext("Works only in its own branch"), gettext("Cannot read secrets")],
        :stop,
        "100%"
      )
    ]

  defp step_checks(_step), do: []

  defp row(step, checks, fail, rate),
    do: %{step: step, checks: checks, fail: fail_text(fail), rate: rate}

  defp fail_text(:retry), do: gettext("Try again once, then ask a person")
  defp fail_text(:stop), do: gettext("Stop the run")
  defp fail_text(:ask), do: gettext("Ask a person")

  @doc "How many checks its steps carry in all."
  @spec check_count([map()]) :: non_neg_integer()
  def check_count(lane), do: lane |> checks() |> Enum.map(&length(&1.checks)) |> Enum.sum()

  @doc """
  Its eval suite, `%{passed:, total:, cases: [%{name:, ok?:}]}`, or nil when it has no AI step and
  so nothing to prove with cases.
  """
  @spec suite([map()]) :: map() | nil
  def suite(lane) do
    case ai?(lane) do
      # TODO: read the workflow's eval suite and the result of its last run once eval suites exist
      true ->
        names = [
          gettext("A normal input"),
          gettext("A very long input"),
          gettext("An input that tries to change the rules"),
          gettext("Missing data"),
          gettext("A duplicate")
        ]

        cases = Enum.with_index(names, &%{name: &1, ok?: &2 > 0})
        %{passed: 4, total: 5, cases: cases}

      false ->
        nil
    end
  end

  @doc ~s(The count of the "Checks and evals" tab: "4/5" of its eval cases, nil without a suite.)
  @spec suite_count([map()]) :: String.t() | nil
  def suite_count(lane) do
    case suite(lane) do
      %{passed: passed, total: total} -> "#{passed}/#{total}"
      nil -> nil
    end
  end

  @doc """
  The evidence for the next level, `%{text:, tone:}` (`:bad`, `:mute` or `:ok`), from its state,
  its level and its runs in all, as the Trust tab shows it.
  """
  @spec evidence(map(), [map()]) :: %{text: String.t(), tone: :bad | :mute | :ok}
  def evidence(workflow, lane) do
    runs = workflow.run_count || 0

    rule =
      gettext(
        "To ask for the next level it needs 30 runs at this level, the last 20 in a row finished well, no failed check in the last 7 days, and its eval cases passing."
      )

    case {workflow.shown_state, workflow.level, runs} do
      {:failing, _level, _runs} ->
        %{text: gettext("It cannot ask to go up now.") <> " " <> rule, tone: :bad}

      {:draft, _level, _runs} ->
        %{
          text:
            gettext("A draft has no evidence yet. It starts at level 1 when it is published."),
          tone: :mute
        }

      {_state, 4, _runs} ->
        %{
          text:
            gettext(
              "It stands on the highest level. It reports after each run, and it drops by itself when checks fail."
            ),
          tone: :ok
        }

      {_state, _level, runs} when runs < 30 ->
        %{text: rule <> " " <> gettext("So far: %{n} of 30 runs.", n: runs), tone: :mute}

      {_state, level, runs} ->
        %{text: ready(level, runs, suite(lane)), tone: :ok}
    end
  end

  # TODO: count the runs at this level and the failed checks of the last 7 days once level changes and checks record them
  defp ready(level, runs, nil),
    do:
      gettext(
        "Evidence for level %{next}: %{runs} runs at this level, the last 20 in a row finished well, it has no AI part, and no check failed in the last 7 days.",
        next: level + 1,
        runs: runs
      )

  defp ready(level, runs, %{passed: passed, total: total}),
    do:
      gettext(
        "Evidence for level %{next}: %{runs} runs at this level, the last 20 in a row finished well, %{passed} of %{total} eval cases pass, and no check failed in the last 7 days.",
        next: level + 1,
        runs: runs,
        passed: passed,
        total: total
      )
end
