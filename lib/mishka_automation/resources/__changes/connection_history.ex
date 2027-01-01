# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ConnectionHistory do
  @moduledoc """
  Keeps what a person's action did to a `MishkaAutomation.Connection` in its history (#72, "What
  changed"): after the action, in its transaction, it emits one `:connection_changed`
  (`MishkaAutomation.Engine.Signals`) for each thing that happened, which
  `MishkaAutomation.ConnectionChange :record` keeps as an entry with the actor as who and the
  action's `reason` argument as why:

    * a create: `added`, then `tested` when it was checked on save (`check`);
    * an update: `secret_replaced` for a new secret, `paused` or `resumed` when `paused_at` moved,
      `trusted` or `untrusted` when the site's trust in it did,
      and `changed` when its name, sentence, kind, options, address or end date did; then `tested`
      when the new secret was checked (`check`, "Seal it and test");
    * a test (`:test`, `:master_test`): `tested`, with how it ended, which
      `MishkaAutomation.Resources.Changes.TestConnection` puts in the changeset's context
      (`:connection_test`);
    * a destroy: `removed`.

  The entry holds the connection's id and name, never its secret: nothing of the secret, sealed
  or not, is part of the signal.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Engine.Signals

  @settings [:name, :description, :kind, :options, :base_url, :ends_at]

  @impl true
  def change(changeset, _opts, context) do
    Changeset.after_action(changeset, fn changeset, connection ->
      changeset
      |> entries(connection)
      |> Enum.reduce_while({:ok, connection}, &emit(&1, &2, changeset, context))
    end)
  end

  defp emit(entry, {:ok, connection} = ok, changeset, context) do
    fields = fields(entry, connection, changeset, context)

    case Ash.Signals.emit(changeset, Signals, :connection_changed, fields) do
      :ok -> {:cont, ok}
      {:error, error} -> {:halt, {:error, error}}
    end
  end

  defp entries(%Changeset{action_type: :create} = changeset, _connection),
    do: [%{kind: :added} | tested(changeset)]

  defp entries(%Changeset{action_type: :destroy}, _connection), do: [%{kind: :removed}]

  defp entries(%Changeset{action_type: :update} = changeset, connection),
    do: updated(changeset, connection) ++ tested(changeset)

  defp tested(%Changeset{context: %{connection_test: %{outcome: outcome}}}),
    do: [%{kind: :tested, outcome: outcome}]

  defp tested(_changeset), do: []

  defp updated(%Changeset{data: before} = changeset, connection) do
    [
      secret_replaced(Changeset.get_argument(changeset, :secret)),
      paused(before.paused_at, connection.paused_at),
      trusted(before.trusted_at, connection.trusted_at),
      Enum.any?(@settings, &(Map.get(before, &1) != Map.get(connection, &1))) &&
        %{kind: :changed}
    ]
    |> Enum.filter(& &1)
  end

  defp secret_replaced(secret) when is_binary(secret) do
    case String.trim(secret) do
      "" -> nil
      _typed -> %{kind: :secret_replaced}
    end
  end

  defp secret_replaced(_none), do: nil

  defp paused(nil, %DateTime{}), do: %{kind: :paused}
  defp paused(%DateTime{}, nil), do: %{kind: :resumed}
  defp paused(_before, _after), do: nil

  defp trusted(nil, %DateTime{}), do: %{kind: :trusted}
  defp trusted(%DateTime{}, nil), do: %{kind: :untrusted}
  defp trusted(_before, _after), do: nil

  defp fields(entry, connection, changeset, context) do
    Map.merge(entry, %{
      connection_id: connection.id,
      name: to_string(connection.name),
      reason: reason(changeset, entry.kind),
      by_id: context.actor && Map.get(context.actor, :id)
    })
  end

  defp reason(_changeset, kind) when kind in [:added, :tested], do: nil

  defp reason(changeset, _kind) do
    case Changeset.fetch_argument(changeset, :reason) do
      {:ok, reason} when is_binary(reason) -> reason
      _none -> nil
    end
  end
end
