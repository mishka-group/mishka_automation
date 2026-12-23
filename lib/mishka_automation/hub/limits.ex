# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Limits do
  @moduledoc """
  What an action checks of its input, added to the input schema `describe_tool` answers (#201),
  so an agent sends a value the action takes the first time:

    * Ash: each input's type, whether it may be nil and its constraints (`maxLength`, `enum`…)
      come from Ash AI's schema (`AshAi.Tools.parameter_schema/2`); the action's and the
      resource's `one_of` and `string_length` validations add an `enum` and a length;
    * guarded_struct: a resource with `GuardedStruct.AshResource` declares each field's
      `derives` (`GuardedStruct.AshResource.Info.field/2`): an `enum` becomes `enum` (a list,
      or the text form `String[a::b]`, `Atom[...]` or `Integer[...]`, read as guarded_struct
      reads it), a
      `max_len` or `min_len` a `maxLength`/`minLength` (a text), `maximum`/`minimum` (a number)
      or `maxItems`/`minItems` (a list), and `not_empty` a length of at least one;
    * a sensitive input (`sensitive?: true`, a password, a token) is left out of the schema, so
      no description names it.

  A bound already in the schema is kept when it is stricter. Read from the compiled resource:
  no query.

      Limits.put(schema, MishkaCmsCore.Runtime.Redirect, :create)
      #=> status gets "enum": [301, 302, 307, 308], from_path "minLength": 1
  """

  alias Ash.Resource.Validation
  alias GuardedStruct.AshResource.Info, as: Guarded
  alias GuardedStruct.Derive.ValidationDerive

  @doc """
  `schema` (an input schema whose action inputs are under `"input"`) with what the action
  `action` of `resource` checks, and without its sensitive inputs (see the moduledoc).
  """
  @spec put(map(), module(), atom() | nil) :: map()
  def put(
        %{"properties" => %{"input" => %{"properties" => %{} = inputs}}} = schema,
        resource,
        action
      )
      when is_atom(resource) and not is_nil(action) do
    case Ash.Resource.Info.action(resource, action) do
      nil ->
        schema

      found ->
        secret = sensitive(resource, found)
        checks = validations(resource, found)
        declared = declared(resource)

        slug = slug_target(found)

        limited =
          for {name, property} <- Map.drop(inputs, secret), into: %{} do
            {name,
             property
             |> ash(input(resource, found, name), found.type)
             |> guarded(resource, declared[name])
             |> validated(Map.get(checks, name, []))
             |> slugged(name == slug)}
          end

        schema
        |> put_in(["properties", "input", "properties"], limited)
        |> update_in(
          ["properties", "input"],
          &Map.update(&1, "required", [], fn r -> r -- secret end)
        )
    end
  end

  def put(schema, _resource, _action), do: schema

  @doc """
  Where a field `resource` declares with guarded_struct and its Ash attribute say different
  things, so the schema an agent reads never holds two rules for one field: a length (a text's
  `min_length`/`max_length`, a list's, or a number's `min`/`max` against `min_len`/`max_len`),
  the choices (`one_of` or an enum type's values against `enum`), or a field guarded_struct
  makes required (`enforce`) that Ash lets be nil. Each `{field, what, ash: value,
  guarded_struct: value}`; `[]` for a resource without `GuardedStruct.AshResource`. No query: a
  suite runs it over every resource it loads.

      Limits.drift(MyApp.Post)
      #=> [{:language, :max_len, ash: 10, guarded_struct: 20}]
  """
  @spec drift(module()) :: [{atom(), atom(), keyword()}]
  def drift(resource) when is_atom(resource) do
    resource |> declared() |> drifted(resource)
  end

  defp drifted(declared, _resource) when map_size(declared) == 0, do: []

  defp drifted(declared, resource) do
    enforced = Map.get(Guarded.information(resource) || %{}, :enforce_keys, [])

    for {_name, field} <- declared,
        %{} = attribute <- [Ash.Resource.Info.attribute(resource, field)],
        %{} = meta <- [Guarded.field(resource, field)],
        {what, ash, guarded} <- disagreements(attribute, meta, field in enforced),
        do: {field, what, ash: ash, guarded_struct: guarded}
  end

  defp disagreements(attribute, meta, enforced?) do
    validate =
      meta |> get_in([:__derive_ops__, :validate]) |> List.wrap() |> Enum.flat_map(&stated/1)

    lengths(attribute, validate) ++
      choices(attribute, validate) ++ required(attribute, meta, enforced?)
  end

  # The bounds a field states itself: `not_empty` is not a length, so a longer Ash minimum is no drift.
  defp stated(%{optional: inner}) when is_list(inner), do: Enum.flat_map(inner, &stated/1)
  defp stated({_op, _value} = op), do: [op]
  defp stated(_op), do: []

  defp lengths(%{type: type, constraints: constraints}, validate) do
    for {bound, key, pick} <- [{:min_len, :min, &Enum.max/1}, {:max_len, :max, &Enum.min/1}],
        ash_key = length_key(type, key),
        not is_nil(ash_key),
        ash = Keyword.get(constraints || [], ash_key),
        guarded = for({^bound, n} when is_integer(n) <- validate, do: n),
        is_integer(ash) and guarded != [] and pick.(guarded) != ash,
        do: {bound, ash, pick.(guarded)}
  end

  defp length_key({:array, _type}, key), do: of_length(key)
  defp length_key(type, key) when type in [Ash.Type.String, Ash.Type.CiString], do: of_length(key)

  defp length_key(type, key) when type in [Ash.Type.Integer, Ash.Type.Float, Ash.Type.Decimal],
    do: key

  defp length_key(_type, _key), do: nil

  defp of_length(:min), do: :min_length
  defp of_length(:max), do: :max_length

  defp choices(%{type: type, constraints: constraints}, validate) do
    guarded = Enum.reduce(validate, %{"type" => "string"}, &bounded(&2, &1))["enum"]

    case {guarded, Keyword.get(constraints || [], :one_of) || enum_values(type)} do
      {[_ | _] = guarded, [_ | _] = ash} ->
        if sorted(guarded) == sorted(ash), do: [], else: [{:enum, ash, guarded}]

      _one_side ->
        []
    end
  end

  defp enum_values(type) when is_atom(type) do
    case Code.ensure_loaded?(type) and function_exported?(type, :values, 0) do
      true -> type.values()
      false -> nil
    end
  end

  defp enum_values(_type), do: nil

  defp sorted(values), do: values |> Enum.map(&to_string/1) |> Enum.sort()

  defp required(%{allow_nil?: true}, meta, enforced?) do
    case enforced? or meta[:enforce] == true do
      true -> [{:required, :optional, :required}]
      false -> []
    end
  end

  defp required(_attribute, _meta, _enforced?), do: []

  @doc """
  The names of `resource`'s attributes that are sensitive (`sensitive?: true`), as text: a
  call's answer never holds them (`MishkaAutomation.Hub.Call`) and a read's `fields` never
  names them (`MishkaAutomation.Hub.Tool.field_names/1`).
  """
  @spec secret_fields(module()) :: [String.t()]
  def secret_fields(resource) do
    for %{sensitive?: true, name: name} <- Ash.Resource.Info.attributes(resource),
        do: to_string(name)
  end

  @doc """
  The names of `resource`'s sensitive attributes, calculations and aggregates, as text: what no
  call selects, filters or sorts by. No query.
  """
  @spec sensitive_fields(module()) :: [String.t()]
  def sensitive_fields(resource),
    do:
      for(
        %{name: name, sensitive?: true} <-
          Ash.Resource.Info.attributes(resource) ++
            Ash.Resource.Info.calculations(resource) ++ Ash.Resource.Info.aggregates(resource),
        do: to_string(name)
      )

  @doc """
  What `MishkaAutomation.Hub.Call.unsecret/2` leaves out of a record of `resource`: the names of
  its sensitive attributes, calculations and aggregates, as text, and the fields that hold other
  records, by name, with the resource of those records: every relationship, every attribute and
  calculation of a resource's type (`latest_version`), a calculation that answers a plain map
  (read as the record itself), and what a version of AshPaperTrail keeps of the record it is of.
  `{[], %{}}` for anything that is not a resource. No query: read once for each compiled
  resource and kept (`:persistent_term`, under its checksum), as every record of an answer asks.

      Limits.secrets(MishkaCmsCore.Accounts.User)
      #=> {["hashed_password", ...], %{"site" => MishkaCmsCore.Runtime.Site, ...}}
  """
  @spec secrets(module()) :: {[String.t()], %{String.t() => module()}}
  def secrets(resource) when is_atom(resource) and not is_nil(resource) do
    case Ash.Resource.Info.resource?(resource) do
      true -> kept_secrets(resource, {__MODULE__, resource, resource.__info__(:md5)})
      false -> {[], %{}}
    end
  end

  def secrets(_none), do: {[], %{}}

  defp kept_secrets(resource, key) do
    with nil <- :persistent_term.get(key, nil) do
      versioned = versioned(resource)
      left_out = sensitive_fields(resource) -- Map.keys(versioned)
      secrets = {left_out, Map.merge(holders(resource), versioned)}
      :persistent_term.put(key, secrets)
      secrets
    end
  end

  # Every field that answers other records, or a map of a record's own values, by name.
  defp holders(resource) do
    related =
      for %{name: name, destination: destination} <- Ash.Resource.Info.relationships(resource),
          do: {to_string(name), destination}

    embedded =
      for %{name: name, type: type, constraints: constraints} <-
            Ash.Resource.Info.attributes(resource),
          inner = held(type, constraints),
          do: {to_string(name), inner}

    # A calculation that answers a plain map may answer the record's own values under their own
    # names (`version_preview`), so it is read as the record is.
    calculated =
      for %{name: name, type: type, constraints: constraints} <-
            Ash.Resource.Info.calculations(resource),
          inner = held(type, constraints) || if(plain_map?(type, constraints), do: resource),
          do: {to_string(name), inner}

    Map.new(related ++ embedded ++ calculated)
  end

  # A version of AshPaperTrail holds the values of the record it is of in plain maps, so they are
  # read as that record is: its `changes`, sensitive as a whole when one of its values is, lose
  # that value only.
  defp versioned(resource) do
    case Ash.Resource.Info.relationship(resource, :version_source) do
      %{destination: source} ->
        for name <- ~w(changes version_action_inputs), into: %{}, do: {name, source}

      nil ->
        %{}
    end
  end

  defp held({:array, type}, constraints), do: held(type, constraints[:items] || [])

  defp held(type, constraints) when is_atom(type) do
    inner = if type == Ash.Type.Struct, do: constraints[:instance_of], else: type
    if is_atom(inner) and not is_nil(inner) and Ash.Resource.Info.resource?(inner), do: inner
  end

  defp held(_type, _constraints), do: nil

  defp plain_map?({:array, type}, constraints), do: plain_map?(type, constraints[:items] || [])

  defp plain_map?(type, constraints),
    do: type == Ash.Type.Map and constraints[:fields] in [nil, []]

  @doc "The names of `action`'s inputs of `resource` that are sensitive, as text."
  @spec sensitive(module(), map()) :: [String.t()]
  def sensitive(resource, action) do
    arguments = for %{sensitive?: true, name: name} <- action.arguments, do: to_string(name)

    accepted =
      for name <- Map.get(action, :accept, []) || [],
          %{sensitive?: true} <- [Ash.Resource.Info.attribute(resource, name)],
          do: to_string(name)

    arguments ++ accepted
  end

  # The `one_of` and `string_length` validations on the action, its own and the resource's.
  defp validations(resource, action) do
    own = for %Validation{} = validation <- Map.get(action, :changes, []), do: validation

    (own ++ Ash.Resource.Info.validations(resource, action.type))
    |> Enum.flat_map(fn %Validation{validation: {module, opts}} -> check(module, opts) end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp check(Validation.OneOf, opts),
    do: [{to_string(opts[:attribute]), {:enum, List.wrap(opts[:values])}}]

  defp check(Validation.StringLength, opts) do
    for {key, bound} <- [min: :min_len, max: :max_len, exact: :exact], is_integer(opts[key]) do
      {to_string(opts[:attribute]), {bound, opts[key]}}
    end
  end

  defp check(_module, _opts), do: []

  defp validated(property, checks), do: Enum.reduce(checks, property, &bounded(&2, &1))

  # The fields a resource declares with guarded_struct, by their name as text.
  defp declared(resource) do
    case GuardedStruct.AshResource in Spark.extensions(resource) do
      true -> Map.new(Guarded.fields(resource), &{to_string(&1), &1})
      false -> %{}
    end
  end

  defp guarded(property, _resource, nil), do: property

  defp guarded(property, resource, field) do
    case Guarded.field(resource, field) do
      %{__derive_ops__: %{} = derived} = meta ->
        derived
        |> Map.get(:validate, [])
        |> List.wrap()
        |> Enum.flat_map(&ops/1)
        |> Enum.reduce(property, &bounded(&2, &1))
        |> saved(derived |> Map.get(:sanitize, []) |> List.wrap() |> Enum.flat_map(&flat/1), meta)

      _none ->
        property
    end
  end

  defp ops(%{optional: inner}) when is_list(inner), do: Enum.flat_map(inner, &ops/1)
  defp ops({_op, _value} = op), do: [op]
  defp ops(:not_empty), do: [{:min_len, 1}]
  defp ops(:uuid), do: [{:format, "uuid"}]
  defp ops(:utc_datetime), do: [{:format, "date-time"}]
  defp ops(op) when op in [:past_datetime, :future_datetime, :semver], do: [{:note, op}]
  defp ops(_op), do: []

  defp flat(%{} = nested), do: nested |> Map.values() |> List.flatten() |> Enum.flat_map(&flat/1)
  defp flat(op) when is_atom(op), do: [op]
  defp flat(_op), do: []

  # What a save does to the value (`sanitize(...)`, a plain-text validator), said in one short
  # sentence: an agent that reads its record back is not surprised. Trimming is left unsaid, as
  # every Ash string is trimmed.
  defp saved(property, sanitize, meta) do
    case Enum.uniq(Enum.flat_map(sanitize, &said_op/1) ++ plain(meta[:validator])) do
      [] -> property
      words -> noted(property, "On save: " <> Enum.join(words, ", ") <> ".")
    end
  end

  defp said_op(:squish), do: ["spaces squished"]
  defp said_op(:downcase), do: ["lowercased"]
  defp said_op(:upcase), do: ["uppercased"]
  defp said_op(:reject_empty), do: ["empty items dropped"]
  defp said_op(:uniq), do: ["repeats dropped"]
  defp said_op(op), do: if(html?(op), do: ["only allowed HTML kept"], else: [])

  defp html?(op), do: op == :html5 or String.ends_with?(Atom.to_string(op), "_html")

  defp plain({MishkaCmsCore.PlainText, _function}), do: ["HTML tags removed"]
  defp plain(_validator), do: []

  # Ash's own word for an input: a `match` constraint is a `pattern` (an item's, for a list), and
  # a literal default is said where it applies (an argument's always, an attribute's on a create).
  defp ash(property, nil, _type), do: property

  defp ash(property, {kind, input}, type) do
    property
    |> matched(input.constraints)
    |> defaulted(input.default, kind == :argument or type == :create)
  end

  defp input(resource, action, name) do
    case Enum.find(action.arguments, &(Atom.to_string(&1.name) == name)) do
      nil -> attribute(resource, name)
      argument -> {:argument, argument}
    end
  end

  defp attribute(resource, name) do
    case Enum.find(Ash.Resource.Info.attributes(resource), &(Atom.to_string(&1.name) == name)) do
      nil -> nil
      found -> {:attribute, found}
    end
  end

  defp matched(%{"type" => "array", "items" => %{} = items} = property, constraints),
    do: %{property | "items" => matched(items, Keyword.get(constraints || [], :items, []))}

  defp matched(property, constraints) do
    case portable(Keyword.get(constraints || [], :match)) do
      nil -> property
      source -> Map.put_new(property, "pattern", source)
    end
  end

  @pcre_only ["\\A", "\\z", "\\Z", "\\h", "\\K", "(?i", "(?x", "(?s", "(?m", "(?U", "(?>", "[[:"]

  @doc """
  The JSON Schema `pattern` of `regex` (a `Regex`, Spark's compiled form or its source), when an
  agent's reader (ECMA-262) reads it as Elixir does, else nil: one with flags or a PCRE-only token
  (`\\A`, `(?i)`, `[[:alpha:]]`…) is left unsaid rather than said wrong.
  """
  @spec pattern(term()) :: String.t() | nil
  def pattern(regex), do: portable(regex)

  defp portable(%Regex{opts: opts} = regex) when opts in [[], "", [:unicode], "u"],
    do: portable(Regex.source(regex))

  defp portable({Spark.Regex, :cache, [source | flags]}) when flags in [[], [[]], [""]],
    do: portable(source)

  defp portable(source) when is_binary(source) and source != "",
    do: if(String.contains?(source, @pcre_only), do: nil, else: source)

  defp portable(_none), do: nil

  defp defaulted(property, value, true)
       when is_binary(value) or is_number(value) or is_boolean(value),
       do: Map.put_new(property, "default", value)

  defp defaulted(property, value, true) when is_atom(value) and not is_nil(value),
    do: Map.put_new(property, "default", Atom.to_string(value))

  defp defaulted(property, _value, _applies), do: property

  # The input a `MishkaSlug.Change` of the action writes, as text, else nil.
  defp slug_target(action) do
    Enum.find_value(Map.get(action, :changes, []), fn
      %{change: {MishkaSlug.Change, opts}} -> to_string(opts[:into] || opts[:from])
      _other -> nil
    end)
  end

  defp slugged(property, true),
    do: noted(property, "Made URL-safe on save; read the saved slug from the answer.")

  defp slugged(property, false), do: property

  defp noted(property, sentence),
    do: Map.update(property, "description", sentence, &joined(&1, sentence))

  defp joined(said, sentence) do
    case String.ends_with?(said, [".", "!", "?"]) do
      true -> said <> " " <> sentence
      false -> said <> ". " <> sentence
    end
  end

  @notes %{
    past_datetime: "Must be in the past.",
    future_datetime: "Must be in the future.",
    semver: "A version like 1.2.3."
  }

  @doc "The sentence `put/3` adds to an input `op` (`:past_datetime`…) declares, else nil."
  @spec note(atom()) :: String.t() | nil
  def note(op), do: Map.get(@notes, op)

  defp bounded(property, {:enum, values}) when is_list(values) and values != [],
    do: Map.put_new(property, "enum", Enum.map(values, &said/1))

  defp bounded(property, {:enum, "Integer" <> listed}),
    do:
      bounded(
        property,
        {:enum,
         for(
           text <- Enum.map(ValidationDerive.convert_enum(listed), &Integer.parse/1),
           match?({_n, ""}, text),
           do: elem(text, 0)
         )}
      )

  defp bounded(property, {:enum, kind_listed}) when is_binary(kind_listed) do
    case String.split(kind_listed, "[", parts: 2) do
      [kind, listed] when kind in ["String", "Atom"] ->
        bounded(property, {:enum, ValidationDerive.convert_enum("[" <> listed)})

      _other ->
        property
    end
  end

  defp bounded(property, {:exact, length}),
    do: property |> bounded({:min_len, length}) |> bounded({:max_len, length})

  defp bounded(property, {bound, value})
       when bound in [:min_len, :max_len] and is_integer(value) do
    case {property["type"], bound} do
      {"string", :max_len} -> stricter(property, "maxLength", value, &min/2)
      {"string", :min_len} -> stricter(property, "minLength", value, &max/2)
      {"integer", :max_len} -> stricter(property, "maximum", value, &min/2)
      {"integer", :min_len} -> stricter(property, "minimum", value, &max/2)
      {"array", :max_len} -> stricter(property, "maxItems", value, &min/2)
      {"array", :min_len} -> stricter(property, "minItems", value, &max/2)
      _other -> property
    end
  end

  defp bounded(property, {:format, format}), do: Map.put_new(property, "format", format)
  defp bounded(property, {:note, op}), do: noted(property, note(op))

  defp bounded(property, {:regex, source}) do
    case portable(to_string(source)) do
      nil -> property
      pattern -> Map.put_new(property, "pattern", pattern)
    end
  end

  defp bounded(property, {:max_bytes, bytes}) when is_integer(bytes),
    do: noted(property, "At most #{size(bytes)}.")

  defp bounded(property, {:max_depth, depth}) when is_integer(depth),
    do: noted(property, "Nested at most #{depth} levels deep.")

  defp bounded(property, _op), do: property

  defp size(bytes) when bytes >= 1_048_576, do: "#{div(bytes, 1_048_576)} MB"
  defp size(bytes) when bytes >= 1024, do: "#{div(bytes, 1024)} KB"
  defp size(bytes), do: "#{bytes} bytes"

  defp stricter(property, key, value, pick),
    do: Map.update(property, key, value, &pick.(&1, value))

  defp said(value) when is_atom(value) and not is_boolean(value) and not is_nil(value),
    do: Atom.to_string(value)

  defp said(value), do: value
end
