# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.JobPress do
  @moduledoc """
  What a person does with one coding task on its page (#70): `press/3` answers a button of
  `MishkaAutomationWeb.Coding.JobHead` or of a tab, `undo/2` the Undo of a toast, `saved/2` a form, and
  `window/1` draws the windows "Give it to an agent" and "Run it again", with a hint
  (`MishkaAutomation.Coding.Tasks.JobForm`). The page holds the `task` and reads it again after each.

  The policies of `MishkaAutomation.CodingTask` decide; the page only hides what a person may not press.

  ## Test ids

  `job-form-window`, `job-form-save`, `job-request-drawer`, `job-request-approve`,
  `job-request-refuse`, `job-request-words`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Job
  alias MishkaAutomation.Coding.Tasks.JobForm
  alias MishkaAutomation.CodingTask
  alias MishkaAutomationWeb.Coding.{AsksCard, JobHead, JobWords, Parts, TaskChoices, TaskWords}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.Toast

  @window "job-form-window"
  @drawer "job-request-drawer"

  @doc "What the page starts with."
  @spec attach(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def attach(socket),
    do:
      assign(socket,
        part: nil,
        form_starts: %{},
        request: nil,
        form_round: 0,
        say_round: 0,
        most: Job.step()
      )

  @doc "The press of a button; nil for one that is not of this module, or not for this person."
  @spec press(String.t(), map(), Phoenix.LiveView.Socket.t()) ::
          Phoenix.LiveView.Socket.t() | nil
  def press("job_more", _params, socket), do: update(socket, :most, &(&1 + Job.step()))

  def press("job_request_open", %{"id" => id}, socket) when is_binary(id),
    do: socket |> assign(:request, id) |> Windows.open(@drawer, :drawer)

  def press("ask_" <> _what = event, params, socket), do: AsksCard.press(event, params, socket)

  # What has an agent or a machine work asks for a role in the project too (`CodingTask`'s policies).
  def press(event, _params, %{assigns: %{may_run?: false}})
      when event in ~w(job_open job_push_again),
      do: nil

  def press(event, params, %{assigns: %{may_write?: true, task: task}} = socket),
    do: change(event, params, task, socket)

  def press(_event, _params, _socket), do: nil

  defp change("job_open", %{"part" => part}, task, socket) when part in ~w(give hint again),
    do: socket |> assign(part: part, form_starts: starts(task, part)) |> Windows.open(@window)

  defp change("job_stop", _params, task, socket) do
    confirm = [
      title: gettext("Stop this task?"),
      body: stop(task),
      tone: :danger,
      confirm_label: gettext("Stop the task"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("The issue was fixed by hand"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, task, "job_stopped")
  end

  defp change("job_stopped", %{"reason" => why}, task, socket) do
    undo = if task.kind == :factory, do: [undo: :job_go_on], else: []
    did(socket, task, :stop, %{why: why}, :warn, gettext("The task was stopped."), undo)
  end

  defp change("job_free", _params, task, socket) do
    confirm = [
      title: gettext("Free this task?"),
      body:
        gettext("The claim of {$who} ends, and the task is ready for any agent again.",
          who: TaskWords.worker(task)
        ),
      confirm_label: gettext("Free it")
    ]

    Ask.ask(socket, confirm, task, "job_freed")
  end

  # The Undo gives it to an agent again, which asks for the role.
  defp change("job_freed", _params, task, socket) do
    undo = if socket.assigns.may_run?, do: [undo: {:job_give_back, task.machine_id}], else: []
    did(socket, task, :free, %{}, :ok, gettext("The task is ready again."), undo)
  end

  defp change("job_take", _params, task, socket) do
    confirm = [
      title: gettext("Take this task over?"),
      body: JobWords.taken_over(task),
      confirm_label: gettext("Take it over")
    ]

    Ask.ask(socket, confirm, task, "job_taken")
  end

  defp change("job_taken", _params, task, socket),
    do: did(socket, task, :take_over, %{}, :ok, gettext("The task is yours."))

  defp change("job_push_again", _params, task, socket),
    do: did(socket, task, :push_again, %{}, :ok, gettext("Its machine is told to push again."))

  defp change(_event, _params, _task, _socket), do: nil

  defp stop(%{kind: :step}) do
    gettext(
      "The agent hears it at its next call. The step of the workflow ends as stopped and its run goes on without this task, so a stop cannot be taken back and the task can't run again here."
    )
  end

  defp stop(%{repository: nil}) do
    gettext(
      "The agent hears it at its next call. Its log is kept, so a person or a new attempt can go on from there."
    )
  end

  defp stop(_task) do
    gettext(
      "The agent hears it at its next call. Its branch and its log are kept, so a person or a new attempt can go on from there."
    )
  end

  @doc "The Undo of a toast this module pushed; nil for another."
  @spec undo(term(), Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t() | nil
  def undo(:job_go_on, %{assigns: %{task: task}} = socket),
    do: did(socket, task, :undo_stop, %{}, :ok, gettext("The task goes on."))

  # The task waits for the machine it had: the agent there takes it again at its next call.
  def undo({:job_give_back, machine_id}, %{assigns: %{task: task}} = socket) do
    did(
      socket,
      task,
      :give,
      %{machine_id: machine_id},
      :ok,
      gettext("The task waits for that machine again.")
    )
  end

  def undo(_another, _socket), do: nil

  defp did(socket, task, action, params, tone, text, opts \\ []) do
    case CodingTask.change(task, action, params, socket.assigns.current_user) do
      {:ok, _task} ->
        Toast.push(socket, tone, text, opts)

      {:error, _error} ->
        Toast.push(
          socket,
          :error,
          gettext("Nothing was changed. The task may have changed meanwhile.")
        )
    end
  end

  @doc "A form was saved: its window closes, or its field is empty again."
  @spec saved(Phoenix.LiveView.Socket.t(), JobForm.t()) :: Phoenix.LiveView.Socket.t()
  def saved(socket, %{part: :say}) do
    socket
    |> update(:say_round, &(&1 + 1))
    |> Toast.push(:ok, gettext("Sent. The agent reads it at its next call."))
  end

  def saved(socket, %{part: :give}) do
    socket
    |> cancelled()
    |> Toast.push(:ok, gettext("Given. Its agent takes the task at its next call."))
  end

  def saved(socket, %{part: :again, hint: nil}) do
    socket
    |> cancelled()
    |> Toast.push(:ok, gettext("It is ready for a new attempt."))
  end

  def saved(socket, _hinted) do
    socket
    |> cancelled()
    |> Toast.push(
      :ok,
      gettext("It is ready for a new attempt. Its next agent reads your hint first.")
    )
  end

  @doc "The window of a form was closed."
  @spec cancelled(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def cancelled(socket) do
    socket
    |> Windows.close(@window)
    |> assign(:part, nil)
    |> update(:form_round, &(&1 + 1))
  end

  defp given(%{outside: true}),
    do:
      gettext(
        "Its work comes from outside. Read it below before you name a machine without a strict sandbox: naming it is your yes for this one task."
      )

  defp given(_task),
    do: gettext("It waits for that agent alone, which takes it at its next call.")

  attr(:part, :string, default: nil)
  attr(:starts, :map, required: true, doc: "`starts/2`'s, from when it was opened")
  attr(:round, :integer, required: true)
  attr(:task, :map, required: true)
  attr(:user, :map, required: true)

  @doc "The window of the form `part`; nothing while it is nil."
  def window(assigns) do
    assigns = assign(assigns, form_id: "job-form-#{assigns.round}", resource: JobForm)

    ~H"""
    <UIAdapter.window
      :if={@part}
      id="job-form-window"
      icon={(@part == "give" && "bot") || "refresh"}
      title={title(@part, @task)}
      sub={
        (@part == "give" && given(@task)) ||
          gettext("A new attempt starts from the kept branch, with its fix rounds again.")
      }
      request_close={Windows.ask_close("job-form-window")}
      class="sm:w-[min(640px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@starts}
      />
      <div
        :if={@part == "give" && @task.outside}
        class="mt-4 border-t border-[#f0efea] pt-4"
        data-testid="job-give-work"
      >
        <Components.drawer_section title={gettext("The work")}>
          <Parts.written task={@task} id="job-give-input" />
          <Components.action_button
            :if={JobHead.web?(@task.source)}
            class="mt-3"
            icon="ext"
            href={@task.source}
            target="_blank"
            rel="noopener noreferrer"
            data-testid="job-give-source"
          >
            {gettext("Open the source")}
          </Components.action_button>
        </Components.drawer_section>
      </div>
      <:footer>
        <Components.action_button phx-click={Windows.ask_close("job-form-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          phx-disable-with={gettext("Saving…")}
          data-testid="job-form-save"
        >
          {(@part == "give" && gettext("Give it")) || gettext("Start the attempt")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  defp title("give", task), do: gettext("Give \"{$title}\" to an agent", title: task.title)
  defp title("hint", _task), do: gettext("Run it again with a hint")
  defp title(_again, _task), do: gettext("Run it again")

  @doc """
  What `MishkaAutomation.Coding.Tasks.JobForm` opens with, for its `part`. For a task any agent may take,
  "Give it to an agent" picks one a machine of its project runs. One read.
  """
  @spec starts(CodingTask.t(), String.t()) :: map()
  def starts(task, "give"),
    do: Map.put(of(task, "give"), :agent, task.agent || TaskChoices.paired_agent(task))

  def starts(task, part), do: of(task, part)

  defp of(task, part),
    do: %{task_id: task.id, site_id: task.site_id, part: part, outside: task.outside}

  attr(:request, :map, default: nil)

  attr(:card_id, :string,
    default: nil,
    doc: "its card in Decisions, when the reader may answer it"
  )

  attr(:task, :map, required: true)

  @doc "The drawer of one request: why it was asked, and what came back."
  def drawer(assigns) do
    ~H"""
    <UIAdapter.drawer
      id="job-request-drawer"
      title={(@request && @request.text) || ""}
      sub={gettext("A request of {$who}", who: TaskWords.worker(@task))}
      icon="key"
    >
      <div :if={@request} class="flex flex-col gap-4">
        <Components.drawer_section :if={@request.why} title={gettext("Why it asked")}>
          <p class="m-0 text-[12.5px] font-medium leading-[1.6] text-[#3a382f] [overflow-wrap:anywhere]">
            {@request.why}
          </p>
        </Components.drawer_section>
        <Components.drawer_section title={gettext("Facts")}>
          <Components.drawer_rows
            rows={JobWords.request_rows(@request, @task)}
            mono={[gettext("Branch")]}
          />
        </Components.drawer_section>
        <Components.drawer_section :if={@request.note} title={gettext("What the person wrote")}>
          <Components.drawer_note tone={:warn}>{@request.note}</Components.drawer_note>
        </Components.drawer_section>
      </div>
      <:actions>
        <Components.action_button
          :if={@card_id && @request.wants == :words}
          variant={:primary}
          navigate={Routes.decisions_path(@card_id)}
          data-testid="job-request-words"
        >
          {gettext("Answer in Decisions")}
        </Components.action_button>
        <Components.action_button
          :if={@card_id && @request.wants == :yes}
          variant={:danger_outline}
          phx-click="ask_refuse"
          phx-value-id={@request.id}
          data-testid="job-request-refuse"
        >
          {gettext("Refuse")}
        </Components.action_button>
        <Components.action_button
          :if={@card_id && @request.wants == :yes}
          variant={:primary}
          phx-click="ask_approve"
          phx-value-id={@request.id}
          data-testid="job-request-approve"
        >
          {gettext("Approve once")}
        </Components.action_button>
      </:actions>
    </UIAdapter.drawer>
    """
  end
end
