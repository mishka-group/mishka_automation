# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.TriggerLimits do
  @moduledoc """
  A trigger's own limits on words from outside (`MishkaAutomation.Guard.Limits`): the numbers a person typed, each checked as
  the site's default of its name is, and the path of a webhook's writer (`writer_in`). A value left empty follows the site.
  Each change is a line of the activity log (`MishkaAutomation.TriggerChange`) that names what changed.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Guard.Limits
  alias MishkaAutomation.TriggerChange
  alias MishkaAutomation.Triggers.Defaults
  alias MishkaCmsCore.Activity.Behaviours.UnionSource

  @path ~r/\A[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*\z/

  @impl true
  def change(changeset, _opts, context) do
    typed =
      changeset
      |> Changeset.get_argument(:limits)
      |> Map.new(fn {name, value} -> {to_string(name), value} end)
      |> Map.reject(fn {_name, value} -> value in [nil, ""] end)

    with {:ok, numbers} <- typed |> Map.take(Limits.names()) |> Defaults.check(),
         {:ok, path} <- path(typed["writer_in"], changeset.data) do
      changeset
      |> Changeset.force_change_attribute(:limits, Map.merge(numbers, path))
      |> Changeset.after_action(fn changeset, trigger ->
        line(trigger, changed(changeset.data.limits, trigger.limits), context)
      end)
    else
      {:error, refused} ->
        Enum.reduce(refused, changeset, fn {name, message}, changeset ->
          Changeset.add_error(changeset, field: String.to_existing_atom(name), message: message)
        end)
    end
  end

  defp path(nil, _trigger), do: {:ok, %{}}

  defp path(path, %{type: "webhook"}) when is_binary(path) do
    path = String.trim(path)

    case String.length(path) <= 200 and path =~ @path do
      true ->
        {:ok, %{"writer_in" => path}}

      false ->
        refused(
          gettext("Write the names of its fields with a dot between, such as sender.login.")
        )
    end
  end

  defp path(_path, _trigger), do: refused(gettext("Only a webhook brings its writer in a field."))

  defp refused(message), do: {:error, %{"writer_in" => message}}

  defp changed(before, now),
    do:
      for(
        name <- (Map.keys(before) ++ Map.keys(now)) |> Enum.uniq() |> Enum.sort(),
        before[name] != now[name],
        do: name
      )

  defp line(trigger, [], _context), do: {:ok, trigger}

  defp line(trigger, fields, %{actor: actor}) do
    line = %{
      trigger_id: trigger.id,
      workflow_id: trigger.workflow_id,
      title: trigger.title,
      kind: :limits_changed,
      fields: fields,
      by_id: actor && Map.get(actor, :id)
    }

    with {:ok, _line} <-
           TriggerChange
           |> Changeset.for_create(:record, line, tenant: trigger.site_id, authorize?: false)
           |> Ash.create() do
      UnionSource.changed(trigger.site_id)
      {:ok, trigger}
    end
  end
end
