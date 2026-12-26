# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotItemMoves do
  @moduledoc """
  What a person does with an item of a mailbox (#58), in one transaction with the bot locked, so no wake
  begins for it in between: `to:` is `:answer`, `:give`, `:send_on`, `:later`, `:close`,
  `:reopen`, or for a reply that is ready `:send`, `:reword` or `:drop`.

  A wake that goes for it is stopped first (`MishkaAutomation.Bots.Mail.stopped/2`), and what it cost so far
  stays on the item. The item's `trail` then keeps who did what, with their words. An answer also takes
  the talk over (`MishkaAutomation.BotTalk`), and whoever wrote is told of an answer or a close.

  An item that waits again is its own from then on: it lets go its `wake_key`, so it never meets another
  that waits for the same reason, and a new one for that reason is a new wake.
  """

  use Ash.Resource.Change

  import Ash.Expr

  alias Ash.Changeset
  alias MishkaAutomation.Bots.{Mail, Wakes}
  alias MishkaAutomation.BotTeam

  @impl true
  def change(changeset, opts, context) do
    to = opts[:to]

    changeset
    |> Changeset.filter(expr(state in ^Mail.may(to)))
    |> Changeset.before_action(&moved(&1, to, context.actor))
    |> Changeset.after_action(fn changeset, item ->
      followed(to, changeset, item, context.actor)
      {:ok, item}
    end)
  end

  # The person's page may show it as it was: a wake that began since is read behind the lock.
  defp moved(changeset, to, person) do
    _bot = Wakes.locked(changeset.data)
    item = Ash.reload!(changeset.data, tenant: changeset.data.site_id, authorize?: false)

    changeset
    |> Changeset.force_change_attributes(to(to, changeset, person))
    |> Changeset.force_change_attribute(:cost, Mail.stopped(item, person))
    |> Changeset.force_change_attribute(:trail, trail(item, changeset, to, person))
  end

  defp to(:answer, _changeset, person),
    do: ended(%{state: :answered, sources: [], note: nil, answered_by_id: person && person.id})

  defp to(:send, _changeset, _person), do: ended(%{state: :answered, note: nil})
  defp to(:reword, _changeset, _person), do: %{state: :draft}
  defp to(:drop, _changeset, _person), do: ended(%{state: :closed, answer: nil, sources: []})

  defp to(:close, _changeset, _person), do: ended(%{state: :closed, note: nil})
  defp to(:reopen, _changeset, _person), do: waits(%{put_off_by: nil, not_before: nil})
  defp to(:give, _changeset, _person), do: waits(%{put_off_by: nil, not_before: nil})

  defp to(:send_on, changeset, _person) do
    %{lead_id: lead_id} = target(changeset)
    waits(%{bot_id: lead_id, through: [], put_off_by: nil, not_before: nil})
  end

  defp to(:later, changeset, _person),
    do: %{
      state: :waiting,
      put_off_by: :person,
      wake: not is_nil(Changeset.get_attribute(changeset, :not_before)),
      wake_key: nil,
      run_id: nil,
      wakes: 0
    }

  defp ended(attrs),
    do: Map.merge(%{ended_at: DateTime.utc_now(), put_off_by: nil, not_before: nil}, attrs)

  defp waits(attrs),
    do:
      Map.merge(
        %{
          state: :waiting,
          wake: true,
          wake_key: nil,
          run_id: nil,
          wakes: 0,
          ended_at: nil,
          answer: nil,
          answered_by_id: nil,
          sources: [],
          note: nil,
          limit: nil
        },
        attrs
      )

  # Its own team's lead takes what is sent on, as whatever else is written to that team.
  defp target(changeset),
    do:
      Ash.get!(BotTeam, Changeset.get_attribute(changeset, :team_id),
        tenant: changeset.data.site_id,
        authorize?: false
      )

  defp trail(item, changeset, to, person) do
    line = to |> Mail.line(person, words(to, changeset, item)) |> Map.merge(from(to, item))
    [line | Enum.reverse(item.trail)] |> Enum.take(50) |> Enum.reverse()
  end

  defp from(:send_on, %{team_id: id} = item) when is_binary(id) do
    team = Ash.get!(BotTeam, id, tenant: item.site_id, authorize?: false)
    %{"from" => team.name}
  end

  defp from(_to, _item), do: %{}

  # An answer is kept in its line too: opening the item again clears the item's own.
  defp words(to, changeset, _item) when to in [:answer, :reword],
    do: Changeset.get_attribute(changeset, :answer)

  defp words(:drop, changeset, item), do: Changeset.get_argument(changeset, :words) || item.answer

  defp words(:close, changeset, _item),
    do: Changeset.get_argument(changeset, :say) || Changeset.get_argument(changeset, :words)

  defp words(_to, changeset, _item), do: Changeset.get_argument(changeset, :words)

  defp followed(:answer, _changeset, item, person) do
    Mail.take(item, person)
    Wakes.tell_writer(item)
  end

  defp followed(:send, _changeset, item, _person), do: Wakes.tell_writer(item)

  defp followed(:close, changeset, item, _person),
    do: if(Changeset.get_argument(changeset, :tell), do: Wakes.tell_writer(item))

  defp followed(_to, _changeset, _item, _person), do: :ok
end
