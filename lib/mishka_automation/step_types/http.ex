# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.Http do
  @moduledoc """
  Sends one HTTP request and passes on the answer: status, headers and body (decoded when it is
  JSON). A status outside `expect_status` (2xx when empty) fails the step. A request other than
  GET or HEAD carries the step's stable key as `idempotency-key`, so a server that honours it
  does the work once when the engine repeats a step after a crash (ADR 0003).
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
      with :ok <- check_url(Map.get(attrs, :url)),
           :ok <- MishkaAutomation.StepTypes.Http.check_headers(Map.get(attrs, :headers)) do
        {:ok, attrs}
      end
    end

    defp check_url(url) when is_binary(url) do
      if Net.web_url?(String.trim(url)),
        do: :ok,
        else:
          {:error,
           %{
             field: :url,
             action: :url,
             message: gettext("The address must start with http:// or https://.")
           }}
    end

    defp check_url(_url), do: :ok
  end

  @impl MishkaAutomation.StepType
  def label, do: gettext("Call a web address")

  @impl MishkaAutomation.StepType
  def summary, do: gettext("Sends one HTTP request and passes the answer to the next step.")

  @doc false
  @spec check_headers(term()) :: :ok | {:error, map()}
  def check_headers(nil), do: :ok

  def check_headers(headers) when is_map(headers) and map_size(headers) <= 50 do
    if Enum.all?(headers, fn {name, value} -> header_name?(name) and header_value?(value) end),
      do: :ok,
      else: headers_error()
  end

  def check_headers(_headers), do: headers_error()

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

  @impl Jido.Action
  def run(%{settings: settings}, context) do
    headers = idempotency(settings, context)

    case Net.request(%{
           method: settings.method,
           url: settings.url,
           headers: headers,
           body: settings.body,
           timeout_ms: settings.timeout_ms
         }) do
      {:ok, response} ->
        output = %{
          "status" => response.status,
          "headers" =>
            Map.new(response.headers, fn {name, values} -> {name, Enum.join(values, ", ")} end),
          "body" => response.body
        }

        if expected?(response.status, settings.expect_status),
          do: {:ok, %{outcome: "ok", output: output}},
          else: {:error, gettext("The server answered %{status}.", status: response.status)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp idempotency(%{method: method, headers: headers}, context)
       when method not in ["GET", "HEAD"] do
    case Map.get(context, :key) do
      key when is_binary(key) -> Map.put_new(headers || %{}, "idempotency-key", key)
      _ -> headers || %{}
    end
  end

  defp idempotency(%{headers: headers}, _context), do: headers || %{}

  defp expected?(status, []), do: status in 200..299
  defp expected?(status, expected), do: status in expected
end
