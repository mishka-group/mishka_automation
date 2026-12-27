# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubLiveTrust do
  @moduledoc """
  Keeps the line of the activity log whenever `live_alone` of a `MishkaAutomation.HubClient` changes
  (ADR 0098), in the same transaction: a client let to change what is live without asking
  (`:live_alone`), or set to ask again (`:live_asks`), with who and why
  (`MishkaAutomation.ToolChange :client_live`, which nobody calls: a line says what the switch did).
  The line is announced once both are kept.

  With `ends: :only_reads` (`:change_scope`) it takes the trust away first when the client only reads
  after the change, or did before it (`MishkaAutomation.Hub.OnlyReads`): nobody sees a trust on a client that
  only reads, so it never comes back with the right to write.

  A caller that runs `:trust_live` inside its own transaction
  (`MishkaAutomation.Resources.Changes.HubMcpTrust`) gives it `by_caller/0` as context and adds
  `after_commit/1` to its own changeset.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Hub.OnlyReads
  alias MishkaAutomation.ToolChange
  alias MishkaCmsCore.Activity.Behaviours.UnionSource

  @impl true
  def change(changeset, opts, context) do
    changeset
    |> ended(opts[:ends])
    |> Ash.Changeset.after_action(fn changeset, client ->
      case changeset.data.live_alone == client.live_alone do
        true -> {:ok, client}
        false -> kept(client, Ash.Changeset.get_argument(changeset, :why), context.actor)
      end
    end)
    |> announce()
  end

  @doc "The context of a `:trust_live` run inside a caller's transaction: the caller announces it (`after_commit/1`)."
  @spec by_caller() :: map()
  def by_caller, do: %{hub_live_trust: :by_caller}

  @doc "Adds to `changeset` the step that announces the kept lines of its site, once its transaction is kept."
  @spec after_commit(Ash.Changeset.t()) :: Ash.Changeset.t()
  def after_commit(changeset), do: Ash.Changeset.after_transaction(changeset, &announced/2)

  defp announce(%{context: %{hub_live_trust: :by_caller}} = changeset), do: changeset
  defp announce(changeset), do: after_commit(changeset)

  defp ended(changeset, nil), do: changeset

  defp ended(changeset, :only_reads) do
    Ash.Changeset.before_action(changeset, fn %{data: client} = changeset ->
      after_it = Map.merge(client, Map.take(changeset.attributes, [:read_only, :group]))

      case client.live_alone and Enum.any?(OnlyReads.clients([client, after_it])) do
        true -> Ash.Changeset.force_change_attribute(changeset, :live_alone, false)
        false -> changeset
      end
    end)
  end

  defp kept(client, why, actor) do
    line =
      ToolChange
      |> Ash.Changeset.for_create(
        :client_live,
        %{
          kind: (client.live_alone && :live_alone) || :live_asks,
          client_id: client.id,
          reason: why
        },
        actor: actor,
        tenant: client.site_id,
        authorize?: false
      )
      |> Ash.create()

    with {:ok, _line} <- line, do: {:ok, client}
  end

  defp announced(_changeset, {:ok, client}) do
    UnionSource.changed(client.site_id)
    {:ok, client}
  end

  defp announced(_changeset, error), do: error
end
