# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.OpenApi.Description do
  @moduledoc """
  Reads the OpenAPI description of a service (`MishkaAutomation.Hub.Servers.OpenApi`, ADR 0083)
  into the tools its operations become. Pure: no request, no query.

      {:ok, read} = Description.read(text, type: "application/json", url: server.url, spec: server.spec)
      read.facts.title
      #=> "Shop"
      {tools, left} = Description.tools(read, :all)

  A description is input from outside. It is walked as maps with string keys: nothing in it
  becomes an atom, a module or a function, and nothing it names is fetched.

    * **What is read.** OpenAPI 3.0, 3.1 and 3.2 as JSON (at most 16 MiB, the request's bound) or
      YAML (at most 2 MiB; `YamlElixir` bounds how many values and how much text come out of it, so
      anchors cannot make a small text a huge one). At most 2000 operations.
    * **One operation is one tool**, in the shape an MCP server lists one. Its name is the
      `operationId`, or the method and the path when it has none or shares it. Its inputs are
      flat: the path, query and header parameters, and the properties of a JSON or form body; a
      body that is no plain object is one input, `body`.
    * **The recipe.** `_meta["mishka/request"]` says where each input goes (`method`, `path`, `in`,
      `body`, `type`), so a call never reads the description again.
    * **References** are followed inside the description only, at most 8 in a row
      (`MishkaAutomation.Hub.Servers.OpenApi.Schema` for a schema's).
    * **What is left out** has a reason, a key of `reasons/0`.

  The struct is one line of the list: an operation's `name`, `title`, `method`, `path`, first
  `tag`, and `left`, the reason it is no tool, or nil.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomation.Hub.Servers.OpenApi.Helpers

  alias MishkaAutomation.Hub.{Servers, Strict}
  alias MishkaAutomation.Hub.Servers.OpenApi.Schema

  @most 2000
  @yaml_bytes 2 * 1024 * 1024
  @inputs 200
  @few 20
  @longest_address 2000
  @longest_default 200
  @methods ~w(get head post put patch delete)

  @own_headers ~w(accept authorization connection content-length content-type cookie expect host
                  keep-alive te trailer transfer-encoding upgrade x-http-method
                  x-http-method-override x-method-override)

  @reasons %{
    "old" => gettext_noop("the service marks it as old"),
    "address" => gettext_noop("its address is not complete"),
    "elsewhere" => gettext_noop("it lives at another address"),
    "reference" => gettext_noop("it names a part that is not in the description"),
    "cookie" => gettext_noop("it needs a cookie"),
    "sign_in" => gettext_noop("it needs a sign-in the hub does not have yet"),
    "file" => gettext_noop("it sends a file"),
    "not_json" => gettext_noop("its body is not JSON"),
    "same_name" => gettext_noop("another operation has the same name"),
    "inputs" => gettext_noop("two of its inputs have one name, or it has too many"),
    "too_big" => gettext_noop("what it takes is too big for a tool")
  }

  guardedstruct do
    field :name, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=128)"
    field :title, String.t(), derives: "validate(optional=[string, max_len=256])"
    field :method, String.t(), derives: "validate(optional=[string, max_len=10])"
    field :path, String.t(), enforce: true, derives: "validate(string, max_len=2000)"
    field :tag, String.t(), derives: "validate(optional=[string, max_len=100])"
    field :left, String.t(), derives: "validate(optional=[string, max_len=20])"
  end

  @typedoc "What `read/2` made of a description; `facts` is what a server's page says of it."
  @type read :: %{document: map(), operations: [map()], facts: map()}

  @doc "Why an operation is no tool: each reason's key with its words, untranslated."
  @spec reasons() :: %{String.t() => String.t()}
  def reasons, do: @reasons

  @doc "The reason `key` in words, in the reader's language."
  @spec reason(String.t()) :: String.t()
  def reason(key), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", @reasons[key] || key)

  @doc "The most operations one description is read for."
  @spec most() :: pos_integer()
  def most, do: @most

  @doc """
  Reads `text`, a description, or says in a sentence why it is none. The options: `type`, the
  answer's content type; `url`, the service's address; `spec`, the description's own; `header`,
  the header the hub signs in with, which no input may fill.
  """
  @spec read(String.t(), keyword()) :: {:ok, read()} | {:error, String.t()}
  def read(text, opts) when is_binary(text) do
    with {:ok, document} <- decoded(text, opts[:type] || ""),
         {:ok, version} <- version(document),
         {:ok, paths} <- paths(document) do
      found = listed(paths, document)
      context = context(document, opts)

      operations =
        found
        |> Enum.take(@most)
        |> Enum.map_reduce(%{}, &operation(&1, &2, context))
        |> elem(0)
        |> named()

      {:ok,
       %{
         document: document,
         operations: operations,
         facts: facts(document, version, length(found), operations, context)
       }}
    end
  end

  ## The text

  defp decoded(text, type) do
    text = String.replace_prefix(text, "\uFEFF", "")

    case String.contains?(type, "json") or String.starts_with?(String.trim_leading(text), "{") do
      true -> text |> JSON.decode() |> document()
      false -> yaml(text)
    end
  end

  defp yaml(text) when byte_size(text) > @yaml_bytes,
    do:
      {:error,
       gettext("A description in YAML is read up to 2 MiB. Give the address of the JSON one.")}

  defp yaml(text),
    do: text |> YamlElixir.read_from_string() |> document()

  defp document({:ok, %{} = document}), do: {:ok, document}

  defp document({:error, %YamlElixir.ParsingError{type: type}})
       when type in [:max_nodes_exceeded, :max_scalar_bytes_exceeded],
       do: {:error, too_much()}

  defp document(_none), do: not_one()

  @doc "What is said of a description that takes too much to read."
  @spec too_much() :: String.t()
  def too_much,
    do: gettext("Its OpenAPI file takes too much memory or time to read, so it was stopped.")

  defp not_one,
    do: {:error, gettext("There is no OpenAPI description at this address, in JSON or YAML.")}

  defp version(%{"swagger" => _two}),
    do: {:error, gettext("This is a Swagger 2.0 file. Convert it to OpenAPI 3 first.")}

  defp version(%{"openapi" => version}) when is_binary(version) or is_float(version) do
    case to_string(version) do
      "3." <> _minor = version ->
        {:ok, String.slice(version, 0, 20)}

      _other ->
        {:error, gettext("The hub reads OpenAPI 3 descriptions, and this is another one.")}
    end
  end

  defp version(_document), do: not_one()

  defp paths(%{"paths" => %{} = paths}), do: {:ok, paths}
  defp paths(_document), do: {:error, gettext("This description lists no operations.")}

  ## The operations

  # Paths may share an item by one reference; `shared` names it, so it is read once.
  defp listed(paths, document) do
    for {"/" <> _rest = path, item} <- Enum.sort_by(paths, &elem(&1, 0)),
        found <- item |> resolved(document) |> methods(path, shared(item)),
        do: found
  end

  defp shared(%{"$ref" => ref}) when is_binary(ref), do: ref
  defp shared(_its_own), do: nil

  defp methods(%{} = item, path, shared),
    do:
      for(
        method <- @methods,
        %{} = operation <- [item[method]],
        do: {path, method, operation, item, shared}
      )

  defp methods(_unknown, path, _shared), do: [{path, nil, %{}, %{}, nil}]

  defp context(document, opts) do
    %{
      document: document,
      schemes: schemes(document),
      address: address(opts[:url], nil),
      base: opts[:spec] || opts[:url],
      typed: query_names(opts[:url]),
      own: [String.downcase(opts[:header] || "authorization") | @own_headers]
    }
  end

  defp operation({path, method, operation, item, shared}, read, context) do
    line = read[{shared, method}] || line(method, operation, item, context)
    read = if is_binary(shared), do: Map.put(read, {shared, method}, line), else: read
    {placed_at(line, path), read}
  end

  # What an operation is at whatever path it stands.
  defp line(method, operation, item, context) do
    line = %{
      name: nil,
      id: operation["operationId"],
      title: text(operation["summary"], 256),
      said: said(text(operation["summary"], 256), text(operation["description"], 2000)),
      method: method,
      path: nil,
      tag: operation["tags"] |> List.wrap() |> List.first() |> text(100),
      left: nil,
      typed: [],
      inputs: [],
      body: nil
    }

    with :ok <- known(method),
         :ok <- current(operation),
         :ok <- at_home(operation["servers"] || item["servers"], context),
         {:ok, inputs, typed} <- parameters(item, operation, context),
         :ok <- signed(operation, context),
         {:ok, body} <- body(method, operation["requestBody"], context.document) do
      %{line | inputs: inputs, typed: typed, body: body}
    else
      {:left, why} -> %{line | left: why}
    end
  end

  # Both of its texts, since either may be the one that says what it does.
  defp said(short, long) do
    case {short, long} do
      {nil, long} -> long
      {short, nil} -> short
      {short, long} -> if String.starts_with?(long, short), do: long, else: ended(short) <> long
    end
  end

  defp ended(text), do: if(text =~ ~r/[.!?]\z/u, do: text <> " ", else: text <> ". ")

  defp placed_at(line, path) do
    line = %{line | path: path |> clean() |> String.slice(0, 2000)}

    case line.left || complete(path, line.inputs) do
      {:ok, inputs} -> %{line | inputs: inputs}
      {:left, why} -> %{line | left: why, inputs: [], body: nil}
      _left_already -> line
    end
  end

  defp known(nil), do: {:left, "reference"}
  defp known(_method), do: :ok

  defp current(%{"deprecated" => true}), do: {:left, "old"}
  defp current(_operation), do: :ok

  defp at_home([_one | _more] = servers, context) do
    case servers |> few() |> Enum.any?(&(address(&1, context.base) == context.address)) do
      true -> :ok
      false -> {:left, "elsewhere"}
    end
  end

  defp at_home(_none, _context), do: :ok

  # Where an address points: its scheme, host, port and path, or nil for one that names no host.
  defp address(%{"url" => url} = server, base)
       when is_binary(url) and byte_size(url) <= @longest_address,
       do: url |> filled(server["variables"]) |> address(base)

  defp address(url, base) when is_binary(url) do
    with {:ok, uri} <- URI.new(url),
         %URI{host: host} = uri when is_binary(host) and host != "" <- absolute(uri, base) do
      {uri.scheme, String.downcase(host), uri.port, String.trim_trailing(uri.path || "", "/")}
    else
      _no_address -> nil
    end
  end

  defp address(_none, _base), do: nil

  defp absolute(%URI{scheme: nil} = uri, base) when is_binary(base), do: URI.merge(base, uri)
  defp absolute(uri, _base), do: uri

  # Each `{name}` of the address is its variable's default, put in once: one that names another
  # variable stays as it is written, so an address is never longer than its parts.
  defp filled(url, %{} = variables) do
    Regex.replace(~r/\{([^{}]*)\}/, url, fn whole, name ->
      case variables do
        %{^name => %{"default" => value}}
        when is_binary(value) and byte_size(value) <= @longest_default ->
          value

        _no_default ->
          whole
      end
    end)
  end

  defp filled(url, _none), do: url

  ## Its parameters

  defp parameters(item, operation, context) do
    raw = listing(item["parameters"]) ++ listing(operation["parameters"])

    case Enum.count_until(raw, @inputs + 1) > @inputs do
      true -> {:left, "inputs"}
      false -> raw |> Enum.map(&resolved(&1, context.document)) |> kept(context)
    end
  end

  defp kept(parameters, context) do
    cond do
      nil in parameters -> {:left, "reference"}
      Enum.any?(parameters, &(&1["in"] == "cookie")) -> {:left, "cookie"}
      true -> parameters |> merged() |> Enum.reject(&own?(&1, context.own)) |> untyped(context)
    end
  end

  # What the service's address already says is the word of the person who typed it, so no input
  # says it again. The names of those left out come last.
  defp untyped(parameters, %{typed: names}) do
    {typed, open} =
      Enum.split_with(
        parameters,
        &(&1["in"] == "query" and query_name(&1["name"]) in names)
      )

    with {:ok, inputs} <- placed(open), do: {:ok, inputs, Enum.map(typed, & &1["name"])}
  end

  # The operation's own parameter wins over its path's.
  defp merged(parameters) do
    for(
      %{"name" => name, "in" => place} = parameter
      when is_binary(name) and name != "" and place in ["path", "query", "header"] <- parameters,
      into: %{},
      do: {{place, name}, parameter}
    )
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  defp own?(%{"in" => "header", "name" => name}, own) do
    name = String.downcase(name)

    name in own or String.starts_with?(name, ["proxy-", "sec-"]) or
      not Regex.match?(~r/\A[a-z0-9!#$%&'*+.^_`|~-]+\z/, name)
  end

  defp own?(_parameter, _own), do: false

  defp placed(parameters) do
    inputs =
      for parameter <- parameters do
        %{
          name: parameter["name"],
          place: place(parameter),
          schema: schema_of(parameter),
          needed?: parameter["in"] == "path" or parameter["required"] == true,
          said: parameter["description"]
        }
      end

    cond do
      Enum.any?(inputs, &is_nil(&1.place)) -> {:left, "address"}
      inputs != Enum.uniq_by(inputs, &clean(&1.name)) -> {:left, "inputs"}
      true -> {:ok, inputs}
    end
  end

  defp schema_of(%{"schema" => schema}), do: schema

  defp schema_of(%{"content" => %{} = content}) do
    case Enum.take(content, 1) do
      [{_type, %{"schema" => schema}}] -> schema
      _none -> %{}
    end
  end

  defp schema_of(_parameter), do: %{}

  # Any other style is none a path has: a generator that writes "form" there means the plain value.
  defp place(%{"in" => "path", "style" => style}) when style in ["label", "matrix"], do: nil
  defp place(%{"in" => "query", "content" => %{}}), do: "query_json"
  defp place(%{"in" => "query", "style" => "deepObject"}), do: "query_deep"

  defp place(%{"in" => "query", "style" => "spaceDelimited"} = parameter),
    do: joined(parameter, "query_space")

  defp place(%{"in" => "query", "style" => "pipeDelimited"} = parameter),
    do: joined(parameter, "query_pipe")

  defp place(%{"in" => "query", "explode" => false}), do: "query_comma"
  defp place(%{"in" => place}), do: place

  defp joined(%{"explode" => true}, _place), do: "query"
  defp joined(_parameter, place), do: place

  # Every `{name}` of the path has its parameter, and what is written between them is a plain path
  # that stays under the service's own address.
  defp complete(path, _inputs) when byte_size(path) > 2000, do: {:left, "address"}

  defp complete(path, inputs) do
    names = for [_all, name] <- Regex.scan(~r/\{([^{}]*)\}/, path), do: name
    declared = for %{place: "path", name: name} <- inputs, do: name

    case Enum.all?(names, &(&1 in declared)) and plain_path?(path) do
      true -> {:ok, Enum.reject(inputs, &(&1.place == "path" and &1.name not in names))}
      false -> {:left, "address"}
    end
  end

  defp plain_path?(path) do
    fixed = String.replace(path, ~r/\{[^{}]*\}/, "x")

    Regex.match?(~r"\A/(?:[A-Za-z0-9\-._~!$&'()*+,;=:@/]|%[0-9A-Fa-f]{2})*\z", fixed) and
      not Enum.any?(fixed |> URI.decode() |> String.split(["/", "\\"]), &(&1 in [".", ".."]))
  end

  ## Its sign-in

  # The schemes the hub has a sign-in for, each with the header its key goes in.
  defp schemes(%{"components" => %{"securitySchemes" => %{} = schemes}} = document) do
    for {name, scheme} <- schemes, header = header(resolved(scheme, document)), into: %{} do
      {name, header}
    end
  end

  defp schemes(_document), do: %{}

  defp header(%{"type" => "apiKey", "in" => "header", "name" => name}) when is_binary(name),
    do: text(name, 80)

  defp header(%{"type" => "http", "scheme" => scheme}) when is_binary(scheme),
    do: if(String.downcase(scheme) == "bearer", do: "Authorization")

  defp header(_other), do: nil

  defp signed(operation, context) do
    case asked(operation, context) do
      [] -> :ok
      ways -> if Enum.any?(ways, &takes?(&1, context)), do: :ok, else: {:left, "sign_in"}
    end
  end

  defp asked(%{"security" => ways}, _context) when is_list(ways),
    do: ways |> few() |> Enum.filter(&is_map/1)

  defp asked(_operation, %{document: %{"security" => ways}}) when is_list(ways),
    do: ways |> few() |> Enum.filter(&is_map/1)

  defp asked(_operation, _context), do: []

  defp takes?(way, _context) when way == %{}, do: true
  defp takes?(way, context), do: header_of(way, context) != nil

  # The hub sends one sign-in, so a way that wants two at once is none it can take.
  defp header_of(way, %{schemes: schemes}) do
    case Map.keys(way) do
      [name] -> schemes[name]
      _none_or_several -> nil
    end
  end

  ## Its body

  defp body(method, _body, _document) when method in ["get", "head"], do: {:ok, nil}
  defp body(_method, nil, _document), do: {:ok, nil}

  defp body(_method, body, document) do
    case resolved(body, document) do
      %{"content" => %{} = content} = body -> content |> media() |> bodied(body, document)
      nil -> {:left, "reference"}
      _no_content -> {:ok, nil}
    end
  end

  # JSON before another JSON kind before a form; a kind only a file has says so.
  defp media(content) do
    kinds = for {type, held} <- Enum.take(content, @few), is_binary(type), do: {bare(type), held}

    Enum.find(kinds, &(elem(&1, 0) == "application/json")) ||
      Enum.find(kinds, &Regex.match?(~r"\A[a-z0-9]+/[a-z0-9.+-]+\+json\z", elem(&1, 0))) ||
      Enum.find(kinds, &(elem(&1, 0) == "application/x-www-form-urlencoded")) ||
      if(Enum.any?(kinds, &file?(elem(&1, 0))), do: "file", else: "not_json")
  end

  defp bare(type), do: type |> String.split(";") |> hd() |> String.trim() |> String.downcase()

  defp file?(type),
    do:
      String.starts_with?(type, ["multipart/", "image/", "audio/", "video/"]) or
        type == "application/octet-stream"

  defp bodied(why, _body, _document) when is_binary(why), do: {:left, why}

  defp bodied({type, held}, body, document) do
    schema = if is_map(held), do: held["schema"], else: nil
    fields = fields(schema, document)

    case {type, fields} do
      {"application/x-www-form-urlencoded", nil} ->
        if resolved(schema, document)["properties"] == %{},
          do: {:ok, nil},
          else: {:left, "not_json"}

      {"application/x-www-form-urlencoded", fields} ->
        {:ok, %{as: "form", type: type, schema: schema, fields: fields, needed?: true}}

      {type, fields} ->
        {:ok,
         %{
           as: "json",
           type: type,
           schema: schema,
           fields: fields,
           needed?: body["required"] == true
         }}
    end
  end

  # The properties of a body that is one plain object, as inputs; nil for any other body.
  defp fields(schema, document) do
    case resolved(schema, document) do
      %{"properties" => %{} = properties} = schema
      when map_size(properties) in 1..@inputs and not is_map_key(schema, "allOf") and
             not is_map_key(schema, "anyOf") and not is_map_key(schema, "oneOf") ->
        needed = listing(schema["required"])

        for {name, held} <- properties, is_binary(name), not given?(held) do
          %{name: name, place: "body", schema: held, needed?: name in needed, said: nil}
        end

      _not_flat ->
        nil
    end
  end

  # The service fills it in itself.
  defp given?(%{"readOnly" => true}), do: true
  defp given?(_schema), do: false

  ## Names

  # An `operationId` two operations share names neither, so a name never moves from one operation to
  # another when the description changes its order.
  defp named(operations) do
    shared = operations |> Enum.frequencies_by(& &1.id)

    operations
    |> Enum.map(&%{&1 | name: name(&1, shared)})
    |> Enum.map_reduce(%{}, &told_apart/2)
    |> elem(0)
  end

  defp name(%{id: id} = operation, shared) when is_binary(id) do
    case shared[id] == 1 and String.length(id) <= 128 and Regex.match?(~r/[A-Za-z0-9]/, id) and
           not Regex.match?(~r/[[:cntrl:]]/u, id) do
      true -> id
      false -> by_address(operation)
    end
  end

  defp name(operation, _shared), do: by_address(operation)

  defp by_address(%{method: method, path: path}) do
    "#{method} #{path}"
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "_")
    |> String.trim("_")
    |> String.slice(0, 120)
  end

  defp told_apart(%{left: why} = operation, taken) when is_binary(why), do: {operation, taken}

  defp told_apart(operation, taken) do
    name = Servers.tool_name("x", operation.name)

    case taken do
      %{^name => true} -> {%{operation | left: "same_name"}, taken}
      _free -> {operation, Map.put(taken, name, true)}
    end
  end

  ## The facts

  defp typed_names(names),
    do: names |> Enum.uniq() |> Enum.take(20) |> Enum.map(&text(&1, 80)) |> Enum.reject(&is_nil/1)

  defp facts(document, version, listed, operations, context) do
    left = Enum.filter(operations, & &1.left)
    about = if is_map(document["info"]), do: document["info"], else: %{}

    %{
      title: text(about["title"], 200),
      version: text(about["version"], 60),
      openapi: version,
      listed: listed,
      left: length(left),
      reasons: Enum.map(left, &%{name: &1.name, why: &1.left}),
      names: elsewhere(document, context),
      asks: asks(document, context),
      typed: operations |> Enum.flat_map(& &1.typed) |> typed_names()
    }
  end

  defp elsewhere(document, context) do
    for server <- few(document["servers"]),
        {scheme, host, port, path} = address <- [address(server, context.base)],
        address != context.address,
        uniq: true do
      %URI{scheme: scheme, host: host, port: port, path: path}
      |> URI.to_string()
      |> String.slice(0, 200)
    end
    |> Enum.take(5)
  end

  defp asks(document, context) do
    for(%{} = item <- [document | operations_of(document)], way <- asked(item, context), do: way)
    |> Enum.find_value(&header_of(&1, context))
  end

  defp operations_of(%{"paths" => paths}) do
    for {_path, %{} = item} <- paths, method <- @methods, %{} = operation <- [item[method]] do
      operation
    end
  end

  ## The tools

  @doc """
  The tools of the operations named in `names` (`:all` for every one), in the shape an MCP server
  lists a tool, and `{name, reason}` of each that turned out to be none.
  """
  @spec tools(read(), [String.t()] | :all) :: {[map()], [{String.t(), String.t()}]}
  def tools(%{document: document, operations: operations}, names) do
    built =
      for %{left: nil} = operation <- operations, names == :all or operation.name in names do
        {operation.name, tool(operation, document)}
      end

    {for({_name, {:ok, tool}} <- built, do: tool),
     for({name, {:left, why}} <- built, do: {name, why})}
  end

  defp tool(operation, document) do
    {inputs, body} = with_body(operation.inputs, operation.body)
    recipe = recipe(operation, inputs, body)

    with {:ok, schema} <- Schema.object(inputs, document),
         true <- Strict.within?(%{"mishka/request" => recipe}, :open_object) do
      {:ok, definition(operation, schema, recipe)}
    else
      {:left, why} -> {:left, why}
      false -> {:left, "too_big"}
    end
  end

  defp with_body(inputs, nil), do: {inputs, nil}

  defp with_body(inputs, %{fields: fields} = body) do
    taken = Enum.map(inputs, & &1.name)

    case is_list(fields) and not Enum.any?(fields, &(&1.name in taken)) do
      true -> {inputs ++ fields, body.as}
      false -> {inputs ++ [whole(body, taken)], (body.as == "form" && "whole_form") || "whole"}
    end
  end

  defp whole(body, taken),
    do: %{
      name: if("body" in taken, do: "request_body", else: "body"),
      place: "body",
      schema: body.schema || %{},
      needed?: body.needed?,
      said: nil
    }

  defp recipe(operation, inputs, body) do
    type = body && operation.body.type

    %{
      "method" => operation.method,
      "path" => operation.path,
      "in" => Map.new(inputs, &{clean(&1.name), &1.place}),
      "body" => body,
      "type" => type
    }
    |> Map.reject(fn {_key, held} -> is_nil(held) end)
  end

  defp definition(operation, schema, recipe) do
    lead = "#{String.upcase(operation.method)} #{operation.path}. "

    %{
      "name" => operation.name,
      "title" => operation.title,
      "description" => String.slice(lead <> (operation.said || ""), 0, 2000),
      "inputSchema" => schema,
      "annotations" => hints(operation.method),
      "_meta" => %{"mishka/request" => recipe}
    }
    |> Map.reject(fn {_key, held} -> is_nil(held) end)
  end

  defp hints(method) when method in ["get", "head"], do: %{"readOnlyHint" => true}
  defp hints("delete"), do: %{"destructiveHint" => true}
  defp hints(_method), do: %{}

  defp listing(held) when is_list(held), do: held
  defp listing(_none), do: []

  # A list no service needs long, read by every operation.
  defp few(held), do: held |> listing() |> Enum.take(@few)
end
