# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotItemRule do
  @moduledoc """
  Keeps what a `MishkaAutomation.BotItem` of the kind `:rule` says as a rule (`MishkaAutomation.BotRule`), in the
  item's own transaction. It needs no wake: the item is answered as it comes, and the next wake is told the rule.
  It stands after the change that files the item, so it is never one that waits for a person.

  On an answer in the bot's place it keeps the argument `rule`, when one was given with it.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.{BotRule, Scope}

  @impl true
  def change(changeset, _opts, %{actor: person}) do
    changeset
    |> Changeset.before_action(&answered/1)
    |> Changeset.after_action(&kept(&1, &2, person))
  end

  defp answered(%{action_type: :update} = changeset), do: changeset

  defp answered(changeset) do
    case Changeset.get_attribute(changeset, :kind) do
      :rule ->
        Changeset.force_change_attributes(changeset, %{
          state: :answered,
          wake: false,
          answer: gettext("Kept. It holds from the next wake on."),
          ended_at: DateTime.utc_now()
        })

      _asks_for_a_wake ->
        changeset
    end
  end

  defp kept(changeset, item, person) do
    case said(changeset, item) do
      nil ->
        {:ok, item}

      text ->
        params = %{bot_id: item.bot_id, text: text}

        with {:ok, _rule} <- Scope.create(BotRule, :keep, params, person, item.site_id),
             do: {:ok, item}
    end
  end

  # The item itself, or the rule a person gave with an answer in the bot's place.
  defp said(%{action_type: :create}, %{kind: :rule, text: text}), do: text
  defp said(%{action_type: :create}, _asks_for_a_wake), do: nil

  defp said(changeset, _item) do
    case Changeset.get_argument(changeset, :rule) do
      text when is_binary(text) -> if String.trim(text) != "", do: text
      nil -> nil
    end
  end
end
