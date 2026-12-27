# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.NewTask do
  @moduledoc """
  The window "New task" of the page Coding agents (#40), over
  `MishkaAutomation.Coding.Tasks.TaskForm`. The page keeps `tasking`, the defaults of an open window
  or nil.

  ## Test ids

  `coding-task-window`, `coding-task-save`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Coding.Machines.Open
  alias MishkaAutomation.Coding.Tasks.TaskForm
  alias MishkaAutomationWeb.Coding.{MachineWords, Pairing, TaskChoices}
  alias MishkaAutomationWeb.{Components, Pickers, Routes, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast

  @window "coding-task-window"

  @doc "What a page starts with."
  @spec attach(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def attach(socket), do: assign(socket, :tasking, nil)

  @doc "The press of \"New task\"; any other answers nil."
  @spec press(String.t(), map(), Phoenix.LiveView.Socket.t()) ::
          Phoenix.LiveView.Socket.t() | nil
  def press("task_new", _params, %{assigns: %{current_user: user}} = socket) do
    case Pairing.may_write?(user) do
      true -> socket |> assign(:tasking, defaults(user)) |> Windows.open(@window)
      false -> socket
    end
  end

  def press(_event, _params, _socket), do: nil

  # A master on All sites picks the site first, so nothing of one is offered.
  defp defaults(%{site_id: nil}),
    do: %{rounds: Coding.settings(nil).rounds, checks: TaskChoices.usual_checks()}

  defp defaults(%{site_id: site_id} = user) do
    works = Open.projects(site_id)
    project = Pickers.default_project(user, site_id, works, &Pickers.run_projects/2)

    %{
      site_id: site_id,
      works: works,
      connected: TaskChoices.connected(site_id),
      project_id: project && project.id,
      workflow_id: newest(user),
      rounds: Coding.settings(site_id).rounds,
      checks: TaskChoices.usual_checks()
    }
  end

  @doc "A master on All sites picked `site_id` in the open window: what the form says of its site is of that one."
  @spec on_site(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def on_site(%{assigns: %{tasking: %{} = tasking}} = socket, site_id) do
    offers = %{works: Open.projects(site_id), connected: TaskChoices.connected(site_id)}
    assign(socket, :tasking, Map.merge(tasking, offers))
  end

  def on_site(socket, _site_id), do: socket

  # The workflow the form starts with: the last one made of those it offers.
  defp newest(%{site_id: site_id} = user) do
    MishkaAutomation.Workflow
    |> TaskChoices.factory(site_id)
    |> Ash.Query.select([:id])
    |> Ash.Query.sort(id: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one(actor: user, tenant: site_id)
    |> case do
      {:ok, %{id: id}} -> id
      _none_or_not_allowed -> nil
    end
  end

  @doc "The task was made, or the run of a workflow started: the window closes, and the toast leads to it."
  @spec made(Phoenix.LiveView.Socket.t(), TaskForm.t()) :: Phoenix.LiveView.Socket.t()
  def made(socket, %TaskForm{run: %{id: id}}) do
    socket
    |> cancelled()
    |> Toast.push(
      :ok,
      gettext("The workflow started. Its task shows on the floor when an agent is asked."),
      navigate: Routes.run_path(id),
      link_label: gettext("Open the run")
    )
  end

  def made(%{assigns: %{current_user: user}} = socket, %TaskForm{task: task}) do
    socket
    |> cancelled()
    |> Toast.push(:ok, task |> Open.next(reader: user) |> comes(task),
      navigate: Routes.coding_job_path(task.id),
      link_label: gettext("Open it")
    )
  end

  defp comes(nil, _task), do: gettext("The task was created and waits to be pulled.")

  defp comes({:runner, machine}, _task),
    do:
      gettext("The task was created. {$name} takes it by itself in a few seconds.",
        name: machine.name
      )

  defp comes(kept, task),
    do:
      gettext("The task was created and waits. {$why}",
        why: MachineWords.held(kept, task.site_id)
      )

  @doc "Drops `tasking`, whether the task was made or not."
  @spec cancelled(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def cancelled(socket), do: socket |> Windows.close(@window) |> assign(:tasking, nil)

  attr(:tasking, :map, default: nil)
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  @doc "Draws nothing while `tasking` is nil, so each opening starts a fresh form."
  def window(assigns) do
    assigns = assign(assigns, form_id: "coding-task-form-#{assigns.round}", resource: TaskForm)

    ~H"""
    <UIAdapter.window
      :if={@tasking}
      id="coding-task-window"
      icon="git"
      title={gettext("New task")}
      sub={
        gettext(
          "One piece of work for an agent. On a repository it has its own branch, and only checks on the server can pass it."
        )
      }
      request_close={Windows.ask_close("coding-task-window")}
      class="sm:w-[min(800px,calc(100vw-48px))]"
      steady
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        defaults={@tasking}
        notify_dirty
      />
      <:footer>
        <span class="min-w-0 flex-1 basis-[220px] text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            "Nothing is pushed or merged without a person. The task shows on the floor at once."
          )}
        </span>
        <Components.action_button phx-click={Windows.ask_close("coding-task-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="coding-task-save"
        >
          {gettext("Create the task")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
