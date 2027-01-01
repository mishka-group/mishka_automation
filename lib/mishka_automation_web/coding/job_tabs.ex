# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.JobTabs do
  @moduledoc """
  Three tabs of the page of one coding task (#70, design board Task), parts of
  `automation.agents.job` (`MishkaAutomation.Hooks.JobPage`): `overview/1`, `talk/1` and `approvals/1`. Each
  is given the task as `record` and what `MishkaAutomation.Coding.Job` read as `context.job`.

  ## Test ids

  `job-log`, `job-work`, `job-work-link`, `job-copy-branch`, `job-handed-in`, `job-file`, `job-facts`,
  `job-machine`, `job-skill`, `job-lesson`, `job-lessons-all`, `job-maker`, `job-workspace`, `job-host`, `job-talk`, `job-said` (with `data-side`),
  `job-earlier`, `job-say`, `job-say-send`, `job-say-note`, `job-requests`, `job-request`,
  `job-no-requests`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Coding, Plugins}
  alias MishkaAutomation.Coding.Tasks.{JobForm, Skills}
  alias MishkaAutomation.Coding.Workspace
  alias MishkaAutomationWeb.Coding.{JobHead, JobPress, JobWords, Parts, TaskParts, TaskWords}
  alias MishkaAutomationWeb.{Components, Design, PersonLink, Routes}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCoreWeb.Live.Admin.LivePage
  alias Phoenix.LiveView.JS

  @form "job-say-"
  # The lessons the Overview shows before "Show all".
  @first 10

  @doc "What the ids of the form under the conversation start with."
  @spec form() :: String.t()
  def form, do: @form

  ## Overview

  @doc "The Overview tab."
  def overview(assigns) do
    ~H"""
    <div class="grid grid-cols-[minmax(0,1.55fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1">
      <div class="flex min-w-0 flex-col gap-4">
        <Components.block
          title={gettext("What it is doing")}
          sub={gettext("The log of this task. New lines arrive as its agent works.")}
          testid="job-log"
        >
          <:actions><Components.pill entry={live(@record)} /></:actions>
          <TaskParts.log
            lines={@context.job.lines}
            moving?={TaskWords.moving?(@record)}
            class="min-h-[250px]!"
          />
        </Components.block>
        <.handed_in :if={@record.answer || @record.output} task={@record} />
        <.work task={@record} />
      </div>
      <div class="flex min-w-0 flex-col gap-4">
        <.facts task={@record} viewer={@context.actor} lessons={@context.job.lessons} />
        <.workspace :if={@record.repository} task={@record} />
      </div>
    </div>
    """
  end

  defp live(%{state: :waiting}), do: live(:warn, gettext("Waiting"), nil)

  defp live(task) do
    case TaskWords.moving?(task) do
      true -> live(:ok, gettext("Live"), "mk-pulse-g")
      false -> live(:mute, gettext("Not moving"), nil)
    end
  end

  defp live(tone, label, pulse),
    do: tone |> Design.tone() |> Map.merge(%{label: label, pulse: pulse})

  attr(:task, :map, required: true)

  defp handed_in(assigns) do
    ~H"""
    <Components.block title={gettext("What its agent handed in")} testid="job-handed-in">
      <div class="flex flex-col gap-3 px-5 pb-5">
        <p
          :if={@task.answer}
          class="m-0 whitespace-pre-wrap text-[13px] font-medium leading-[1.6] text-[#3a382f] [overflow-wrap:anywhere]"
          phx-no-format
        >{@task.answer}</p>
        <Components.drawer_code
          :if={@task.output not in [nil, %{}]}
          id="job-output"
          title={gettext("Its values")}
          code={Parts.json(@task.output)}
        />
        <Components.drawer_code
          :for={file <- @task.files}
          id={"job-file-#{file.id}"}
          title={file.name}
          code={file.text}
        />
      </div>
    </Components.block>
    """
  end

  attr(:task, :map, required: true)

  defp work(assigns) do
    assigns = assign(assigns, :link, web_source(assigns.task))

    ~H"""
    <Components.block title={gettext("The work")} sub={TaskWords.from(@task)} testid="job-work">
      <div class="px-5 pb-5">
        <Parts.written task={@task} id="job-input-code" />
        <div
          :if={fields = @task.output_shape["fields"]}
          class="mt-3 flex flex-wrap items-center gap-1.5"
          data-testid="job-asked"
        >
          <span class="text-[11.5px] font-medium text-[#6f6d68]">{gettext("Its answer has")}</span>
          <Components.chip :for={field <- fields}>{field["label"]}</Components.chip>
        </div>
        <div :if={@link || @task.branch} class="mt-3 flex flex-wrap gap-2">
          <Components.action_button
            :if={@link}
            icon="ext"
            href={@link}
            target="_blank"
            rel="noopener noreferrer"
            data-testid="job-work-link"
          >
            {gettext("Open the source")}
          </Components.action_button>
          <Components.action_button
            :if={@task.branch}
            icon="copy"
            phx-click={LivePage.copy(@task.branch)}
            data-testid="job-copy-branch"
          >
            {gettext("Copy the branch name")}
          </Components.action_button>
        </div>
      </div>
    </Components.block>
    """
  end

  defp web_source(%{source: source}), do: if(JobHead.web?(source), do: source)

  attr(:task, :map, required: true)
  attr(:viewer, :map, required: true)
  attr(:lessons, :list, required: true)

  defp facts(assigns) do
    assigns = assign(assigns, :first, @first)

    ~H"""
    <Components.block title={gettext("Facts")} testid="job-facts">
      <div class="px-5 pb-3.5">
        <.fact :if={@task.repository} name={gettext("Repository")} mono>{@task.repository}</.fact>
        <.fact :if={@task.source} name={gettext("Comes from")}>{@task.source}</.fact>
        <.fact :if={@task.branch} name={gettext("Branch")} mono>{@task.branch}</.fact>
        <.fact name={gettext("Agent")}>{JobWords.agent(@task)}</.fact>
        <.fact :if={@task.skills != []} name={gettext("Skills")}>
          <.link
            :for={skill <- Skills.of(@task)}
            navigate={Routes.skill_path(skill.slug, nil, @task.site_id)}
            class="block text-[#4f4bcc] no-underline"
            data-testid="job-skill"
          >
            {gettext("{$skill}, version {$number}", skill: skill.title, number: skill.version)}
          </.link>
        </.fact>
        <.fact :if={@lessons != []} name={gettext("Lessons")}>
          <.lesson :for={lesson <- Enum.take(@lessons, @first)} lesson={lesson} />
          <div :if={length(@lessons) > @first}>
            <div id="job-lessons-rest" class="hidden">
              <.lesson :for={lesson <- Enum.drop(@lessons, @first)} lesson={lesson} />
            </div>
            <button
              id="job-lessons-all"
              type="button"
              class="mt-1 cursor-pointer border-0 bg-transparent p-0 text-[12px] font-bold text-[#4f4bcc]"
              phx-click={JS.show(to: "#job-lessons-rest") |> JS.hide(to: "#job-lessons-all")}
              data-testid="job-lessons-all"
            >
              {gettext("Show all {$count}", count: length(@lessons))}
            </button>
          </div>
        </.fact>
        <.fact name={gettext("Runs on")}>
          <.link
            :if={@task.machine}
            navigate={Routes.machine_path(@task.machine.id)}
            class="text-[#4f4bcc] no-underline"
            data-testid="job-machine"
          >
            {to_string(@task.machine.name)}
          </.link>
          <span :if={is_nil(@task.machine)}>{gettext("No machine yet")}</span>
        </.fact>
        <.fact name={gettext("Created by")}>
          <PersonLink.name
            :if={@task.made_by_id && @task.made_by_text}
            id={@task.made_by_id}
            name={@task.made_by_text}
            viewer={@viewer}
            link_class="text-[#4f4bcc] no-underline"
            data-testid="job-maker"
          />
          <span :if={!(@task.made_by_id && @task.made_by_text)}>{maker(@task)}</span>
        </.fact>
        <.fact :if={@task.vouched_at} name={gettext("Work from outside")}>
          <span data-testid="job-vouched">{JobWords.vouched(@task)}</span>
        </.fact>
        <.fact name={gettext("Started")}>{JobWords.started(@task)}</.fact>
        <.fact name={gettext("Turns")}>{JobWords.turns(@task)}</.fact>
        <.fact name={gettext("Cost so far")}>{JobWords.cost(@task)}</.fact>
        <.fact :if={names = JobWords.refused(@task)} name={gettext("Closed to its sandbox")} mono>
          <span data-testid="job-refused">{names}</span>
        </.fact>
        <.fact :if={@task.repository} name={gettext("Fix rounds")}>
          {gettext("{$used} of {$all} used", used: @task.fix_round, all: @task.rounds)}
        </.fact>
      </div>
    </Components.block>
    """
  end

  attr(:lesson, :map, required: true)

  defp lesson(assigns) do
    ~H"""
    <div class="mb-1 last:mb-0" data-testid="job-lesson">
      <.link
        navigate={Routes.knowledge_note_path(@lesson.note_id)}
        class="line-clamp-2 text-[#4f4bcc] no-underline"
      >
        {@lesson.text}
      </.link>
      <span class="font-medium text-[#6f6d68]">{given(@lesson)}</span>
    </div>
    """
  end

  defp given(%{version: version, reach: reach, sent?: sent?}) do
    said = gettext("Version {$number}, {$place}.", number: version, place: reached(reach))

    if sent?,
      do: said,
      else: said <> " " <> gettext("It was retired or moved since, so its agent is not told it.")
  end

  defp reached(:step), do: gettext("this step")
  defp reached(:workflow), do: gettext("this workflow")
  defp reached(:repository), do: gettext("this repository")
  defp reached(:project), do: gettext("this project")
  defp reached(_site), do: gettext("the whole site")

  defp maker(%{run_id: id}) when is_binary(id), do: gettext("A workflow, by itself")
  defp maker(_task), do: gettext("Somebody who is gone")

  attr(:name, :string, required: true)
  attr(:mono, :boolean, default: false)
  slot(:inner_block, required: true)

  defp fact(assigns) do
    ~H"""
    <div class="flex items-baseline justify-between gap-3.5 border-t border-[#f0efea] py-[9px]">
      <span class="flex-none text-xs font-medium text-[#6f6d68]">{@name}</span>
      <span class={[
        "min-w-0 text-right text-[12.5px] font-bold text-[#17161a] [overflow-wrap:anywhere]",
        @mono && Components.mono_font()
      ]}>
        {render_slot(@inner_block)}
      </span>
    </div>
    """
  end

  attr(:task, :map, required: true)

  # The checks of the task run in this box, whoever's machine its agent works on.
  defp workspace(assigns) do
    key = Coding.settings(assigns.task.site_id).box
    box = :coding_boxes |> Plugins.infos() |> Enum.find(&(&1.key == key))

    assigns =
      assign(assigns,
        box: (box && box.label) || key,
        hosts: Workspace.hosts(assigns.task.site_id)
      )

    ~H"""
    <Components.block
      title={gettext("Its workspace")}
      sub={gettext("Its checks run in a box they cannot leave. This is the list of the site now.")}
      testid="job-workspace"
    >
      <div class="px-5 pb-5">
        <div class="flex flex-wrap gap-[5px]">
          <Components.chip>{@box}</Components.chip>
          <span
            :for={host <- @hosts}
            class="rounded-[20px] border border-[#cfe9dc] bg-[#edf7f1] px-2.5 py-[3px] text-[11px] font-bold text-[#177a53]"
            data-testid="job-host"
          >
            {host}
          </span>
          <span class="rounded-[20px] border border-[#f0d5dc] bg-[#fbeef1] px-2.5 py-[3px] text-[11px] font-bold text-[#a23a52]">
            {gettext("everything else refused")}
          </span>
        </div>
        <div class="mt-[13px] flex flex-col gap-2">
          <div
            :for={{title, text, icon, tile} <- promises(@task)}
            class="flex items-start gap-2.5"
          >
            <span class={["flex size-[26px] flex-none items-center justify-center rounded-lg", tile]}>
              <Components.glyph name={icon} size={13} />
            </span>
            <span class="min-w-0">
              <span class="block text-[12.5px] font-bold text-[#17161a]">{title}</span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">{text}</span>
            </span>
          </div>
        </div>
        <.link
          navigate={Routes.agents_path()}
          class="mt-3 inline-block text-xs font-extrabold text-[#4f4bcc] no-underline"
        >
          {gettext("Workspace rules of the site")}
        </.link>
      </div>
    </Components.block>
    """
  end

  defp promises(task) do
    [
      {gettext("Secrets never enter the box"),
       gettext("The code is fetched outside of it. Inside there is no key and no token."), "key",
       "bg-[#fbf0e3] text-[#8a5a00]"},
      {gettext("A lost machine loses nothing"),
       gettext("The log and the branch are kept here, so another agent can go on."), "loop",
       "bg-[#eeedfb] text-[#4f4bcc]"},
      {rounds(task.rounds), gettext("Then it stops and hands the task to a person."), "warn",
       "bg-[#fbeef1] text-[#a23a52]"}
    ]
  end

  defp rounds(count) do
    gettext(
      ".input {$count :number}\n.match $count\n0 {{No fix round}}\none {{At most one fix round}}\n* {{At most {$count} fix rounds}}",
      count: count
    )
  end

  ## Conversation

  @doc "The Conversation tab, with the field a person writes to the agent in."
  def talk(assigns) do
    %{actor: user, say_round: round, job: job, may_write?: may_write?} = assigns.context

    assigns =
      assign(assigns,
        user: user,
        job: job,
        may_write?: may_write?,
        hears?: JobWords.hears?(assigns.record),
        form_id: @form <> "#{round}",
        form: JobForm
      )

    ~H"""
    <Components.block
      title={gettext("Conversation")}
      sub={
        gettext(
          "What the agent, the server and people said. The agent reads a new message at its next call."
        )
      }
      testid="job-talk"
    >
      <div class="flex flex-col gap-2.5 px-5 pb-4">
        <.earlier :if={@job.more?} />
        <.said :for={one <- @job.talk} one={one} speaker={JobWords.speaker(one, @record, @user)} />
        <Components.list_state
          :if={@job.talk == []}
          status={:empty}
          title={gettext("Nobody said anything yet")}
          text={gettext("What the agent does and what you write to it stands here.")}
          testid="job-talk-none"
        />
      </div>
      <div :if={@may_write?} class="border-t border-[#f0efea] px-5 pt-3.5 pb-5" data-testid="job-say">
        <.live_component
          :if={@hears?}
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={@form}
          current_user={@user}
          submit={:external}
          notify_dirty
          defaults={JobPress.starts(@record, "say")}
        />
        <div class="mt-2 flex items-center gap-2.5">
          <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]" data-testid="job-say-note">
            {if @hears?,
              do: gettext("The agent reads it at its next call. It is kept with the task."),
              else: gettext("You can write again when an agent holds the task.")}
          </span>
          <Components.action_button
            :if={@hears?}
            variant={:primary}
            icon="send"
            type="submit"
            form={@form_id <> "-form"}
            phx-disable-with={gettext("Sending…")}
            data-testid="job-say-send"
          >
            {gettext("Send")}
          </Components.action_button>
        </div>
      </div>
    </Components.block>
    """
  end

  defp earlier(assigns) do
    ~H"""
    <Components.action_button class="self-center" phx-click="job_more" data-testid="job-earlier">
      {gettext("Show the earlier ones")}
    </Components.action_button>
    """
  end

  attr(:one, :map, required: true)
  attr(:speaker, :map, required: true)

  defp said(assigns) do
    ~H"""
    <div
      id={"job-said-#{@one.id}"}
      class={["mk-in flex items-start gap-2.5", @speaker.side == :person && "flex-row-reverse"]}
      data-testid="job-said"
      data-side={@speaker.side}
    >
      <span
        class={["flex size-7 flex-none items-center justify-center rounded-full", @speaker.mark]}
        aria-hidden="true"
      >
        <Components.glyph name={@speaker.icon} size={14} />
      </span>
      <div class={["max-w-[76%] rounded-[13px] border px-3 py-[9px]", bubble(@speaker.side)]}>
        <div class="flex flex-wrap items-baseline gap-x-2">
          <span class="text-xs font-bold text-[#17161a]">{@speaker.who}</span>
          <span class={["text-[10px] text-[#6f6d68]", Components.mono_font()]}>
            {JobWords.said_at(@one)}
          </span>
        </div>
        <div
          class="mt-[3px] whitespace-pre-wrap text-[12.5px] font-medium leading-[1.55] text-[#3a382f] [overflow-wrap:anywhere]"
          phx-no-format
        >{@one.text}</div>
      </div>
    </div>
    """
  end

  defp bubble(:person), do: "border-[#dcdaf7] bg-[#faf9ff]"
  defp bubble(:site), do: "border-[#ecebe6] bg-[#f7faf8]"
  defp bubble(:agent), do: "border-[#ecebe6] bg-white"

  ## Approvals

  @columns "grid grid-cols-[minmax(0,1.6fr)_150px_minmax(0,1fr)_90px] items-center gap-3 max-[640px]:grid-cols-[minmax(0,1fr)_auto]"

  @doc "The Approvals tab: what its agent asked for."
  def approvals(assigns) do
    assigns = assign(assigns, job: assigns.context.job, columns: @columns)

    ~H"""
    <Components.block
      title={gettext("What it asked for")}
      sub={
        gettext(
          "Every permission its agent asked a person for. One yes covers one call on this task."
        )
      }
      testid="job-requests"
    >
      <div
        :if={@job.requests != []}
        class={[
          @columns,
          "border-t border-[#f0efea] bg-[#faf9f6] px-5 py-2 text-[10.5px] font-bold uppercase tracking-[0.08em] text-[#6f6d68] max-[640px]:hidden!"
        ]}
      >
        <span>{gettext("It wanted to")}</span>
        <span>{gettext("Answer")}</span>
        <span>{gettext("By")}</span>
        <span class="text-right">{gettext("When")}</span>
      </div>
      <button
        :for={request <- @job.requests}
        id={"job-request-#{request.id}"}
        type="button"
        class={[
          @columns,
          "mk-row w-full cursor-pointer border-0 border-t border-solid border-[#f0efea] px-5 py-3 text-left",
          (is_nil(request.answer) && "bg-[#fffdf6]") || "bg-white"
        ]}
        phx-click="job_request_open"
        phx-value-id={request.id}
        data-testid="job-request"
      >
        <span class="min-w-0 text-[12.5px] font-bold text-[#17161a] [overflow-wrap:anywhere]">
          {request.text}
        </span>
        <span><Components.pill entry={JobWords.answer(request)} /></span>
        <span class="min-w-0 truncate text-xs font-medium text-[#6f6d68]">
          {JobWords.answered_by(request)}
        </span>
        <span class={["text-right text-[11px] text-[#6f6d68]", Components.mono_font()]}>
          {WorkflowParts.ago(request.inserted_at)}
        </span>
      </button>
      <div :if={@job.more?} class="flex border-t border-[#f0efea] p-3"><.earlier /></div>
      <Components.list_state
        :if={@job.requests == []}
        status={:empty}
        title={gettext("It asked for nothing yet")}
        text={
          gettext("A request shows here when the agent wants to do something it may not do alone.")
        }
        testid="job-no-requests"
      />
    </Components.block>
    """
  end
end
