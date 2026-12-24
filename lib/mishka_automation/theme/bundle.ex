# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Bundle do
  @moduledoc """
  What a theme is as it travels: one JSON object with a version stamp, every link in it by name
  (ADR 0054, `MishkaAutomation.Theme`, #215).

      {"format": "mishka.theme", "version": 1,
       "from": {"site": "Shop", "made_at": "2026-12-23T10:00:00Z"},
       "settings": {"languages": ["en", "fr"], "url_mode": "path"},
       "parts": {"layouts": [{"name": "main", "fields": {…}, "links": {}, "left_out": ["extra.tree"]}],
                 "pages":   [{"name": "home", "fields": {…}, "links": {"layout": "main"}, "left_out": []}]},
       "media": ["logo.svg"],
       "left_out": [{"part": "head_code", "why": "You may not read this part."}]}

  A bundle that comes in is data from outside. `read/1` takes it whole or refuses it with one
  sentence: the format and the version it knows, only the keys above, only parts that are installed
  here and only the fields each names, texts and names where they belong, no two items of one name,
  and no more than `limits/0` allows in items, bytes and depth. Nothing in it is run: its HEEx, CSS
  and JavaScript are judged by the CMS's own validations when it is compared
  (`MishkaAutomation.Theme.Compare`) and again when it is written.

      config :mishka_automation, MishkaAutomation.Theme,
        call_bytes: 921_600, # of a bundle a call carries, as JSON: the hub's door takes 1 MiB
        items: 2_000,        # of one import, all its bundles together
        bytes: 16_777_216,
        depth: 40
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Theme.{Carry, Part}

  @format "mishka.theme"
  @version 1
  @limits [call_bytes: 921_600, items: 2_000, bytes: 16_777_216, depth: 40]
  @item ~w(name fields links left_out)

  guardedstruct authorized_fields: true do
    field :format, String.t(), enforce: true, derives: "validate(string, max_len=40)"
    field :version, integer(), enforce: true, derives: "validate(integer)"
    # Free maps: a key of theirs never becomes an atom.
    dynamic_field :from
    dynamic_field :settings
    dynamic_field :parts, enforce: true
    field :media, list(String.t()), default: [], derives: "validate(list)"
    dynamic_field :left_out, type: list(map()), default: [], derives: "validate(list)"
  end

  @doc "The format's name."
  @spec format() :: String.t()
  def format, do: @format

  @doc "The format's version, written into each bundle; one of another version is refused."
  @spec version() :: pos_integer()
  def version, do: @version

  @doc "The limits of the moduledoc, a host's own over the shipped ones."
  @spec limits() :: keyword()
  def limits do
    set = Application.get_env(:mishka_automation, MishkaAutomation.Theme, [])
    Keyword.merge(@limits, Keyword.take(set, Keyword.keys(@limits)))
  end

  @doc "How many items the parts of a bundle hold."
  @spec count(map()) :: non_neg_integer()
  def count(%{"parts" => parts}), do: Enum.sum_by(parts, fn {_key, items} -> length(items) end)

  @doc "`bundle` as it is read here, or the sentence that says why it is not one."
  @spec read(term()) :: {:ok, map()} | {:error, String.t()}
  def read(%{} = bundle) do
    with :ok <- small(bundle),
         {:ok, built} <- built(bundle),
         :ok <- known(built),
         {:ok, parts} <- parts(built.parts),
         bundle = kept(built, parts),
         :ok <- few(bundle),
         do: {:ok, bundle}
  end

  def read(_other),
    do: {:error, gettext("This is not a theme: send the bundle of themes.export.")}

  @doc "`first` with the items of `more` added, an item of the same name replaced; checked as one."
  @spec merge(map(), map()) :: {:ok, map()} | {:error, String.t()}
  def merge(first, more) do
    parts =
      Map.merge(first["parts"], more["parts"], fn _part, old, new ->
        names = MapSet.new(new, & &1["name"])
        Enum.reject(old, &MapSet.member?(names, &1["name"])) ++ new
      end)

    merged = %{
      more
      | "parts" => parts,
        "media" => Enum.uniq(first["media"] ++ more["media"]),
        "left_out" => Enum.uniq(first["left_out"] ++ more["left_out"])
    }

    with :ok <- small(merged), :ok <- few(merged), do: {:ok, merged}
  end

  @doc "`:ok` when a call can carry `bundle`, or the sentence that says how to bring it."
  @spec carried(map()) :: :ok | {:error, String.t()}
  def carried(bundle) do
    most = limits()[:call_bytes]

    if bundle |> JSON.encode_to_iodata!() |> IO.iodata_length() > most,
      do:
        {:error,
         gettext(
           "A call carries at most {$most} KiB. Take the theme in pieces, themes.export with after, and import each with the import_id of the one before.",
           most: div(most, 1024)
         )},
      else: :ok
  end

  defp small(bundle) do
    limits = limits()

    cond do
      :erlang.external_size(bundle) > limits[:bytes] ->
        {:error,
         gettext(
           "One import holds at most {$most} KiB. Publish this one, and bring the rest in another.",
           most: div(limits[:bytes], 1024)
         )}

      deeper?(bundle, limits[:depth]) ->
        {:error, gettext("The theme nests deeper than {$most} levels.", most: limits[:depth])}

      true ->
        :ok
    end
  end

  defp deeper?(_value, 0), do: true

  defp deeper?(%{} = map, left),
    do: Enum.any?(map, fn {_key, value} -> deeper?(value, left - 1) end)

  defp deeper?(list, left) when is_list(list), do: Enum.any?(list, &deeper?(&1, left - 1))
  defp deeper?(_value, _left), do: false

  defp built(bundle) do
    case builder(bundle) do
      {:ok, built} ->
        {:ok, built}

      {:error, errors} ->
        {:error,
         gettext("This is not a theme as themes.export gives it: {$fields}.",
           fields: errors |> List.wrap() |> Enum.map_join(", ", &field/1)
         )}
    end
  end

  defp field(%{field: field}) when field not in [nil, []],
    do: field |> List.wrap() |> Enum.map_join(", ", &to_string/1)

  defp field(%{fields: fields}), do: fields |> List.wrap() |> Enum.map_join(", ", &to_string/1)
  defp field(_other), do: gettext("a field it does not know")

  defp known(%{format: @format, version: @version}), do: :ok

  defp known(%{format: @format, version: version}),
    do:
      {:error,
       gettext(
         "This theme is of version {$theirs}, and this site reads version {$ours}. Update the older of the two sites.",
         theirs: version,
         ours: @version
       )}

  defp known(_other),
    do: {:error, gettext("This is not a theme: its format is not {$format}.", format: @format)}

  defp few(bundle) do
    most = limits()[:items]

    if count(bundle) > most,
      do:
        {:error,
         gettext("A theme holds at most {$most} items at once. Copy it in more than one import.",
           most: most
         )},
      else: :ok
  end

  defp parts(parts) do
    installed = Map.new(Part.all(), &{&1.key, &1})

    Enum.reduce_while(parts, {:ok, %{}}, fn {key, items}, {:ok, read} ->
      with %{} = part <- installed[key] || {:error, not_installed(key)},
           {:ok, items} <- items(part, items) do
        {:cont, {:ok, Map.put(read, key, items)}}
      else
        error -> {:halt, error}
      end
    end)
  end

  defp not_installed(key) when is_binary(key),
    do:
      gettext("This site has no part {$part}: the extension it belongs to is not installed.",
        part: String.slice(key, 0, 80)
      )

  defp not_installed(_key), do: gettext("This is not a theme: a part has no name.")

  defp items(part, items) when is_list(items) do
    items
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, read} ->
      case item(part, item) do
        {:ok, item} -> {:cont, {:ok, [item | read]}}
        error -> {:halt, error}
      end
    end)
    |> once(part)
  end

  defp items(part, _other), do: {:error, wrong(part, "?")}

  defp once({:ok, read}, part) do
    names = Enum.map(read, & &1["name"])

    case names -- Enum.uniq(names) do
      [] ->
        {:ok, Enum.reverse(read)}

      [name | _more] ->
        {:error, gettext("{$part} {$name} is in the theme twice.", part: part.label, name: name)}
    end
  end

  defp once(error, _part), do: error

  defp item(part, %{"fields" => %{} = fields} = item) do
    links = item["links"] || %{}
    left = item["left_out"] || []

    with {:ok, name} <- name(part, fields, item["name"]),
         [] <- Map.keys(item) -- @item,
         [] <- Map.keys(fields) -- Enum.map(part.fields, &Atom.to_string/1),
         {:links, true} <- {:links, links?(part, links) and texts?(left)} do
      {:ok, %{"name" => name, "fields" => fields, "links" => links, "left_out" => left}}
    else
      [_one | _more] = keys -> {:error, unknown(part, Carry.name(part, fields), keys)}
      {:links, false} -> {:error, wrong(part, Carry.name(part, fields))}
      {:error, sentence} -> {:error, sentence}
    end
  end

  defp item(part, _other), do: {:error, wrong(part, "?")}

  defp name(part, fields, said) do
    with true <- Enum.all?(part.identity, &named?(fields[Atom.to_string(&1)])),
         name when name != "" <- Carry.name(part, fields) do
      {:ok, name}
    else
      _no_name -> {:error, wrong(part, said)}
    end
  end

  defp links?(part, %{} = links),
    do:
      Map.keys(links) -- Enum.map(part.links, & &1.as) == [] and
        Enum.all?(links, fn {_as, value} -> named?(value) end)

  defp links?(_part, _links), do: false
  defp texts?(left), do: is_list(left) and Enum.all?(left, &is_binary/1)

  defp named?(value), do: is_nil(value) or is_binary(value)

  defp unknown(part, name, keys),
    do:
      gettext("{$part} {$name} has a field this site does not know: {$fields}.",
        part: part.label,
        name: name,
        fields: keys |> Enum.map_join(", ", &to_string/1) |> String.slice(0, 200)
      )

  defp wrong(part, name) when is_binary(name),
    do:
      gettext("{$part} {$name} is not written as themes.export writes it.",
        part: part.label,
        name: String.slice(name, 0, 80)
      )

  defp wrong(part, _name), do: wrong(part, "?")

  # Only what `read/1` checked goes on; what a page prints of it is cut to size.
  defp kept(built, parts) do
    %{
      "format" => @format,
      "version" => @version,
      "from" => %{"site" => built.from |> Map.get("site") |> short()},
      "settings" => Map.take(built.settings, ~w(languages url_mode)),
      "parts" => parts,
      "media" => built.media |> Enum.filter(&is_binary/1) |> Enum.map(&short/1),
      "left_out" => Enum.filter(built.left_out, &is_map/1) |> Enum.map(&left/1)
    }
  end

  defp left(entry),
    do:
      entry
      |> Map.take(~w(part name field why))
      |> Map.new(fn {key, value} -> {key, short(value)} end)

  defp short(text) when is_binary(text), do: String.slice(text, 0, 300)
  defp short(_other), do: nil
end
