# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.WorkflowPage do
  @moduledoc """
  One workflow's (#56) own parts, registered on `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`) for the page `automation.workflow` like any other
  extension's, so the page draws ours and theirs the same way:

    * `:tab`: `overview` (10), `runs` (20, its runs in all), `versions` (30, the live version's
      number), `trust` ("Trust and budget", 50), `checks` ("Checks and evals", 55, its eval cases
      that pass of all, `MishkaAutomationWeb.Workflow.Sample.suite_count/1`) and `settings` (60).
      Order 40 is left for the Triggers tab, which the triggers' own plugin adds.
    * `:menu_item` ("More actions"): `duplicate` (10) for an editor of its project and `archive`
      (90) for a publisher. Order 20 to 80 is left for others, such as "Save as a template".

  Each part checks the person's role in the workflow's project through `shown?`, given the
  page's context (`record` is the workflow, read with its `actor_role`).
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Workflow.{Actions, Sample, Tabs}

  @page MishkaAutomation.Events.workflow_page()

  @impl true
  def call(%{page: @page, kind: :tab, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ tabs()}}

  def call(%{page: @page, kind: :menu_item, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ menu()}}

  def call(data), do: {:reply, data}

  @doc "The page's own tabs, in the shape `PageParts.Part` takes."
  @spec tabs() :: [map()]
  def tabs do
    [
      %{key: "overview", label: gettext_noop("Overview"), order: 10, component: Tabs.Overview},
      %{
        key: "runs",
        label: gettext_noop("Runs"),
        order: 20,
        component: Tabs.Runs,
        count: {__MODULE__, :run_count}
      },
      %{
        key: "versions",
        label: gettext_noop("Versions"),
        order: 30,
        component: Tabs.Versions,
        count: {__MODULE__, :live_number}
      },
      %{key: "trust", label: gettext_noop("Trust and budget"), order: 50, component: Tabs.Trust},
      %{
        key: "checks",
        label: gettext_noop("Checks and evals"),
        order: 55,
        component: Tabs.Checks,
        count: {__MODULE__, :suite_count}
      },
      %{key: "settings", label: gettext_noop("Settings"), order: 60, component: Tabs.Settings}
    ]
  end

  @doc "The page's own \"More actions\" entries."
  @spec menu() :: [map()]
  def menu do
    [
      %{
        key: "duplicate",
        label: gettext_noop("Duplicate"),
        order: 10,
        icon: "copy",
        shown?: {__MODULE__, :editor?},
        handle: {__MODULE__, :duplicate}
      },
      %{
        key: "archive",
        label: gettext_noop("Archive"),
        order: 90,
        icon: "trash",
        tone: :danger,
        shown?: {__MODULE__, :publisher?},
        handle: {__MODULE__, :archive}
      }
    ]
  end

  @doc "The Runs tab's count: its runs in all, none before the first."
  @spec run_count(map()) :: non_neg_integer() | nil
  def run_count(%{run_count: count}) when is_integer(count) and count > 0, do: count
  def run_count(_workflow), do: nil

  @doc "The Versions tab's count: the live version's number, none before the first publish."
  @spec live_number(map()) :: pos_integer() | nil
  def live_number(%{live_version: %{number: number}}), do: number
  def live_number(_workflow), do: nil

  @doc ~s(The "Checks and evals" tab's count: its eval cases that pass of all, "4/5", none without a suite.)
  @spec suite_count(map()) :: String.t() | nil
  def suite_count(%MishkaAutomation.Workflow{} = workflow),
    do: Sample.suite_count(workflow, MishkaAutomationWeb.Workflow.Page.lane(workflow))

  def suite_count(_record), do: nil

  @doc "Whether the context's person may change the workflow's draft: an editor of its project."
  @spec editor?(map()) :: boolean()
  def editor?(%{record: workflow, actor: actor}), do: WorkflowParts.may?(workflow, actor, :editor)
  def editor?(_context), do: false

  @doc "Whether the context's person publishes, pauses and archives it: a publisher of its project."
  @spec publisher?(map()) :: boolean()
  def publisher?(%{record: workflow, actor: actor}),
    do: WorkflowParts.may?(workflow, actor, :publisher)

  def publisher?(_context), do: false

  @doc ~s("Duplicate": a copy as a draft at level 1, said in a toast whose "See it" opens the copy.)
  @spec duplicate(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def duplicate(%{assigns: %{workflow: workflow}} = socket, _params) do
    case MishkaAutomation.Scope.create(
           MishkaAutomation.Workflow,
           :duplicate,
           %{workflow_id: workflow.id},
           socket.assigns.current_user,
           workflow.site_id
         ) do
      {:ok, copy} ->
        MishkaGervaz.Toast.push(socket, :ok, gettext("A copy was made as a draft at level 1."),
          navigate: MishkaAutomationWeb.Routes.workflow_path(copy.id),
          link_label: gettext("See it")
        )

      {:error, error} ->
        Actions.refused(socket, error)
    end
  end

  @doc "\"Archive\": asks why first, as the Workflows page does."
  @spec archive(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def archive(%{assigns: %{workflow: workflow}} = socket, _params),
    do: Actions.ask_archive(socket, workflow)
end
