# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WaitReason.Answer do
  @moduledoc """
  The core's wait reason `answer` (#345, ADR 0070): an outside service answers a step another way than its
  good answers, and a person was asked about it (`MishkaAutomation.Engine.ChangedAnswers`). The workflow's
  later starts wait, and its other runs wait at that step, so one card asks for all of them.

  Only a step that remembered a good answer needs it, by a name of its workflow, itself and that answer, so
  no other workflow waits and a workflow without one costs no query. One query for the rest.
  """

  use MishkaAutomation.WaitReason,
    key: "answer",
    label: "A service answers another way",
    summary:
      "A start waits while a step's outside service answers another way than its good answers."

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Connection.Skips
  alias MishkaAutomation.Engine.ChangedAnswers
  alias MishkaAutomation.Run
  alias MishkaAutomationWeb.Routes

  @impl MishkaAutomation.WaitReason
  def needs(%{"workflow_id" => workflow_id, "id" => _id} = step) when is_binary(workflow_id),
    do: workflow_id |> ChangedAnswers.name(step) |> List.wrap()

  def needs(_step), do: []

  @impl MishkaAutomation.WaitReason
  def missing(names, site_id), do: ChangedAnswers.open(names, site_id)

  @impl MishkaAutomation.WaitReason
  def short(_name, %{step_name: step}),
    do:
      plain("default", gettext_noop(~s(the service of "{$step}" answers another way)),
        step: to_string(step)
      )

  @impl MishkaAutomation.WaitReason
  def said(held, asker) do
    for {name, change} <- held do
      %{
        what: short(name, change),
        since: change.since,
        next: next(change),
        may: reads?(change.run_id, asker),
        link: Routes.run_path(change.run_id),
        open: gettext("Open the run that asks")
      }
    end
  end

  # The button leads to the run, so it is for who may read that run.
  defp reads?(_run_id, %{viewer: nil}), do: false

  defp reads?(run_id, %{viewer: viewer, site_id: site_id}) do
    Run
    |> Ash.Query.filter(id == ^run_id)
    |> Ash.Query.select([:id])
    |> Ash.read_one(actor: viewer, tenant: site_id)
    |> then(&match?({:ok, %Run{}}, &1))
  end

  defp next(%{said_no: true}),
    do:
      gettext(
        "A person did not let it through. What waits goes on when a new version is published, or by itself once the answer is as before: the service is asked every {$count} minutes.",
        count: Skips.try_every_minutes()
      )

  defp next(%{reads: true}),
    do:
      gettext(
        "What waits goes on when a person lets the change through on that run's card, when a new version is published, or by itself once the answer is as before: the service is asked every {$count} minutes.",
        count: Skips.try_every_minutes()
      )

  defp next(_changes_something),
    do:
      gettext(
        "What waits goes on when that run's card is answered or a new version is published. The step changes something, so it is not tried by itself."
      )
end
