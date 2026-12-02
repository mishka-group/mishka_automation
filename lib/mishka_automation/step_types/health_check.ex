# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.HealthCheck do
  @moduledoc """
  Asks a web address whether it is well: one GET, timed. The step follows `healthy` when the
  status is expected (200–399 when `expect_status` is empty), the answer came within
  `max_latency_ms`, and the body holds `contains` when it is set; otherwise `unhealthy`. A server
  that cannot be reached is `unhealthy` too: an unhealthy answer is what this step is for, not a
  failure of the step.
  """

  use MishkaAutomation.StepType,
    key: "health_check",
    kind: :check,
    effect: :none,
    outcomes: ["healthy", "unhealthy"],
    settings: MishkaAutomation.StepTypes.HealthCheck.Settings

  alias MishkaAutomation.StepTypes.Net

  defmodule Settings do
    @moduledoc "The settings of a health check step."
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :url, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=2048)"

      field :expect_status, list(),
        default: [],
        derives: "validate(list, max_len=20, each=[integer, min_len=100, max_len=599])"

      field :max_latency_ms, integer(),
        default: 2_000,
        derives: "validate(integer, min_len=10, max_len=60000)"

      field :contains, String.t(), derives: "validate(optional=[string, max_len=500])"

      field :timeout_ms, integer(),
        default: 10_000,
        derives: "validate(integer, min_len=100, max_len=60000)"
    end

    @doc false
    def check(attrs), do: Net.url_setting(attrs)
  end

  defmodule Output do
    @moduledoc "What a health check hands on: the answer and what was wrong with it."
    use GuardedStruct

    guardedstruct do
      field :status, integer(),
        derives: "validate(optional=[integer])",
        doc: "The status code, when the server answered."

      field :reason, String.t(),
        derives: "validate(optional=[string])",
        doc: "Why it is unhealthy, or empty."

      field :latency_ms, integer(), derives: "validate(integer)", doc: "How long the answer took."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The answer and what was wrong with it."
  def output, do: Output

  @impl MishkaAutomation.StepType
  def label, do: gettext("Check a web address")

  @impl MishkaAutomation.StepType
  def summary,
    do: gettext("Asks a web address once, and goes on as healthy or unhealthy.")

  @impl Jido.Action
  def run(%{settings: settings}, _context) do
    started = System.monotonic_time(:millisecond)
    result = Net.request(%{method: "GET", url: settings.url, timeout_ms: settings.timeout_ms})
    latency = System.monotonic_time(:millisecond) - started
    {outcome, output} = judge(result, latency, settings)
    answer = %{outcome: outcome, output: Map.put(output, "latency_ms", latency)}
    {:ok, answer}
  end

  defp judge({:error, reason}, _latency, _settings), do: {"unhealthy", %{"reason" => reason}}

  defp judge({:ok, response}, latency, settings) do
    reason = problem(response, latency, settings)
    output = %{"status" => response.status, "reason" => reason}
    {health(reason), output}
  end

  defp problem(response, latency, settings) do
    with :ok <- status(response.status, settings.expect_status),
         :ok <- speed(latency, settings.max_latency_ms),
         :ok <- body(response.body, settings.contains) do
      nil
    end
  end

  defp status(status, expected), do: status(status, expected?(status, expected), :checked)

  defp status(_status, true, :checked), do: :ok

  defp status(status, false, :checked),
    do: gettext("The server answered %{status}.", status: status)

  defp expected?(status, []), do: status in 200..399
  defp expected?(status, expected), do: status in expected

  defp speed(latency, most) when latency <= most, do: :ok
  defp speed(latency, _most), do: gettext("The answer took %{ms} ms.", ms: latency)

  defp body(_body, nil), do: :ok
  defp body(body, text), do: holds(body_has?(body, text))

  defp holds(true), do: :ok
  defp holds(false), do: gettext("The answer does not hold the expected text.")

  defp health(nil), do: "healthy"
  defp health(_reason), do: "unhealthy"

  defp body_has?(body, text) when is_binary(body), do: String.contains?(body, text)
  defp body_has?(body, text), do: body |> JSON.encode!() |> String.contains?(text)
end
