# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomation.Workflow.Unreadable do
  @moduledoc """
  A live version that no longer builds starts nothing: it was published before its rules changed, a
  CMS event it starts on hands other fields now, or a step's type is not installed any more. A publish
  refuses all of these, so only a version that is live already comes here.

  The first event or call that meets it is kept as a failed signal, marks the workflow
  (`unreadable_since`, `unreadable_why`) and tells its owner once. While the mark stands every other
  one is only counted (`MishkaAutomation.Triggers.TurnedAway`), and the workflow's page says why nothing
  starts. Each event still tries: a start that goes well, once the extension is back, takes the mark
  away, and so does a publish.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Helpers.OwnerNotice
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Routes

  @tag :unreadable

  @doc "The error of a start whose version does not build, as `MishkaAutomation.Resources.Changes.StartRun` adds it."
  @spec error(String.t()) :: keyword()
  def error(message), do: [{:field, :workflow_id}, {:message, message}, {@tag, true}]

  @doc "Whether a start was refused since its version does not build."
  @spec error?(term()) :: boolean()
  def error?(%{errors: errors}) when is_list(errors), do: Enum.any?(errors, &error?/1)
  def error?(%{vars: vars}), do: vars[@tag] == true
  def error?(_other), do: false

  @doc "Marks `workflow` with `why`: true for the one call that did, on any server."
  @spec mark(Workflow.t(), String.t()) :: boolean()
  def mark(%{unreadable_since: %DateTime{}}, _why), do: false
  def mark(workflow, why), do: written?(workflow, :cannot_read, %{why: String.slice(why, 0, 500)})

  @doc "A start of `workflow` built: the mark is gone. Nothing is asked when there is none."
  @spec clear(Workflow.t()) :: :ok
  def clear(%{unreadable_since: nil}), do: :ok

  def clear(workflow) do
    written?(workflow, :reads_again, %{})
    :ok
  end

  # Each action's own filter lets one write through.
  defp written?(workflow, action, arguments) do
    workflow
    |> Ash.Changeset.for_update(action, arguments, tenant: workflow.site_id, authorize?: false)
    |> Ash.update()
    |> case do
      {:ok, _workflow} -> true
      {:error, %{errors: [%Ash.Error.Changes.StaleRecord{}]}} -> false
      {:error, error} -> raise error
    end
  end

  @doc "Tells the owner of `workflow` that nothing starts, and `why`."
  @spec tell(Workflow.t(), String.t()) :: :ok
  def tell(workflow, why) do
    body =
      plain("default", gettext_noop("\"{$workflow}\" is live but starts nothing. {$why}"),
        workflow: workflow.name,
        why: why
      )

    OwnerNotice.send(workflow, %{
      type: "automation:starts:unreadable",
      title: gettext_noop("A workflow starts nothing"),
      body: body,
      severity: :error,
      icon: "hero-exclamation-triangle",
      link: Routes.workflow_path(workflow.id),
      open: gettext("Open the workflow"),
      metadata: %{"workflow_id" => workflow.id},
      purpose: "automation_starts_unreadable",
      about: {Workflow, workflow.id},
      key: "#{workflow.id}/unreadable/#{workflow.live_version_id}"
    })

    :ok
  end

  @doc "What a page says of a live workflow that is marked: its title and why, or nil."
  @spec said(Workflow.t()) :: %{title: String.t(), text: String.t()} | nil
  def said(%{state: :active, unreadable_since: %DateTime{}, unreadable_why: why}),
    do: %{title: gettext("It is live, but nothing starts"), text: why}

  def said(_workflow), do: nil
end
