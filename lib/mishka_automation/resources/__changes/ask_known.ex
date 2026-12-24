# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.AskKnown do
  @moduledoc """
  Asks a second person to agree that what a check of security found is known (`ask_known` of
  `MishkaAutomation.Finding`): a card in Decisions for the owner of the workflow, with why, and for
  whoever holds all of Automation on the site. The person who asks can't answer it (`not_by` of
  `MishkaAutomation.API.Card`). Asked again while the card waits, it is the same card.

  `MishkaAutomation.Hooks.FindingAnswered` hears the answer. When the finding is over before
  anybody answered, the card ends with it and says why (`ended/2`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.{API, People, Workflow}
  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomationWeb.Routes

  @doc "The name these cards are asked under."
  @spec plugin() :: String.t()
  def plugin, do: "Checks"

  @impl true
  def change(%{data: %{security: true, seen: :new, state: :open} = finding} = changeset, _opts, %{
        actor: actor
      }) do
    why = Changeset.get_argument(changeset, :why)

    changeset
    |> Changeset.force_change_attributes(%{asked_why: why, asked_by_id: actor && actor.id})
    |> Changeset.after_action(fn _changeset, asked ->
      with {:ok, _card} <- API.ask_person(card(finding, why, actor)), do: {:ok, asked}
    end)
  end

  def change(%{data: %{security: true}} = changeset, _opts, _context),
    do: Changeset.add_error(changeset, field: :why, message: gettext("It is known already."))

  def change(changeset, _opts, _context),
    do:
      Changeset.add_error(changeset,
        field: :why,
        message: gettext("No second person is needed: mark it as known yourself.")
      )

  defp card(finding, why, actor) do
    workflow = Ash.get!(Workflow, finding.workflow_id, tenant: finding.site_id, authorize?: false)

    %{
      site_id: finding.site_id,
      extension: plugin(),
      key: finding.id,
      title:
        plain("default", gettext_noop("Mark a security finding of \"{$workflow}\" as known?"),
          workflow: String.slice(workflow.name, 0, 90)
        ),
      question:
        plain(
          "default",
          gettext_noop(
            "{$check} found: {$said}. It is a security finding, so one person can't mark it as known alone: a second one looks at it. A yes lets it stand here, and it stops no run until it gets worse."
          ),
          check: finding.check_name,
          said: finding.said
        ),
      why: why_asked(actor, why),
      text: Enum.join([finding.place, why] |> Enum.reject(&is_nil/1), "\n"),
      asks: asks(workflow.owner_id, actor),
      not_by: actor && actor.id,
      link: link_of(finding)
    }
  end

  defp why_asked(nil, why),
    do:
      plain(
        "default",
        gettext_noop(
          "Somebody wants this finding marked as known: \"{$why}\". That takes a second person."
        ),
        why: String.trim_trailing(why, ".")
      )

  defp why_asked(actor, why),
    do:
      plain(
        "default",
        gettext_noop(
          "{$who} wants this finding marked as known: \"{$why}\". That takes a second person."
        ),
        who: People.kept(actor),
        why: String.trim_trailing(why, ".")
      )

  @doc """
  Ends the cards that still ask about the security ones of `findings`, which are over: each says
  why. One query for each of them, none for the others.
  """
  @spec ended([map()], :fixed | :let_through | :stopped) :: :ok
  def ended(findings, why) do
    for %{security: true} = finding <- findings,
        do: API.withdraw(finding.site_id, plugin(), finding.id, over(why))

    :ok
  end

  defp over(:fixed),
    do: plain("default", gettext_noop("The finding is gone: the step's work has it no more"), [])

  defp over(:let_through),
    do:
      plain("default", gettext_noop("A person let the run go on with this finding meanwhile"), [])

  defp over(:stopped),
    do:
      plain(
        "default",
        gettext_noop(
          "The run this finding stood in was stopped, so nobody has to agree any more"
        ),
        []
      )

  # The work it stands in, for who is asked to agree.
  defp link_of(%{last_run_id: nil, workflow_id: id}), do: Routes.workflow_path(id, "checks")
  defp link_of(%{last_run_id: id, step_id: step}), do: Routes.run_path(id, step: step)

  defp asks(owner, %{id: owner}), do: ["permission:" <> Audience.reads_all_name()]
  defp asks(nil, _actor), do: ["permission:" <> Audience.reads_all_name()]
  defp asks(owner, _actor), do: ["user:" <> owner, "permission:" <> Audience.reads_all_name()]
end
