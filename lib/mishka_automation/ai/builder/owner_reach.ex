# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Builder.OwnerReach do
  @moduledoc """
  The tools a workflow's owner may not use (#304). A run nobody starts by hand (a schedule, an
  event, a webhook) acts as the owner (`MishkaAutomation.Resources.Actions.Fire`), so an agent step
  goes on without them, or ends `no_tools`. The builder's tool cards and the Audit say it before
  the workflow is published; a run a person starts acts as that person and may differ.
  """
  alias MishkaAutomation.Hub.{Caller, Catalog}
  alias MishkaAutomation.Tools.Rights

  @doc """
  Which of the tools `names` the owner of the workflow `workflow_id` of `site_id` has no right to,
  as the hub decides for a run of theirs (`MishkaAutomation.Hub.Catalog.kept_from/3`). `viewer`
  stands for the owner of a workflow not saved yet (nil), and is not read again when they own it. An
  owner who is gone, or none, is none: that run fails before any step. At most two reads of the
  owner, and one or two of the outside servers when a name is an outside server's.
  """
  @spec not_for_owner([String.t()], String.t() | nil, String.t(), map() | nil) ::
          MapSet.t(String.t())
  def not_for_owner([], _workflow_id, _site_id, _viewer), do: MapSet.new()

  def not_for_owner(names, workflow_id, site_id, viewer) do
    with %{} = owner <- Rights.runs_as(workflow_id, site_id, viewer),
         {:ok, caller} <-
           Caller.builder(%{user: owner, site_id: site_id, group: "all", read_only: false}) do
      outside = if Enum.any?(names, &String.starts_with?(&1, "outside:")), do: nil, else: []

      for {name, :no_right} <-
            caller
            |> Catalog.verdicts("all", names, outside)
            |> Catalog.kept_from(names, site_id),
          into: MapSet.new(),
          do: name
    else
      _nobody -> MapSet.new()
    end
  end
end
