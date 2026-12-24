# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.PublishNotice do
  @moduledoc """
  "Tell the owner and the people who answer its cards" of a publish (#332, design board Editor):
  `automation:version:live` in the bell of the workflow's owner and of everyone its draft names to answer
  a card (`metadata.cards.answered_by` and each step's `answered_by`: people, permissions and project
  roles, as `MishkaAutomation.Decisions.Notices` reaches them), through the core's notifications
  (`MishkaCmsCore.Notify`). It names the version, the workflow and the note, and links to the
  workflow's versions. Who published it is not told.

  Sent by `MishkaAutomation.Resources.Changes.Publish` in the publish's own transaction, so one that is
  refused tells nobody, and only when the action's `tell` says so. It is a switch on the CMS's
  Settings page, for the site and for each person (`MishkaAutomation.Hooks.NoticeSettings`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Decisions.Notices
  alias MishkaAutomation.{Version, Workflow}
  alias MishkaCmsCore.Notify

  @type_key "automation:version:live"

  @doc "The notice's type."
  @spec type() :: String.t()
  def type, do: @type_key

  @doc "Tells them that `version` of `workflow` is live. At most one read of its own, when a role is named."
  @spec tell(Workflow.t(), Version.t()) :: :ok
  def tell(workflow, version) do
    case audience(workflow, version) do
      [] ->
        :ok

      audience ->
        Notify.deliver(
          %{
            type: @type_key,
            title: gettext_noop("A new version is live"),
            body: body(workflow, version),
            icon: "hero-rocket-launch",
            severity: :info,
            link: MishkaAutomationWeb.Routes.workflow_path(workflow.id, "versions"),
            source: "mishka_automation",
            metadata: %{"workflow_id" => workflow.id, "version_id" => version.id}
          },
          audience ++ [site_id: workflow.site_id]
        )

        :ok
    end
  end

  defp audience(workflow, version) do
    asked = answerers(version.definition)
    roles = for "role:" <> role <- asked, do: role
    named = Notices.audience(asked, workflow.site_id, nil)

    users =
      [
        workflow.owner_id
        | (named[:users] || []) ++ Notices.role_members(roles, workflow.site_id, workflow.id)
      ]
      |> Enum.uniq()
      |> Enum.reject(&(&1 in [nil, version.published_by_id]))

    Enum.reject(
      [users: users, tenant_permissions: named[:tenant_permissions] || []],
      fn {_kind, value} -> value == [] end
    )
  end

  @doc """
  Everyone a definition names to answer a card, each once, as `user:<id>`, `permission:<name>` or
  `role:<role>`.

      iex> MishkaAutomation.Workflow.PublishNotice.answerers(%{
      ...>   "metadata" => %{"cards" => %{"answered_by" => ["role:approver"]}},
      ...>   "steps" => [%{"settings" => %{"answered_by" => ["user:1", "role:approver"]}}, %{}]
      ...> })
      ["role:approver", "user:1"]
  """
  @spec answerers(map()) :: [String.t()]
  def answerers(definition) do
    steps = for %{"settings" => %{"answered_by" => named}} <- definition["steps"] || [], do: named

    [get_in(definition, ["metadata", "cards", "answered_by"]) | steps]
    |> Enum.flat_map(&List.wrap/1)
    |> Enum.uniq()
  end

  defp body(workflow, %{note: note} = version) when is_binary(note) and note != "",
    do:
      plain("default", gettext_noop("Version {$number} of \"{$workflow}\": {$note}"),
        number: version.number,
        workflow: workflow.name,
        note: note
      )

  defp body(workflow, version),
    do:
      plain("default", gettext_noop("Version {$number} of \"{$workflow}\"."),
        number: version.number,
        workflow: workflow.name
      )
end
