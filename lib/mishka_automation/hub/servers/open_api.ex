# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.OpenApi do
  @moduledoc """
  The `openapi` kind of outside server (`MishkaAutomation.Hub.ServerKind`, ADR 0083): a service
  with an OpenAPI description, whose operations are tools for agents and for a workflow's tool
  step. The row says two addresses: `url`, the service's own, where calls go, and `spec`, where
  its description is.

  ## Reading it (`tools/2`)

  The description is asked for at `spec` (at most 16 MiB, a few checked redirects) and read into
  tools by `MishkaAutomation.Hub.Servers.OpenApi.Description`. With at most 50 operations each one
  that can be a tool is one; a longer description gives only those `picked` on the server, at most
  200. `spec_facts` and `offered` say what was found, for the server's page. The same text read
  with the same setup answers the tools the row has, and a service that names its text (`ETag`) is
  asked for a changed one only.

  ## Calling it (`call/4`)

  One call is one request, built from the tool's recipe and the call's arguments:

    * the scheme, the host and the port are the row's `url`, and its path is the base. The path and
      the query are set as fields of that address, every value encoded. A value that would climb
      out of its place in the path, or leaves it empty, is not sent;
    * the headers the hub sets itself, the sign-in's last, are no operation's to fill;
    * no redirect is followed, and nothing is tried again;
    * the answer is data: its text, and its JSON as structured data. 4xx is an answer that says it
      failed, 401 and 403 a refused sign-in, 5xx a failure of the service.

  ## The key

  It is sent to `url` and nowhere else: not to `spec`, unless that is the same scheme, host and
  port, and not where a redirect leads. The description names no sign-in the hub follows.

  ## Checking it (`check/2`)

  A `HEAD` of `url` with no sign-in: any status is an answer, but a gateway's 502, 503 and 504.

  Every request goes through `MishkaAutomation.StepType.Net`, so an address inside the network is
  refused each time it is connected to. For work on one machine a developer sets both
  `config :mishka_automation, allow_private_hosts: true` (`Net`) and
  `config :mishka_automation, MishkaAutomation.Hub.Servers, private_hosts: ["localhost"]` (the form).
  """

  @behaviour MishkaAutomation.Hub.ServerKind

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Hub.Page.ToolInputs
  alias MishkaAutomation.Hub.{Servers, Strict, Tool}
  alias MishkaAutomation.Hub.Servers.OpenApi.{Description, Helpers}
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.StepType.Net

  @reader 2
  @description_bytes 16 * 1024 * 1024
  # What reading one may take beside its own text: a large real one takes a quarter of it, one of
  # tiny values alone more.
  @reading_mb 300
  @reading_ms 20_000
  @max_bytes 4 * 1024 * 1024
  @max_tools 200
  @without_picking 50
  @reasons_kept 5
  @joiners %{"query_comma" => ",", "query_space" => " ", "query_pipe" => "|"}

  @impl true
  def limits, do: %{max_bytes: @max_bytes, max_tools: @max_tools}

  @doc "The most operations a description may have for all of them to be tools with nobody picking."
  @spec without_picking() :: pos_integer()
  def without_picking, do: @without_picking

  @doc """
  The names of the operations that are tools on `server`: those a person picked, or, with nobody
  picking, the ones its last read gave.
  """
  @spec picks(map()) :: [String.t()]
  def picks(%{picked: nil, tools: tools}), do: Enum.map(tools, & &1["name"])
  def picks(%{picked: picked}), do: picked

  ## Reading its tools

  @impl true
  def tools(server, auth) do
    kept = server.spec_facts || %{}
    setup = setup(server)
    tag = if(kept["setup"] == setup, do: kept["etag"])

    case described(server, auth, tag) do
      {:ok, text, type, tag} ->
        now = %{setup: setup, hash: hash(text), etag: tag}

        case kept["setup"] == setup and kept["hash"] == now.hash do
          true -> {:ok, server.tools, %{}}
          false -> listed(server, text, type, now)
        end

      :same ->
        {:ok, server.tools, %{}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # `tag` is what the service named the text by that the hub read last with this setup; one that
  # still has it answers 304 and sends nothing.
  defp described(server, auth, tag) do
    headers = %{"accept" => "application/json, application/yaml, */*;q=0.5"}

    request = %{
      method: "GET",
      url: server.spec,
      headers: if(tag, do: Map.put(headers, "if-none-match", tag), else: headers),
      most: @description_bytes,
      raw: true,
      timeout_ms: server.give_up_after * 1000
    }

    with {:ok, signed} <- signed(server.spec, own(server, auth)),
         {:ok, %{status: 200} = response} <- request |> Map.merge(signed) |> Net.request() do
      {:ok, response.body, type(response), etag(response)}
    else
      {:ok, %{status: 304}} when is_binary(tag) ->
        :same

      {:ok, %{status: status}} ->
        {:error,
         plain(
           "default",
           gettext_noop("The address of the OpenAPI file answered HTTP {$status}."),
           status: status
         )}

      {_refused_or_error, reason} ->
        {:error, reason}
    end
  end

  # The description sees the key only where the key goes anyway.
  defp own(server, auth), do: if(origin(server.spec) == origin(server.url), do: auth)

  defp origin(url) do
    %URI{scheme: scheme, host: host, port: port} = URI.parse(url)
    {scheme, String.downcase(host || ""), port}
  end

  # What the tools are made of beside the text: a change of it reads the same text again.
  defp setup(server),
    do:
      {@reader, server.url, server.spec, server.key_header, server.picked}
      |> :erlang.term_to_binary()
      |> hash()

  defp hash(text), do: :sha256 |> :crypto.hash(text) |> Base.url_encode64(padding: false)

  defp listed(server, text, type, now) do
    opts = [type: type, url: server.url, spec: server.spec, header: server.key_header]

    alone(fn ->
      with {:ok, read} <- Description.read(text, opts) do
        {tools, unfit} = Description.tools(read, wanted(server, read.operations))
        {:ok, tools, facts(read, Map.new(unfit), now)}
      end
    end)
  end

  # `read` in a process of its own that ends with its memory, one at a time on a node: a text can be
  # fifty times its size once it is read, so one that would be is stopped.
  defp alone(read) do
    locale = Gettext.get_locale(MishkaCmsCore.Gettext)

    reading = fn ->
      Process.flag(:max_heap_size, %{
        size: div(@reading_mb * 1_048_576 + @description_bytes, :erlang.system_info(:wordsize)),
        kill: true,
        error_logger: false,
        include_shared_binaries: true
      })

      Gettext.put_locale(MishkaCmsCore.Gettext, locale)
      read.()
    end

    :global.trans({{__MODULE__, :reading}, self()}, fn -> finished(reading) end, [node()])
  end

  defp finished(reading) do
    task = Task.Supervisor.async_nolink(Tool.tasks(), reading)

    case Task.yield(task, @reading_ms) || Task.shutdown(task, :brutal_kill) do
      {:ok, answer} ->
        answer

      _stopped ->
        {:error,
         gettext("Its OpenAPI file takes too much memory or time to read, so it was stopped.")}
    end
  end

  # A description that grew past what needs no picking keeps the tools it gave until now.
  defp wanted(server, operations) do
    callable = for %{left: nil, name: name} <- operations, do: name

    case is_nil(server.picked) and length(callable) <= @without_picking do
      true -> callable
      false -> server |> picks() |> Enum.take(@max_tools)
    end
  end

  defp facts(%{operations: operations, facts: facts}, unfit, now) do
    offered =
      for operation <- operations do
        operation
        |> Map.take([:name, :title, :method, :path, :tag, :left])
        |> Map.update!(:left, &(&1 || unfit[operation.name]))
      end

    left =
      for %{left: why, name: name} when is_binary(why) <- offered, do: %{name: name, why: why}

    spec_facts =
      facts
      |> Map.merge(now)
      |> Map.merge(%{left: length(left), reasons: Enum.take(left, @reasons_kept)})

    %{spec_facts: spec_facts, offered: offered}
  end

  ## Asking whether it answers

  @impl true
  def check(server, _auth) do
    request = %{
      method: "HEAD",
      url: server.url,
      follow: false,
      raw: true,
      most: @max_bytes,
      timeout_ms: server.give_up_after * 1000
    }

    case Net.request(request) do
      {:ok, %{status: status}} when status in [502, 503, 504] ->
        {:error, {:http_error, status, nil}}

      {:ok, _any} ->
        :ok

      {_refused_or_error, sentence} ->
        {:error, sentence}
    end
  end

  ## Calling one operation

  @impl true
  def call(server, auth, name, arguments) do
    with {:ok, recipe, inputs} <- recipe(server, name),
         :ok <- fitting(arguments, inputs),
         {:ok, request} <- request(server, recipe, arguments),
         {:ok, signed} <- signed(request.url, auth),
         {:ok, response} <- request |> Map.merge(signed) |> Net.request() do
      answer(response)
    else
      {_refused_or_error, reason} -> {:error, reason}
    end
  end

  defp recipe(%{tools: tools}, name) do
    case Enum.find(tools, &(&1["name"] == name)) do
      %{"_meta" => %{"mishka/request" => %{"path" => "/" <> _path} = recipe}} = tool ->
        {:ok, recipe, get_in(tool, ["inputSchema", "properties"]) || %{}}

      _none ->
        not_sent(gettext_noop("This operation is no longer in the description."), [])
    end
  end

  # A caller was not told the fields of a shortened input, so its kind at least is held to here. The
  # service checks the rest.
  defp fitting(arguments, inputs) do
    wrong =
      for {name, value} <- arguments,
          not is_nil(value),
          %{} = schema <- [inputs[name]],
          is_map_key(schema, Servers.not_listed()),
          {:error, _name, sentence} <- [ToolInputs.settled(name, value, schema)],
          do: sentence

    case wrong do
      [] -> :ok
      [sentence | _more] -> {:error, {:not_sent, sentence}}
    end
  end

  defp not_sent(message, bindings), do: {:error, {:not_sent, plain("default", message, bindings)}}

  defp request(server, %{"in" => places} = recipe, arguments) do
    given = Map.reject(arguments, fn {_name, value} -> is_nil(value) end)

    of = fn places_named ->
      for {name, place} <- places,
          place in places_named,
          is_map_key(given, name),
          do: {name, place, given[name]}
    end

    query =
      places
      |> Map.values()
      |> Enum.filter(&String.starts_with?(&1, "query"))
      |> of.()
      |> Enum.flat_map(&pairs/1)

    with :ok <- taken(given, places),
         :ok <- untyped(query, server.url),
         {:ok, path} <- path(recipe["path"], given),
         {:ok, headers} <- headers(of.(["header"])) do
      {body, type} = body(recipe, of.(["body"]))

      {:ok,
       %{
         method: recipe["method"],
         url: address(server.url, path, query),
         headers: headers |> Map.merge(type) |> Map.put("accept", "application/json, */*;q=0.5"),
         body: body,
         follow: false,
         raw: true,
         most: min(@max_bytes, Defaults.answer_bytes(server.site_id)),
         timeout_ms: server.give_up_after * 1000
       }}
    end
  end

  # The fields of an object may be names of the query too, so what is sent is held to the address
  # as well as the inputs are.
  defp untyped(query, url) do
    typed = Helpers.query_names(url)

    case Enum.filter(query, fn {name, _value} -> Helpers.query_name(name) in typed end) do
      [] ->
        :ok

      twice ->
        not_sent(
          gettext_noop("The address of the service already says {$keys}, so nothing was sent."),
          keys: twice |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Strict.names()
        )
    end
  end

  defp taken(given, places) do
    case Map.keys(given) -- Map.keys(places) do
      [] -> :ok
      unknown -> not_sent(gettext_noop("{$keys} is not taken here."), keys: Strict.names(unknown))
    end
  end

  # The person's address with this path under its own and this query after its own; its scheme,
  # host and port are never touched.
  defp address(url, path, query) do
    base = URI.parse(url)
    own = String.trim_trailing(base.path || "", "/")

    query =
      [base.query, URI.encode_query(query, :rfc3986)]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join("&")

    URI.to_string(%{base | path: own <> path, query: if(query != "", do: query)})
  end

  @part ~r/\{([^{}]*)\}/

  defp path(template, given) do
    names = for [_whole, name] <- Regex.scan(@part, template), do: name

    case Enum.find(names, &(encoded(given[&1]) == nil)) do
      nil ->
        path = Regex.replace(@part, template, fn _whole, name -> encoded(given[name]) end)
        if climbs?(path), do: no_part(names), else: {:ok, path}

      name ->
        no_part([name])
    end
  end

  defp no_part(names),
    do:
      not_sent(
        gettext_noop("{$keys} is needed, as one part of the address, so nothing was sent."),
        keys: Strict.names(names)
      )

  # One part of the path, or nil for a value that is none.
  defp encoded([_one | _more] = values) do
    parts = Enum.map(values, &encoded/1)
    if nil in parts, do: nil, else: Enum.join(parts, ",")
  end

  defp encoded(value) when is_binary(value) and value != "",
    do: if(String.valid?(value), do: URI.encode(value, &URI.char_unreserved?/1))

  defp encoded(value) when is_number(value) or is_boolean(value),
    do: value |> to_string() |> encoded()

  defp encoded(_none), do: nil

  # Dots a server may read as "one up", also behind an encoding it undoes once more than it should.
  defp climbs?(path) do
    path
    |> Stream.iterate(&Helpers.percent_decoded/1)
    |> Enum.take(4)
    |> Enum.any?(fn read ->
      read |> String.split(["/", "\\", ";"]) |> Enum.any?(&(&1 in [".", ".."]))
    end)
  end

  defp headers(given) do
    headers = Map.new(given, fn {name, _place, value} -> {name, joined(value, ",")} end)

    case Enum.find(headers, fn {_name, value} -> not printable?(value) end) do
      nil ->
        {:ok, headers}

      {name, _value} ->
        not_sent(
          gettext_noop("{$key} holds a letter a header cannot carry, so nothing was sent."),
          key: name
        )
    end
  end

  defp printable?(value), do: Regex.match?(~r/\A[\x20-\x7E\t]*\z/, value)

  # A query's pairs, each list and object written as its parameter says.
  defp pairs({name, "query_json", value}), do: [{name, JSON.encode!(value)}]

  defp pairs({name, "query_deep", %{} = value}),
    do: for({key, held} <- value, do: {"#{name}[#{key}]", written(held)})

  defp pairs({name, place, value}) when is_map_key(@joiners, place),
    do: [{name, joined(value, @joiners[place])}]

  defp pairs({_name, _place, %{} = value}),
    do: for({key, held} <- value, do: {key, written(held)})

  defp pairs({name, _place, value}) when is_list(value), do: Enum.map(value, &{name, written(&1)})
  defp pairs({name, _place, value}), do: [{name, written(value)}]

  defp joined(%{} = value, with), do: value |> Enum.flat_map(&Tuple.to_list/1) |> joined(with)
  defp joined(value, with) when is_list(value), do: Enum.map_join(value, with, &written/1)
  defp joined(value, _with), do: written(value)

  defp written(value) when is_binary(value), do: value
  defp written(value), do: JSON.encode!(value)

  defp body(%{"body" => "json"} = recipe, given) do
    case {given, recipe["method"]} do
      {[], "delete"} -> {nil, %{}}
      _given -> {given |> held() |> JSON.encode!(), typed(recipe)}
    end
  end

  defp body(%{"body" => "whole"} = recipe, [{_name, _place, value}]),
    do: {JSON.encode!(value), typed(recipe)}

  defp body(%{"body" => "form"} = recipe, given),
    do: {given |> Enum.flat_map(&pairs/1) |> URI.encode_query(), typed(recipe)}

  defp body(%{"body" => "whole_form"} = recipe, [{_name, _place, _value} = given]),
    do: {given |> pairs() |> URI.encode_query(), typed(recipe)}

  defp body(_recipe, _none), do: {nil, %{}}

  defp held(given), do: Map.new(given, fn {name, _place, value} -> {name, value} end)
  defp typed(recipe), do: %{"content-type" => recipe["type"]}

  # What signs the request in, put last, so nothing of the operation takes its place.
  defp signed(_url, nil), do: {:ok, %{}}

  defp signed(url, {module, opts}),
    do: with({:ok, headers} <- module.headers(url, opts), do: attached(headers))

  defp attached(headers) do
    case Enum.all?(headers, fn {_name, value} -> printable?(value) end) do
      true ->
        {:ok, %{attach: &put_headers(&1, headers)}}

      false ->
        not_sent(
          gettext_noop(
            "The shared key holds a letter a header cannot carry. Rotate the key on the server's page."
          ),
          []
        )
    end
  end

  defp put_headers(request, headers) do
    Enum.reduce(headers, request, fn {name, value}, request ->
      Req.Request.put_header(request, name, value)
    end)
  end

  ## Its answer

  defp answer(%{status: status}) when status in [401, 403] or status >= 500,
    do: {:error, {:http_error, status, nil}}

  defp answer(%{status: status}) when status in 300..399 do
    said =
      gettext("The service sent the call on to another address. The hub does not follow it.")

    {:ok, %{content: [text(said)], structured_content: nil, is_error: true}}
  end

  defp answer(%{status: status} = response) when status in 200..299 do
    {block, data} = said(response)

    {:ok,
     %{content: [block || text("HTTP #{status}")], structured_content: data, is_error: false}}
  end

  defp answer(%{status: status} = response) do
    {block, data} = said(response)

    {:ok,
     %{
       content: [text("HTTP #{status}") | List.wrap(block)],
       structured_content: data,
       is_error: true
     }}
  end

  defp said(%{body: ""}), do: {nil, nil}

  defp said(%{body: body} = response) do
    type = type(response)

    case {String.valid?(body) and text?(type), String.contains?(type, "json")} do
      {true, true} -> {text(body), json(body)}
      {true, false} -> {text(body), nil}
      {false, _json?} -> {%{"type" => Strict.name(type)}, nil}
    end
  end

  defp text(text), do: %{"type" => "text", "text" => text}

  defp text?(type),
    do: type == "" or Regex.match?(~r/\Atext\/|json|xml|yaml|csv|javascript|urlencoded/, type)

  defp json(body) do
    case JSON.decode(body) do
      {:ok, data} -> data
      {:error, _reason} -> nil
    end
  end

  # A name of the text as a header may carry it back, or nil.
  defp etag(response) do
    tag = response |> Req.Response.get_header("etag") |> List.first("")
    if byte_size(tag) <= 200 and tag =~ ~r/\A(W\/)?"[!#-~]*"\z/, do: tag
  end

  defp type(response) do
    response
    |> Req.Response.get_header("content-type")
    |> List.first("")
    |> String.split(";")
    |> hd()
    |> String.trim()
    |> String.downcase()
  end
end
