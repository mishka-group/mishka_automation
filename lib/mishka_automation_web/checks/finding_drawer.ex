# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.FindingDrawer do
  @moduledoc """
  The drawer of one finding on Checks and learning (#337): what the check said and where, with its
  check, its pack, its workflow, its step and its run a press away; whether it keeps its run from going
  on, or what became of it; what its check said in each round of that run; who called it known and why;
  whether its run is an example of its workflow (`MishkaAutomation.Evals.Candidates.about/2`, for who may
  change them); and what may be done about it
  (`MishkaAutomationWeb.Checks.Findings` answers the presses). `know/0` and `ask/0` are the questions
  asked first, each with a reason that is kept with the finding. What it led to, and "Write a lesson from it", are
  `MishkaAutomationWeb.Checks.LessonOfFinding`'s.

  ## Test ids

  `checks-finding-drawer` (`data-seen`), `checks-finding-gone`, `checks-finding-seen`, `checks-finding-site`,
  `checks-finding-to-<check|pack|workflow|step|run|of-run>`, `checks-finding-why`, `checks-finding-note`,
  `checks-finding-rounds` with each `checks-finding-round`, `checks-finding-example`,
  `checks-finding-make-example`, `checks-finding-run`, `checks-finding-know`, `checks-finding-ask`, `checks-finding-block`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [unmark: 1]

  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Finding
  alias MishkaAutomationWeb.Checks.{LessonOfFinding, Section, Words}
  alias MishkaAutomationWeb.{Components, Helpers, Routes, UIAdapter}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @doc "Asks before a finding is marked as known."
  @spec know() :: keyword()
  def know,
    do: [
      title: gettext("Mark this finding as known?"),
      body:
        gettext(
          "It stops blocking. Its run goes on if nothing else is new. It blocks again only if it gets worse."
        ),
      confirm_label: gettext("Mark as known"),
      reason: [
        label: gettext("Why is it fine? (kept with the finding)"),
        placeholder: gettext("The page it links to goes live with the release"),
        required: true
      ]
    ]

  @doc "Asks before a second person is asked about a finding of a security check."
  @spec ask() :: keyword()
  def ask,
    do: [
      title: gettext("Ask a second person to mark this as known?"),
      body:
        gettext(
          "A finding of a security check needs two people. Your reason goes to the owner of the workflow as a card in Decisions. Until they agree it keeps blocking."
        ),
      confirm_label: gettext("Ask"),
      reason: [
        label: gettext("Why is it fine? (kept with the finding)"),
        placeholder: gettext("It is the sample key of our public docs"),
        required: true
      ]
    ]

  attr(:id, :string, required: true)
  attr(:finding, :any, required: true, doc: "the finding, nil while it is read, or `:gone`")
  attr(:context, :map, required: true)
  attr(:may?, :boolean, required: true)
  attr(:myself, :any, required: true)

  @doc "The drawer, see the moduledoc."
  def drawer(assigns) do
    ~H"""
    <Windows.drawer
      id={@id}
      title={(is_map(@finding) && @finding.said) || gettext("A finding")}
      sub={is_map(@finding) && "#{@finding.check_name} · #{Words.kind(@finding.kind)}"}
      icon="shield"
      ui={UIAdapter}
    >
      <div :if={is_nil(@finding)} class="mk-late flex flex-col gap-3">
        <span :for={_ <- 1..3} class="mk-skel h-12 rounded-lg"></span>
      </div>
      <p
        :if={@finding == :gone}
        class="m-0 text-[13px] font-medium text-[#5c5a54]"
        data-testid="checks-finding-gone"
      >
        {gettext("It is not here any more: the run it was found on was removed.")}
      </p>
      <.body
        :if={is_struct(@finding, Finding)}
        finding={@finding}
        context={@context}
        may?={@may?}
        myself={@myself}
      />
    </Windows.drawer>
    """
  end

  attr(:finding, :map, required: true)
  attr(:context, :map, required: true)
  attr(:may?, :boolean, required: true)
  attr(:myself, :any, required: true)

  defp body(assigns) do
    assigns =
      assign(assigns,
        verdict: Words.verdict(assigns.finding.verdict),
        names: assigns.finding.__metadata__.names,
        example: assigns.finding.__metadata__.example
      )

    ~H"""
    <div class="flex flex-col gap-4" data-testid="checks-finding-drawer" data-seen={@finding.seen}>
      <div class="flex flex-wrap gap-1.5">
        <span class={["rounded-full px-2.5 py-1 text-[11px] font-bold", @verdict.class]}>
          {@verdict.text}
        </span>
        <Components.chip testid="checks-finding-seen">{seen(@finding)}</Components.chip>
        <Components.chip :if={@finding.security}>{gettext("Security: two people")}</Components.chip>
        <Components.site_label
          :if={@finding.site_id != @context.site_id}
          name={Helpers.site_name(@finding)}
          testid="checks-finding-site"
        />
      </div>
      <Components.drawer_section title={gettext("The finding")}>
        <Components.drawer_rows rows={rows(@finding, @context, @may?)} />
      </Components.drawer_section>
      <.rounds finding={@finding} />
      <LessonOfFinding.section finding={@finding} context={@context} />
      <Components.drawer_section
        :if={@example && @example.candidate}
        title={gettext("Example of its workflow")}
      >
        <p
          class="m-0 text-[13px] font-medium text-[#3a382f]"
          data-testid="checks-finding-example"
        >
          {example(@example.candidate)}
          <.link
            navigate={Routes.eval_suite_path(@example.suite.id)}
            class="font-bold text-[#4f4bcc] no-underline hover:underline"
          >
            {gettext("Open its examples")}
          </.link>
        </p>
      </Components.drawer_section>
      <Components.drawer_section :if={@finding.seen == :known} title={gettext("Why it is known")}>
        <p class="m-0 text-[13px] font-medium text-[#3a382f]" data-testid="checks-finding-why">
          {@finding.known_why && unmark(@finding.known_why)}
        </p>
        <p :if={@names.known_by} class="m-0 mt-1 text-xs font-medium text-[#6f6d68]">
          {gettext("{$person}, {$when}",
            person: @names.known_by,
            when: WorkflowParts.ago(@finding.known_at)
          )}
        </p>
      </Components.drawer_section>
      <Components.drawer_note tone={tone(@finding)} testid="checks-finding-note">
        {note(@finding, @names)}
      </Components.drawer_note>
      <div class="flex flex-wrap gap-2">
        <Components.action_button
          :if={@finding.last_run}
          variant={:primary}
          navigate={Routes.run_path(@finding.last_run_id, step: @finding.step_id)}
          data-testid="checks-finding-run"
        >
          {gettext("Open the run")}
        </Components.action_button>
        <Components.action_button
          :if={@may? and @finding.stands and @finding.seen == :new and !@finding.security}
          phx-click="know"
          phx-target={@myself}
          data-testid="checks-finding-know"
        >
          {gettext("Mark as known")}
        </Components.action_button>
        <Components.action_button
          :if={
            @may? and @finding.stands and @finding.seen == :new and @finding.security and
              is_nil(@finding.asked_why)
          }
          phx-click="ask"
          phx-target={@myself}
          data-testid="checks-finding-ask"
        >
          {gettext("Ask to mark it as known")}
        </Components.action_button>
        <Components.action_button
          :if={@may? and @finding.seen == :known and stands?(@finding)}
          phx-click="block"
          phx-target={@myself}
          data-testid="checks-finding-block"
        >
          {gettext("Make it block again")}
        </Components.action_button>
        <Components.action_button
          :if={@example && @example.may?}
          title={
            gettext(
              "A person reads the run first, and says what a good answer is. Then each new prompt and lesson is tried on it."
            )
          }
          phx-click="example"
          phx-target={@myself}
          data-testid="checks-finding-make-example"
        >
          {gettext("Make it an example")}
        </Components.action_button>
        <LessonOfFinding.write finding={@finding} actor={@context.actor} target={@myself} />
      </div>
    </div>
    """
  end

  attr(:finding, :map, required: true)

  defp rounds(%{finding: %{repair: %{rounds: rounds} = repair}} = assigns) do
    assigns = assign(assigns, rounds: rounds, passed_in: repair.passed_in)

    ~H"""
    <Components.drawer_section
      title={gettext("How it was repaired")}
      testid="checks-finding-rounds"
    >
      <Components.drawer_list items={
        for round <- @rounds,
            do: %{
              title: gettext("Round {$round}: {$said}", round: round.round, said: said(round.status)),
              note: unmark(round.reason || ""),
              tone: round_tone(round.status),
              testid: "checks-finding-round"
            }
      } />
      <p
        :if={is_nil(@passed_in) and @finding.state == :open}
        class="m-0 mt-2 text-[12.5px] font-medium text-[#5c5a54]"
      >
        {if @finding.keeps,
          do: gettext("It was not repaired. Its run waits."),
          else: gettext("It was not repaired.")}
      </p>
    </Components.drawer_section>
    """
  end

  defp rounds(assigns), do: ~H""

  defp said(:pass), do: gettext("passed")
  defp said(:fail), do: gettext("failed")
  defp said(:skipped), do: gettext("not asked")
  defp said(_no_result), do: gettext("gave no answer")

  defp round_tone(:pass), do: :ok
  defp round_tone(:fail), do: :danger
  defp round_tone(_other), do: :warn

  defp example(%{state: :waiting}),
    do: gettext("Its run waits for a person to read it. Then it is an example.")

  defp example(%{state: state}) when state in [:good, :not_good],
    do: gettext("A person read its run, and it is an example.")

  defp example(_passed_over), do: gettext("A person read its run and made no example of it.")

  # Where a word of it leads, drawn as a link; the word alone where there is no way.
  defp to(nil, _testid, _kind, _to), do: nil
  defp to(text, _testid, _kind, nil), do: text

  defp to(text, testid, kind, to) do
    assigns = %{text: text, testid: testid, link: %{kind => to}}

    ~H"""
    <.link
      {@link}
      class="font-bold text-[#4f4bcc] no-underline hover:underline"
      data-testid={"checks-finding-to-" <> @testid}
    >
      {@text}
    </.link>
    """
  end

  # Its check and its pack as its own site has them.
  defp to_check(%{asked_in: asked_in} = finding, context) do
    with "" <> entry <- Packs.first_entry(asked_in),
         {pack, id} <- Packs.of_entry(entry),
         do: to_checks(finding, context, %{"pack" => pack, "check" => id})
  end

  defp to_pack(%{pack: "" <> key} = finding, context),
    do: to_checks(finding, context, %{"pack" => key})

  defp to_pack(_own, _context), do: nil

  defp to_checks(%{site_id: site_id}, context, names),
    do: Section.tab_path(context, "checks", Map.merge(Section.at(context, site_id), names))

  # Whether its work is still there to be checked again: a record, or a run that goes on.
  defp stands?(%{state: :over}), do: false
  defp stands?(%{lasting: true}), do: true
  defp stands?(%{last_run: %{state: state}}), do: state in [:queued, :running, :waiting]
  defp stands?(_gone), do: false

  defp seen(%{seen: :known, stands: true}), do: gettext("Known: it blocks nothing")
  defp seen(finding), do: Words.seen(finding).text

  defp rows(finding, context, may?) do
    pack = to_pack(finding, context)

    [
      {gettext("Check"), to(finding.check_name, "check", :patch, to_check(finding, context))},
      pack && {gettext("Pack"), to(gettext("Open its pack"), "pack", :patch, pack)},
      finding.workflow &&
        {gettext("Workflow"),
         to(
           finding.workflow.name,
           "workflow",
           :navigate,
           Routes.workflow_path(finding.workflow_id)
         )},
      {gettext("Step"),
       to(
         finding.step_name || finding.step_id,
         "step",
         :navigate,
         if(may?, do: Routes.builder_path(finding.workflow_id, step: finding.step_id))
       )},
      finding.about && {gettext("Record"), finding.about},
      finding.place && {gettext("Where"), finding.place},
      finding.times > 1 && {gettext("Times"), Localized.number(finding.times)},
      {gettext("First seen"), WorkflowParts.ago(finding.inserted_at)},
      {gettext("Last seen"), WorkflowParts.ago(finding.last_at)}
    ]
    |> Enum.filter(& &1)
    |> Enum.concat(run(finding, context))
  end

  defp run(%{last_run: nil}, _context), do: []

  defp run(%{last_run: %{number: number}} = finding, context) do
    path = Routes.run_path(finding.last_run_id, step: finding.step_id)
    all = gettext("See all that was found")

    [
      {gettext("Run"), to("##{number}", "run", :navigate, path)},
      {gettext("In this run"), to(all, "of-run", :patch, of_run(finding, context))}
    ]
  end

  # The list kept to its run alone.
  defp of_run(finding, context) do
    none = Map.from_keys(~w(check pack workflow q finding), nil)
    Section.path(context, Map.merge(none, %{"findings" => "all", "run" => finding.last_run_id}))
  end

  defp tone(%{state: :over, over_why: :fixed}), do: :ok
  defp tone(%{stands: false}), do: :mute
  defp tone(%{seen: :known}), do: :mute
  defp tone(%{keeps: true}), do: :danger
  defp tone(_new), do: :warn

  defp note(%{state: :over, over_why: :fixed}, _names),
    do: gettext("It was repaired: its work does not have it any more.")

  defp note(%{state: :over, over_why: :let_through}, _names),
    do: gettext("A person let its run go on with it.")

  defp note(%{state: :over}, _names), do: gettext("A person stopped its run.")

  defp note(%{seen: :known, lasting: false} = finding, _names) do
    case stands?(finding) do
      true -> gettext("It keeps its run no more. The next run is new work and is checked anew.")
      false -> gettext("Its run is over. The next run is new work and is checked anew.")
    end
  end

  defp note(%{seen: :known}, _names),
    do:
      gettext(
        "It blocks again by itself if it gets worse: more of it in the same place, or a worse number."
      )

  defp note(%{stands: false}, _names),
    do: gettext("Its run is over. The next run is new work and is checked anew.")

  defp note(%{asked_why: "" <> _why = why}, names),
    do:
      gettext("{$person} asked a second person: {$why}",
        person: names.asked_by || gettext("Somebody"),
        why: why
      )

  defp note(%{keeps: true}, _names),
    do:
      gettext("Its run waits for this: fix the work, mark it as known, or answer the run's card.")

  defp note(%{when_fails: :note}, _names),
    do: gettext("Its check only writes down what it finds.")

  defp note(_new, _names), do: gettext("The next run that meets it does not go on by itself.")
end
