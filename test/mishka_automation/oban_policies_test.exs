# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ObanPoliciesTest do
  @moduledoc """
  Every action AshOban runs passes its resource's policies as AshOban asks it: with authorization on,
  no actor and AshOban's private context. A bypass of a fragment stands behind the resource's own
  policies, so one of those that holds for every action refuses the job each time it comes, and only the
  queue tells of it.
  """
  use MishkaAutomation.Test.Case, async: true

  @as_a_job %{private: %{ash_oban?: true}}

  test "every scheduled action and every trigger's actions are allowed to their job" do
    asked =
      for resource <- Ash.Domain.Info.resources(MishkaAutomation),
          AshOban in Spark.extensions(resource),
          name <- names(resource),
          do: {resource, Ash.Resource.Info.action(resource, name)}

    assert {MishkaAutomation.ChannelEvent, :trim} in Enum.map(asked, &named/1)
    assert length(asked) > 100

    refused =
      for {resource, action} <- asked, not allowed?(resource, action), do: {resource, action}

    assert Enum.map(refused, &named/1) == []
  end

  defp named({resource, action}), do: {resource, action.name}

  defp names(resource) do
    scheduled = resource |> AshOban.Info.oban_scheduled_actions() |> Enum.map(& &1.action)

    triggered =
      for trigger <- AshOban.Info.oban_triggers(resource),
          name <- [
            trigger.action,
            trigger.on_error,
            trigger.read_action || Ash.Resource.Info.primary_action!(resource, :read).name,
            trigger.worker_read_action
          ],
          name != nil,
          do: name

    Enum.uniq(scheduled ++ triggered)
  end

  # The policies alone are asked, so no change, preparation or validation of the action runs. A read
  # that a policy narrows finds nothing for a job, so it counts as refused.
  defp allowed?(resource, action) do
    case resource |> subject(action) |> Ash.can(nil, alter_source?: true) do
      {:ok, true, %Ash.Query{filter: filter}} -> filter == nil
      {:ok, true, _subject} -> true
      {:ok, true} -> true
      _refused -> false
    end
  end

  defp subject(resource, action) do
    base =
      case action.type do
        :read -> Ash.Query.new(resource)
        :action -> Ash.ActionInput.new(resource)
        :create -> Ash.Changeset.new(resource)
        _on_a_row -> resource |> struct(site_id: Ash.UUID.generate()) |> Ash.Changeset.new()
      end

    %{base | action: action, domain: MishkaAutomation, tenant: Ash.UUID.generate()}
    |> job(action.type)
  end

  defp job(query, :read), do: Ash.Query.set_context(query, @as_a_job)
  defp job(input, :action), do: Ash.ActionInput.set_context(input, @as_a_job)
  defp job(changeset, _writes), do: Ash.Changeset.set_context(changeset, @as_a_job)
end
