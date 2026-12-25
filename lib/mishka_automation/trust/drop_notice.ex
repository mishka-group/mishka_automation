# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.DropNotice do
  @moduledoc """
  What the person who raised a workflow hears when its checks took a level back
  (`MishkaAutomation.Resources.Actions.DropAfterChecks`), through the core's notifications
  (`MishkaCmsCore.Notify`, the bell): `automation:level:dropped`, with the workflow's name, its level now and
  why. A workflow nobody raised tells its owner. It links to the workflow's Trust tab, whose history links the
  runs. Sent in the drop's own transaction; one read.

  It is a switch on the CMS's Settings page, for the site and for each person
  (`MishkaAutomation.Hooks.NoticeSettings`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.LevelChange
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Notify

  @type_key "automation:level:dropped"

  @doc "The notice's type."
  @spec type() :: String.t()
  def type, do: @type_key

  @doc "Tells who raised `workflow` last that it dropped from the level `from`; nobody when nobody is on record."
  @spec tell(MishkaAutomation.Workflow.t(), pos_integer()) :: :ok
  def tell(workflow, from) do
    case raised_by(workflow) || workflow.owner_id do
      nil -> :ok
      person -> deliver(workflow, from, person)
    end
  end

  defp raised_by(workflow) do
    LevelChange
    |> Ash.Query.filter(workflow_id == ^workflow.id and kind == :raised and not is_nil(by_id))
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select([:by_id])
    |> Ash.read_one!(authorize?: false, tenant: workflow.site_id)
    |> then(&(&1 && &1.by_id))
  end

  defp deliver(workflow, from, person) do
    Notify.deliver(
      %{
        type: @type_key,
        title: gettext_noop("A workflow dropped a level"),
        body: body(workflow, from),
        icon: "hero-arrow-trending-down",
        severity: :warn,
        link: Routes.workflow_path(workflow.id, "trust"),
        source: "mishka_automation",
        metadata: %{"workflow_id" => workflow.id}
      },
      user: person,
      site_id: workflow.site_id
    )

    :ok
  end

  defp body(workflow, from) do
    moved =
      plain("default", gettext_noop("\"{$workflow}\" went from level {$from} to level {$to}."),
        workflow: workflow.name,
        from: from,
        to: workflow.level
      )

    moved <> " " <> (workflow.level_reason || "")
  end
end
