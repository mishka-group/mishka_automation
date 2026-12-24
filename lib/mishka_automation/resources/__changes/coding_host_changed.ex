# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CodingHostChanged do
  @moduledoc """
  The change of `MishkaAutomation.CodingHostChange`: writes the host as the list keeps it
  (`MishkaAutomation.Coding.Workspace.host/1`), and refuses one that changes nothing, a list that is
  full and a site that is not the person's. The open activity logs of the site hear of it.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Coding.Workspace
  alias MishkaCmsCore.Activity.Behaviours.UnionSource

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    allowed? = Changeset.get_attribute(changeset, :allowed)

    with :ok <- own_site(actor, changeset.to_tenant),
         {:ok, host} <- changeset |> Changeset.get_attribute(:host) |> Workspace.host() do
      changeset
      |> Changeset.force_change_attribute(:host, host)
      |> Changeset.before_action(&fits(&1, host, allowed?, Workspace.hosts(&1.to_tenant)))
      |> Changeset.after_action(fn _changeset, line ->
        UnionSource.changed(line.site_id)
        {:ok, line}
      end)
    else
      {:error, sentence} -> refused(changeset, sentence)
    end
  end

  defp own_site(%{site_id: site_id}, tenant) when is_binary(site_id) and site_id != tenant,
    do: {:error, gettext("You may change the list of your own site only.")}

  defp own_site(_actor, _tenant), do: :ok

  defp fits(changeset, host, true, hosts) do
    cond do
      host in hosts ->
        refused(changeset, gettext("This host is already on the list."))

      length(hosts) >= Workspace.most() ->
        refused(
          changeset,
          gettext("The list is full. It holds {$most} hosts.", most: Workspace.most())
        )

      true ->
        changeset
    end
  end

  defp fits(changeset, host, false, hosts) do
    case host in hosts do
      true -> changeset
      false -> refused(changeset, gettext("This host is not on the list any more."))
    end
  end

  defp refused(changeset, sentence),
    do: Changeset.add_error(changeset, field: :host, message: sentence)
end
