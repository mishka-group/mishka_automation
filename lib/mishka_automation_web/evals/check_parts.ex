# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.CheckParts do
  @moduledoc """
  What the boxes share that say what examples think of something before it is live, of a workflow's draft
  (`MishkaAutomationWeb.Evals.PublishCheck`) and of a skill's (`MishkaAutomationWeb.Evals.SkillCheck`):
  the box's colour, the counts, the examples to look at, the choice a person made, and the buttons.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.EvalResult
  alias MishkaAutomation.Evals.{Beside, Publish, Sentences, Verdict}
  alias MishkaAutomationWeb.Evals.Answers
  alias MishkaAutomationWeb.Routes

  @shown 5

  @doc """
  The examples of a tried `look` a person must see, those that must pass first, then those that got worse,
  that are unsteady and that gave no result, each with its answer before and now and why. The held-back
  ones are one line of the run's report, with their count (`MishkaAutomation.Evals.Sealed`). Two reads.
  """
  @spec worse(Publish.t()) :: [map()]
  def worse(%{state: :tried, run: %{state: :apart} = run, suite: suite, changed: changed}) do
    report = run.report["publish"] || %{}
    must = for %{"case_id" => id} when is_binary(id) <- report["must"] || [], do: id
    changed = Enum.map(changed, & &1.id)
    results = to_look_at(run, must)

    {_run, before} =
      Beside.answers(suite, run.asked_for["live"],
        whole: true,
        only: Enum.map(results, & &1.case_id)
      )

    open =
      for result <- results do
        %{
          id: result.case_id,
          name: result.name,
          must?: result.case_id in must,
          state: result.state,
          broke?: result.change == :broke,
          said: said(result),
          now: Answers.line(result, changed),
          before: Answers.line(before[result.case_id], changed)
        }
      end

    open ++ sealed(report)
  end

  def worse(_look), do: []

  defp to_look_at(run, must) do
    EvalResult
    |> Ash.Query.filter(
      run_id == ^run.id and (is_nil(case.held) or not case.held) and
        (change == :broke or case_id in ^must or state == :no_result or
           (state == :unsteady and is_nil(reused_id)))
    )
    |> Ash.Query.sort(name: :asc)
    |> Ash.Query.limit(50)
    |> Ash.read!(tenant: run.site_id, authorize?: false)
    |> Enum.sort_by(
      &{&1.case_id not in must, &1.change != :broke, &1.state != :unsteady, &1.name}
    )
    |> Enum.take(@shown)
  end

  defp sealed(report) do
    found =
      Enum.find_value(["must", "worst", "unanswered"], fn part ->
        one = Enum.find(report[part] || [], &(&1["case_id"] == nil))
        one && {part, one}
      end)

    case found do
      nil ->
        []

      {part, one} ->
        [
          %{
            id: nil,
            name: one["name"],
            must?: part == "must",
            state: if(part == "unanswered", do: :no_result, else: :fail),
            broke?: part == "worst",
            said: one["said"],
            now: nil,
            before: nil
          }
        ]
    end
  end

  defp said(result) do
    case Verdict.deciding(result.verdicts) do
      %{status: status, reason: reason} when status in [:fail, :no_result] -> reason
      _passed -> nil
    end
  end

  @doc "The examples of `worse/1`, one box each."
  attr(:worse, :list, required: true)
  attr(:class, :any, default: nil)

  def worse_ones(assigns) do
    ~H"""
    <ul :if={@worse != []} class={["m-0 flex list-none flex-col gap-2 p-0", @class]}>
      <li
        :for={one <- @worse}
        class="rounded-[10px] border border-[var(--pb-border,#ecebe6)] bg-[var(--pb-float,#ffffff)] px-3 py-2"
        data-testid="publish-examples-worse"
      >
        <p class="m-0 font-bold text-[var(--pb-ink,#17161a)] [overflow-wrap:anywhere]">
          {one.name}
          <span class="ms-1 text-[11px] font-semibold text-[var(--pb-text-3,#6f6d68)]">
            {marks(one)}
          </span>
        </p>
        <p :if={one.said} class="m-0 mt-0.5 [overflow-wrap:anywhere]">{one.said}</p>
        <dl class="m-0 mt-1 grid grid-cols-[auto_1fr] gap-x-2 gap-y-0.5 text-[11.5px] text-[var(--pb-text-3,#6f6d68)]">
          <dt :if={one.before} class="font-bold">{gettext("Before")}</dt>
          <dd :if={one.before} class="m-0 min-w-0 [overflow-wrap:anywhere]">{one.before}</dd>
          <dt :if={one.now} class="font-bold">{gettext("Now")}</dt>
          <dd :if={one.now} class="m-0 min-w-0 [overflow-wrap:anywhere]">{one.now}</dd>
        </dl>
      </li>
    </ul>
    """
  end

  defp marks(%{must?: true}), do: gettext("must pass")
  defp marks(%{state: :unsteady}), do: gettext("unsteady")
  defp marks(%{state: :no_result}), do: gettext("gave no result")
  defp marks(_broke), do: gettext("got worse")

  @doc "What the person decided, once they did."
  attr(:choice, :map, required: true)
  attr(:testid, :string, required: true)

  def choice(assigns) do
    ~H"""
    <p
      :if={@choice != %{}}
      class="m-0 rounded-[9px] bg-[var(--pb-warning-soft,#fdf3dc)] px-3 py-2 font-semibold text-[var(--pb-warning,#8a5a00)] [overflow-wrap:anywhere]"
      data-testid={@testid}
    >
      {chosen(@choice)}
    </p>
    """
  end

  defp chosen(%{anyway: reason}), do: gettext("It goes live anyway: {$reason}", reason: reason)
  defp chosen(_unchecked), do: gettext("It goes live without the check.")

  @doc "A button of the box."
  attr(:strong, :boolean, default: false)
  attr(:type, :string, default: "button")
  attr(:rest, :global, include: ~w(form))
  slot(:inner_block, required: true)

  def press(assigns) do
    ~H"""
    <button
      type={@type}
      class={[
        "inline-flex h-9 items-center rounded-[10px] border px-3 text-[12px] font-bold",
        (@strong &&
           "border-transparent bg-[var(--pb-focus,#4f4bcc)] text-white hover:opacity-95") ||
          "border-[var(--pb-border,#e3e1da)] bg-[var(--pb-float,#ffffff)] text-[var(--pb-ink,#17161a)] hover:bg-[var(--pb-subtle,#faf9f6)]"
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  @doc "The classes of the box, and with `box_class/1` its colour."
  @spec box() :: String.t()
  def box, do: "mb-3 flex flex-col gap-2 rounded-[12px] border px-3.5 py-3 text-[12.5px]"

  @doc "The colour of `look`; what was not checked is grey, never green."
  @spec box_class(map() | nil) :: String.t()
  def box_class(%{said: :stop}),
    do: "border-[var(--pb-danger-line,#f0c9d3)] bg-[var(--pb-danger-soft-6,#fdf1f4)]"

  def box_class(%{state: :tried, said: :warn}),
    do: "border-[var(--pb-warning-line,#f2dfb3)] bg-[var(--pb-warning-soft,#fdf8ea)]"

  def box_class(%{state: :tried, said: :open}),
    do: "border-[var(--pb-success-line,#cfe9dc)] bg-[var(--pb-success-soft,#f1faf5)]"

  def box_class(_grey),
    do: "border-[var(--pb-border,#ecebe6)] bg-[var(--pb-subtle,#faf9f6)]"

  @doc "How many examples `run` asked, and how they stand beside what is live."
  @spec counts(MishkaAutomation.EvalRun.t()) :: String.t()
  def counts(run) do
    kept = run.report["publish"] || %{}
    kept |> Sentences.asked(kept["asked"] || run.cases) |> Enum.join(" ")
  end

  @doc "The title of a try that could not say: that its examples pass and are too few, or that it was not checked."
  @spec unsure(map()) :: String.t()
  def unsure(%{state: :tried, run: %{cases: cases, passing: cases}}) when cases > 0 do
    if cases < Publish.least(),
      do: gettext("Its examples pass, but they are too few to tell"),
      else: gettext("Not checked")
  end

  def unsure(_look), do: gettext("Not checked")

  @doc "The page of the examples of `look`, at the run that tried them once it is over."
  @spec suite_path(Publish.t()) :: String.t()
  def suite_path(%{state: :tried, run: %{id: id}, suite: suite}),
    do: Routes.eval_suite_path(suite.id, "runs") <> "&run=#{id}"

  def suite_path(%{suite: suite}), do: Routes.eval_suite_path(suite.id)
end
