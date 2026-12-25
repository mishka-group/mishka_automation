# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AnswerSize do
  @moduledoc """
  How big one answer of the hub may be, and what it says when it was cut (#225). An agent pays for
  every letter it reads, and a few names in `include` can ask for thousands of records, so:

    * **before a read runs**, `page/3` makes its page small enough that its records and all their
      related ones stay under `limits/0`'s `related`, however full each relationship is: 20
      comments with 20 replies each are 420 a post, so a page is 11 posts, and `more` says there
      are others. No query, no refusal;
    * **after it ran**, `fitted/4` holds the answer under `limits/0`'s `bytes`: first its long texts
      are cut, all at one length, the longest that makes it fit, each saying so at its end
      (`text_from` reads on, `from/2`); a list whose call named no `fields` then leaves out the big
      objects of its records. Still over it, a list keeps the records, from the first, that fit, at
      least one; the page then ends at the last one kept (`more`, `next_offset`, `end_keyset`). One
      record alone over it leaves out its related records, the last path first, and is answered
      whole otherwise: an object cut in half is no object.

  An answer that was cut says so in `note/1`'s sentence, with how to ask for less. An answer that
  was not costs nothing: Ash AI's JSON is measured as it came, and related records once.

  Each cap is a developer option:

      config :mishka_automation, :hub_answer, bytes: 30_000, script: 200_000, related: 5_000

  A site may choose its own `bytes`, in tokens of about three letters, and that a cut text keeps its end
  too ("Long results" on the hub page, `MishkaAutomation.Hub.Settings.answer/1`): `of/1` answers both.

  `bytes` is what an agent reads well: Claude Code warns of an answer over 10,000 tokens, and keeps
  one over 50,000 letters in a file in place of showing it. A script (`MishkaAutomation.Hub.Lua`)
  works on what a call answers and hands on only what it returns, so its calls answer up to `script`.
  A workflow's own tool step (`tool_step`) has no `bytes` cap: its records go to the next step, not
  to a model.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.{Settings, Tool}

  @bytes 30_000
  @script 200_000
  @related 5_000

  # The shortest a long text is cut to, and what it may be longer than that before it is.
  @least_text 500
  @spare 100

  # How many letters a token is in JSON, about.
  @token 3

  @typedoc "What was cut: the records kept of how many, the related paths left out, and those whose list goes on."
  @type cut() :: %{
          optional(:kept) => {pos_integer(), pos_integer()},
          optional(:page) => pos_integer(),
          optional(:left_out) => [String.t()],
          optional(:texts) => {[String.t()], pos_integer(), pos_integer()},
          optional(:objects) => [String.t()],
          optional(:first_only) => [String.t()]
        }

  @doc """
  The caps, see the moduledoc: `bytes` of one answer, those of a `script`'s call, and the `related`
  records one page may load.
  """
  @spec limits() :: [bytes: pos_integer(), script: pos_integer(), related: pos_integer()]
  def limits do
    given = Application.get_env(:mishka_automation, :hub_answer, [])

    for {name, default} <- [bytes: @bytes, script: @script, related: @related],
        do: {name, Keyword.get(given, name, default)}
  end

  @doc """
  How big an answer of `site_id` may be (`bytes`), and whether a long text it cuts keeps its end too
  (`ends`), see the moduledoc: the site's own choice, else the host's. No query.

      AnswerSize.of(site.id)
      #=> [bytes: 30_000, ends: false]
  """
  @spec of(String.t() | nil) :: [bytes: pos_integer(), ends: boolean()]
  def of(site_id) do
    %{tokens: tokens, ends?: ends?} = Settings.answer(site_id)
    [bytes: (tokens && tokens * @token) || limits()[:bytes], ends: ends?]
  end

  @doc "The tokens an answer may hold when no site chose: the host's `bytes`, about three letters each."
  @spec shipped_tokens() :: pos_integer()
  def shipped_tokens do
    least..most//_step = Settings.answer_range()
    limits()[:bytes] |> div(@token) |> max(least) |> min(most)
  end

  @doc """
  The most records a read of `resource` hands on with the relationship `paths` loaded, of the
  `asked` ones: `asked` itself when they and their related records stay under the cap, never less
  than one.
  """
  @spec page(pos_integer(), module(), [[atom()]]) :: pos_integer()
  def page(asked, _resource, []), do: asked

  def page(asked, resource, paths) do
    each = Enum.reduce(paths, 0, &(related(resource, &1) + &2))
    if each == 0, do: asked, else: limits()[:related] |> div(each) |> max(1) |> min(asked)
  end

  # The most records `path` loads for one record: the cap of each relationship to many along it,
  # multiplied.
  defp related(resource, path) do
    {count, _resource} =
      Enum.reduce(path, {1, resource}, fn name, {count, resource} ->
        case Info.relationship(resource, name) do
          %{cardinality: :many, destination: next} ->
            {count * Tool.include_limits()[:related], next}

          %{destination: next} ->
            {count, next}
        end
      end)

    count
  end

  @doc """
  `value` (an answer's JSON data) with each text longer than `at` letters read on from there, at any
  depth: the rest of a text an answer before cut at `at`. The others stay as they are.

      AnswerSize.from(%{"title" => "Home", "template" => "<p>Hello</p>"}, 7)
      #=> %{"title" => "Home", "template" => "lo</p>"}
  """
  @spec from(term(), non_neg_integer() | nil) :: term()
  def from(value, at) when at in [nil, 0], do: value

  def from(value, at) do
    texts(value, fn text ->
      case String.split_at(text, at) do
        {_all, ""} -> text
        {_read, rest} -> rest
      end
    end)
  end

  @doc """
  The records of `records` (their JSON data, `paths` the top relationships a call included) that
  fit in `bytes`, with what was cut: `{records, %{}}` when all do. See the moduledoc. Of `opts`,
  `named: true` says the call named its `fields`, so no object of a list is left out,
  `text_from` where its texts were read on from (`from/2`), and `ends: true` that a cut text keeps
  its last letters too: three quarters of the length from its start, the rest from its end, with
  the cut said between them, so reading on from where the start ended misses nothing.
  """
  @spec fitted([map()], pos_integer() | :infinity, [String.t()], keyword()) :: {[map()], cut()}
  def fitted(records, bytes, paths, opts \\ [])
  def fitted(records, :infinity, _paths, _opts), do: {records, %{}}

  def fitted(records, bytes, paths, opts) do
    case size(records) > bytes do
      true -> shortened(records, bytes, paths, opts)
      false -> {records, %{}}
    end
  end

  defp size(value), do: value |> JSON.encode!() |> byte_size()

  # The longest length for its long texts that makes it fit, else the shortest one, then the
  # objects of a list, then fewer records.
  defp shortened(records, bytes, paths, opts) do
    lengths =
      [div(bytes * 3, 4), div(bytes, 2), div(bytes, 4), 4_000, 2_000, 1_000, @least_text]
      |> Enum.filter(&(&1 >= @least_text and &1 <= bytes))
      |> Enum.sort(:desc)

    tried = Enum.map(lengths, &{&1, cut_texts(records, &1, opts)})

    {length, short} =
      Enum.find(tried, List.last(tried) || {nil, records}, &(size(elem(&1, 1)) <= bytes))

    {short, objects} = without_objects(short, bytes, paths, opts)
    {kept, cut} = counted(short, bytes, paths)

    {kept,
     cut
     |> said(:texts, texts_cut(records, length, opts))
     |> said(:objects, objects)}
  end

  defp said(cut, _what, none) when none in [nil, []], do: cut
  defp said(cut, what, names), do: Map.put(cut, what, names)

  defp cut_texts(records, length, opts),
    do: texts(records, &cut_text(&1, length, opts[:ends] == true))

  # How much of a cut text is its start, and how much its end.
  defp start_and_end(length, false), do: {length, 0}
  defp start_and_end(length, true), do: {length - div(length, 4), div(length, 4)}

  # A text a little over the length stays: the words that say it was cut are as long.
  defp cut_text(text, length, _ends?) when byte_size(text) <= length + @spare, do: text

  defp cut_text(text, length, ends?) do
    case String.length(text) do
      all when all <= length + @spare ->
        text

      all ->
        {first, last} = start_and_end(length, ends?)

        String.slice(text, 0, first) <>
          plain("default", gettext_noop("… [cut: {$shown} of {$all} letters]"),
            shown: Integer.to_string(length),
            all: Integer.to_string(all)
          ) <> String.slice(text, all - last, last)
    end
  end

  defp texts(value, change) when is_binary(value), do: change.(value)
  defp texts(values, change) when is_list(values), do: Enum.map(values, &texts(&1, change))

  defp texts(%{} = value, change),
    do: Map.new(value, fn {key, held} -> {key, texts(held, change)} end)

  defp texts(value, _change), do: value

  # The fields a text of which was cut at `length`, that length, and where to read on.
  defp texts_cut(_records, nil, _opts), do: nil

  defp texts_cut(records, length, opts) do
    {first, _last} = start_and_end(length, opts[:ends] == true)

    case names(records, &(cut_texts(&1, length, opts) != &1)) do
      [] -> nil
      names -> {names, first, first + (opts[:text_from] || 0)}
    end
  end

  defp names(records, was_cut?) do
    for(%{} = record <- records, {name, value} <- record, was_cut?.(value), do: name)
    |> Enum.uniq()
    |> Enum.sort()
  end

  # The big objects of a list's records, when they still make it too big and nobody asked for them.
  defp without_objects([_one, _two | _more] = records, bytes, paths, opts) do
    case opts[:named] == true or size(records) <= bytes do
      true ->
        {records, []}

      false ->
        big = names(records, &big_object?/1) -- paths
        {Enum.map(records, &Map.drop(&1, big)), big}
    end
  end

  defp without_objects(records, _bytes, _paths, _opts), do: {records, []}

  defp big_object?(value) when is_map(value) or is_list(value), do: size(value) > @least_text
  defp big_object?(_value), do: false

  defp counted(records, bytes, paths) do
    {kept, _size} =
      Enum.reduce_while(records, {0, 0}, fn record, {kept, size} ->
        case size + byte_size(JSON.encode!(record)) do
          more when more > bytes -> {:halt, {kept, size}}
          size -> {:cont, {kept + 1, size}}
        end
      end)

    case Enum.split(records, kept) do
      {records, []} -> {records, %{}}
      {[], [first | rest]} -> alone(first, rest, bytes, paths)
      {shown, rest} -> {shown, %{kept: {kept, kept + length(rest)}}}
    end
  end

  defp alone(record, rest, bytes, paths) do
    {record, left_out} =
      paths
      |> Enum.reverse()
      |> Enum.reduce_while({record, []}, fn path, {record, out} ->
        case byte_size(JSON.encode!(record)) > bytes do
          true -> {:cont, {Map.delete(record, path), [path | out]}}
          false -> {:halt, {record, out}}
        end
      end)

    cut = if rest == [], do: %{}, else: %{kept: {1, length(rest) + 1}}
    {[record], if(left_out == [], do: cut, else: Map.put(cut, :left_out, left_out))}
  end

  @doc "What an answer says of its `cut`, with how to ask for less, or nil when nothing was cut."
  @spec note(cut()) :: String.t() | nil
  def note(cut) do
    [
      cut[:kept] && kept(cut[:kept]),
      cut[:page] && page_said(cut[:page]),
      cut[:texts] && texts_said(cut[:texts]),
      cut[:objects] && objects_said(cut[:objects]),
      cut[:left_out] && left_out(cut[:left_out]),
      cut[:first_only] not in [nil, []] && first_only(cut[:first_only])
    ]
    |> Enum.filter(&is_binary/1)
    |> case do
      [] -> nil
      said -> Enum.join(said, " ")
    end
  end

  defp kept({kept, all}),
    do:
      plain(
        "default",
        gettext_noop(
          "The answer was too big, so it holds the first {$kept} of {$all} records. Name the fields you need in fields, include less, or read on with offset or after."
        ),
        kept: Integer.to_string(kept),
        all: Integer.to_string(all)
      )

  defp page_said(page),
    do:
      plain(
        "default",
        gettext_noop(
          "With this include, one call answers at most {$page} records. Include fewer paths for a longer page, or read on with offset or after."
        ),
        page: Integer.to_string(page)
      )

  defp texts_said({names, length, next}),
    do:
      plain(
        "default",
        gettext_noop(
          "Long texts were cut after {$length} letters, in {$names}: never save such a text back. To read one whole, read that one record with fields naming only it, and go on with text_from {$next}."
        ),
        length: Integer.to_string(length),
        names: Enum.join(names, ", "),
        next: Integer.to_string(next)
      )

  defp objects_said(names),
    do:
      plain(
        "default",
        gettext_noop(
          "This list leaves out {$names}, too long for it. Name the fields you need in fields, or read one record."
        ),
        names: Enum.join(names, ", ")
      )

  defp left_out(paths),
    do:
      plain(
        "default",
        gettext_noop(
          "The record with its related ones was too big, so {$paths} was left out. Name the fields you need of it in fields, or read those records with their own tool."
        ),
        paths: Enum.join(paths, ", ")
      )

  defp first_only(paths),
    do:
      plain(
        "default",
        gettext_noop(
          "A record has more {$paths} than include answers: these are the first {$most} of each. Read the rest with their own tool and a filter."
        ),
        paths: Enum.join(paths, ", "),
        most: Integer.to_string(Tool.include_limits()[:related])
      )
end
