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
    def check(attrs) do
      url = Map.get(attrs, :url)

      if not is_binary(url) or Net.web_url?(String.trim(url)),
        do: {:ok, attrs},
        else:
          {:error,
           %{
             field: :url,
             action: :url,
             message: gettext("The address must start with http:// or https://.")
           }}
    end
  end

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

    {outcome, output} =
      case result do
        {:ok, response} -> judge(response, latency, settings)
        {:error, reason} -> {"unhealthy", %{"reason" => reason}}
      end

    {:ok, %{outcome: outcome, output: Map.put(output, "latency_ms", latency)}}
  end

  defp judge(response, latency, settings) do
    reason =
      cond do
        not status_ok?(response.status, settings.expect_status) ->
          gettext("The server answered %{status}.", status: response.status)

        latency > settings.max_latency_ms ->
          gettext("The answer took %{ms} ms.", ms: latency)

        settings.contains && not body_has?(response.body, settings.contains) ->
          gettext("The answer does not hold the expected text.")

        true ->
          nil
      end

    output = %{"status" => response.status, "reason" => reason}
    {if(reason, do: "unhealthy", else: "healthy"), output}
  end

  defp status_ok?(status, []), do: status in 200..399
  defp status_ok?(status, expected), do: status in expected

  defp body_has?(body, text) when is_binary(body), do: String.contains?(body, text)
  defp body_has?(body, text), do: body |> JSON.encode!() |> String.contains?(text)
end
