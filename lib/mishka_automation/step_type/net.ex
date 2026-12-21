# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Net do
  @moduledoc """
  The one way a step type reaches another server: a checked address and one Req request.

    * Only `http` and `https`, and never an address inside this network (loopback, private,
      link-local, carrier NAT), checked on the addresses the name resolves to at the moment of the
      request, so a name that later points inward is refused too. A host that runs its own
      services on purpose sets `config :mishka_automation, allow_private_hosts: true`.
    * An international host (`https://bücher.de/x`) is read in its ACE form
      (`MishkaCmsCore.Runtime.Idna.url/1`): that is the name resolved, requested and shown in the
      telemetry `:host`; an address with no byte over 127 is read as written. A Unicode host that
      is not a valid name is refused with the sentence of its reason.
    * Redirects are not followed, since the next address would not be checked; a 3xx is the answer.
    * Req never retries on its own: retries belong to the step's policy, which the engine keeps.

  `config :mishka_automation, :req_options` is merged into every request; the suite sets a
  `Req.Test` plug there. A request that names a connection carries its kind's `:attach`, which
  signs the `Req.Request` last, after the address is checked.

  ## Telemetry

  `[:mishka_cms, :automation_request, :start | :stop | :exception]` around each request, with
  `:method` and `:host` (never the path, query, headers or body). `:stop` adds `:outcome`
  (`:answered` with its `:status`, or `:failed` with its `:reason`, a refused address included).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaCmsCore.Runtime.Idna

  @typedoc "What `request/1` asks."
  @type request :: %{
          required(:method) => String.t(),
          required(:url) => String.t(),
          optional(:headers) => %{optional(String.t()) => String.t()},
          optional(:body) => String.t() | nil,
          optional(:timeout_ms) => pos_integer(),
          optional(:attach) => (Req.Request.t() -> Req.Request.t())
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

  @doc "Sends one request after checking where it goes, inside a telemetry span."
  @spec request(request()) :: {:ok, Req.Response.t()} | {:error, String.t()}
  def request(%{method: method, url: url} = request) do
    address = web(url)
    metadata = %{method: method, host: host(address)}

    :telemetry.span([:mishka_cms, :automation_request], metadata, fn ->
      result = checked_request(request, address)
      {result, Map.merge(metadata, outcome(result))}
    end)
  end

  defp checked_request(_request, {:error, reason}), do: {:error, refusal(reason)}

  defp checked_request(request, {:ok, ascii} = address) do
    with :ok <- resolved_address(address) do
      request
      |> Map.put(:url, ascii)
      |> req_options()
      |> Req.new()
      |> attached(request)
      |> Req.request()
      |> message()
    end
  end

  defp attached(req, %{attach: attach}) when is_function(attach, 1), do: attach.(req)
  defp attached(req, _request), do: req

  defp req_options(%{method: method, url: url} = request) do
    timeout = Map.get(request, :timeout_ms, 10_000)

    options = [
      method: method |> String.downcase() |> String.to_existing_atom(),
      url: url,
      headers: Map.to_list(Map.get(request, :headers) || %{}),
      body: Map.get(request, :body),
      receive_timeout: timeout,
      connect_options: [timeout: timeout],
      retry: false,
      redirect: false,
      decode_body: true
    ]

    Keyword.merge(options, Application.get_env(:mishka_automation, :req_options, []))
  end

  defp message({:ok, response}), do: {:ok, response}

  defp message({:error, exception}) do
    reason = Exception.message(exception)
    {:error, reason}
  end

  defp outcome({:ok, %Req.Response{status: status}}), do: %{outcome: :answered, status: status}
  defp outcome({:error, reason}), do: %{outcome: :failed, reason: reason}

  defp host({:ok, ascii}), do: URI.parse(ascii).host
  defp host({:error, _reason}), do: nil

  @doc """
  Refuses an address that is not http(s), or whose host resolves to an address inside this
  network, unless the host allows private hosts.
  """
  @spec check_address(String.t()) :: :ok | {:error, String.t()}
  def check_address(url), do: url |> web() |> resolved_address()

  defp resolved_address({:ok, ascii}) do
    %URI{host: host} = URI.parse(ascii)

    with {:ok, addresses} <- resolve(host) do
      allowed(Application.get_env(:mishka_automation, :allow_private_hosts, false), addresses)
    end
  end

  defp resolved_address({:error, reason}), do: {:error, refusal(reason)}

  defp allowed(true, _addresses), do: :ok
  defp allowed(false, addresses), do: inside(Enum.any?(addresses, &private?/1))

  defp inside(false), do: :ok

  defp inside(true),
    do: {:error, gettext("The address points inside this network, which a step may not reach.")}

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

  defp resolve(host) do
    name = host |> String.trim_leading("[") |> String.trim_trailing("]") |> String.to_charlist()

    addresses =
      for family <- [:inet, :inet6],
          {:ok, found} <- [:inet.getaddrs(name, family)],
          address <- found,
          do: address

    case addresses do
      [] ->
        {:error,
         plain("default", gettext_noop("The host {$host} could not be found."), host: host)}

      found ->
        {:ok, found}
    end
  end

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
  def private?({a, _, _, _, _, _, _, _}) when a in 0xFF00..0xFFFF, do: true
  def private?(_address), do: false

  defp from_mapped(a, b), do: {div(a, 256), rem(a, 256), div(b, 256), rem(b, 256)}
end
