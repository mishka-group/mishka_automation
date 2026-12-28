# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.JobHead do
  @moduledoc """
  The top of the page of one coding task (#70): `actions/1`, the buttons its state allows, and
  `banner/1`, what happens now and what a person can do about it. What a button does is
  `MishkaAutomationWeb.Coding.JobPress`.

  ## Test ids

  `job-approve`, `job-refuse`, `job-words`, `job-give`, `job-take`, `job-again`, `job-stop`, `job-pull-request`,
  `job-run`, `job-banner` (with `data-state`), `job-banner-act`, `job-progress`, `job-silent`, `job-failure`,
  `job-step-over`, `job-fix`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{CodingMachine, CodingTask}
  alias MishkaAutomationWeb.Coding.{ChecksWords, MachineWords, TaskWords}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Templates.WorkflowParts

  @moving [:planning, :writing, :checking]
  @working [:claimed, :planning, :writing]

  attr(:task, :map, required: true)
  attr(:ask, :map, default: nil, doc: "`MishkaAutomation.Coding.Job`'s")
  attr(:may_write?, :boolean, required: true)

  attr(:may_run?, :boolean,
    required: true,
    doc: "whether their role in its project may start work"
  )

  @doc "The buttons of the page's head."
  def actions(assigns) do
    ~H"""
    <Components.action_button
      :if={@ask && @ask.mine? && @ask.request.wants == :words}
      variant={:primary}
      icon="edit"
      navigate={Routes.decisions_path(@ask.card_id)}
      data-testid="job-words"
    >
      {gettext("Answer in Decisions")}
    </Components.action_button>
    <Components.action_button
      :if={@ask && @ask.mine? && @ask.request.wants == :yes}
      variant={:danger_outline}
      class="h-10!"
      phx-click="ask_refuse"
      phx-value-id={@ask.request.id}
      data-testid="job-refuse"
    >
      {gettext("Refuse")}
    </Components.action_button>
    <Components.action_button
      :if={@ask && @ask.mine? && @ask.request.wants == :yes}
      variant={:primary}
      icon="check"
      phx-click="ask_approve"
      phx-value-id={@ask.request.id}
      phx-disable-with={gettext("Approving…")}
      data-testid="job-approve"
    >
      {gettext("Approve once")}
    </Components.action_button>
    <Components.action_button
      :if={@may_run? and @task.state == :ready}
      variant={:primary}
      icon="bot"
      phx-click="job_open"
      phx-value-part="give"
      data-testid="job-give"
    >
      {gettext("Give it to an agent")}
    </Components.action_button>
    <Components.action_button
      :if={@may_write? and (@task.state == :failed or silent?(@task))}
      variant={:primary}
      icon="user"
      phx-click="job_take"
      data-testid="job-take"
    >
      {gettext("Take it over")}
    </Components.action_button>
    <Components.action_button
      :if={@may_run? and @task.state == :stopped and @task.kind == :factory}
      icon="refresh"
      class="h-10!"
      phx-click="job_open"
      phx-value-part="again"
      data-testid="job-again"
    >
      {gettext("Run it again")}
    </Components.action_button>
    <Components.action_button
      :if={@may_write? and @task.state not in CodingTask.ended()}
      icon="stop"
      class="h-10!"
      phx-click="job_stop"
      data-testid="job-stop"
    >
      {gettext("Stop the task")}
    </Components.action_button>
    <Components.action_button
      :if={web?(@task.pull_request)}
      variant={:primary}
      icon="ext"
      href={@task.pull_request}
      target="_blank"
      rel="noopener noreferrer"
      data-testid="job-pull-request"
    >
      {gettext("Open the pull request")}
    </Components.action_button>
    <Components.action_button
      :if={@task.run_id}
      icon="play"
      class="h-10!"
      navigate={Routes.run_path(@task.run_id)}
      data-testid="job-run"
    >
      {gettext("Open the run")}
    </Components.action_button>
    """
  end

  @doc """
  Whether an agent holds `task` and said nothing for as long as makes a machine idle
  (`MishkaAutomation.CodingMachine.connected_minutes/0`): a person may free the task or take it over
  before its claim ends by itself.
  """
  @spec silent?(CodingTask.t()) :: boolean()
  def silent?(%{state: state, last_call_at: %DateTime{} = at}) when state in @working,
    do: DateTime.diff(DateTime.utc_now(), at, :second) >= CodingMachine.connected_minutes() * 60

  def silent?(_task), do: false

  @doc "Whether `address` is one a link may lead to: a machine or a person wrote it."
  @spec web?(String.t() | nil) :: boolean()
  def web?("https://" <> rest), do: not String.match?(rest, ~r/\s/)
  def web?(_other), do: false

  attr(:task, :map, required: true)
  attr(:ask, :map, default: nil)
  attr(:lines, :list, required: true)
  attr(:round, :map, default: nil, doc: "the last round of its checks")

  attr(:held, :any,
    default: nil,
    doc: "`MishkaAutomation.Coding.Job`'s: what keeps it from every machine"
  )

  attr(:push, :any, default: nil, doc: "`MishkaAutomation.Coding.Job`'s")
  attr(:pusher, :atom, default: nil, doc: "`MishkaAutomation.Coding.Job`'s")
  attr(:may_write?, :boolean, required: true)

  attr(:may_run?, :boolean,
    required: true,
    doc: "whether their role in its project may start work"
  )

  @doc "What happens now, in a strip under the head."
  def banner(%{task: %{state: state}} = assigns) when state in @moving do
    stages = TaskWords.stages(assigns.task)
    at = Enum.find_index(stages, &(&1.step == :run)) + 1

    assigns =
      assign(assigns,
        at: at,
        all: length(stages),
        stage: Enum.at(stages, at - 1).name,
        silent?: silent?(assigns.task),
        now: assigns.lines |> List.last() |> then(&(&1 && &1.text))
      )

    ~H"""
    <section
      class="flex flex-wrap items-center gap-3 rounded-2xl border border-[#dcdaf7] bg-[#faf9ff] px-[18px] py-3.5"
      data-testid="job-banner"
      data-state={@task.state}
    >
      <span class={[
        "flex size-9 flex-none items-center justify-center rounded-[11px] bg-[#eeedfb] text-[#4f4bcc]",
        !@silent? && "mk-pulse-i"
      ]}>
        <Components.glyph name={(@silent? && "clock") || "pulse"} size={18} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={title()}>
          {gettext("{$stage}, stage {$at} of {$all}", stage: @stage, at: @at, all: @all)}<span :if={
            @now
          }>: {@now}</span>
        </div>
        <div
          class="mt-2 h-1.5 overflow-hidden rounded bg-[#e4e2f7]"
          role="progressbar"
          aria-label={gettext("Stages")}
          aria-valuenow={@at}
          aria-valuemin="0"
          aria-valuemax={@all}
          data-testid="job-progress"
        >
          <div
            class="h-full rounded bg-[#6d69e6] transition-[width] duration-700"
            style={"width: #{div(@at * 100, @all)}%"}
          >
          </div>
        </div>
        <div :if={@silent?} class={text()} data-testid="job-silent">{silence(@task)}</div>
      </div>
      <span class={["text-[11px] text-[#6f6d68]", Components.mono_font()]}>{side(@task)}</span>
      <Components.action_button
        :if={@silent? and @may_write?}
        phx-click="job_free"
        data-testid="job-banner-act"
      >
        {gettext("Free it")}
      </Components.action_button>
    </section>
    """
  end

  def banner(%{task: %{state: :opening}} = assigns) do
    ~H"""
    <section
      class="mk-in rounded-2xl border border-[#dcdaf7] bg-[#faf9ff] px-[18px] py-3.5"
      data-testid="job-banner"
      data-state="opening"
    >
      <div class="flex flex-wrap items-center gap-3">
        <span class="mk-pulse-i flex size-9 flex-none items-center justify-center rounded-[11px] bg-[#eeedfb] text-[#4f4bcc]">
          <Components.glyph name="code" size={18} />
        </span>
        <div class="min-w-0 flex-[1_1_380px]">
          <div class={title()}>{gettext("Its branch may be pushed now")}</div>
          <div class={text()} data-testid="job-pusher">{to_push(@task, @pusher)}</div>
        </div>
        <Components.action_button
          :if={@may_run? and @pusher == :runner and @task.push != nil}
          phx-click="job_push_again"
          data-testid="job-push-again"
        >
          {gettext("Let it push again")}
        </Components.action_button>
      </div>
      <div :if={match?({:ok, _command}, @push)} class="mt-3">
        <Components.drawer_code
          id="job-push"
          title={gettext("In the folder of its commits")}
          code={elem(@push, 1)}
        />
      </div>
      <div :if={match?({:error, _why}, @push)} class={text()} data-testid="job-push-missing">
        {elem(@push, 1)}
      </div>
    </section>
    """
  end

  def banner(%{task: %{state: :waiting}} = assigns) do
    ~H"""
    <section
      class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-[#f0e1b8] bg-[#fffdf6] px-[18px] py-3.5"
      data-testid="job-banner"
      data-state="waiting"
    >
      <span class="mk-pulse-a flex size-9 flex-none items-center justify-center rounded-[11px] bg-[#fbf0e3] text-[#8a5a00]">
        <Components.glyph name="user" size={18} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={title()}>
          {(@ask && gettext("It asks: {$what}", what: @ask.request.text)) ||
            gettext("It waits for a person")}
        </div>
        <div class={text()}>
          {@ask && @ask.request.why}
          <span :if={@ask && !@ask.mine?}>
            {gettext(
              "Whoever may change the coding agents of this site can answer, and who made the task."
            )}
          </span>
        </div>
      </div>
      <span
        :if={@ask}
        class={[
          "rounded-[20px] bg-[#fdf3dc] px-2.5 py-1 text-[11px] font-bold text-[#8a5a00]",
          Components.mono_font()
        ]}
      >
        {gettext("asked {$when}", when: WorkflowParts.ago(@ask.request.inserted_at))}
      </span>
    </section>
    """
  end

  def banner(%{task: %{state: :failed}} = assigns) do
    assigns = assign(assigns, :shown, failure(assigns.task, assigns.round))

    ~H"""
    <section
      class="rounded-2xl border border-[#f0d5dc] bg-[#fdf4f6] px-[18px] py-4"
      data-testid="job-banner"
      data-state="failed"
    >
      <div class="flex flex-wrap items-start gap-3">
        <span class="flex size-9 flex-none items-center justify-center rounded-[11px] bg-[#fbe3e8] text-[#a23a52]">
          <Components.glyph name="warn" size={18} />
        </span>
        <div class="min-w-0 flex-[1_1_380px]">
          <div class={title()}>{failed(@task)}</div>
          <div class={text()}>
            {failed_text(@task, @round)}
          </div>
          <div :if={@task.kind == :step} class={text()} data-testid="job-step-over">
            {gettext("The run of its workflow went on without it, so it can't start again here.")}
          </div>
        </div>
        <Components.action_button
          :if={@may_run? and @task.kind == :factory}
          class="border-[#f0d5dc]!"
          phx-click="job_open"
          phx-value-part="hint"
          data-testid="job-banner-act"
        >
          {gettext("Run it again with a hint")}
        </Components.action_button>
      </div>
      <Components.dark_block
        :if={@shown}
        class="mt-3 rounded-xl px-[13px] py-[11px]"
        data-testid="job-failure"
      >
        <div class="text-[10.5px] font-bold text-[#f08aa0]">{ChecksWords.shown_title(@shown)}</div>
        <div
          class={[
            Components.mono_font(),
            "mt-1.5 max-h-[260px] overflow-y-auto text-[11.5px] leading-[1.6] whitespace-pre-wrap text-[#e8e6f0] [overflow-wrap:anywhere]"
          ]}
          phx-no-format
        >{Enum.join(@shown.lines, "\n")}</div>
      </Components.dark_block>
    </section>
    """
  end

  def banner(assigns) do
    assigns = assign(assigns, :says, assigns.task |> says() |> held(assigns))

    ~H"""
    <section
      class={[
        "mk-in flex flex-wrap items-center gap-3 rounded-2xl border px-[18px] py-[13px]",
        @says.box
      ]}
      data-testid="job-banner"
      data-state={@task.state}
    >
      <span class={["flex size-9 flex-none items-center justify-center rounded-[11px]", @says.tile]}>
        <Components.glyph name={@says.icon} size={18} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={title()}>{@says.title}</div>
        <div class={text()}>
          {@says.text}
          <.link
            :if={@may_write? && @says[:fix]}
            navigate={@says.fix.path}
            class="font-bold text-[#4f4bcc] no-underline"
            data-testid="job-fix"
          >
            {@says.fix.label}
          </.link>
        </div>
      </div>
      <Components.action_button
        :if={
          @says[:act] &&
            ((@says.event == "job_open" && @may_run?) || (@says.event != "job_open" && @may_write?))
        }
        phx-click={@says.event}
        phx-value-part={@says[:part]}
        data-testid="job-banner-act"
      >
        {@says.act}
      </Components.action_button>
    </section>
    """
  end

  defp title,
    do: [
      "text-[15px] font-semibold text-[#17161a] [overflow-wrap:anywhere]",
      Components.space_font()
    ]

  defp text,
    do:
      "mt-[3px] text-[12.5px] font-medium leading-[1.55] text-[#5c5a54] [overflow-wrap:anywhere]"

  defp side(%{turn: turn}) when turn > 0, do: gettext("turn {$number}", number: turn)
  defp side(%{last_call_at: at}), do: gettext("heard {$when}", when: WorkflowParts.ago(at))

  defp to_push(%{outside: false}, :person),
    do:
      gettext(
        "A person said yes. The server runner never pushes, so a person does. The site opens the pull request when the branch holds what it checked."
      )

  defp to_push(_task, :person),
    do:
      gettext(
        "A person said yes. The work came from outside, so a person pushes it. The site opens the pull request when the branch holds what it checked."
      )

  defp to_push(%{push: :failed} = task, :runner),
    do:
      gettext(
        "{$machine} could not push it: {$why} Push it with this command, or let it push again.",
        machine: task.machine.name,
        why: task.push_why
      )

  defp to_push(%{push: :done} = task, :runner),
    do:
      gettext(
        "{$machine} says that it pushed. The site opens the pull request when the branch holds what it checked.",
        machine: task.machine.name
      )

  defp to_push(task, :runner),
    do:
      gettext(
        "A person said yes. {$machine} pushes the branch in a moment, or you do. The site opens the pull request when the branch holds what it checked.",
        machine: task.machine.name
      )

  defp to_push(task, :not_named),
    do:
      gettext(
        "{$machine} may not push to {$repository}: its owner names such repositories in the settings of its runner. A person pushes it with this command.",
        machine: task.machine.name,
        repository: task.repository
      )

  defp to_push(task, _its_agent),
    do:
      gettext(
        "A person said yes. {$who} pushes the branch at its next call, or you do. The site opens the pull request when the branch holds what it checked.",
        who: TaskWords.worker(task)
      )

  defp failed_text(%{stage: :pull_request, stopped_why: why}, _round), do: why

  defp failed_text(task, round),
    do:
      ChecksWords.note(round) || task.stopped_why || gettext("A check of the server still fails.")

  defp failed(%{stage: :pull_request}), do: gettext("No pull request was opened")
  defp failed(%{fix_round: 0}), do: gettext("It stopped. A person takes over.")

  defp failed(%{fix_round: rounds}) do
    gettext(
      ".input {$count :number}\n.match $count\none {{It stopped after one fix round. A person takes over.}}\n* {{It stopped after {$count} fix rounds. A person takes over.}}",
      count: rounds
    )
  end

  defp failure(task, round) do
    case task |> ChecksWords.rows(round) |> ChecksWords.shown() do
      %{lines: [_one | _more]} = shown -> shown
      _nothing_to_show -> nil
    end
  end

  # A runner starts the agent itself, so nobody has to pull it.
  defp held(says, %{held: {:runner, machine}, task: %{given_back_why: nil}}),
    do: %{
      says
      | text:
          gettext(
            "{$name} takes it by itself in a few seconds. You can also give it to another one.",
            name: machine.name
          )
    }

  defp held(says, %{held: {:waits, _machine} = held, task: %{given_back_why: nil} = task}),
    do:
      Map.merge(says, %{
        text: MachineWords.held(held, task.site_id),
        fix: MachineWords.fix(held)
      })

  # Why it was given back is said already.
  defp held(says, %{held: {:nobody, %{why: :given_back}}}), do: says

  defp held(says, %{held: {:nobody, _why} = held, task: %{site_id: site_id}}),
    do: Map.merge(says, %{text: MachineWords.held(held, site_id), fix: MachineWords.fix(held)})

  defp held(says, %{held: {:closed, _opens} = held, task: %{site_id: site_id}}),
    do: %{says | text: MachineWords.held(held, site_id) <> " " <> says.text}

  defp held(says, _one_may_take_it), do: says

  defp says(%{state: :ready} = task),
    do: %{
      box: "border-dashed border-[#cfcdc6] bg-white",
      tile: "bg-[#f2f1ec] text-[#5c5a54]",
      icon: "inbox",
      title: gettext("Nobody took it yet"),
      text: ready(task),
      act: gettext("Give it to an agent"),
      event: "job_open",
      part: "give"
    }

  defp says(%{state: :claimed} = task),
    do: %{
      box: "border-[#dcdaf7] bg-[#faf9ff]",
      tile: "bg-[#eeedfb] text-[#4f4bcc]",
      icon: "clock",
      title:
        gettext("Claimed {$when} by {$who}",
          when: WorkflowParts.ago(task.claimed_at),
          who: TaskWords.worker(task)
        ),
      text: claimed(task),
      act: gettext("Free it"),
      event: "job_free"
    }

  defp says(%{state: :done, run_stopped?: true} = task),
    do:
      Map.merge(stopped(task), %{
        title: gettext("Stopped by its workflow"),
        text:
          gettext("Its agent was done, and then the run was stopped, so nothing goes on with it.")
      })

  defp says(%{state: :done} = task),
    do: %{
      box: "border-[#cfe9dc] bg-[#f3f8f4]",
      tile: "bg-[#e9f6ef] text-[#177a53]",
      icon: "check",
      title: done(task),
      text: done_text(task)
    }

  defp says(%{state: :stopped, taken_over: true} = task),
    do:
      Map.merge(stopped(task), %{
        title:
          gettext("{$who} goes on with it by hand",
            who: task.stopped_by_text || gettext("A person")
          ),
        text: gettext("Its agent is done with it. What it tried is kept.")
      })

  defp says(%{state: :stopped, kind: :step} = task),
    do:
      Map.merge(stopped(task), %{
        title:
          if(task.stopped_by_id,
            do: gettext("Stopped by {$who}", who: task.stopped_by_text || gettext("a person")),
            else: gettext("Stopped by its workflow")
          ),
        text:
          gettext(
            "The run of its workflow went on without it, so it can't start again here. The reason: {$why}",
            why: task.stopped_why
          )
      })

  defp says(%{state: :stopped, kind: :eval, stopped_by_id: nil} = task),
    do:
      Map.merge(stopped(task), %{title: gettext("Stopped by its suite"), text: task.stopped_why})

  defp says(%{state: :stopped} = task),
    do:
      Map.merge(stopped(task), %{
        title: gettext("Stopped by {$who}", who: task.stopped_by_text || gettext("a person")),
        text: task.stopped_why
      })

  # The run of a workflow's step went on without it, so only a task of its own starts again.
  defp stopped(%{kind: :factory}),
    do: Map.merge(stopped(nil), %{act: gettext("Run it again"), event: "job_open", part: "again"})

  defp stopped(_step),
    do: %{
      box: "border-[#e4e2dc] bg-[#f7f6f3]",
      tile: "bg-[#f2f1ec] text-[#5c5a54]",
      icon: "stop"
    }

  defp ready(%{machine: nil, outside: true}),
    do:
      gettext(
        "Its work comes from outside, so it waits for a machine with a strict sandbox. You can give it to one machine yourself: that is your yes for this task."
      )

  defp ready(%{machine: %{name: name}}),
    do:
      gettext(
        "It waits for {$name}: its agent takes it at its next call. You can also give it to another one.",
        name: name
      )

  defp ready(%{given_back_why: why}) when is_binary(why),
    do:
      gettext(
        "Its agent gave it back: {$why} It is not offered to that machine again until you give it to an agent.",
        why: why
      )

  defp ready(%{agent: nil}),
    do:
      gettext(
        "Any agent that is connected through the hub may claim it. You can also give it to one."
      )

  defp ready(task),
    do:
      gettext("Any {$agent} that is connected through the hub may claim it.",
        agent: MachineWords.agent(task)
      )

  defp claimed(task) do
    case silent?(task) do
      true ->
        silence(task)

      false ->
        gettext(
          "The agent reads the work first. It says here what it does. You can free the task for another agent."
        )
    end
  end

  defp silence(task) do
    gettext(
      "Its agent last spoke {$when}, so nothing moves. A claim ends by itself after {$minutes} minutes of silence. You can free the task for another agent, or take it over.",
      when: WorkflowParts.ago(task.last_call_at),
      minutes: CodingTask.quiet_minutes()
    )
  end

  defp done(%{pull_request: address}) when is_binary(address),
    do: gettext("Its pull request is open")

  defp done(_task), do: gettext("Done")

  defp done_text(%{pull_request: address}) when is_binary(address),
    do: gettext("What was pushed is what the server checked. A person merges it.")

  defp done_text(%{repository: nil}),
    do: gettext("Its agent handed in what was asked for. The answer stands below.")

  defp done_text(%{kind: :step}),
    do:
      gettext(
        "The checks of the server passed, and its workflow goes on with the branch. Nothing is pushed yet."
      )

  defp done_text(%{kind: :eval}),
    do:
      gettext(
        "The checks of the server passed. It was a try for Evals, so its branch goes nowhere."
      )

  defp done_text(_task),
    do:
      gettext(
        "The checks of the server passed. No workflow follows it, so a person opens the pull request."
      )
end
