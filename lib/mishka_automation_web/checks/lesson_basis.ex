# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.LessonBasis do
  @moduledoc """
  "Why it was proposed" in the drawer of a lesson on Checks and learning (#423): who wrote it, why the lesson writer
  thought it worth one, what it rests on (`MishkaAutomation.LessonEvidence`) and the findings that led to it.

  Each thing it rests on leads to its run or its coding task for who may open that; anyone else reads the check and the
  rounds, and nothing of the work. The newest come first, `step/0` of them, and a press reads as many again.

  ## Test ids

  `checks-lessons-basis`, `checks-lessons-writer`, `checks-lessons-why`, each `checks-lessons-evidence`,
  `checks-lessons-evidence-more`, each `checks-lessons-finding`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Learning.Basis
  alias MishkaAutomationWeb.Checks.{Findings, Section}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Trust.When
  alias MishkaCmsCore.Localized

  @step 5

  @typedoc "What the drawer shows of one lesson."
  @type t :: %{
          writer: Basis.writer(),
          why: String.t() | nil,
          evidence: Ash.Page.Offset.t(),
          findings: [map()]
        }

  @doc "How many of what a lesson rests on are read at a time."
  @spec step() :: pos_integer()
  def step, do: @step

  @doc "What the lesson `id` of `site_id` rests on, the newest `most`, as `actor` may read it. Four reads at most."
  @spec read(%{id: String.t(), site_id: String.t()}, map(), pos_integer()) :: t()
  def read(lesson, actor, most \\ @step) do
    %{writer: writer, why: why} = Basis.proposed(lesson, actor)

    %{
      writer: writer,
      why: why,
      evidence: Basis.evidence(lesson, actor, limit: most, count: true),
      findings:
        if(Findings.reads?(actor),
          do: Basis.findings(lesson, actor, limit: @step).results,
          else: []
        )
    }
  end

  attr(:basis, :map, required: true, doc: "what `read/3` answered")
  attr(:context, :map, required: true)
  attr(:more, :string, required: true, doc: "the event of \"Show more\"")

  attr(:named?, :boolean,
    default: true,
    doc: "whether it names the model; the slot does when it is not"
  )

  attr(:target, :any, required: true)
  slot(:inner_block, doc: "under who wrote it")

  @doc "The section, see the moduledoc."
  def section(assigns) do
    ~H"""
    <Components.drawer_section
      title={gettext("Why it was proposed")}
      testid="checks-lessons-basis"
    >
      <p
        class="m-0 mb-2 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]"
        data-testid="checks-lessons-writer"
      >
        {writer(@basis.writer, @named?)}
        <span :if={@basis.why} class="text-[#6f6d68]" data-testid="checks-lessons-why">
          {@basis.why}
        </span>
      </p>
      {render_slot(@inner_block)}
      <Components.drawer_list items={Enum.map(@basis.evidence.results, &item/1)} />
      <p
        :if={@basis.evidence.results == []}
        class="m-0 text-[12.5px] font-medium text-[#6f6d68]"
      >
        {gettext("Nothing was kept of what it came from.")}
      </p>
      <Components.action_button
        :if={@basis.evidence.more?}
        class="mt-2"
        phx-click={@more}
        phx-target={@target}
        data-testid="checks-lessons-evidence-more"
      >
        {gettext("Show more of {$count}", count: Localized.number(@basis.evidence.count))}
      </Components.action_button>
    </Components.drawer_section>
    <Components.drawer_section
      :if={@basis.findings != []}
      title={gettext("The findings it came from")}
    >
      <Components.drawer_list items={
        for finding <- @basis.findings,
            do: %{
              title: finding.said,
              note: finding.check_name,
              patch:
                Section.tab_path(@context, "findings", %{"findings" => "all", "finding" => finding.id}),
              testid: "checks-lessons-finding"
            }
      } />
    </Components.drawer_section>
    """
  end

  defp writer({:model, _model}, false), do: gettext("Written by the lesson writer.")
  defp writer(writer, _named?), do: writer(writer)

  defp writer({:model, model}),
    do: gettext("Written by the lesson writer, {$model}.", model: model)

  defp writer({:person, name}), do: gettext("Written by {$person}.", person: name)
  defp writer({:agent, name}), do: gettext("Written by an agent of {$person}.", person: name)
  defp writer(:run), do: gettext("Written by a run of a workflow.")
  defp writer(:site), do: gettext("In the words it was told in: no model wrote it.")

  defp item(evidence) do
    %{
      title: title(evidence),
      note:
        [
          evidence.said,
          rounds(evidence),
          outside(evidence),
          When.title(evidence.inserted_at, evidence.site_id)
        ]
        |> Enum.reject(&(&1 in [nil, ""]))
        |> Enum.join(" · "),
      tone: if(evidence.outside, do: :warn, else: :mute),
      navigate: way(evidence),
      testid: "checks-lessons-evidence"
    }
  end

  defp title(%{kind: :answer}), do: gettext("A person refused an answer or sent it back")
  defp title(%{kind: :reading}), do: gettext("A person read a run and named the problem")

  defp title(%{kind: :agent}), do: gettext("An agent said it of its own work")

  defp title(%{kind: :finding} = evidence),
    do: gettext("What a check found: {$check}", check: check(evidence))

  defp title(%{kind: :coding} = evidence),
    do: gettext("Repaired in a coding task: {$check}", check: check(evidence))

  defp title(evidence), do: gettext("Repaired in a run: {$check}", check: check(evidence))

  defp check(%{check_name: name, check: check}), do: name || check || gettext("a check")

  defp rounds(%{failed_round: failed, passed_round: passed})
       when is_integer(failed) and is_integer(passed),
       do:
         gettext("failed in round {$failed}, passed in round {$passed}",
           failed: failed,
           passed: passed
         )

  defp rounds(_of_no_round), do: nil

  defp outside(%{outside: true}), do: gettext("read words from outside the site")
  defp outside(_own), do: nil

  # Only for who may read the run or the task, whose row is there then.
  defp way(%{task: %{id: id}}), do: Routes.coding_job_path(id, "checks")
  defp way(%{run: %{id: id}, step_id: step}), do: Routes.run_path(id, step: step)
  defp way(_gone), do: nil
end
