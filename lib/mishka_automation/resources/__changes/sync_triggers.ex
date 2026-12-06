# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SyncTriggers do
  @moduledoc """
  As a workflow goes live (`:publish`, `:restore`), its builder row follows its draft's trigger
  card (`card/1`), in the same transaction: made the first time (`MishkaAutomation.Trigger :sync`),
  then its type and settings follow the card (`:follow`); its switch, secret and times stay. A
  card of a type that is not installed (a chat message while chat is off) hides the row. A publish
  that cannot keep its trigger is refused.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.{Plugins, Trigger}

  @engine %{private: %{ash_oban?: true}}

  @impl true
  def change(changeset, _opts, _context) do
    Changeset.after_action(changeset, fn _changeset, workflow ->
      case sync(workflow) do
        :ok -> {:ok, workflow}
        {:error, error} -> {:error, error}
      end
    end)
  end

  @doc "The trigger card a draft keeps, or a trigger by hand when it keeps none."
  @spec card(map() | nil) :: map()
  def card(%{"trigger" => %{"type" => type} = trigger}) when is_binary(type), do: trigger
  def card(_draft), do: %{"type" => "manual"}

  defp sync(workflow) do
    card = card(workflow.draft)

    row =
      Trigger
      |> Ash.Query.filter(workflow_id == ^workflow.id and from_draft == true)
      |> Ash.read_one!(tenant: workflow.site_id, authorize?: false)

    case {Plugins.fetch(:trigger_types, card["type"]), row} do
      {:error, nil} ->
        :ok

      {:error, row} ->
        follow(row, %{type: row.type, settings: row.settings, removed_at: DateTime.utc_now()})

      {{:ok, _module}, nil} ->
        Trigger
        |> Changeset.for_create(
          :sync,
          %{
            workflow_id: workflow.id,
            type: card["type"],
            settings: card["settings"] || %{},
            from_draft: true
          },
          tenant: workflow.site_id,
          context: @engine
        )
        |> Ash.create()
        |> done()

      {{:ok, _module}, row} ->
        follow(row, %{type: card["type"], settings: card["settings"] || %{}, removed_at: nil})
    end
  end

  defp follow(row, attributes) do
    row
    |> Changeset.for_update(:follow, attributes, context: @engine)
    |> Ash.update()
    |> done()
  end

  defp done({:ok, _row}), do: :ok
  defp done({:error, error}), do: {:error, error}
end
