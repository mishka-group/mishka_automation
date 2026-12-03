# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.Delay do
  @moduledoc """
  Waits, then goes on. The engine keeps the wake time on the run, so a restart in between loses
  nothing; when the time comes it calls the step again with `:resume` in the context, and the
  step goes on as `ok`.
  """

  use MishkaAutomation.StepType,
    key: "delay",
    kind: :auto,
    waits: true,
    effect: :none,
    outcomes: ["ok"],
    settings: MishkaAutomation.StepTypes.Delay.Settings

  defmodule Settings do
    @moduledoc "How long a delay step waits: at least a second, at most 30 days."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :seconds, integer(),
        enforce: true,
        derives: "sanitize(string_integer) validate(integer, min_len=1, max_len=2592000)"
    end
  end

  @impl MishkaAutomation.StepType
  def label, do: gettext("Wait")

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{seconds: gettext("Wait for (seconds)")}

  @impl MishkaAutomation.StepType
  def summary, do: gettext("Waits for a while, then goes on.")

  @impl Jido.Action
  def run(_params, %{resume: _resume}), do: {:ok, %{outcome: "ok", output: %{}}}

  def run(%{settings: %{seconds: seconds}}, context) do
    now = Map.get(context, :now) || DateTime.utc_now()
    {:ok, %{wait: %{until: DateTime.add(now, seconds, :second)}}}
  end
end
