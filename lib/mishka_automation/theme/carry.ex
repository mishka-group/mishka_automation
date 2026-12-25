# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Carry do
  @moduledoc """
  A row of a site as a bundle says it, and back (`MishkaAutomation.Theme`, #215): the one form in
  which rows of two sites are compared, so a row that was copied reads as the same row.

  `item/3` gives the row's fields as plain JSON values with nothing of its site in them:

    * a link to another row is that row's name;
    * a file of the site is `theme://media/<name>/` (one of its sizes `theme://variant/<name>/…`),
      the site's own address `theme://host`, and the site's name on a component call
      `site="theme://site/"`; `restore/2` writes the other site's in their place;
    * a code signature is dropped: the site a row is written on signs it with its own key.

  Two things never leave: a value that looks like a secret (`secret?/1`) and a value that still
  holds an id of the site, of a row or of a file. The field is left out of the item and named; of
  a map (`extra`, `content`) only the entry that holds it.

  No query: the ground a row stands on (`t:ground/0`: the site, the names of its rows and files) is
  read by `MishkaAutomation.Theme.Read`.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Resource.Info
  alias MishkaCmsCore.Agent.{Redactor, SecretShapes}

  @uuid ~r/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/
  @token ~r/theme:\/\/(media|variant)\/([^\/\s"'<>]+)\//
  @header ~r/\b(?:bearer|basic)\s+[A-Za-z0-9+\/_.=-]{16,}/i
  @assigned ~r/([A-Za-z_][\w-]*)["']?\s*[:=]\s*["']([^"'\s]{16,})["']/
  @between ~r/[\s"'`<>=(),;:{}\[\]]+/

  @typedoc """
  What a row stands on: the site's `id`, `name`, `host` and address (`url`); `names`, the name of
  each linked row by part and id; `files`, the name of each of its files by address, and `paths`
  the other way round; `ids`, every id that must not leave.
  """
  @type ground :: %{
          id: String.t(),
          name: String.t(),
          host: String.t(),
          url: String.t(),
          names: %{optional(String.t()) => %{optional(String.t()) => String.t()}},
          files: %{optional(String.t()) => String.t()},
          paths: %{optional(String.t()) => String.t()},
          ids: MapSet.t()
        }

  @typedoc "What was left out of an item: the field, or `field.entry` of a map, and why."
  @type left :: %{field: String.t(), why: String.t()}

  @doc """
  `row` of `part` as an item of a bundle, with what was left out of it; `{:left, why}` when a field
  no row can be without had to stay, so the row stays too.
  """
  @spec item(map(), struct(), ground()) :: {:ok, map(), [left()]} | {:left, String.t()}
  def item(part, row, ground) do
    {fields, left} =
      Enum.reduce(part.fields, {%{}, []}, fn field, {fields, left} ->
        key = Atom.to_string(field)

        case carried(key, row |> Map.fetch!(field) |> plain(), ground) do
          {:ok, value, some} -> {Map.put(fields, key, value), left ++ some}
          {:left, why} -> {fields, left ++ [%{field: key, why: why}]}
        end
      end)

    {links, unnamed} = links(part, row, ground)

    case Enum.find(left, &needed?(part, &1.field)) do
      nil ->
        left = left ++ unnamed

        {:ok,
         %{
           "name" => name(part, fields),
           "fields" => fields,
           "links" => links,
           "left_out" => Enum.map(left, & &1.field)
         }, left}

      %{why: why} ->
        {:left, why}
    end
  end

  @doc "The name of a row by the fields of an item: its identity's values, joined."
  @spec name(map(), map()) :: String.t()
  def name(part, fields) do
    part.identity
    |> Enum.map(&fields[Atom.to_string(&1)])
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.map_join(" ", &to_string/1)
  end

  @doc "The name of `row`, as `name/2` writes it."
  @spec row_name(map(), struct()) :: String.t()
  def row_name(part, row),
    do: name(part, Map.new(part.identity, &{Atom.to_string(&1), plain(Map.fetch!(row, &1))}))

  @doc """
  `value` as JSON holds it: text keys, no struct, no signature. An empty entry of a map stays: an
  attribute declared with `default: nil` is drawn when nobody gives it, one with no default is not.
  """
  @spec plain(term()) :: term()
  def plain(%struct{} = time) when struct in [DateTime, NaiveDateTime, Date, Time],
    do: struct.to_iso8601(time)

  def plain(%struct{} = value) do
    case Info.resource?(struct) do
      true ->
        struct
        |> Info.public_attributes()
        |> Map.new(&{&1.name, Map.get(value, &1.name)})
        |> Map.reject(fn {_name, value} -> is_nil(value) end)
        |> plain()

      false ->
        to_string(value)
    end
  end

  def plain(%{} = map) do
    for {key, value} <- map,
        to_string(key) != "signature",
        into: %{},
        do: {to_string(key), plain(value)}
  end

  def plain(list) when is_list(list), do: Enum.map(list, &plain/1)
  def plain(value) when is_boolean(value) or is_nil(value), do: value
  def plain(atom) when is_atom(atom), do: Atom.to_string(atom)
  def plain(value), do: value

  @doc "`value` with `fun` over each text in it, at any depth."
  @spec texts(term(), (String.t() -> String.t())) :: term()
  def texts(%{} = map, fun), do: Map.new(map, fn {key, value} -> {key, texts(value, fun)} end)
  def texts(list, fun) when is_list(list), do: Enum.map(list, &texts(&1, fun))
  def texts(text, fun) when is_binary(text), do: fun.(text)
  def texts(value, _fun), do: value

  @doc "The names of the files the texts of `value` ask for (`theme://media/<name>/`)."
  @spec files(term()) :: [String.t()]
  def files(value) do
    value
    |> all_texts()
    |> Enum.flat_map(&Regex.scan(@token, &1, capture: :all_but_first))
    |> Enum.map(fn [_kind, name] -> URI.decode(name) end)
    |> Enum.uniq()
  end

  @called ~r/component_name=(?:"([^"]+)"|\{\s*"([^"]+)"\s*\})/

  @doc "The components the texts of `value` call by name."
  @spec called(term()) :: [String.t()]
  def called(value) do
    value
    |> all_texts()
    |> Enum.flat_map(&Regex.scan(@called, &1, capture: :all_but_first))
    |> Enum.map(&List.last/1)
    |> Enum.uniq()
  end

  @doc "Every text in `value`, at any depth."
  @spec all_texts(term()) :: [String.t()]
  def all_texts(%{} = map), do: map |> Map.values() |> all_texts()
  def all_texts(list) when is_list(list), do: Enum.flat_map(list, &all_texts/1)
  def all_texts(text) when is_binary(text), do: [text]
  def all_texts(_value), do: []

  @doc "The addresses of the site's own files in the texts of `value`, a size's as its file's."
  @spec addresses(term(), String.t()) :: [String.t()]
  def addresses(value, site_id) do
    value
    |> all_texts()
    |> Enum.flat_map(&Regex.scan(file(site_id), &1, capture: :all_but_first))
    |> Enum.map(fn [kind, rest] -> kind |> filed(rest) |> elem(0) |> address(site_id) end)
    |> Enum.uniq()
  end

  @doc "`value` with this site's files, address and name where a bundle holds a mark for them."
  @spec restore(term(), ground()) :: term()
  def restore(value, ground) do
    texts(value, fn text ->
      @token
      |> Regex.replace(text, &filed_here(&1, &2, ground.paths[URI.decode(&3)]))
      |> String.replace("theme://host", ground.url)
      |> String.replace("theme://site/", ground.name)
    end)
  end

  # The address on this site of the file a `mark` names, the mark itself when the site has none.
  defp filed_here(mark, _kind, nil), do: mark
  defp filed_here(_mark, "media", path), do: path

  defp filed_here(_mark, _size, path),
    do: String.replace(path, "/media/", "/variants/", global: false) <> "/"

  @doc """
  Whether `text` holds something that looks like a secret: a value with the shape of a key
  (`MishkaCmsCore.Agent.SecretShapes`), a sign-in header, or a long value given to a name such as
  `api_key` or `password`.
  """
  @spec secret?(String.t()) :: boolean()
  def secret?(text) do
    Regex.match?(@header, text) or
      Enum.any?(Regex.scan(@assigned, text, capture: :all_but_first), fn [name, value] ->
        named_secret?(name) and random?(value)
      end) or
      text
      |> String.split(@between, trim: true)
      |> Enum.any?(&(byte_size(&1) >= 20 and random?(&1) and SecretShapes.secret_shaped?(&1)))
  end

  # `key` alone names a record's entry far more often than a secret.
  defp named_secret?(name), do: String.downcase(name) != "key" and Redactor.secret?(name)
  defp random?(value), do: Regex.match?(~r/\d/, value) and Regex.match?(~r/[A-Za-z]/, value)

  defp needed?(part, field) do
    name = String.to_existing_atom(field |> String.split(".") |> hd())

    name in part.identity or
      (not String.contains?(field, ".") and
         match?(
           %{allow_nil?: false, default: nil},
           Info.attribute(part.resource, name)
         ))
  end

  defp links(part, row, ground) do
    Enum.reduce(part.links, {%{}, []}, fn link, {links, left} ->
      id = Map.fetch!(row, link.field)
      named = get_in(ground.names, [link.part, id])

      cond do
        is_nil(id) or id == row.id -> {Map.put(links, link.as, nil), left}
        named -> {Map.put(links, link.as, named), left}
        true -> {links, left ++ [%{field: link.as, why: gone()}]}
      end
    end)
  end

  defp carried(key, %{} = map, ground) do
    {kept, left} =
      Enum.split_with(map, fn {name, value} -> is_nil(why(name, value, ground)) end)

    {:ok, Map.new(kept, fn {name, value} -> {name, marked(value, ground)} end),
     for({name, value} <- left, do: %{field: key <> "." <> name, why: why(name, value, ground)})}
  end

  defp carried(key, value, ground) do
    case why(key, value, ground) do
      nil -> {:ok, marked(value, ground), []}
      why -> {:left, why}
    end
  end

  defp why(name, value, ground) do
    marked = marked(value, ground)
    texts = all_texts(marked)

    cond do
      hidden?(name, marked) or Enum.any?(texts, &secret?/1) -> secret()
      Enum.any?(texts, &own_id?(&1, ground)) -> own_id()
      true -> nil
    end
  end

  # A text kept under a name that says it is a secret, at any depth.
  defp hidden?(name, value) when is_binary(value),
    do: named_secret?(name) and byte_size(value) >= 8 and not String.contains?(value, " ")

  defp hidden?(_name, %{} = map), do: Enum.any?(map, fn {key, value} -> hidden?(key, value) end)
  defp hidden?(name, list) when is_list(list), do: Enum.any?(list, &hidden?(name, &1))
  defp hidden?(_name, _value), do: false

  defp own_id?(text, ground),
    do:
      Enum.any?(Regex.scan(@uuid, text), fn [id] ->
        MapSet.member?(ground.ids, String.downcase(id))
      end)

  defp marked(value, ground) do
    host = own_address(ground.host)
    file = file(ground.id)
    called = ~s(site="#{ground.name}")

    texts(value, fn text ->
      text
      |> String.replace(host, "theme://host")
      |> then(
        &Regex.replace(file, &1, fn whole, kind, rest -> file_mark(whole, kind, rest, ground) end)
      )
      |> String.replace(called, ~s(site="theme://site/"))
    end)
  end

  defp own_address(host),
    do: ~r/https?:\/\/#{Regex.escape(host)}(?::\d+)?(?=[\/"'\s)?#<&,;\\]|$)/i

  defp file(site_id),
    do: ~r/\/uploads\/#{Regex.escape(site_id)}\/(media|variants)\/([^\s"'()<>?#,;\\&]+)/

  defp file_mark(whole, kind, rest, ground) do
    {path, size} = filed(kind, rest)

    case ground.files[address(path, ground.id)] do
      nil -> whole
      name when kind == "media" -> "theme://media/#{encoded(name)}/"
      name -> "theme://variant/#{encoded(name)}/#{size}"
    end
  end

  # A size of a file is kept under the file's own path.
  defp filed("media", rest), do: {rest, nil}
  defp filed("variants", rest), do: {Path.dirname(rest), Path.basename(rest)}

  defp address(path, site_id), do: "/uploads/#{site_id}/media/#{path}"
  defp encoded(name), do: URI.encode(name, &URI.char_unreserved?/1)

  defp secret, do: gettext("It looks like a secret.")
  defp own_id, do: gettext("It holds an id of that site.")
  defp gone, do: gettext("The row it names cannot be read.")
end
