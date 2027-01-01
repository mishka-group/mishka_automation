# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Transform do
  @moduledoc """
  Makes new values from the run's data without a script (#156): each name of its `set` is one
  value of its output, read by the steps after it as `steps.<id>.output.<name>`.

  A value is one of:

    * a text, filled as a signal's data is (`MishkaAutomation.StepType.Helpers.filled/2`): a text
      that is only `{{path}}` keeps the value as it is (a list, a number), one with words around
      it is a text (`"{{input.post.title}} ({{input.post.lang}})"`, a join of text);
    * `%{"path" => path}`: the value at `path` as it is (to pick or rename one);
    * `%{"length" => path}`: how many items a list (or keys a map, or letters a text) has;
    * `%{"join" => path, "with" => ", ", "field" => name}`: a list's items (or one field of
      each) written as one text; with `"total" => path` (how many there are in all, such as a
      read tool's `count`) a list that holds fewer ends with "and N more". `"as"` writes each
      item its own way, a text with `{{path}}` read from the item (`"{{title}}: {{slug}}"`), and
      `"first_line" => true` keeps the first line of each;
    * `%{"list" => path, "title" => title}`: a list's items written as a Markdown list, a line
      each, under the heading `title` when one is given; an empty list gives nothing, so no heading
      stands alone;
    * `%{"sort" => path, "by" => field}`: a list sorted, by a field of its items when given;
    * `%{"filter" => path, "where" => %{field => value}}`: the items of a list whose fields hold
      those values: `""` is an empty field (nil, `""` or none), `%{"op" => "not_empty"}` a filled
      one, `%{"op" => "gt", "value" => 10}` any rule of "Choose a path"
      (`MishkaAutomation.StepType.Helpers.holds?/2`);
    * `%{"words" => path, "most" => 20_000}`: the words of a web page an HTTP step read, as a
      text without its scripts, styles and menus (`MishkaAutomation.Knowledge.Parser.Html`), cut
      after `most` letters (20,000 unless given, at most 100,000); a list or a map is written as
      JSON;
    * `%{"links" => path, "of" => "https://example.com/", "most" => 50}`: the addresses a web page
      an HTTP step read links to, or a sitemap file lists, that are on the same host as `of`, the
      page's own address: each once, whole, without what follows its `#`, in the page's order, the
      page itself among them, at most `most` (50 unless given, at most 500);
    * `%{"cut" => path, "most" => 120}`: a text cut to at most `most` letters (120 unless given),
      after its last whole word that fits, or inside a word that is longer than that. Letters are
      counted as the database counts them (code points), and one is never split from its marks;
    * a list, or a map that is no rule, as it is, with the texts in it filled;
    * a number, a true or false, or nil, as it is.

  A path may stand in braces, `"{{steps.page.output.body}}"`, as a text writes it. A field may be a
  path of its own (`"output.reason"`). A rule that misses what it needs, or whose path is none, is
  refused when the step is set up (`check_settings/1`): nothing would say in a run why it is empty.

  A path the run does not have gives nothing: its name is left out of the output, never a crash.
  It reads only (`effect: :none`, `repeat: :harmless`), so a sandbox run runs it too.
  """

  use MishkaAutomation.StepType,
    key: "data.transform",
    label: "Change the data",
    summary: "Picks, renames, joins, counts, sorts or filters values of the run, with no code.",
    kind: :auto,
    effect: :none,
    repeat: :harmless,
    outcomes: ["ok"],
    settings: MishkaAutomation.StepType.Transform.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Knowledge.Capture
  alias MishkaAutomation.Knowledge.Parser.Html
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.StepType.{Condition, Helpers}
  alias MishkaAutomation.Tools.Handed

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "map, edit fields, set, convert, format, JSON, merge, count, sort, filter"

  @rules ~w(path length join sort filter words links cut)
  @most_words 100_000
  @most_links 500

  defmodule Settings do
    @moduledoc "The values it makes: a name, then a text with `{{path}}` or one rule."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      dynamic_field :set,
        doc:
          ~s(Each name, then its value: a text filled from the run, "{{path}}" alone keeps a list as it is, a list of texts as it is, or one rule: {"path": path}, {"length": path}, {"join": path, "as": "{{field}}: {{field}}", "with": ", "}, {"sort": path, "by": field}, {"filter": path, "where": {field: value}} where a value of "" is a field that is empty or not there, {"op": "not_empty"} one that is filled and {"op": "gt", "value": 10} a comparison: eq, neq, gt, gte, lt, lte, contains or one_of, {"words": path of a page's HTML}, {"links": path of a page's HTML, "of": the page's address} for the pages of that site it links to, {"cut": path, "most": letters}. A field of an item may be a path in it, such as output.status, also in where, by and as: {"filter": "steps.each__join.output", "where": {"output.healthy": false}}, then {"join": that list, "as": "{{output.url}} {{output.reason}}"}.)
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The paths its rules read; those of a text are the text's own."
  def reads(%{"set" => %{} = set}) do
    for {_name, %{} = rule} <- set, key <- ["total" | @rules], path = bare(rule[key]), do: path
  end

  def reads(_settings), do: []

  @impl MishkaAutomation.StepType
  @doc "The lists its `filter` rules keep a part of, by the name they are kept under."
  def filters(%{"set" => %{} = set}) do
    for {name, %{"filter" => path, "where" => %{} = where}} <- set,
        path = bare(path),
        do: {name, path, where}
  end

  def filters(_settings), do: []

  @impl MishkaAutomation.StepType
  @doc "Refuses the first rule that would make nothing, by the name of its value."
  def check_settings(%{set: %{} = set}) do
    Enum.find_value(set, :ok, fn {name, rule} ->
      case broken(rule) do
        nil -> nil
        why -> {:error, gettext("The value {$name}: {$why}", name: to_string(name), why: why)}
      end
    end)
  end

  def check_settings(_settings), do: :ok

  defp broken(%{} = rule) do
    key = Enum.find(@rules, &is_map_key(rule, &1))

    cond do
      key == nil ->
        nil

      bare(rule[key]) == nil ->
        gettext("{$rule} takes the path of a value, such as steps.fetch.output.items.", rule: key)

      key == "filter" ->
        no_filter(rule["where"])

      key == "links" and not is_binary(rule["of"]) ->
        gettext("links needs of, the address of the page.")

      true ->
        nil
    end
  end

  defp broken(_text_or_value), do: nil

  defp no_filter(%{} = where) do
    known = Enum.map(Condition.operators(), &elem(&1, 1))

    case Enum.find_value(where, fn {_field, want} -> op(want) not in [nil | known] && op(want) end) do
      nil ->
        nil

      op ->
        gettext("filter knows no {$op}. It takes one of: {$ops}.",
          op: op,
          ops: Enum.join(known, ", ")
        )
    end
  end

  defp no_filter(_where), do: gettext("filter needs where, the fields an item must hold.")

  defp op(%{"op" => op}), do: op |> List.wrap() |> Enum.join(" ")
  defp op(_value), do: nil

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels, do: %{set: gettext("Values it makes")}

  @impl MishkaAutomation.StepType
  @doc "The values it makes, by name."
  def outputs_of(%{"set" => %{} = set}),
    do: for({name, _rule} <- set, do: %{name: to_string(name), kind: "any", doc: nil})

  def outputs_of(_settings), do: []

  @impl MishkaAutomation.StepType
  @doc "A new step makes one value, a count of the run's items."
  def seed, do: %{"set" => %{"count" => %{"length" => "input.items"}}}

  @impl MishkaAutomation.StepType
  @doc "What it makes is real in the sandbox too: the same values from the same data."
  def sample(settings, context), do: made(settings, context[:data] || %{})

  @impl MishkaAutomation.StepType
  @doc "Every value it sets."
  def card_values(output), do: Handed.ordered(output)

  @impl MishkaAutomation.StepType
  @doc "A length is a number."
  def typed(%{"set" => %{} = set}),
    do: for({name, %{"length" => _path}} <- set, into: %{}, do: {name, %{"number" => true}})

  def typed(_settings), do: %{}

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    most = SiteLimits.page_bytes(context[:site_id])
    {:ok, %{outcome: "ok", output: made(settings, data, most)}}
  end

  @doc """
  The values `settings` make from the run's `data`, by name; a name whose value the run does not
  have is left out. A page of more than `most` bytes has no words and no links.
  """
  @spec made(struct() | map() | nil, map(), pos_integer() | nil) :: map()
  def made(settings, data, most \\ nil)

  def made(%{set: set}, data, most) when is_map(set) do
    Enum.reduce(set, %{}, fn {name, rule}, made ->
      case of_page(rule, data, most) || value(rule, data) do
        nil -> made
        value -> Map.put(made, to_string(name), value)
      end
    end)
  end

  def made(_settings, _data, _most), do: %{}

  defp of_page(%{"words" => path} = rule, data, most),
    do: data |> read(path) |> words(most) |> cut(rule["most"]) |> present()

  defp of_page(%{"links" => path, "of" => of} = rule, data, most) when is_binary(of),
    do: data |> read(path) |> links(of, rule["most"], most)

  defp of_page(_rule, _data, _most), do: nil

  defp value(text, data) when is_binary(text),
    do: %{"v" => text} |> Helpers.filled(data) |> Map.get("v") |> present()

  defp value(%{"path" => path}, data), do: read(data, path)
  defp value(%{"length" => path}, data), do: data |> read(path) |> size()

  defp value(%{"join" => path} = rule, data) do
    list = read(data, path)
    with = Map.get(rule, "with", ", ")

    list
    |> picked(rule["field"])
    |> worded(rule["as"])
    |> first_lines(rule["first_line"])
    |> joined(with)
    |> more(size(list), read(data, rule["total"]), with)
  end

  defp value(%{"list" => path} = rule, data), do: data |> read(path) |> listed(rule["title"])

  defp value(%{"sort" => path} = rule, data), do: data |> read(path) |> sorted(rule["by"])

  defp value(%{"filter" => path, "where" => where}, data) when is_map(where),
    do: data |> read(path) |> kept(where)

  defp value(%{"words" => _path}, _data), do: nil
  defp value(%{"links" => _path, "of" => of}, _data) when is_binary(of), do: nil

  defp value(%{"cut" => path} = rule, data),
    do: data |> read(path) |> shortened(rule["most"]) |> present()

  defp value(value, data) when is_list(value) or is_map(value),
    do: %{"v" => value} |> Helpers.filled(data) |> Map.fetch!("v")

  defp value(value, _data) when is_number(value) or is_boolean(value), do: value
  defp value(_rule, _data), do: nil

  defp read(data, path) do
    case bare(path) do
      nil -> nil
      path -> Condition.read(data, path)
    end
  end

  # A path as it stands or in braces; nil for a text that is none.
  defp bare(text) when is_binary(text) do
    case text |> String.trim() |> Helpers.parts() do
      [{:path, path, _written}] -> path
      [{:text, path}] -> if(String.match?(path, ~r/^[\w-]+(\.[\w-]+)*$/u), do: path)
      _words -> nil
    end
  end

  defp bare(_none), do: nil

  defp present(""), do: nil
  defp present(value), do: value

  defp size(list) when is_list(list), do: length(list)
  defp size(map) when is_map(map), do: map_size(map)
  defp size(text) when is_binary(text), do: String.length(text)
  defp size(_none), do: nil

  defp joined(list, with) when is_list(list) and is_binary(with),
    do: Enum.map_join(list, with, &Helpers.written("{{v}}", %{"v" => &1}))

  defp joined(_none, _with), do: nil

  defp listed([_ | _] = items, title) do
    lines = joined(Enum.map(items, &"- #{&1}"), "\n")
    if title in [nil, ""], do: lines, else: "## " <> title <> "\n\n" <> lines
  end

  defp listed(_none, _title), do: nil

  defp more(text, shown, total, with)
       when is_binary(text) and is_integer(shown) and is_integer(total) and total > shown,
       do:
         text <> with <> plain("default", gettext_noop("and {$count} more"), count: total - shown)

  defp more(text, _shown, _total, _with), do: text

  defp words(page, most) when is_binary(page) do
    case Html.parse(page, %{most_bytes: most}) do
      {:ok, %{blocks: blocks}} -> Capture.markdown(blocks)
      {:error, _not_text} -> nil
    end
  end

  defp words(value, _most) when is_map(value) or is_list(value), do: JSON.encode!(value)
  defp words(_none, _most), do: nil

  defp cut(nil, _most), do: nil

  defp cut(text, most) when is_integer(most) and most > 0,
    do: String.slice(text, 0, min(most, @most_words))

  defp cut(text, _most), do: String.slice(text, 0, 20_000)

  defp shortened(text, most) when is_binary(text) and is_integer(most) and most > 0 do
    case fitting(text, most) do
      ^text -> text
      start -> String.replace(start, ~r/(?<=\S)\s+\S*$/u, "")
    end
  end

  defp shortened(text, _most) when is_binary(text), do: shortened(text, 120)
  defp shortened(_no_text, _most), do: nil

  # The first graphemes of `text` that hold at most `most` code points.
  defp fitting(text, most) do
    text
    |> String.graphemes()
    |> Enum.reduce_while({[], 0}, fn letter, {kept, count} ->
      count = count + length(String.codepoints(letter))
      if count <= most, do: {:cont, {[letter | kept], count}}, else: {:halt, {kept, count}}
    end)
    |> then(fn {kept, _count} -> kept |> Enum.reverse() |> IO.iodata_to_binary() end)
  end

  defp picked(list, field) when is_list(list) and is_binary(field),
    do: Enum.map(list, &Helpers.field(&1, field))

  defp picked(value, _field), do: value

  defp worded(list, as) when is_list(list) and is_binary(as),
    do: Enum.map(list, &Helpers.written(as, if(is_map(&1), do: &1, else: %{})))

  defp worded(value, _as), do: value

  defp first_lines(list, true) when is_list(list) do
    Enum.map(list, fn item ->
      "{{v}}" |> Helpers.written(%{"v" => item}) |> String.split("\n", parts: 2) |> hd()
    end)
  end

  defp first_lines(value, _whole), do: value

  defp links(page, of, count, most) when is_binary(page) do
    case MishkaAutomation.Html.document(page, most_bytes: most) do
      {:ok, page} -> pages(page, of, count)
      {:error, _not_read} -> nil
    end
  end

  defp links(_no_page, _of, _count, _most), do: nil

  defp pages(page, of, most) do
    base = URI.parse(of)
    hrefs = page |> LazyHTML.query("a[href]") |> LazyHTML.attribute("href")
    listed = page |> LazyHTML.query("loc") |> Enum.map(&LazyHTML.text/1)

    [of | listed ++ hrefs]
    |> Stream.flat_map(&on_host(&1, base))
    |> Stream.uniq()
    |> Enum.take(most_links(most))
  end

  defp most_links(most) when is_integer(most) and most > 0, do: min(most, @most_links)
  defp most_links(_none), do: 50

  # The link as a whole address when it is a page of the same host; a mail link, a script or an
  # address nobody can read is none.
  defp on_host(link, %{host: host} = base) do
    with {:ok, uri} <- link |> String.trim() |> URI.new(),
         %{scheme: scheme, host: ^host} = whole when scheme in ["http", "https"] <-
           URI.merge(base, uri) do
      [URI.to_string(%{whole | fragment: nil, path: whole.path || "/"})]
    else
      _elsewhere -> []
    end
  end

  defp sorted(list, nil) when is_list(list), do: Enum.sort(list)
  defp sorted(list, by) when is_list(list), do: Enum.sort_by(list, &Helpers.field(&1, by))
  defp sorted(_none, _by), do: nil

  defp kept(list, where) when is_list(list),
    do: Enum.filter(list, &Helpers.holds?(&1, where))

  defp kept(_none, _where), do: nil
end
