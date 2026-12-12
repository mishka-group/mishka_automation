# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.HubDoor do
  @moduledoc """
  The work of `MishkaAutomation.HubDoor`'s actions: each reads the caller from the action's
  context (`:hub_caller`) and asks `MishkaAutomation.Hub.Catalog` or `MishkaAutomation.Hub.Call`.
  Every answer is a map with a `"status"`: `ok`, `asked`, `done`, `refused` or `failed`.
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Call, Caller, Catalog, Tool}

  @impl true
  def run(input, opts, context) do
    case caller(context) do
      %Caller{} = caller -> {:ok, answer(opts[:op], caller, input.arguments)}
      nil -> {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  defp caller(%{source_context: %{hub_caller: %Caller{} = caller}}), do: caller
  defp caller(_context), do: nil

  defp answer(:find, caller, arguments) do
    tools =
      caller
      |> Catalog.find(caller.group, arguments[:text])
      |> Enum.map(&%{"name" => &1.name, "summary" => &1.summary, "risk" => to_string(&1.risk)})

    %{"status" => "ok", "tools" => tools}
  end

  defp answer(:describe, caller, %{name: name}) do
    case Catalog.describe(caller, caller.group, name) do
      {:ok, tool} ->
        %{
          "status" => "ok",
          "name" => tool.name,
          "summary" => tool.summary,
          "risk" => to_string(tool.risk),
          "arguments" => schema(tool)
        }

      {:error, :not_found} ->
        refused(:not_found)
    end
  end

  defp answer(:call, caller, %{name: name} = arguments),
    do: caller |> Call.run(name, arguments[:arguments] || %{}) |> said()

  defp answer(:status, caller, %{call: call_id}), do: caller |> Call.status(call_id) |> said()

  defp answer(:lua, _caller, _arguments),
    do: %{
      "status" => "refused",
      "reason" => "not_open",
      "message" => gettext("Code mode is not open yet; use find_tools and call_tool.")
    }

  defp schema(%Tool{} = tool) do
    action = Ash.Resource.Info.action(tool.resource, tool.action)

    %AshAi.Tool{
      name: :hub_tool,
      resource: tool.resource,
      action: action,
      domain: Ash.Resource.Info.domain(tool.resource),
      description: tool.summary || tool.name,
      load: [],
      arguments: [],
      identity: nil,
      get_by: nil,
      read_action: nil
    }
    |> AshAi.Tools.parameter_schema(strict: false)
  end

  defp said({:ok, result}), do: %{"status" => "ok", "result" => result}

  defp said({:asked, %{call: call, card: card}}),
    do: %{
      "status" => "asked",
      "call" => call,
      "card" => card,
      "message" =>
        gettext("A person decides first. Ask decision_status with this call once they answer.")
    }

  defp said({:done, outcome}), do: %{"status" => "done", "outcome" => to_string(outcome)}
  defp said({:failed, message}), do: %{"status" => "failed", "message" => message}
  defp said({:refused, reason}), do: refused(reason)

  defp refused({:slow_down, ms}),
    do: %{
      "status" => "refused",
      "reason" => "slow_down",
      "wait_ms" => ms,
      "message" => gettext("Too many calls this minute. Wait and try again.")
    }

  defp refused({:check, sentence}),
    do: %{"status" => "refused", "reason" => "check", "message" => sentence}

  defp refused(:not_found),
    do: %{
      "status" => "refused",
      "reason" => "not_found",
      "message" => gettext("No tool of this name is open to you here. Use find_tools.")
    }

  defp refused(reason), do: %{"status" => "refused", "reason" => to_string(reason)}
end
