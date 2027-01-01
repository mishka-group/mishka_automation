# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.HealthCheck do
  @moduledoc """
  Asks a web address whether it is well: one GET, timed. The step follows `healthy` when the
  status is expected (200–399 when `expect_status` is empty), the answer came within
  `max_latency_ms`, and the body holds `contains` when it is set; otherwise `unhealthy`. A server
  that cannot be reached, or whose answer is larger than the site reads, is `unhealthy` too: an unhealthy answer is what this step is for, not a
  failure of the step. An address that moved is asked where it went
  (`MishkaAutomation.StepType.Net`), unless `expect_status` names a redirect's own status. When words from
  outside the site are in the address, one that moved to another host is answered by the redirect itself.

  `url_from` reads the address from the step's data instead, as a dotted path: `item` for the
  item of a group that runs for each item, `input.site` for a run's input. An address the path
  does not hold, or that is not a web address, is `unhealthy` with the reason.

  With `described`, a web page is `unhealthy` too when it has no title or no description
  (`<meta name="description">`), the two lines a search shows of it. An answer that is no HTML,
  such as a picture or a feed, has none and is not asked for them.
  """

  use MishkaAutomation.StepType,
    key: "health_check",
    label: "Check a web address",
    summary: "Asks a web address once, and goes on as healthy or unhealthy.",
    kind: :check,
    effect: :outside,
    reads_when: %{},
    sandbox_runs: true,
    repeat: :harmless,
    memory: true,
    outcomes: ["healthy", "unhealthy"],
    failures: ["unhealthy"],
    settings: MishkaAutomation.StepType.HealthCheck.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Guard.Floor
  alias MishkaAutomation.Html
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.StepType.Net
  alias MishkaAutomation.Tools.Handed

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "ping, uptime, monitor, status page, is it up"

  defmodule Settings do
    @moduledoc "The settings of a health check step."
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :url, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=2048])"

      field :url_from, String.t(),
        derives:
          "sanitize(trim) validate(optional=[string, max_len=200, regex=^[a-z0-9_]+(\\.[a-z0-9_]+)*$])",
        doc: "A path of the step's data that holds the address, such as `item`; wins over `url`."

      field :expect_status, list(),
        default: [],
        derives: "validate(list, max_len=20, each=[integer, min_len=100, max_len=599])"

      field :max_latency_ms, integer(),
        default: 2_000,
        derives: "validate(integer, min_len=10, max_len=60000)"

      field :contains, String.t(), derives: "validate(optional=[string, max_len=500])"

      field :described, boolean(),
        default: false,
        derives: "validate(boolean)",
        doc: "Whether a web page must have a title and a description."

      field :timeout_ms, integer(),
        default: 10_000,
        derives: "validate(integer, min_len=100, max_len=60000)"
    end

    @doc false
    def check(%{url_from: from} = attrs) when is_binary(from) and from != "", do: {:ok, attrs}

    def check(%{url: url} = attrs) when is_binary(url) and url != "" do
      case url =~ "{{" do
        true -> {:error, %{field: :url, action: :url, message: no_value()}}
        false -> Net.url_setting(attrs)
      end
    end

    def check(_attrs) do
      {:error,
       %{
         field: :url,
         action: :required_fields,
         message: gettext("Give the address, or the path of the data that holds it.")
       }}
    end

    defp no_value,
      do:
        gettext(
          "An address here takes no \\{\\{value\\}\\}. Write the value's path, such as input.page, in \"Address from an earlier step\"."
        )
  end

  defmodule Output do
    @moduledoc "What a health check hands on: the answer and what was wrong with it."
    use GuardedStruct

    guardedstruct do
      field :healthy, boolean(), derives: "validate(boolean)", doc: "Whether it is well."

      field :url, String.t(),
        derives: "validate(optional=[string])",
        doc: "The address it asked."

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
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      url: gettext("Address"),
      url_from: gettext("Address from an earlier step"),
      expect_status: gettext("Expected status codes"),
      max_latency_ms: gettext("Slowest answer allowed (ms)"),
      contains: gettext("The page contains"),
      described: gettext("A page has a title and a description"),
      timeout_ms: gettext("Wait at most (ms)")
    }

  @impl MishkaAutomation.StepType
  @doc "What it measured is its own."
  def typed(_settings),
    do: %{
      "healthy" => %{"yes_no" => true},
      "status" => %{"number" => true},
      "latency_ms" => %{"number" => true}
    }

  @impl Jido.Action
  def run(%{settings: settings} = params, context) do
    started = System.monotonic_time(:millisecond)
    input = Map.get(params, :input) || %{}
    address = address(settings, input)
    stay = if stays?(settings, input, context), do: :answer
    result = asked(address, settings, Map.put(context, :stay, stay))
    latency = System.monotonic_time(:millisecond) - started
    {outcome, output} = judge(result, latency, settings, context)

    output =
      Map.merge(output, %{
        "latency_ms" => latency,
        "healthy" => outcome == "healthy",
        "url" => said(address)
      })

    {:ok, %{outcome: outcome, output: output}}
  end

  defp said({:ok, url}), do: url
  defp said({:error, _none}), do: nil

  @impl MishkaAutomation.StepType
  @doc "The path its address is read from."
  def reads(%{"url_from" => path}) when is_binary(path), do: [path]
  def reads(_settings), do: []

  @impl MishkaAutomation.StepType
  @doc "The address it asks."
  def reaches(%{"url_from" => path}) when is_binary(path) and path != "",
    do: {:address, from(path)}

  def reaches(%{"url" => url}) when is_binary(url), do: {:address, url}
  def reaches(_settings), do: :anyone

  defp from(path), do: "{{" <> path <> "}}"

  @impl MishkaAutomation.StepType
  @doc "The address a sandbox run writes down in place of asking it, a secret hidden."
  @spec preview(struct(), map()) :: map()
  def preview(settings, context),
    do: %{"url" => context[:data] |> Lines.received() |> asks(settings)}

  @impl MishkaAutomation.StepType
  @doc "The answer a sandbox run goes on with: the address is well."
  @spec sample(struct(), map()) :: map()
  def sample(settings, context) do
    %{
      "healthy" => true,
      "url" => asks(context[:data], settings),
      "status" => List.first(settings.expect_status) || 200,
      "reason" => nil,
      "latency_ms" => 0
    }
  end

  defp asks(data, settings) do
    case address(settings, data || %{}) do
      {:ok, url} -> url
      {:error, _no_address} -> nil
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The address it would ask, as the card a person lets the step run on says it, a secret hidden."
  def card(settings, context) do
    data = context[:data] || %{}
    place = gettext("What it asks")
    said = fn data -> [{gettext("Address"), settings |> address(data) |> said()}] end

    %{
      prompt: gettext("A call to a web address"),
      body: data |> Lines.received() |> said.() |> Handed.lines(place) |> Enum.join("\n"),
      look: data |> Lines.received() |> said.() |> Handed.listed(place),
      handed: data |> said.() |> Enum.map(&Tuple.to_list/1) |> Handed.seal()
    }
  end

  defp stays?(%{url_from: path}, input, context) when is_binary(path) and path != "",
    do: path |> from() |> Floor.stays?(input, context)

  defp stays?(_settings, _input, _context), do: false

  defp address(%{url_from: from}, input) when is_binary(from) and from != "" do
    case get_in(input, String.split(from, ".")) do
      url when is_binary(url) and url != "" ->
        {:ok, url}

      _missing ->
        {:error, plain("default", gettext_noop("There is no address at {$path}."), path: from)}
    end
  end

  defp address(%{url: url}, _input), do: {:ok, url}

  defp asked({:ok, url}, settings, context) do
    Net.request(%{
      method: "GET",
      url: url,
      timeout_ms: settings.timeout_ms,
      site_id: context[:site_id],
      follow: Net.follow?(settings.expect_status),
      stay: context[:stay]
    })
  end

  defp asked({:error, reason}, _settings, _context), do: {:error, reason}

  defp judge({why, reason}, _latency, _settings, _context) when why in [:refused, :error],
    do: {"unhealthy", %{"reason" => reason}}

  defp judge({:ok, response}, latency, settings, context) do
    reason = problem(response, latency, settings, context)
    output = %{"status" => response.status, "reason" => reason}
    {health(reason), output}
  end

  defp problem(response, latency, settings, context) do
    with :ok <- status(response.status, settings.expect_status),
         :ok <- speed(latency, settings.max_latency_ms),
         :ok <- body(response.body, settings.contains),
         :ok <- described(response, settings.described, context) do
      nil
    end
  end

  defp status(status, expected), do: status(status, expected?(status, expected), :checked)

  defp status(_status, true, :checked), do: :ok

  defp status(status, false, :checked),
    do: plain("default", gettext_noop("The server answered {$status}."), status: status)

  defp expected?(status, []), do: status in 200..399
  defp expected?(status, expected), do: status in expected

  defp speed(latency, most) when latency <= most, do: :ok

  defp speed(latency, _most),
    do: plain("default", gettext_noop("The answer took {$ms} ms."), ms: latency)

  defp body(_body, nil), do: :ok
  defp body(body, text), do: holds(body_has?(body, text))

  defp holds(true), do: :ok
  defp holds(false), do: gettext("The answer does not hold the expected text.")

  defp described(%{body: body} = response, true, context) when is_binary(body) do
    case response |> Req.Response.get_header("content-type") |> Enum.join() do
      "text/html" <> _charset ->
        body |> Html.document(most_bytes: SiteLimits.page_bytes(context[:site_id])) |> named()

      _no_page ->
        :ok
    end
  end

  defp described(_response, _not_asked, _context), do: :ok

  defp named({:error, sentence}), do: sentence

  defp named({:ok, page}) do
    title = page |> LazyHTML.query("head title") |> LazyHTML.text()

    descriptions =
      page |> LazyHTML.query(~s(head meta[name="description"])) |> LazyHTML.attribute("content")

    cond do
      blank?(title) -> gettext("The page has no title.")
      Enum.all?(descriptions, &blank?/1) -> gettext("The page has no description.")
      true -> :ok
    end
  end

  defp blank?(text), do: String.trim(text) == ""

  defp health(nil), do: "healthy"
  defp health(_reason), do: "unhealthy"

  defp body_has?(body, text) when is_binary(body), do: String.contains?(body, text)
  defp body_has?(body, text), do: body |> JSON.encode!() |> String.contains?(text)
end
