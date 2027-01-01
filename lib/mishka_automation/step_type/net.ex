# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Net do
  @moduledoc """
  The one way a step type reaches another server: a checked address and one Req request.

    * Only `http` and `https`, and never an address inside this network (loopback, private,
      link-local, carrier NAT). A host that runs its own services on purpose sets
      `config :mishka_automation, allow_private_hosts: true`.
    * An IP address in the URL is read as it is written, in any spelling (`0x7f.1` is 127.0.0.1),
      and never looked up, so every system answers the same.
    * A name is resolved once and the connection made to the address that was checked, never
      resolved again, so a name that answers a public address to the check and a private one to the
      connection (DNS rebinding) reaches nothing. The name still names the server for TLS (SNI and
      the certificate check) and in `Host`. The core's `MishkaCmsCore.Runtime.SafeFetch.request/2`
      connects, on a pool of its own that ends with the request; its `check/2` takes `https` only
      and no private host, so the check is this module's.
    * An international host (`https://bücher.de/x`) is read in its ACE form
      (`MishkaCmsCore.Runtime.Idna.url/1`): that is the name resolved, requested and shown in the
      telemetry `:host`; an address with no byte over 127 is read as written. A Unicode host that
      is not a valid name is refused with the sentence of its reason.
    * A GET or HEAD follows at most three redirects, each address checked and connected to as the
      first. On another scheme, host or port it carries no sign-in (`:attach`) and only the headers
      `accept`, `accept-language` and `user-agent`, for that request and the ones after it. Any
      other method follows none, and neither does a request with `follow: false`: the 3xx is the
      answer. With `stay` a redirect to another host is not followed: it is the answer (`:answer`), or
      `{:refused, sentence}` with the sentence given. A request whose address holds words from outside the
      site goes nowhere but to the host its author named (`MishkaAutomation.Guard.Floor.stays?/3`).
    * A signed request (`:attach`) goes over `https`, or to a host that may take a secret over
      plain `http` (`MishkaAutomation.Connection.Address`); any other is refused before it is sent.
    * An answer larger than the site's ceiling (`MishkaAutomation.Settings.Defaults.answer_bytes/1`,
      5 MB) is not read to its end: the connection closes and the request fails with a sentence.
    * Req never retries on its own: retries belong to the step's policy, which the engine keeps.
      An address refused before it is asked (not http(s), not a valid name, inside this network,
      a redirect to one included) is `{:refused, sentence}`: another try is refused too. Any
      other failure is `{:error, sentence}` and may pass next time.
    * The sentence is always ours. What a library says of its failure can hold a piece of the
      answer, so no person, log or telemetry gets it, only its kind.

  `config :mishka_automation, :req_options` is merged into every request; the suite sets a
  `Req.Test` plug there. `config :mishka_automation, :resolver` is a function of a host name (a
  charlist) and `:inet` or `:inet6` that answers as `:inet.getaddrs/2`, which it replaces in a
  test. A request that names a connection carries its kind's `:attach`, which signs the
  `Req.Request` last, after the address is checked, and sees the address by its name.

  ## Telemetry

  `[:mishka_cms, :automation_request, :start | :stop | :exception]` around each request and its
  redirects, with `:method` and the first `:host` (never the path, query, headers or body).
  `:stop` adds `:outcome` (`:answered` with its `:status`, or `:failed` with its `:reason`, a
  refused address included). With no answer it adds the failure's `:kind`, such as
  `"Req.TransportError tls_alert bad_certificate"`; one that has no sentence of its own is
  logged with it too.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Connection.Address, as: ConnectionAddress
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.StepType.Helpers
  alias MishkaAutomation.StepType.Net.Pinned
  alias MishkaCmsCore.Runtime.Idna

  @redirects [301, 302, 303, 307, 308]
  @hops 3
  @kept_headers ~w(accept accept-language user-agent)

  @typedoc """
  What `request/1` asks. `site_id` is whose ceiling on an answer's size holds; `follow: false`
  answers a redirect as it is; `stay` (nil for none) is what one that leaves the host comes to; `most` is the most bytes an answer may have, in place of the
  site's ceiling (a list Automation itself reads); `raw: true` answers the body as it came, with no
  JSON read out of it.
  """
  @type request :: %{
          required(:method) => String.t(),
          required(:url) => String.t(),
          optional(:headers) => %{optional(String.t()) => String.t()},
          optional(:body) => String.t() | nil,
          optional(:timeout_ms) => pos_integer(),
          optional(:attach) => (Req.Request.t() -> Req.Request.t()),
          optional(:site_id) => String.t() | nil,
          optional(:most) => pos_integer(),
          optional(:raw) => boolean(),
          optional(:follow) => boolean(),
          optional(:stay) => :answer | String.t() | nil
        }

  @doc """
  Whether `url` is a web address this module would try: http(s) with a host, an international
  one included.
  """
  @spec web_url?(term()) :: boolean()
  def web_url?(url), do: match?({:ok, _ascii}, web(url))

  # The address in its ACE form when it is http(s) with a host, else why not: `:not_web`, or the
  # reason `Idna.url/1` refused an international host with.
  defp web(url) when is_binary(url) do
    with {:ok, ascii} <- Idna.url(url),
         {:ok, %URI{scheme: scheme, host: host}} when scheme in ["http", "https"] <-
           URI.new(ascii),
         true <- is_binary(host) and host != "" do
      {:ok, ascii}
    else
      {:error, reason} when is_atom(reason) -> {:error, reason}
      _not_web -> {:error, :not_web}
    end
  end

  defp web(_url), do: {:error, :not_web}

  defp refusal(:not_web), do: gettext("The address must start with http:// or https://.")
  defp refusal(reason), do: plain("errors", Idna.message(reason), [])

  @doc """
  Whether a step that expects these statuses (`expect_status`) wants a redirect followed: not when
  it asks for the redirect itself.

      iex> MishkaAutomation.StepType.Net.follow?([200])
      true
      iex> MishkaAutomation.StepType.Net.follow?([301, 308])
      false
  """
  @spec follow?([pos_integer()] | nil) :: boolean()
  def follow?(expected), do: not Enum.any?(expected || [], &(&1 in @redirects))

  @doc """
  Sends one request after checking where it goes, inside a telemetry span. `{:refused, sentence}`
  is an address no try reaches (see the moduledoc), `{:error, sentence}` any other failure.
  """
  @spec request(request()) :: {:ok, Req.Response.t()} | {:refused | :error, String.t()}
  def request(%{method: method, url: url} = request) do
    address = web(url)
    metadata = %{method: method, host: host(address)}

    :telemetry.span([:mishka_cms, :automation_request], metadata, fn ->
      case checked_request(request, address) do
        {:error, sentence, kind} ->
          failed = Map.put(outcome({:error, sentence}), :kind, kind)
          {{:error, sentence}, Map.merge(metadata, failed)}

        result ->
          {result, Map.merge(metadata, outcome(result))}
      end
    end)
  end

  defp checked_request(_request, {:error, reason}), do: {:refused, refusal(reason)}

  defp checked_request(%{attach: attach} = request, {:ok, ascii}) when is_function(attach, 1) do
    case ConnectionAddress.check(ascii) do
      :ok -> sent_to(request, ascii)
      {:error, sentence} -> {:refused, sentence}
    end
  end

  defp checked_request(request, {:ok, ascii}), do: sent_to(request, ascii)

  defp sent_to(request, ascii) do
    most = request[:most] || Defaults.answer_bytes(request[:site_id])
    deadline = System.monotonic_time(:millisecond) + Map.get(request, :timeout_ms, 10_000)
    hops = if follows?(request), do: @hops, else: :none

    request
    |> Map.merge(%{url: ascii, deadline: deadline, most: most})
    |> sent(hops)
  end

  defp follows?(%{method: method} = request),
    do: String.upcase(method) in ["GET", "HEAD"] and Map.get(request, :follow, true)

  defp sent(%{url: url} = request, hops) do
    with {:ok, address} <- resolved_address({:ok, url}),
         {:ok, response} <- asked(request, address) do
      response
      |> Req.Response.put_private(:net_away, request[:away] == true)
      |> followed(request, hops)
    end
  end

  defp asked(request, address) do
    request
    |> req_options()
    |> Req.new()
    |> Req.Request.put_private(:net_address, address)
    |> Req.Request.prepend_response_steps(net_answer: &whole/1)
    |> attached(request)
    |> Req.request()
    |> message(request)
  end

  defp attached(req, %{attach: attach}) when is_function(attach, 1), do: attach.(req)
  defp attached(req, _request), do: req

  defp followed(%{status: status} = response, %{url: url} = request, hops)
       when status in @redirects and hops != :none do
    case {Req.Response.get_header(response, "location"), hops} do
      {[], _hops} ->
        {:ok, response}

      {_location, 0} ->
        {:error, gettext("The address sends the request on too many times.")}

      {[location | _more], hops} ->
        with {:ok, next} <- next(request, location),
             do: onward(host(next.url) == host(url), response, next, hops)
    end
  end

  defp followed(response, _request, _hops), do: {:ok, response}

  defp onward(true, _response, next, hops), do: sent(next, hops - 1)
  defp onward(false, response, next, hops), do: left(response, next, hops)

  defp left(response, %{stay: :answer}, _hops), do: {:ok, response}

  defp left(_response, %{stay: sentence}, _hops) when is_binary(sentence),
    do: {:refused, sentence}

  defp left(_response, next, hops), do: next |> Map.put(:away, true) |> sent(hops - 1)

  @doc "Whether the answer `response` of `request/1` came from another host than the one asked, by a redirect."
  @spec away?(Req.Response.t()) :: boolean()
  def away?(response), do: Req.Response.get_private(response, :net_away, false)

  # Where a redirect goes. What signs a request, and any header a value of the run may fill, is
  # for the server the person named.
  defp next(%{url: url} = request, location) do
    case url |> URI.merge(location) |> URI.to_string() |> web() do
      {:ok, next} ->
        {:ok, moved(origin(next) == origin(url), %{request | url: next})}

      {:error, reason} ->
        {:refused, refusal(reason)}
    end
  end

  defp moved(true, request), do: request

  defp moved(false, request) do
    kept =
      Map.filter(request[:headers] || %{}, fn {name, _value} ->
        String.downcase(name) in @kept_headers
      end)

    request |> Map.delete(:attach) |> Map.put(:headers, kept)
  end

  defp origin(url) do
    %URI{scheme: scheme, host: host, port: port} = URI.parse(url)
    {scheme, String.downcase(host), port}
  end

  defp req_options(%{method: method, url: url} = request) do
    left = max(request.deadline - System.monotonic_time(:millisecond), 1)

    options = [
      method: method |> String.downcase() |> String.to_existing_atom(),
      url: url,
      headers: Map.to_list(Map.get(request, :headers) || %{}),
      body: Map.get(request, :body),
      receive_timeout: left,
      request_timeout: left,
      connect_options: [timeout: left],
      retry: false,
      redirect: false,
      decode_body: request[:raw] != true,
      adapter: Pinned,
      into: &read(&1, &2, request.most)
    ]

    Keyword.merge(options, Application.get_env(:mishka_automation, :req_options, []))
  end

  # The answer piece by piece, until it is larger than the site takes.
  defp read({:data, data}, {req, response}, most) do
    {size, pieces} = Req.Response.get_private(response, :net_read, {0, []})
    size = size + byte_size(data)
    read = Req.Response.put_private(response, :net_read, {size, [pieces, data]})
    if size > most, do: {:halt, {req, read}}, else: {:cont, {req, read}}
  end

  # The body read by `read/3` put back where Req's own steps (JSON) look for it.
  defp whole({req, response}) do
    {_size, pieces} = Req.Response.get_private(response, :net_read, {0, []})
    {%{req | into: nil}, %{response | body: IO.iodata_to_binary(pieces)}}
  end

  defp message({:ok, response}, %{most: most}) do
    case Req.Response.get_private(response, :net_read, {0, []}) do
      {size, _pieces} when size > most ->
        {:error,
         plain(
           "default",
           gettext_noop("The answer is larger than {$most} MB, the most a step reads."),
           most: div(most, 1_000_000)
         )}

      _whole ->
        {:ok, response}
    end
  end

  defp message({:error, exception}, %{url: url}) do
    host = URI.parse(url).host
    kind = Enum.join([inspect(exception.__struct__) | kinds(exception)], " ")
    {:error, plain("default", unanswered(exception, host, kind), host: host), kind}
  end

  # Only the names of a failure: the text beside them may come from the answer.
  defp kinds(%{reason: {:tls_alert, {name, _text}}}) when is_atom(name), do: [:tls_alert, name]
  defp kinds(%{reason: reason}) when is_atom(reason), do: [reason]
  defp kinds(_exception), do: []

  # Why no answer came, with the server's name: a bare "socket closed" says nothing to a person.
  defp unanswered(%{reason: :closed}, _host, _kind),
    do: gettext_noop("The server {$host} closed the connection without an answer.")

  defp unanswered(%{reason: :econnrefused}, _host, _kind),
    do: gettext_noop("The server {$host} takes no connection at this address.")

  defp unanswered(%{reason: reason}, _host, _kind) when reason in [:timeout, :request_timeout],
    do: gettext_noop("The server {$host} did not answer in time.")

  defp unanswered(%{reason: reason}, _host, _kind)
       when reason in [:ehostunreach, :enetunreach, :nxdomain],
       do: gettext_noop("The server {$host} could not be reached.")

  defp unanswered(exception, host, kind) do
    Logger.warning("[MishkaAutomation.StepType.Net] the request to #{host} failed: #{kind}")
    other(exception)
  end

  defp other(%{reason: {:tls_alert, _alert}}) do
    gettext_noop(
      "No secure connection to the server {$host} could be made. Its certificate may be too old or for another name."
    )
  end

  defp other(%Req.TransportError{}),
    do: gettext_noop("The connection to the server {$host} failed.")

  defp other(_exception), do: gettext_noop("The answer of the server {$host} could not be read.")

  defp outcome({:ok, %Req.Response{status: status}}), do: %{outcome: :answered, status: status}
  defp outcome({_refused_or_error, reason}), do: %{outcome: :failed, reason: reason}

  @doc """
  The host of `url` as `request/1` reads it, in small letters, or nil for no web address.

      iex> MishkaAutomation.StepType.Net.host("https://Shop.example.com:8443/orders")
      "shop.example.com"
      iex> MishkaAutomation.StepType.Net.host("/orders")
      nil
  """
  @spec host(term()) :: String.t() | nil
  def host({:ok, ascii}), do: ascii |> URI.parse() |> Map.fetch!(:host) |> String.downcase()
  def host({:error, _reason}), do: nil
  def host(url), do: url |> web() |> host()

  @doc """
  The paths of `url`'s `{{path}}` placeholders that say where a request goes: those before its host and
  port end. One in the path or the query goes to the host the author wrote.

      iex> MishkaAutomation.StepType.Net.host_paths("https://{{input.shop}}.example.com/{{input.id}}")
      ["input.shop"]
      iex> MishkaAutomation.StepType.Net.host_paths("https://shop.example.com/{{input.id}}?q={{input.q}}")
      []
      iex> MishkaAutomation.StepType.Net.host_paths("/orders/{{input.id}}")
      []
      iex> MishkaAutomation.StepType.Net.host_paths("{{input.url}}")
      ["input.url"]
  """
  @spec host_paths(String.t()) :: [String.t()]
  def host_paths(url) when is_binary(url) do
    url
    |> String.trim_leading()
    |> Helpers.parts()
    |> Enum.reduce_while({"", []}, fn part, {before, paths} ->
      case {before =~ ~r{\A(/|[a-z]+://[^/?#]*[/?#])}i, part} do
        {true, _part} -> {:halt, {before, paths}}
        {false, {:text, text}} -> {:cont, {before <> text, paths}}
        {false, {:path, path, _written}} -> {:cont, {before <> "x", [path | paths]}}
      end
    end)
    |> then(fn {_before, paths} -> Enum.reverse(paths) end)
  end

  @doc """
  Refuses an address that is not http(s), or whose host resolves to an address inside this
  network, unless the host allows private hosts.
  """
  @spec check_address(String.t()) :: :ok | {:error, String.t()}
  def check_address(url), do: with({:ok, _address} <- checked_address(url), do: :ok)

  @doc """
  The checks of `check_address/1`, answered with the address they passed, for a caller that
  connects there itself (`MishkaAutomation.StepType.Net.Pinned`): the name is not looked up again.
  `inside` is what the caller says of an address inside this network, when it is not a step's.
  """
  @spec checked_address(String.t(), String.t() | nil) ::
          {:ok, :inet.ip_address()} | {:error, String.t()}
  def checked_address(url, inside \\ nil) do
    case url |> web() |> resolved_address(inside) do
      {:ok, address} -> {:ok, address}
      {_refused_or_error, sentence} -> {:error, sentence}
    end
  end

  # The address to connect to: every address of the name is checked, the first is used.
  defp resolved_address(web, inside \\ nil)

  defp resolved_address({:ok, ascii}, inside) do
    %URI{host: host} = URI.parse(ascii)

    with {:ok, [first | _others] = addresses} <- resolve(host),
         :ok <- allowed(private_hosts?(), addresses, inside) do
      {:ok, first}
    end
  end

  defp resolved_address({:error, reason}, _inside), do: {:refused, refusal(reason)}

  defp private_hosts?, do: Application.get_env(:mishka_automation, :allow_private_hosts, false)

  defp allowed(true, _addresses, _inside), do: :ok

  defp allowed(false, addresses, inside) do
    case Enum.any?(addresses, &private?/1) do
      false -> :ok
      true -> {:refused, inside || step_inside()}
    end
  end

  defp step_inside,
    do: gettext("The address points inside this network, which a step may not reach.")

  @doc """
  What `request/1` says of `url` at every run, known before one: its host is `localhost`, a name under it or an IP
  address inside this network, as it is written. A publish asks it
  (`MishkaAutomation.StepType.Net.Inside`), so a workflow that could only fail is not published. No name is looked up: any other host, and one a `{{path}}`
  placeholder fills, is `:ok` here and stays the run's to check.

      Net.fixed_address("http://localhost:8767/orders/{{input.id}}")
      #=> {:error, "The address points inside this network, which a step may not reach."}
      Net.fixed_address("http://{{input.host}}/orders")
      #=> :ok
  """
  @spec fixed_address(String.t() | nil) :: :ok | {:error, String.t()}
  def fixed_address(url) when is_binary(url) do
    with [host] <- hosts(url),
         {:ok, address} <- written_address(host),
         {:refused, sentence} <- allowed(private_hosts?(), [address], nil) do
      {:error, sentence}
    else
      _the_run_checks -> :ok
    end
  end

  def fixed_address(_none), do: :ok

  # The hosts `url` has with two different values in its placeholders: one when none is in the host.
  defp hosts(url) do
    for value <- ["x", "y"],
        {:ok, ascii} <- [url |> String.trim() |> Helpers.masked(value) |> web()],
        uniq: true,
        do: ascii |> URI.parse() |> Map.fetch!(:host) |> String.downcase()
  end

  # `localhost` and every name under it are the machine itself (RFC 6761).
  defp written_address(host) do
    case String.ends_with?("." <> String.trim_trailing(host, "."), ".localhost") do
      true -> {:ok, {127, 0, 0, 1}}
      false -> host |> bare() |> :inet.parse_address()
    end
  end

  @doc """
  The main validator of a step type's settings that hold a `:url`: refuses one that is not a web
  address when the settings are saved, before any request. It runs before the field's `derives`,
  so it trims the value itself.
  """
  @spec url_setting(map()) :: {:ok, map()} | {:error, map()}
  def url_setting(%{url: url} = attrs) when is_binary(url),
    do: url_setting(attrs, web(String.trim(url)))

  def url_setting(attrs), do: {:ok, attrs}

  defp url_setting(attrs, {:ok, _ascii}), do: {:ok, attrs}

  defp url_setting(_attrs, {:error, reason}),
    do: {:error, %{field: :url, action: :url, message: refusal(reason)}}

  # An IP address is read here, never looked up: whether the system's lookup knows a short or
  # hexadecimal spelling of one (`127.1`, `0x7f.1`) depends on the system.
  defp resolve(host) do
    name = bare(host)

    case :inet.parse_address(name) do
      {:ok, address} -> {:ok, [address]}
      {:error, _name} -> name |> lookup() |> found(host)
    end
  end

  # The host as Erlang reads one: an IPv6 address without its brackets.
  defp bare(host),
    do: host |> String.trim_leading("[") |> String.trim_trailing("]") |> String.to_charlist()

  defp lookup(name) do
    getaddrs = Application.get_env(:mishka_automation, :resolver, &:inet.getaddrs/2)

    for family <- [:inet, :inet6],
        {:ok, found} <- [getaddrs.(name, family)],
        address <- found,
        do: address
  end

  defp found([], host) do
    {:error, plain("default", gettext_noop("The host {$host} could not be found."), host: host)}
  end

  defp found(addresses, _host), do: {:ok, addresses}

  @doc """
  Whether an IP address is inside a network: loopback, private, link-local and the like. An IPv6
  address that carries an IPv4 one (mapped, compatible, NAT64, 6to4) is read as the one it carries.

      iex> MishkaAutomation.StepType.Net.private?({0x64, 0xFF9B, 0, 0, 0, 0, 0xA9FE, 0xA9FE})
      true
      iex> MishkaAutomation.StepType.Net.private?({93, 184, 215, 14})
      false
  """
  @spec private?(:inet.ip_address()) :: boolean()
  def private?({10, _, _, _}), do: true
  def private?({127, _, _, _}), do: true
  def private?({0, _, _, _}), do: true
  def private?({169, 254, _, _}), do: true
  def private?({172, b, _, _}) when b in 16..31, do: true
  def private?({192, 168, _, _}), do: true
  def private?({192, 0, 0, _}), do: true
  def private?({198, b, _, _}) when b in 18..19, do: true
  def private?({100, b, _, _}) when b in 64..127, do: true
  def private?({a, _, _, _}) when a >= 224, do: true
  def private?({0, 0, 0, 0, 0, 0, 0, 0}), do: true
  def private?({0, 0, 0, 0, 0, 0, 0, 1}), do: true
  def private?({0, 0, 0, 0, 0, 0xFFFF, a, b}), do: private?(from_mapped(a, b))
  def private?({0, 0, 0, 0, 0, 0, a, b}), do: private?(from_mapped(a, b))
  def private?({0x64, 0xFF9B, 0, 0, 0, 0, a, b}), do: private?(from_mapped(a, b))
  def private?({0x64, 0xFF9B, 1, _, _, _, _, _}), do: true
  def private?({0x2002, a, b, _, _, _, _, _}), do: private?(from_mapped(a, b))
  def private?({a, _, _, _, _, _, _, _}) when a in 0xFC00..0xFDFF, do: true
  def private?({a, _, _, _, _, _, _, _}) when a in 0xFE80..0xFEBF, do: true
  def private?({a, _, _, _, _, _, _, _}) when a in 0xFEC0..0xFEFF, do: true
  def private?({a, _, _, _, _, _, _, _}) when a in 0xFF00..0xFFFF, do: true
  def private?(_address), do: false

  defp from_mapped(a, b), do: {div(a, 256), rem(a, 256), div(b, 256), rem(b, 256)}
end
