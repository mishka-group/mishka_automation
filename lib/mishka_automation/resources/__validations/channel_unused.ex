# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.ChannelUnused do
  @moduledoc """
  Refuses to remove a `MishkaAutomation.Channel` that a workflow of its site sends through (in
  its draft or its live version, archived ones left out), naming the first of them. One read of
  the workflows that name its key (`MishkaAutomation.Workflow`'s `:holding_channel`), without
  authorization: a workflow the person may not see still sends through it.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  @named 3

  @impl true
  def validate(changeset, _opts, _context) do
    MishkaAutomation.Workflow
    |> Ash.Query.for_read(:holding_channel, %{key: MishkaAutomation.Channel.key(changeset.data)},
      authorize?: false
    )
    |> Ash.Query.select([:id, :name])
    |> Ash.read(
      tenant: changeset.data.site_id,
      authorize?: false,
      page: [limit: @named, count: true]
    )
    |> unused()
  end

  defp unused({:ok, %{results: []}}), do: :ok

  defp unused({:ok, %{results: workflows, count: count}}),
    do:
      {:error,
       field: :id,
       message:
         gettext(
           ".input {$count :number}\n.match $count\none {{1 workflow sends through this channel: {$names}. Change its steps first.}}\n* {{{$count} workflows send through this channel, {$names} among them. Change their steps first.}}",
           count: count,
           names: Enum.map_join(workflows, ", ", & &1.name)
         )}

  defp unused({:error, error}), do: {:error, error}
end
