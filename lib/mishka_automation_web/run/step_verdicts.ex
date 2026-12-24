# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.StepVerdicts do
  @moduledoc """
  What the checks of a step said, on its record in One run (#336): the newest reading open, one line a
  check with its answer, its sentence and the places it names; the readings before it (each fix round,
  each visit of a loop or a branch) folded under it. With no check on the step nothing is drawn and
  nothing is read.

  ## Test ids

  `run-checks`, `run-check` (with `data-check` and `data-state`), `run-check-place`,
  `run-checks-before`, `run-good-answer`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Engine.StepChecks
  alias MishkaAutomation.StepCheck
  alias MishkaAutomationWeb.Builder.AnswerShapePart

  @most 100
  @places 10

  @doc """
  The verdicts of the step `step` (as the run reads it) in `run`, as `actor` may read them, one list
  a reading, the newest first; `[]` with no query for a step without checks.
  """
  @spec read(struct(), map() | nil, map()) :: [[StepCheck.t()]]
  def read(run, step, actor) do
    case StepChecks.of(step) do
      [] -> []
      _some -> rows(run, step["id"], actor)
    end
  end

  defp rows(run, step_id, actor) do
    StepCheck
    |> Ash.Query.filter(run_id == ^run.id and step_id == ^step_id)
    |> Ash.Query.sort(inserted_at: :desc, place: :asc)
    |> Ash.Query.limit(@most)
    |> Ash.read!(actor: actor, tenant: run.site_id)
    |> Enum.chunk_by(& &1.step_run_id)
    |> Enum.map(&Enum.sort_by(&1, fn verdict -> verdict.place end))
  end

  @doc "The section, see the moduledoc."
  attr(:read, :list, required: true, doc: "what `read/3` answered")

  def verdicts(%{read: []} = assigns), do: ~H""

  def verdicts(%{read: [newest | before]} = assigns) do
    assigns = assign(assigns, newest: newest, before: before)

    ~H"""
    <section
      class="mt-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3.5 py-3"
      data-testid="run-checks"
    >
      <h3 class="m-0 text-[12px] font-bold text-[#17161a]">{title(@newest)}</h3>
      <.lines read={@newest} />
      <details :if={@before != []} class="mt-2" data-testid="run-checks-before">
        <summary class="cursor-pointer text-[11.5px] font-bold text-[#4f4bcc]">
          {gettext("What they said before")}
        </summary>
        <div :for={read <- @before} class="mt-2 border-t border-[#ecebe6] pt-2">
          <div class="text-[11.5px] font-bold text-[#5c5a54]">{title(read)}</div>
          <.lines read={read} />
        </div>
      </details>
    </section>
    """
  end

  @doc """
  Whether the answer of `step_run` is one of an outside service a person can call good
  (`MishkaAutomationWeb.Builder.AnswerShapePart`, #345): it came, and no sandbox wrote it down instead.
  """
  @spec good_answer?(map() | nil, struct() | nil) :: boolean()
  def good_answer?(%{"type" => type} = step, %{outcome: "ok", recorded: false, output: %{}}),
    do: AnswerShapePart.for?(%{type: type, data: step})

  def good_answer?(_step, _step_run), do: false

  attr(:href, :string, required: true)

  @doc "The way from an answer to the Checks of its step in the Builder, where it is remembered."
  def good_answer(assigns) do
    ~H"""
    <p class="mt-3 mb-0 text-[12.5px] font-medium text-[#6f6d68]">
      {gettext("Is this answer as it should be?")}
      <.link navigate={@href} class="font-bold text-[#4f4bcc]" data-testid="run-good-answer">
        {gettext("Remember it as a good one")}
      </.link>
      {gettext("in the Builder, on the step's Checks. Later answers are compared with it.")}
    </p>
    """
  end

  attr(:read, :list, required: true)

  defp lines(assigns) do
    ~H"""
    <ul class="m-0 mt-1.5 flex list-none flex-col gap-1.5 p-0">
      <li
        :for={verdict <- @read}
        class="flex items-start gap-2.5"
        data-testid="run-check"
        data-check={verdict.check}
        data-state={verdict.status}
      >
        <span class={["mt-[5px] size-2 flex-none rounded-full", dot(verdict.status)]}></span>
        <span class="min-w-0 flex-auto text-[12.5px] leading-[1.5] font-medium text-[#3a382f] [overflow-wrap:anywhere]">
          <b class="font-bold text-[#17161a]">{verdict.name ||
            StepChecks.label(%{"check" => verdict.check})}</b>
          {verdict.reason}
          <span
            :for={place <- places(verdict)}
            class="block text-[11.5px] text-[#6f6d68]"
            data-testid="run-check-place"
          >
            {place}
          </span>
        </span>
        <span class={["flex-none text-[11.5px] font-bold", ink(verdict.status)]}>
          {word(verdict.status)}
        </span>
      </li>
    </ul>
    """
  end

  defp title(read) do
    asked = Enum.reject(read, &(&1.status == :skipped))
    passed = Enum.count(asked, &(&1.status == :pass))
    said = gettext("{$passed} of {$count} checks passed", passed: passed, count: length(asked))

    case hd(read).round do
      1 -> said
      round -> said <> " · " <> gettext("fix round {$round}", round: round - 1)
    end
  end

  defp places(%{evidence: %{"problems" => problems}}) when is_list(problems) do
    for %{"said" => said} = problem <- Enum.take(problems, @places) do
      case problem["where"] do
        where when where in [nil, ""] -> said
        where -> where <> ": " <> said
      end
    end
  end

  defp places(_verdict), do: []

  defp word(:pass), do: gettext("passed")
  defp word(:fail), do: gettext("failed")
  defp word(:no_result), do: gettext("unknown")
  defp word(:skipped), do: gettext("not for this")

  defp dot(:pass), do: "bg-[#1f9d6b]"
  defp dot(:fail), do: "bg-[#c8546d]"
  defp dot(:no_result), do: "bg-[#e0a23a]"
  defp dot(:skipped), do: "bg-[#a8a5a0]"

  defp ink(:pass), do: "text-[#177a53]"
  defp ink(:fail), do: "text-[#a23a52]"
  defp ink(:no_result), do: "text-[#8a5a00]"
  defp ink(:skipped), do: "text-[#6f6d68]"
end
