# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.OffPack do
  @moduledoc """
  Switches a `MishkaAutomation.CheckPack` off, with why and since when (`off: true`), or on again, whatever the page
  last read of it. Off takes a second person when the pack holds a check of security
  (`MishkaAutomation.Evals.PackRule`): `ask: true` asks them, and the yes switches it off. On, and off by one
  person, end a question that waits.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Evals.{PackRule, Packs}

  @whole PackRule.whole()

  @impl true
  def change(changeset, opts, %{actor: actor}) do
    does = if opts[:ask], do: :ask, else: if(opts[:off], do: :off, else: :on)

    changeset
    |> Changeset.before_action(fn changeset ->
      locked = PackRule.locked(changeset.data)

      case put(does, locked, Changeset.fetch_argument(changeset, :reason), actor) do
        {:ok, set} -> Changeset.force_change_attributes(%{changeset | data: locked}, set)
        {:error, message} -> Changeset.add_error(changeset, field: :reason, message: message)
      end
    end)
    |> Changeset.after_action(
      &PackRule.told(&2, &1.data, @whole, if(does == :ask, do: :ask, else: :set), actor)
    )
  end

  defp put(:on, pack, _reason, _actor),
    do: {:ok, %{off_at: nil, off_reason: nil, overrides: Map.delete(pack.overrides, @whole)}}

  defp put(:off, pack, {:ok, reason}, _actor) do
    with :ok <- PackRule.allowed(:alone, Packs.of_row(pack)),
         do:
           {:ok,
            %{
              off_at: DateTime.utc_now(),
              off_reason: reason,
              overrides: Map.delete(pack.overrides, @whole)
            }}
  end

  defp put(:ask, pack, {:ok, reason}, actor) do
    with :ok <- askable(pack),
         :ok <- PackRule.allowed(:second, Packs.of_row(pack)),
         {:ok, why} <- PackRule.why(reason) do
      asked = %{"asked" => PackRule.said(%{}, why, actor)}
      {:ok, %{overrides: Map.put(pack.overrides, @whole, asked)}}
    end
  end

  defp askable(%{off_at: %DateTime{}}), do: {:error, gettext("It is switched off already.")}

  defp askable(pack) do
    case PackRule.asked(pack) do
      nil -> :ok
      _waits -> {:error, gettext("A second person is asked about this pack already.")}
    end
  end
end
