# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Needs.Notice do
  @moduledoc """
  What a workflow's owner hears when its starts, or a run at a step, begin to wait for something
  missing (#348): one message for each time the thing is missing, not one for each start
  (`MishkaAutomation.Engine.Needs.begin/2` says when). It says what is missing, who made it so and why,
  what happens next, and opens the workflow, where the rest is. The journal of the first start that
  waits says it too (`starts_waiting`), so the Control room does.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Engine.{Journal, Needs}
  alias MishkaAutomation.Helpers.OwnerNotice
  alias MishkaAutomation.{Run, Workflow}
  alias MishkaAutomation.Triggers.Waiting
  alias MishkaAutomation.WaitReason.Said
  alias MishkaAutomationWeb.Routes

  @type_name "automation:starts:needs"

  @doc "The notice's type, as the notice settings list it."
  @spec type() :: String.t()
  def type, do: @type_name

  @doc """
  Tells the owner of `workflow_id` what is `missing`. `:starts`: its new starts wait; `:step`: a run
  waits at a step. Nobody is told when nothing is missing any more, or there is no owner.
  """
  @spec tell(String.t(), String.t(), [Needs.need()], :starts | :step) :: :ok
  def tell(workflow_id, site_id, needs, what) do
    with missing when missing != %{} <- Needs.missing(needs, site_id),
         :ok <- line(what, missing, workflow_id, site_id),
         %{owner_id: id} = workflow when is_binary(id) <- workflow(workflow_id, site_id) do
      OwnerNotice.send(workflow, %{
        type: @type_name,
        title: gettext_noop("A workflow waits"),
        body: body(workflow, missing, what),
        severity: :warn,
        icon: "hero-clock",
        link: Routes.workflow_path(workflow.id),
        open: gettext("Open the workflow"),
        metadata: %{"workflow_id" => workflow.id},
        purpose: "automation_starts_needs",
        about: {Workflow, workflow.id},
        key: "#{workflow.id}/needs/#{DateTime.to_unix(DateTime.utc_now())}"
      })

      :ok
    else
      _nothing_or_nobody -> :ok
    end
  end

  # The journal line of the first start that waits, which the Control room shows. A step writes its own.
  defp line(:step, _missing, _workflow_id, _site_id), do: :ok

  defp line(:starts, missing, workflow_id, site_id) do
    Run
    |> Ash.Query.filter(workflow_id == ^workflow_id and state == :held and held_for == :needs)
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select([:id, :site_id])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> written(missing, site_id)
  end

  defp written(nil, _missing, _site_id), do: :ok

  defp written(run, missing, site_id) do
    message =
      plain(
        "default",
        gettext_noop(
          "New starts wait: {$why} They go on in order when it is back, and nothing of them has run."
        ),
        why: why(missing, site_id, nil)
      )

    {:ok, _line} = Journal.write(run, "starts_waiting", message: message)
    :ok
  end

  defp why(missing, site_id, viewer) do
    missing
    |> Needs.said(site_id, viewer)
    |> Enum.take(3)
    |> Enum.map_join(" ", &Said.sentence/1)
  end

  defp workflow(id, site_id) do
    Workflow
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([
      :id,
      :site_id,
      :name,
      :owner_id,
      :tell_owner,
      :starts_wait_most,
      :starts_wait_hours
    ])
    |> Ash.Query.load(:owner)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp body(workflow, missing, what) do
    plain("default", text(what),
      workflow: workflow.name,
      why: why(missing, workflow.site_id, workflow.owner),
      hours: Waiting.limits(workflow).hours
    )
  end

  defp text(:starts),
    do:
      gettext_noop(
        "New starts of \"{$workflow}\" wait. {$why} They go on in order when it is back, or end after {$hours} h."
      )

  defp text(:step),
    do:
      gettext_noop(
        "A run of \"{$workflow}\" waits at a step. {$why} It goes on when it is back, or fails after {$hours} h."
      )
end
