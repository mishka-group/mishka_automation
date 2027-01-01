# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SyncTriggers do
  @moduledoc """
  As a workflow goes live (`:publish`, `:restore`), its builder rows follow its draft's triggers
  (`starts/1`), in the same transaction: one row per start, known by `start_key`, the trigger's
  own key (`MishkaAutomation.Workflow.Trigger.key/2`; the main one's is `"trigger"`), never by
  the group it starts in, so renaming or moving that group keeps the row and its webhook secret.
  A row is made the first time
  (`MishkaAutomation.Trigger :sync`), then its type and settings follow its trigger (`:follow`);
  its switch, secret and times stay, and the site's trust in it until the workflow goes back to an earlier version
  (`MishkaAutomation.Guard.Trusted`). A trigger of a type that is not installed (a chat message
  while chat is off) hides its row, and a start that left the draft gets `removed_at`. A publish
  that cannot keep its triggers is refused.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.{Plugins, Trigger}
  alias MishkaAutomation.Workflow.Draft

  @engine %{private: %{ash_oban?: true}}

  @impl true
  def change(changeset, _opts, _context) do
    back? = changeset.action.name in [:restore, :master_restore]

    Changeset.after_action(changeset, fn _changeset, workflow ->
      case sync(workflow, back?) do
        :ok -> {:ok, workflow}
        {:error, error} -> {:error, error}
      end
    end)
  end

  @doc "The main trigger a draft keeps, the first of its `triggers`, or a trigger by hand when it keeps none."
  @spec card(map() | nil) :: map()
  def card(%{"triggers" => [%{"type" => type} = trigger | _]}) when is_binary(type), do: trigger
  def card(_draft), do: %{"type" => "manual"}

  @doc """
  Each trigger a draft keeps with its start's key, the main one first
  (`MishkaAutomation.Workflow.Draft.starts/1`); a main one with no type, or a draft that keeps
  none, starts by hand.
  """
  @spec starts(map() | nil) :: [{String.t() | nil, map()}]
  def starts(draft) do
    for start <- Draft.starts(draft || %{}), do: {start.key, typed(start.trigger)}
  end

  defp typed(%{"type" => type, "settings" => settings} = trigger)
       when is_binary(type) and not is_map(settings),
       do: Map.delete(trigger, "settings")

  defp typed(%{"type" => type} = trigger) when is_binary(type), do: trigger
  defp typed(_trigger), do: %{"type" => "manual"}

  defp sync(workflow, back?) do
    starts = starts(workflow.draft)

    rows =
      Trigger
      |> Ash.Query.filter(workflow_id == ^workflow.id and from_draft == true)
      |> Ash.read!(tenant: workflow.site_id, authorize?: false)

    by_key = Map.new(rows, &{&1.start_key, &1})
    kept = MapSet.new(starts, &elem(&1, 0))

    left =
      for row <- rows, is_nil(row.removed_at), not MapSet.member?(kept, row.start_key), do: row

    starts
    |> Enum.map(fn {key, card} -> {key, card, by_key[key]} end)
    |> Enum.reduce_while(:ok, fn start, :ok -> start |> sync_start(workflow, back?) |> next() end)
    |> remove(left)
  end

  defp sync_start({key, card, row}, workflow, back?) do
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
            from_draft: true,
            start_key: key
          },
          tenant: workflow.site_id,
          context: @engine
        )
        |> Ash.create()
        |> done()

      {{:ok, _module}, row} ->
        follow(row, %{
          type: card["type"],
          settings: card["settings"] || %{},
          removed_at: nil,
          untrust: back?
        })
    end
  end

  defp remove(:ok, rows) do
    Enum.reduce_while(rows, :ok, fn row, :ok ->
      row
      |> follow(%{type: row.type, settings: row.settings, removed_at: DateTime.utc_now()})
      |> next()
    end)
  end

  defp remove(error, _rows), do: error

  defp next(:ok), do: {:cont, :ok}
  defp next(error), do: {:halt, error}

  defp follow(row, attributes) do
    row
    |> Changeset.for_update(:follow, attributes, context: @engine)
    |> Ash.update()
    |> done()
  end

  defp done({:ok, _row}), do: :ok
  defp done({:error, error}), do: {:error, error}
end
