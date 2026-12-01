# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Library do
  @moduledoc """
  What the workflow builder shows for a step type: its icon, the colour of
  its tile, and the small line under a step's name on the canvas. Every step type registered on
  `"automation:step_types"` (`MishkaAutomation.StepTypes`) is drawn from here, an extension's as
  well as the core's.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.StepTypes
  alias MishkaAutomationWeb.Design

  @icons %{
    "http" => "globe",
    "health_check" => "check",
    "delay" => "clock",
    "condition" => "branch",
    "approval" => "user",
    "question" => "chat",
    "fan_out" => "split",
    "for_each" => "list",
    "join" => "route"
  }

  @tones %{ai: "ai", agent: "ai", human: "human", check: "checks"}

  @doc "The design icon of a step type: its own, else its kind's."
  @spec icon(String.t() | nil) :: String.t()
  def icon(type) do
    case Map.fetch(@icons, type) do
      {:ok, icon} -> icon
      :error -> kind_icon(type)
    end
  end

  defp kind_icon(type) do
    case kind(type) do
      nil -> "bolt"
      kind -> Design.step_kind(kind).icon
    end
  end

  @doc "The colour of a step type's tile: `ai`, `human`, `checks` or `action`."
  @spec tone(String.t() | nil) :: String.t()
  def tone(type), do: Map.get(@tones, kind(type), "action")

  @doc "The kind of a step type (`MishkaAutomation.StepType`), or `nil` when it is not installed."
  @spec kind(String.t() | nil) :: MishkaAutomation.StepType.kind() | nil
  def kind(type) do
    case StepTypes.fetch(type) do
      {:ok, module} -> module.__step_type__().kind
      :error -> nil
    end
  end

  @doc """
  The small line under a step's name: its type, and how often it is tried again when it fails
  (`http · 2 retries`).
  """
  @spec line(map()) :: String.t()
  def line(step) do
    retries = (get_in(step, ["retry", "max_attempts"]) || 3) - 1

    case retries do
      0 -> step["type"]
      n -> step["type"] <> " · " <> ngettext("1 retry", "%{count} retries", n)
    end
  end
end
