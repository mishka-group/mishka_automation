# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Http do
  @moduledoc """
  Sends one HTTP request and passes on the answer: status, headers and body (decoded when it is
  JSON). A status outside `expect_status` (2xx when empty) fails the step. A request other than
  GET or HEAD carries the step's stable key as `idempotency-key`, so a server that honours it
  does the work once when the engine repeats a step after a crash (ADR 0004). A GET or HEAD only
  reads (`reads_when`), so the level gate treats it as a read; any other method is an outside
  action (`MishkaAutomation.Trust.Gate`).

  A GET or HEAD to an address that moved goes on to where it went, at most three times, and an
  answer larger than the site reads (5 MB) fails the step (`MishkaAutomation.StepType.Net`). A step
  whose `expect_status` names a redirect's own status (301) gets that answer instead, and one whose
  path or query holds words from outside the site fails when its address moved to another host
  (`MishkaAutomation.Guard.Floor`).

  `receiver` says what the receiver does with that key: `"unknown"` (the default), `"honours"` (it
  answers a second call with the first one's result) or `"ignores"`. A step whose receiver ignores
  it is `repeat: :unsafe` (`repeat_of/1`), so the engine tries it once: a failure follows its
  `error` path instead of a second try. The guide "When a step runs twice" says how to check a
  receiver.

  A step that signs in names a `connection` of its site (`MishkaAutomation.Connection`): its `url`
  may then be only a path under the connection's address (`/orders`), and the connection's kind
  signs the request while it runs (`MishkaAutomation.sign_connection/4`, its `attach/3`), never into
  the settings, the step's log or its output. A header whose name reads like a secret
  (`Authorization`, `X-Api-Key`, a token, a cookie) is refused in the settings: it belongs in a
  connection. The builder's Setup offers the site's connections by name (`setup_keys/1`).

  A connection that refuses the step fails it with the sentence it gives. A refusal of who may
  use it (the workflow is not one it is for, `:not_here`, or a run that started by itself may not
  use it, `:unattended`) is final: the step's retry rule does not try again, since nothing changes
  until a person does. Any other refusal (a paused connection, its calls a minute used up) is
  tried again as the rule says.

  A failure that another try would only repeat is final too: an address `Net.request/1` refuses
  (not `http` or `https`, inside this network) and an answer that says the request itself will not
  do (400, 404, 405, 410, 414, 415, 422, 451). A timeout, a host that cannot be reached or found, a
  429 and a 5xx are tried again as the rule says.

  A 401 or 403 from the other side, and a refusal of who may use it, count toward the workflow
  skipping its runs while the connection is refused; an answer after one that took the secret
  makes the connection work again (`MishkaAutomation.Connection.Skips`, ADR 0020), and a 429, a 5xx
  or no answer says nothing about it.

  A call to the site's own address (`MishkaAutomation.Engine.Origin.own_address?/2`) carries the
  run's origin in a signed `x-mishka-origin` header, so a workflow it starts through the site's
  webhook, its hub or a change made over its API counts as the next one in its chain, and the loop
  guard sees it
  (`MishkaAutomation.Engine.Origin`).

  In a memory run (`MishkaAutomation.Memory`) the connection comes from the node's memory
  (`MishkaAutomation.Memory.Connections`), with the same refusals: no row is read, and its last
  use and a sample of its calls are written by the minute, off the run. The call waits at most
  what is left of the run's time (its context's `:deadline`), when that is less than `timeout_ms`.

  ## Placeholders

  The address, the body and each header's value may hold `{{path}}` placeholders, filled from the
  run when the step runs and in a sandbox's preview, as a Log step's text is
  (`MishkaAutomation.StepType.Helpers`): `https://shop.example.com/orders/{{input.order_id}}`.

    * The address: when it is saved, its placeholders are masked and what is left must still be an
      `http` or `https` address with a host. An address that is one placeholder and nothing else
      (`{{input.url}}`, a page a person names when they start the run) is taken too, never with a
      connection. Once filled, it passes the same address check as any other
      (`MishkaAutomation.StepType.Net.check_address/1`): a value that is not an `http` or `https`
      address, or that turns it into one inside this network, is refused, and with a connection
      the filled path must stay under the connection's address.
    * The body is filled as text. A body that is JSON (an object or a list once its placeholders
      are masked) is filled as JSON: a value inside a JSON string is escaped, so a quote in it
      cannot end the string, and a placeholder outside one is written as JSON
      (`MishkaAutomation.StepType.Helpers.written_body/2`).
    * A header's value is filled as text and must still be one line; header names are not filled.
  """

  use MishkaAutomation.StepType,
    key: "http",
    label: "Call a web address",
    summary: "Sends one HTTP request and passes the answer to the next step.",
    kind: :tool,
    effect: :outside,
    repeat: :keyed,
    memory: true,
    reads_when: %{method: [nil, "GET", "HEAD"]},
    outcomes: ["ok"],
    words: :outside,
    settings: MishkaAutomation.StepType.Http.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Connection.{Calls, Skips}
  alias MishkaAutomation.Engine.{Lines, Origin}
  alias MishkaAutomation.Guard.{Floor, Trusted}
  alias MishkaAutomation.StepType.{Helpers, Net}
  alias MishkaAutomation.Tools.Handed

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "HTTP, API, REST, web service, webhook, URL, fetch, download, curl, GET, POST"

  defmodule Settings do
    @moduledoc """
    The settings of an HTTP step.

    A header's name is text. A draft built as a whole turns the keys of its nested maps into atoms
    the app already knows (`accept`, `host`), so the same header would pass or not by what else had
    run; `check/1` turns each name back to text first.
    """
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :method, String.t(),
        default: "GET",
        derives:
          "sanitize(trim, upcase) validate(enum=String[GET::POST::PUT::PATCH::DELETE::HEAD])"

      field :connection, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=40])"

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

      field :receiver, String.t(),
        default: "unknown",
        derives: "sanitize(trim, downcase) validate(enum=String[unknown::honours::ignores])"
    end

    @doc false
    def check(attrs) do
      headers = names(Map.get(attrs, :headers))

      with {:ok, attrs} <- address(attrs),
           :ok <- MishkaAutomation.StepType.Http.check_headers(headers) do
        {:ok, put_headers(attrs, headers)}
      end
    end

    defp names(%{} = headers),
      do: Map.new(headers, fn {name, value} -> {to_string(name), value} end)

    defp names(headers), do: headers

    defp put_headers(attrs, nil), do: attrs
    defp put_headers(attrs, headers), do: Map.put(attrs, :headers, headers)

    defp address(%{connection: name, url: "/" <> _path} = attrs)
         when is_binary(name) and name != "",
         do: {:ok, attrs}

    defp address(%{url: url} = attrs) when is_binary(url) do
      case url |> String.trim() |> Helpers.parts() do
        [{:path, _path, _written}] ->
          whole_address(attrs)

        _parts ->
          with {:ok, _masked} <- Net.url_setting(%{attrs | url: Helpers.masked(url, "x")}),
               do: {:ok, attrs}
      end
    end

    defp address(attrs), do: Net.url_setting(attrs)

    # An address that is one placeholder is known only once filled, so it never goes with a
    # connection: its sign-in is for the address a person saved.
    defp whole_address(%{connection: name}) when is_binary(name) and name != "" do
      {:error,
       %{
         field: :url,
         action: :url,
         message:
           gettext(
             "With a connection the address may not be only a placeholder: write a path, such as /orders."
           )
       }}
    end

    defp whole_address(attrs), do: {:ok, attrs}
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
  @doc """
  What a repeat of a step with these stored settings does: a GET or HEAD only reads, so it is
  harmless; any other method sends the step's key, and is unsafe when its receiver ignores it.
  """
  def repeat_of(settings) do
    case {reads?(settings), settings["receiver"]} do
      {true, _receiver} -> :harmless
      {false, "ignores"} -> :unsafe
      {false, _receiver} -> :keyed
    end
  end

  defp reads?(settings) do
    method = settings |> Map.get("method", "GET") |> to_string() |> String.upcase()
    method in ["GET", "HEAD"]
  end

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      method: gettext("Method"),
      connection: gettext("Connection"),
      url: gettext("Address"),
      headers: gettext("Headers"),
      body: gettext("Body"),
      timeout_ms: gettext("Wait at most (ms)"),
      expect_status: gettext("Expected status codes"),
      receiver: gettext("Receiver of its key")
    }

  @doc false
  @spec check_headers(term()) :: :ok | {:error, map()}
  def check_headers(nil), do: :ok

  def check_headers(headers) when is_map(headers) and map_size(headers) <= 50 do
    case Enum.find(headers, fn {name, _value} -> secret_name?(name) end) do
      nil ->
        headers
        |> Enum.all?(fn {name, value} -> header_name?(name) and header_value?(value) end)
        |> plain_headers()

      {name, _value} ->
        {:error, %{field: :headers, action: :headers, message: secret_header(name)}}
    end
  end

  def check_headers(_headers), do: headers_error()

  defp plain_headers(true), do: :ok
  defp plain_headers(false), do: headers_error()

  @doc "The sentence a header `name` that carries a secret is refused with."
  @spec secret_header(String.t()) :: String.t()
  def secret_header(name) do
    plain(
      "default",
      gettext_noop(
        "The header \"{$name}\" carries a secret. Save it as a connection in Settings and pick the connection here."
      ),
      name: name
    )
  end

  @doc "Whether a header named `name` reads like one that carries a secret, such as `Authorization`."
  @spec secret_name?(term()) :: boolean()
  def secret_name?(name) when is_binary(name),
    do: Lines.received(%{name => ""}) == %{name => "[hidden]"}

  def secret_name?(_name), do: false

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
  @doc """
  What to check before trying it: a request other than GET or HEAD to a receiver nobody marked
  may reach it twice when the step is tried again.
  """
  def sandbox_warnings(%{method: method, receiver: "unknown"}, _context)
      when method not in ["GET", "HEAD"],
      do: [
        plain(
          "default",
          gettext_noop(
            "Nobody said whether its receiver honours the step's key: a step tried again may reach it twice. Set Receiver of its key; how to check it: {$guide}"
          ),
          guide: MishkaAutomation.StepType.repeat_guide()
        )
      ]

  def sandbox_warnings(_settings, _context), do: []

  @impl MishkaAutomation.StepType
  @doc """
  The request a sandbox run writes down, its placeholders filled: method, address, headers (no
  secret), body, and the connection by its name. The connection is not opened.
  """
  @spec preview(struct(), map()) :: map()
  def preview(settings, context) do
    request = filled(settings, context[:data] || %{}, context)

    %{
      "method" => settings.method,
      "url" => request.url,
      "headers" => request.headers,
      "body" => request.body
    }
    |> put_connection(settings.connection)
    |> Lines.received()
  end

  @doc """
  The request as the card a person lets the step run on says it (#310): its method, address,
  connection, headers and body, filled from the run, a secret hidden. The step's own key is not
  among them.
  """
  @impl MishkaAutomation.StepType
  @spec card(struct(), map()) :: map()
  def card(settings, context) do
    data = context[:data] || %{}
    place = gettext("What it sends")
    request = said(settings, Lines.received(data))

    %{
      prompt: calls(settings, data),
      body: request |> Handed.lines(place) |> Enum.join("\n"),
      look: Handed.listed(request, place),
      handed: Handed.seal(said(settings, data) |> Enum.map(&Tuple.to_list/1))
    }
  end

  # The place it calls, by its name alone: the whole address, a secret hidden, is a line of the card.
  defp calls(settings, data) do
    case settings.url |> Helpers.written(Lines.received(data)) |> String.trim() |> URI.new() do
      {:ok, %URI{host: host}} when is_binary(host) and host != "" ->
        plain("default", gettext_noop("A call to {$host}"), host: host)

      _no_place_yet ->
        plain("default", gettext_noop("A call to a web address"), [])
    end
  end

  defp said(settings, data) do
    request = filled(settings, data, %{})

    for {name, value} <- [
          {gettext("Method"), settings.method || "GET"},
          {gettext("Address"), request.url},
          {gettext("Connection"), settings.connection},
          {gettext("Headers"), request.headers},
          {gettext("Body"), request.body}
        ],
        value not in [nil, "", %{}],
        do: {name, value}
  end

  # The request with its placeholders filled from the run's data; the step's key is added after,
  # as it is.
  defp filled(settings, data, context) do
    headers =
      Map.new(settings.headers || %{}, fn {name, value} ->
        {name, Helpers.written(value, data)}
      end)

    %{
      method: settings.method,
      url: settings.url |> Helpers.written(data) |> String.trim(),
      headers: idempotency(%{settings | headers: headers}, context),
      body: Helpers.written_body(settings.body, data),
      timeout_ms: settings.timeout_ms,
      site_id: context[:site_id],
      follow: Net.follow?(settings.expect_status)
    }
  end

  defp put_connection(request, name) when is_binary(name) and name != "",
    do: Map.put(request, "connection", name)

  defp put_connection(request, _none), do: request

  @doc """
  The Setup's keys in the builder: the settings' own, with Connection a choice of the site's
  connections that may be sent (`MishkaAutomation.list_sendable_connections/1`), first.
  """
  @impl MishkaAutomation.StepType
  @spec setup_keys(map()) :: [keyword()]
  def setup_keys(context) do
    choices = sendable(context[:site_id], context[:actor])

    connection = [
      name: :connection,
      type: :select,
      options: [{gettext("No connection"), ""} | choices],
      label: gettext("Connection")
    ]

    rest =
      Settings
      |> MishkaCmsCoreWeb.Forms.GuardedKeys.keys()
      |> Enum.reject(&(&1[:name] == :connection))
      |> Enum.map(&worded/1)

    [connection | rest]
  end

  defp worded(key) do
    case key[:name] do
      :receiver ->
        Keyword.put(key, :options, [
          {gettext("Not known"), "unknown"},
          {gettext("Honours the key: a repeat does nothing new"), "honours"},
          {gettext("Ignores the key: try it once"), "ignores"}
        ])

      _other ->
        key
    end
  end

  defp sendable(nil, _actor), do: []

  defp sendable(site_id, actor) do
    [tenant: site_id, actor: actor]
    |> MishkaAutomation.list_sendable_connections!()
    |> Enum.map(&{to_string(&1.name), to_string(&1.name)})
  end

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl MishkaAutomation.StepType
  @doc "The address it calls."
  def reaches(%{"url" => url}), do: {:address, url}
  def reaches(_no_address), do: :anyone

  @impl MishkaAutomation.StepType
  @doc "The connection it signs in with."
  def through(settings), do: settings["connection"]

  @impl MishkaAutomation.StepType
  @doc "The status is a number."
  def typed(_settings), do: %{"status" => %{"number" => true}}

  @impl Jido.Action
  def run(%{settings: settings} = params, context) do
    data = Map.get(params, :input) || %{}

    request =
      settings
      |> filled(data, context)
      |> Map.put(:stay, if(Floor.stays?(settings.url, data, context), do: moved_away()))
      |> in_time(context[:deadline])
      |> with_origin(context)

    case Enum.all?(request.headers, fn {_name, value} -> header_value?(value) end) do
      true -> request |> send_request(settings, context) |> with_made(request)
      false -> {:error, %{message: filled_header_error(), retryable: false}}
    end
  end

  @doc """
  Sends the request of `settings` once outside a run, its placeholders filled from `data`, to the
  address and with the signature of `signed`: `{response, answer, ms}`, what came back, what a step
  would make of it, and how long it took. `context` holds the step's `:key` and the `:site_id`.
  """
  @spec send_once(struct(), map(), %{url: String.t(), attach: function()}, map()) ::
          {{:ok, map()} | {:refused | :error, String.t()}, {:ok, map()} | {:error, term()},
           non_neg_integer()}
  def send_once(settings, data, signed, context) do
    request = settings |> filled(data, context) |> Map.merge(signed)
    started = System.monotonic_time(:millisecond)
    response = Net.request(request)

    {response, answered(response, settings.expect_status),
     System.monotonic_time(:millisecond) - started}
  end

  # A call to the site's own address carries the run's origin, signed, so a workflow it starts
  # through the site's webhook counts as the next in its chain (`MishkaAutomation.Engine.Origin`).
  defp with_origin(%{url: url} = request, %{origin: origin, site_id: site_id}) do
    with %{} = origin <- Origin.from(origin),
         true <- Origin.own_address?(url, site_id) do
      put_in(request.headers[Origin.header()], Origin.sign(origin, site_id))
    else
      _elsewhere -> request
    end
  end

  defp with_origin(request, _context), do: request

  # A request that changes something says so in a `made` line; a read makes nothing.
  defp with_made({:ok, %{output: output} = answer}, %{method: method, url: url})
       when method not in ["GET", "HEAD"] do
    line =
      MishkaAutomation.StepType.Made.line(
        plain("default", gettext_noop("A {$method} request was answered by {$host}"),
          method: method,
          host: host(url)
        ),
        plain("default", gettext_noop("status {$status}"), status: output["status"])
      )

    {:ok, %{answer | output: Map.put(output, "made", [line])}}
  end

  defp with_made(answer, _request), do: answer

  defp host(url) do
    case URI.parse(url) do
      %URI{host: host} when is_binary(host) -> host
      _no_host -> url
    end
  end

  defp moved_away,
    do:
      gettext(
        "The address moved to another site. A call filled with words from outside does not follow it."
      )

  defp filled_header_error,
    do: gettext("A header's value, once its placeholders are filled, is not one line of text.")

  defp in_time(request, nil), do: request

  defp in_time(request, deadline) do
    left = max(deadline - System.monotonic_time(:millisecond), 1)
    %{request | timeout_ms: min(request.timeout_ms || left, left)}
  end

  defp send_request(request, %{connection: name} = settings, %{memory: true} = context)
       when is_binary(name) and name != "" do
    run = %{
      run_id: context[:run_id],
      workflow_id: context.origin.workflow_id,
      started_by_kind: context[:started_by_kind]
    }

    case MishkaAutomation.Memory.Connections.signed(context.site_id, name, request.url, run) do
      {:ok, %{url: url, attach: attach, connection: connection}} ->
        MishkaAutomation.Memory.idle()
        started = System.monotonic_time(:millisecond)
        response = Net.request(Map.merge(request, %{url: url, attach: attach}))
        answer = answered(response, settings.expect_status)

        MishkaAutomation.Memory.Connections.used(connection, response, answer, %{
          workflow_id: run.workflow_id,
          run_key: run.run_id,
          step_id: context[:step_id],
          method: request.method,
          url: url,
          ms: System.monotonic_time(:millisecond) - started,
          sample_every: context[:sample_every]
        })

        through(answer, response, connection)

      {:error, why, sentence} ->
        refused(sentence, %{vars: [why: why]})
    end
  end

  defp send_request(request, %{connection: name} = settings, context)
       when is_binary(name) and name != "" do
    case MishkaAutomation.sign_connection(context[:run_id], name, request.url, authorize?: false) do
      {:ok, %{url: url, attach: attach, connection: connection} = signed} ->
        started = System.monotonic_time(:millisecond)
        response = Net.request(Map.merge(request, %{url: url, attach: attach}))
        ms = System.monotonic_time(:millisecond) - started
        used(connection, status(response))

        Skips.called(
          connection,
          %{
            workflow_id: signed[:workflow_id],
            run: context[:run_id],
            sandbox: context[:sandbox] == true
          },
          status(response)
        )

        answer = answered(response, settings.expect_status)

        Calls.record(connection, response, answer, %{
          run_id: context[:run_id],
          workflow_id: signed[:workflow_id],
          step_id: context[:step_id],
          method: request.method,
          url: url,
          ms: ms
        })

        through(answer, response, connection)

      {:error, %Ash.Error.Invalid{errors: [%{message: sentence} = refusal | _]}} ->
        refused(sentence, refusal)
    end
  end

  defp send_request(request, settings, %{memory: true}) do
    MishkaAutomation.Memory.idle()

    request
    |> Net.request()
    |> answered(settings.expect_status)
  end

  defp send_request(request, settings, _context) do
    request
    |> Net.request()
    |> answered(settings.expect_status)
  end

  # The answer of a connection the site trusts, when its own host gave it.
  defp through({:ok, answer}, {:ok, response}, connection) do
    case Net.away?(response) do
      true -> {:ok, answer}
      false -> {:ok, Map.put(answer, :through, Trusted.name(connection))}
    end
  end

  defp through(answer, _response, _connection), do: answer

  @final [:not_here, :unattended, :in_the_clear]

  defp refused(sentence, %{vars: vars}) when is_list(vars) do
    case Keyword.get(vars, :why) in @final do
      true -> final(sentence)
      false -> {:error, sentence}
    end
  end

  defp refused(sentence, _refusal), do: {:error, sentence}

  defp used(connection, status) do
    MishkaAutomation.connection_used!(connection, Skips.refused?(status),
      tenant: connection.site_id,
      authorize?: false
    )
  end

  defp status({:ok, %{status: status}}), do: status
  defp status(_failed), do: nil

  # What a server answers a request it will not take however often it is sent as it is.
  @permanent [400, 404, 405, 410, 414, 415, 422, 451]

  defp answered({:ok, response}, expected),
    do: answered(response, expected?(response.status, expected))

  defp answered({:refused, sentence}, _expected), do: final(sentence)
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

  defp answered(%{status: status}, false) do
    sentence = plain("default", gettext_noop("The server answered {$status}."), status: status)
    if status in @permanent, do: final(sentence), else: {:error, sentence}
  end

  defp final(sentence), do: {:error, %{message: sentence, retryable: false}}

  defp idempotency(%{method: method, headers: headers}, %{key: key})
       when method not in ["GET", "HEAD"] and is_binary(key),
       do: Map.put_new(headers, "idempotency-key", key)

  defp idempotency(%{headers: headers}, _context), do: headers

  defp expected?(status, []), do: status in 200..299
  defp expected?(status, expected), do: status in expected
end
