# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.JobLog do
  @moduledoc """
  The line a failed background job leaves in the server's log.

  AshOban logs the whole error of a trigger's job, and an error's text may hold what a person wrote.
  A primary `:logger` filter (`log_filter/2`) keeps the line's own words for the jobs of Automation:
  the resource, the row and the action, with the names of the errors and none of their text. The
  whole error stays where Oban keeps it, in the job's own row (`errors`), for who looks for the
  cause.

  For every other event of the node the filter is one look into a map.
  """

  alias MishkaAutomation.Helpers.LogFilter

  @doc "Puts the filter in place for every trigger of Automation's resources."
  @spec attach() :: :ok
  def attach do
    modules =
      for resource <- Ash.Domain.Info.resources(MishkaAutomation),
          trigger <- AshOban.Info.oban_triggers(resource),
          module <- [trigger.worker, trigger.scheduler],
          not is_nil(module),
          into: %{},
          do: {module, true}

    LogFilter.ensure(__MODULE__, {&__MODULE__.log_filter/2, modules})
  end

  @doc "The primary `:logger` filter: a line of one of `modules` with no error's text in it."
  @spec log_filter(:logger.log_event(), %{module() => true}) :: :logger.log_event()
  def log_filter(%{msg: {:string, text}, meta: %{mfa: {module, _, _}}} = event, modules)
      when is_map_key(modules, module) do
    case text |> IO.chardata_to_string() |> String.split("** (", parts: 2) do
      [_no_error] ->
        event

      [said, error] ->
        %{event | msg: {:string, String.trim_trailing(said) <> " " <> names(error)}}
    end
  end

  def log_filter(event, _modules), do: event

  # An error names itself as "** (Module)", and so does each one inside it.
  defp names(error) do
    ~r/\*\* \(([A-Z][\w.]*)\)/
    |> Regex.scan("** (" <> error, capture: :all_but_first)
    |> List.flatten()
    |> Enum.uniq()
    |> Enum.join(", ")
  end
end
