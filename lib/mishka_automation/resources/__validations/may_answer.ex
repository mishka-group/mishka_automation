# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MayAnswer do
  @moduledoc """
  Every answer, give and take back of a decision card is checked against the one rule of who may
  answer it (`MishkaAutomation.Decisions.Audience`, the deck's own): the card is read once more
  with its `waits_for` and `hub_lock` calculations for the actor, and the database answers.

  A card that takes two people (`not_by`, `MishkaAutomation.API.Card`) is never answered by the one it
  names, a master included.

  A refusal says why: an MCP hub card locked for the actor (`:rights`: "Only someone with at
  least the rights of the person it acts as can answer this one."; `:master_only`: "Only a master
  can answer this one: the agent asks as somebody who is not of this site."); a card that asks to
  share a note whose owner has not asked for it (`:owner_first`), or whose note is gone (`:gone`),
  which whoever may answer it can only close, with "rejected"; an MCP hub card about something only
  the person it acts as may read (`:own`), which anyone else who could answer it can only end, the same way; a level card the actor may not raise that far
  (`MishkaAutomation.Workflow.Trust.may_raise/3`, read only then); else "This decision is not one
  you may answer.". Nobody signed in answers none. A card whose workflow is archived is answered by
  nobody (`MishkaAutomation.Workflow.Archived`): its run ends.

  `lock_sentence/1` words a lock for the pages that show a card the reader may only read.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Workflow.Archived

  # The cards that something may lock for a person.
  @locked [:hub, :share]

  @impl true
  def validate(%{data: %{decision: %{"not_by" => id}}}, _opts, %{actor: %{id: id}})
      when is_binary(id),
      do:
        {:error,
         field: :answer,
         message: gettext("You asked this yourself, so a second person answers it.")}

  def validate(changeset, _opts, %{actor: %{id: id} = actor}) when is_binary(id) do
    closes? = match?(%{"answer" => "rejected"}, Ash.Changeset.get_argument(changeset, :answer))
    args = Audience.args(actor)
    reads_all = MishkaAutomation.Resources.Preparations.MayAnswer.reads_all?(actor)

    changeset.data
    |> Ash.load(
      [:workflow_archived, waits_for: Map.put(args, :reads_all, reads_all)] ++
        lock(changeset.data, args),
      tenant: changeset.tenant,
      authorize?: false
    )
    |> refusal(actor, closes?)
  end

  def validate(_changeset, _opts, _context), do: refuse()

  # A card of any other purpose has no lock (`MishkaAutomation.Decisions.Audience.hub_lock/1`), so its
  # answer does not ask for one.
  defp lock(%{purpose: purpose}, args) when purpose in @locked, do: [hub_lock: args]
  defp lock(_card, _args), do: []

  defp refusal({:ok, %{workflow_archived: true}}, _actor, _closes?),
    do: {:error, field: :answer, message: Archived.lock_sentence()}

  defp refusal({:ok, %{waits_for: true, purpose: purpose}}, _actor, _closes?)
       when purpose not in @locked,
       do: :ok

  defp refusal({:ok, %{waits_for: true, hub_lock: :none}}, _actor, _closes?), do: :ok

  defp refusal({:ok, %{waits_for: true, hub_lock: lock}}, _actor, true)
       when lock in [:gone, :own],
       do: :ok

  defp refusal({:ok, %{purpose: purpose, hub_lock: lock}}, _actor, _closes?)
       when purpose in @locked and lock != :none,
       do: {:error, field: :answer, message: lock_sentence(lock)}

  defp refusal({:ok, %{purpose: :level} = wait}, actor, _closes?) do
    case raising(%{data: wait}, actor) do
      {:error, message} -> {:error, field: :answer, message: message}
      :ok -> refuse()
    end
  end

  defp refusal(_other, _actor, _closes?), do: refuse()

  @doc """
  Why `actor` may only read each of the open MCP hub cards, and of those that ask to share a note,
  among `waits`, as their `hub_lock` says it (`lock_sentence/1`): their id to the sentence, those
  nothing locks left out. One query of these cards, none when there is none.
  """
  @spec locks([map()], map()) :: %{String.t() => String.t()}
  def locks(waits, actor) do
    case for(
           %{purpose: purpose, state: :open, id: id} <- waits,
           purpose in @locked,
           do: id
         ) do
      [] ->
        %{}

      ids ->
        MishkaAutomation.Wait
        |> Ash.Query.filter(id in ^ids)
        |> Ash.Query.select([:id])
        |> Ash.Query.load(hub_lock: Audience.args(actor))
        |> Ash.read!(action: :engine_read, authorize?: false, tenant: nil)
        |> Enum.reject(&(&1.hub_lock == :none))
        |> Map.new(&{&1.id, lock_sentence(&1.hub_lock)})
    end
  end

  @doc """
  The sentence a card's lock (`MishkaAutomation.Wait`'s `hub_lock`) is shown with: nil for `:none`.
  """
  @spec lock_sentence(atom()) :: String.t() | nil
  def lock_sentence(:none), do: nil

  def lock_sentence(:rights),
    do:
      gettext(
        "Only someone with at least the rights of the person it acts as can answer this one."
      )

  def lock_sentence(:master_only),
    do:
      gettext(
        "Only a master can answer this one: the agent asks as somebody who is not of this site."
      )

  def lock_sentence(:owner_first),
    do: gettext("Its owner has not asked to share it. This card opens once they ask.")

  def lock_sentence(:own),
    do:
      gettext(
        "This is about something only the person it acts as may read, so only they can say yes. You can end it."
      )

  def lock_sentence(:gone),
    do: gettext("Its note is not here any more, so this card can only be closed.")

  def lock_sentence(_not_yours_or_kept), do: not_yours()

  defp raising(%{data: wait}, person) do
    level = get_in(wait.decision || %{}, ["to"]) || 4
    MishkaAutomation.Workflow.Trust.may_raise(person, wait, level)
  end

  defp refuse, do: {:error, field: :answer, message: not_yours()}

  defp not_yours, do: gettext("This decision is not one you may answer.")
end
