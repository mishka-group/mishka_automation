# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.Http do
  @moduledoc """
  Sends one HTTP request and passes on the answer: status, headers and body (decoded when it is
  JSON). A status outside `expect_status` (2xx when empty) fails the step. A request other than
  GET or HEAD carries the step's stable key as `idempotency-key`, so a server that honours it
  does the work once when the engine repeats a step after a crash (ADR 0004).
  """

  use MishkaAutomation.StepType,
    key: "http",
    kind: :tool,
    effect: :outside,
    outcomes: ["ok"],
    settings: MishkaAutomation.StepTypes.Http.Settings

  alias MishkaAutomation.StepTypes.Net

  defmodule Settings do
    @moduledoc "The settings of an HTTP step."
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :method, String.t(),
        default: "GET",
        derives:
          "sanitize(trim, upcase) validate(enum=String[GET::POST::PUT::PATCH::DELETE::HEAD])"

      field :url, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=2048)"

      dynamic_field :headers, doc: "Header names and values, both text."

      field :body, String.t(), derives: "validate(optional=[string, max_len=100000])"

      field :timeout_ms, integer(),
        default: 10_000,
        derives: "validate(integer, min_len=100, max_len=60000)"

      field :expect_status, list(),
        default: [],
        derives: "validate(list, max_len=20, each=[integer, min_len=100, max_len=599])"
    end

    @doc false
    def check(attrs) do
      with {:ok, attrs} <- Net.url_setting(attrs),
           :ok <- MishkaAutomation.StepTypes.Http.check_headers(Map.get(attrs, :headers)) do
        {:ok, attrs}
      end
    end
  end

  defmodule Output do
    @moduledoc "What an HTTP step hands on: the answer of the server."
    use GuardedStruct

    guardedstruct do
      field :status, integer(), derives: "validate(integer)", doc: "The status code, like 200."
      dynamic_field :headers, doc: "The answer's headers, by name."
      field :body, any(), doc: "The body: text, or decoded when it is JSON."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The answer of the server."
  def output, do: Output

  @impl MishkaAutomation.StepType
  def label, do: gettext("Call a web address")

  @impl MishkaAutomation.StepType
  def summary, do: gettext("Sends one HTTP request and passes the answer to the next step.")

  @doc false
  @spec check_headers(term()) :: :ok | {:error, map()}
  def check_headers(nil), do: :ok

  def check_headers(headers) when is_map(headers) and map_size(headers) <= 50 do
    headers
    |> Enum.all?(fn {name, value} -> header_name?(name) and header_value?(value) end)
    |> plain_headers()
  end

  def check_headers(_headers), do: headers_error()

  defp plain_headers(true), do: :ok
  defp plain_headers(false), do: headers_error()

  defp header_name?(name),
    do: is_binary(name) and Regex.match?(~r/^[A-Za-z0-9!#$%&'*+.^_`|~-]{1,128}$/, name)

  defp header_value?(value),
    do:
      is_binary(value) and byte_size(value) <= 4096 and not String.contains?(value, ["\r", "\n"])

  defp headers_error,
    do:
      {:error,
       %{
         field: :headers,
         action: :headers,
         message: gettext("Headers are at most 50 names and values of plain text, one line each.")
       }}

  @impl MishkaAutomation.StepType
  @doc "The request a sandbox run writes down: method, address, headers (no secret) and body."
  @spec preview(struct(), map()) :: map()
  def preview(settings, context) do
    MishkaAutomation.Engine.Lines.received(%{
      "method" => settings.method,
      "url" => settings.url,
      "headers" => idempotency(settings, context),
      "body" => settings.body
    })
  end

  @impl Jido.Action
  def run(%{settings: settings}, context) do
    request = %{
      method: settings.method,
      url: settings.url,
      headers: idempotency(settings, context),
      body: settings.body,
      timeout_ms: settings.timeout_ms
    }

    request
    |> Net.request()
    |> answered(settings.expect_status)
  end

  defp answered({:ok, response}, expected),
    do: answered(response, expected?(response.status, expected))

  defp answered({:error, reason}, _expected), do: {:error, reason}

  defp answered(response, true) do
    output = %{
      "status" => response.status,
      "headers" =>
        Map.new(response.headers, fn {name, values} -> {name, Enum.join(values, ", ")} end),
      "body" => response.body
    }

    {:ok, %{outcome: "ok", output: output}}
  end

  defp answered(response, false),
    do: {:error, gettext("The server answered %{status}.", status: response.status)}

  defp idempotency(%{method: method, headers: headers}, %{key: key})
       when method not in ["GET", "HEAD"] and is_binary(key),
       do: Map.put_new(headers || %{}, "idempotency-key", key)

  defp idempotency(%{headers: headers}, _context), do: headers || %{}

  defp expected?(status, []), do: status in 200..299
  defp expected?(status, expected), do: status in expected
end
