# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Capture do
  @moduledoc """
  Capture (#237, `docs/knowledge.md` "Capture"): a link, a pasted text, a file of the media
  library or a chat message becomes a note in six steps a page can follow, each saying what it
  did: **Fetch** (or **Read**), **Clean**, **Summarize**, **Tag**, **Embed** and **Ask where it belongs**.

  `start/4` is the one door: the Knowledge page's Capture, a bot of the team, a channel plugin and
  later the AI step all call it, with a capturing source's key (`MishkaAutomation.Knowledge.Source`,
  `mode: :capture`: the core `text`, `link`, `file`, `chat_message`, or a plugin's own) and its
  input:

      MishkaAutomation.Knowledge.Capture.start("link", %{url: "https://ash-hq.org/blog/..."}, actor)
      MishkaAutomation.Knowledge.Capture.start("chat_message", %{text: text, from: "Telegram · Newsroom"},
        actor, place: :project, memory_id: memory_id)

  It keeps a `MishkaAutomation.KnowledgeCapture` row and queues its job, which runs as the person
  who captured (`MishkaAutomation.Engine.Actor`; a master as the admin of the capture's site):

    1. **Fetch** or **Read**: the source fetches once (`fetch/2`, a link through the CMS's guarded
       way out, a file through core's media storage) and its bytes are parsed
       (`MishkaAutomation.Knowledge.Parser`, a PDF too) and written as Markdown; a recording is
       written out by the site's model for voice notes (`MishkaAutomation.Knowledge.VoiceModel`),
       and the step says its minutes;
    2. **Clean**: what says nothing is left out of it (`MishkaAutomation.Knowledge.Cleaner`), and the
       step says how much and why. What was left out is kept with the note's version, so a person
       can bring it back. Words a person wrote or picked themselves (`text`, `chat_message`) stay as they are;
    3. **Summarize**: the enrichers run on its pieces (`MishkaAutomation.Knowledge.Enricher`, their
       context `via: :capture`): a model of the site writes the summary when the AI part asks one,
       else the first lines are kept, and the step says which of the two and why;
    4. **Tag**: the source's own tags (a link's site, a file's format) and the enrichers';
    5. **Embed**: the note is kept in the person's notebook, the narrowest place, and indexed and
       embedded as every note is; the step counts its pieces up as they are embedded
       (`progress/1`). A note that looks private (a key, a phone number, an email address) is
       held instead (`hold_private`, on unless the caller turns it off): no search finds it until
       a person decides;
    6. **Ask where it belongs**: "This workflow", "The project", "Only me" or "The whole site".
       Wider than the project asks a person: "The whole site" keeps the note for its capturer
       alone and opens a share request (#235). A caller that knows where it goes says so in `place:`.
       For a held note "Only me" is enough, since nobody else finds it; a wider place asks a person
       who may share notes, in the same transaction (`place/4`).

  Nothing is shared wider until a person says so. A person has one capture running at a time:
  a second is told "It is being captured. One moment."

  ## Telemetry

  The span `[:mishka_cms, :automation_knowledge, :capture]` around a capture's job: `:start`
  with `site_id` and `source`; `:stop` adds `kept` (a note was kept), `held` (it waits for a
  person) and `outcome` (`:asking`, `:saved` or `:failed`). No event carries the text, the link
  or the person's name.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Error.Changes.StaleRecord

  alias MishkaAutomation.Knowledge.{
    Alike,
    Chunker,
    Cleaner,
    Enricher,
    Index,
    LeftOut,
    Parser,
    Source,
    Worth
  }

  alias MishkaAutomation.{KnowledgeCapture, KnowledgeItem, KnowledgeNote, KnowledgePiece}
  alias MishkaAutomation.Resources.Changes.KnowledgeNoteHeld
  alias MishkaAutomation.Scope
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaCmsCore.Accounts.AdminSite

  @span [:mishka_cms, :automation_knowledge, :capture]
  @steps ~w(fetch clean summarize tag embed place)
  @inputs %{
    "url" => :url,
    "text" => :text,
    "media_id" => :media_id,
    "from" => :from,
    "title" => :title,
    "number" => :number
  }
  @max_text 200_000
  @max_tags 8
  @types %{markdown: "text/markdown", html: "text/html", text: "text/plain"}

  @doc "The telemetry span of a capture's job (see the moduledoc)."
  @spec span_event() :: [atom()]
  def span_event, do: @span

  @doc "The six steps' keys, in order: `fetch`, `clean`, `summarize`, `tag`, `embed`, `place`."
  @spec step_keys() :: [String.t()]
  def step_keys, do: @steps

  @doc """
  Starts a capture of `input` through the capturing source `source_key`, as `actor`, and queues its
  job. `opts`:

    * `site_id`: the site, for a master on All sites (a site's admin captures on their own);
    * `title`: the note's title instead of the one the source finds;
    * `hold_private`: a note that looks private waits for a person (default `true`);
    * `place`: `:personal`, `:project`, `:workflow` or `:site`, when the caller knows where the
      note belongs, with `memory_id` (a project's memory, or for `:site` a shared memory to ask
      for instead of the site's own) and `workflow_id`; with no place the
      capture asks, and `memory_id` and `workflow_id` are only what it offers first.

  Answers the capture, or `{:error, sentence}`: a source no plugin answers, an input its source
  refuses, or a capture of the person still running.
  """
  @spec start(String.t(), map(), map(), keyword()) ::
          {:ok, KnowledgeCapture.t()} | {:error, String.t()}
  def start(source_key, input, actor, opts \\ []) do
    {action, tenant} =
      case actor do
        %{site_id: nil} -> {:master_start, nil}
        %{site_id: site_id} -> {:start, site_id}
      end

    attrs =
      %{
        source: source_key,
        input: input,
        title: opts[:title],
        hold_private: Keyword.get(opts, :hold_private, true),
        asked_place: opts[:place],
        memory_id: opts[:memory_id],
        workflow_id: opts[:workflow_id]
      }
      |> then(&if(action == :master_start, do: Map.put(&1, :site_id, opts[:site_id]), else: &1))

    KnowledgeCapture
    |> Ash.Changeset.for_create(action, attrs, actor: actor, tenant: tenant)
    |> Ash.create()
    |> case do
      {:ok, capture} -> {:ok, capture}
      {:error, error} -> {:error, sentence(error)}
    end
  end

  @doc "The first sentence an Ash error carries, as a person reads it."
  @spec sentence(term()) :: String.t()
  def sentence(%{errors: [error | _rest]}), do: sentence(error)

  def sentence(%{message: message} = error) when is_binary(message),
    do: MishkaGervaz.Errors.translate_error(message, Map.get(error, :vars))

  def sentence(_error), do: gettext("It could not be captured.")

  @doc """
  The input a caller hands `start/4`, with only the keys a source reads (`url`, `text`,
  `media_id`, `from`, `title`, `number`, and the ones a plugin's source names in its `inputs`),
  as atoms, whether it came with text or atom keys.
  """
  @spec input(map(), [atom()]) :: map()
  def input(input, inputs \\ [])

  def input(input, inputs) when is_map(input) do
    names = Map.merge(@inputs, Map.new(inputs, &{Atom.to_string(&1), &1}))

    Enum.reduce(input, %{}, fn {key, value}, kept ->
      case Map.fetch(names, to_string(key)) do
        {:ok, name} -> Map.put(kept, name, value)
        :error -> kept
      end
    end)
  end

  def input(_input, _inputs), do: %{}

  @doc """
  The capturing source of `key` and its check of `input`: `{:ok, source}`, or the sentence a
  person reads. No fetch is made.
  """
  @spec checked(String.t(), map()) :: {:ok, Source.source()} | {:error, String.t()}
  def checked(key, input) do
    with {:ok, %{source: %{mode: :capture} = facts, module: module} = source} <- capturing(key),
         :ok <- check(module, input(input, facts.inputs)) do
      {:ok, source}
    end
  end

  defp capturing(key) do
    case Source.fetch(key) do
      {:ok, %{source: %{mode: :capture}} = source} -> {:ok, source}
      _none -> {:error, gettext("No installed source captures this.")}
    end
  end

  defp check(module, input) do
    case function_exported?(module, :check, 1) do
      true -> module.check(input)
      false -> :ok
    end
  end

  @doc """
  The note that keeps the link `url` already, as `actor` may read it on `site_id`, or `nil`:
  `%{id:, title:, memory:}`, the memory by its name. `where` narrows it to one memory
  (`{:memory, id}`), to the person's own notebook (`:notebook`), or to any memory the person
  reads (`:any`). The link matches a note's source as a link's capture writes it (no
  `https://`, a trailing `/` aside). One read, the person's own read rules applied, so a note
  they may not read is never named.
  """
  @spec kept_link(String.t(), map(), String.t(), {:memory, String.t()} | :notebook | :any) ::
          %{id: String.t(), title: String.t(), memory: String.t()} | nil
  def kept_link(url, actor, site_id, where) when is_binary(url) do
    source = url |> String.trim() |> address(300)

    KnowledgeNote
    |> Ash.Query.filter(kind == :web_page and source in ^[source, source <> "/"])
    |> kept_in(where, actor)
    |> Ash.Query.select([:id, :title, :memory_id])
    |> Ash.Query.load(memory: [:name])
    |> Ash.Query.sort(updated_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one(actor: actor, tenant: site_id)
    |> case do
      {:ok, %KnowledgeNote{} = note} ->
        %{id: note.id, title: note.title, memory: note.memory.name}

      _none ->
        nil
    end
  end

  @doc """
  The address `url` as a note's source and the sources list write it: without `https://` or a
  trailing `/`, cut to `most` characters.

      iex> MishkaAutomation.Knowledge.Capture.address("https://mishka.tools/feed/")
      "mishka.tools/feed"
  """
  @spec address(String.t(), pos_integer()) :: String.t()
  def address(url, most \\ 200) do
    url
    |> String.replace_prefix("https://", "")
    |> String.slice(0, most)
    |> String.trim_trailing("/")
  end

  defp kept_in(query, {:memory, id}, _actor), do: Ash.Query.filter(query, memory_id == ^id)

  defp kept_in(query, :notebook, %{id: id}),
    do: Ash.Query.filter(query, memory.kind == :personal and memory.owner_id == ^id)

  defp kept_in(query, :any, _actor), do: query

  @doc """
  Reads `input` once through the capturing source `key`, as `context.actor` on
  `context.site_id`: `{:ok, %{title, text, source, tags, kind, words, language, size, seconds, dated_on, left_out, failed}}`, the text
  in Markdown, or the sentence that says why not. `left_out` is what the cleaners took out of it (`MishkaAutomation.Knowledge.LeftOut`), nil for
  words that are kept as a person wrote them, `failed` the cleaners that stopped, and `doubt` why it may not be worth keeping
  (`MishkaAutomation.Knowledge.Worth`). What "Add a note" does for a link and a file, and
  a capture's first step.

  A recording is written out only for a caller that says so with `context.write_out`, who it is
  for (`t:MishkaAutomation.AI.OnProvider.who/0`), since it is a paid call that takes a while: a
  capture a person starts does, "Add a note" and a source's own round do not. `:sample`, for a run
  in the sandbox, asks no model: a sentence stands in for its words. `seconds` is its length, nil for
  anything else.

      Capture.read("file", %{media_id: id}, %{actor: actor, site_id: site_id, write_out: %{actor_id: actor.id}})
  """
  @spec read(String.t(), map(), map()) :: {:ok, map()} | {:error, String.t()}
  def read(key, input, context) do
    with {:ok, %{source: source, module: module}} <- capturing(key),
         input = input(input, source.inputs),
         :ok <- check(module, input),
         {:ok, fetched} <- module.fetch(input, context),
         {:ok, parsed} <- parsed(fetched, context),
         {:ok, text, cleaned} <- cleaned(parsed, source, fetched, input) do
      {:ok,
       %{
         title: title(input[:title] || parsed.title || fetched[:title]),
         text: text,
         source: fetched[:source],
         tags: Enum.filter(List.wrap(fetched[:tags]), &is_binary/1),
         kind: source.kind,
         words: source.words,
         language: parsed.language,
         dated_on: parsed[:date] || fetched[:date],
         size: byte_size(fetched.text),
         seconds: parsed[:seconds],
         left_out: cleaned[:left_out],
         failed: cleaned[:failed] || [],
         doubt: cleaned[:doubt]
       }}
    end
  end

  @doc """
  Whether `bytes` of `media_type` read to a text that can be kept, or the sentence its capture would
  end with on `site_id`. Asked of a new file before it is stored. A recording is not tried: that is a paid call.
  """
  @spec readable(String.t(), binary(), String.t() | nil) :: :ok | {:error, String.t()}
  def readable("audio/" <> _format, _bytes, _site_id), do: :ok

  def readable(media_type, bytes, site_id) do
    with {:ok, parsed} <- parsed(%{text: bytes, media_type: media_type}, %{site_id: site_id}),
         {:ok, _text} <- kept_text(parsed),
         do: :ok
  end

  defp parsed(%{text: bytes} = fetched, context) when is_binary(bytes) do
    type = fetched[:media_type] || Map.get(@types, fetched[:format] || :markdown, "text/markdown")

    case type do
      plain when plain in ["text/markdown", "text/plain"] ->
        case String.valid?(bytes) do
          true -> {:ok, %{title: nil, language: nil, blocks: nil, text: bytes}}
          false -> {:error, gettext("The text is not UTF-8, so it cannot be read.")}
        end

      "audio/" <> _format ->
        written_out(type, fetched, context)

      type ->
        type
        |> Parser.for_media_type()
        |> Parser.parse(bytes, %{most_bytes: SiteLimits.page_bytes(context[:site_id])})
    end
  end

  defp parsed(_fetched, _context), do: {:error, gettext("The source found no text to keep.")}

  defp written_out(type, %{text: bytes} = fetched, context) do
    case {Parser.naming(type), context[:write_out]} do
      {nil, _who} ->
        Parser.no_recordings()

      {_parser, nil} ->
        {:error, gettext("Keep a recording with Capture, where it is written out.")}

      {_parser, :sample} ->
        said = gettext("The words said in the recording stand here in a real run.")
        {:ok, %{title: nil, language: nil, blocks: nil, text: said}}

      {parser, who} ->
        Parser.parse(parser, bytes, %{
          media_type: type,
          name: fetched[:source],
          site_id: context.site_id,
          who: who
        })
    end
  end

  # A text with nothing to leave out stays as it is written, its marks too. One with nothing else in it stays
  # whole: what a person asked for is never an empty note.
  defp cleaned(parsed, source, fetched, input) do
    with {:ok, text} <- kept_text(parsed) do
      blocks =
        parsed.blocks ||
          text |> then(&Parser.parse(Parser.Markdown, &1)) |> elem(1) |> Map.get(:blocks)

      context = %{
        source: source.key,
        media_type: fetched[:media_type],
        title: parsed.title || fetched[:title],
        language: parsed.language,
        address: fetched[:source],
        frame: MapSet.new(List.wrap(input[:frame]))
      }

      case source.clean && is_nil(parsed[:seconds]) && Cleaner.run(blocks, context) do
        false ->
          {:ok, text, %{}}

        %{blocks: []} = cleaned ->
          {:ok, text, %{cleaned | left_out: []} |> Map.put(:doubt, :short)}

        cleaned ->
          {:ok, cleaned_text(cleaned.blocks, blocks, text),
           judged(cleaned, context.title, parsed)}
      end
    end
  end

  defp cleaned_text(blocks, blocks, text), do: text
  defp cleaned_text(blocks, _all, _text), do: blocks |> markdown() |> cut()

  defp judged(%{blocks: blocks} = cleaned, title, parsed),
    do:
      Map.merge(cleaned, %{
        left_out: LeftOut.of(cleaned),
        doubt: Worth.doubt(title, blocks, parsed[:linked] || 0.0)
      })

  defp kept_text(%{text: text}) when is_binary(text), do: trimmed(text)
  defp kept_text(%{blocks: blocks}), do: blocks |> markdown() |> trimmed()

  defp trimmed(text) do
    case String.trim(text) do
      "" -> {:error, gettext("There is no text to keep in it.")}
      text -> {:ok, cut(text)}
    end
  end

  defp cut(text), do: String.slice(text, 0, @max_text)

  defp title(title) when is_binary(title) do
    case String.trim(title) do
      "" -> gettext("A captured note")
      title -> String.slice(title, 0, 200)
    end
  end

  defp title(_none), do: gettext("A captured note")

  @doc """
  Parsed blocks (`MishkaAutomation.Knowledge.Parser`) written as Markdown, a blank line between
  two, so a captured page reads as a note does, and `Parser.Markdown` reads the same blocks back. A
  text that would be read as another block ("- 5 degrees", "1986. A good year") has a backslash at
  its first mark.

      iex> MishkaAutomation.Knowledge.Capture.markdown([
      ...>   %{type: :heading, level: 2, text: "Refunds"},
      ...>   %{type: :list, items: ["14 days", "in full"]},
      ...>   %{type: :table, header: ["Plan", "Days"], rows: [["Pro", "30"]]},
      ...>   %{type: :paragraph, text: "1986. A good year"}
      ...> ])
      "## Refunds\\n\\n- 14 days\\n- in full\\n\\n| Plan | Days |\\n| --- | --- |\\n| Pro | 30 |\\n\\n1986\\\\. A good year"
  """
  @spec markdown([Parser.block()]) :: String.t()
  def markdown(blocks), do: Enum.map_join(blocks, "\n\n", &block/1)

  # A `#` after the last space would end the heading, so a closing one is written behind it.
  defp block(%{type: :heading, level: level, text: text}) do
    closing = if Regex.match?(~r/(\A|\s)#+\z/, text), do: " #", else: ""
    marked(String.duplicate("#", level) <> " ", text, closing)
  end

  defp block(%{type: :list, items: items}), do: Enum.map_join(items, "\n", &marked("- ", &1))

  defp block(%{type: :table, header: header, rows: rows}) do
    width = [header || [] | rows] |> Enum.map(&length/1) |> Enum.max()

    Enum.map_join([header || [], List.duplicate("---", width) | rows], "\n", fn cells ->
      cells = cells ++ List.duplicate("", width - length(cells))
      "| " <> Enum.map_join(cells, " | ", &cell/1) <> " |"
    end)
  end

  # The fence is longer than any in the code.
  defp block(%{type: :code, text: text} = code) do
    longest =
      ~r/`{3,}/ |> Regex.scan(text) |> Enum.map(&byte_size(hd(&1))) |> Enum.max(fn -> 2 end)

    fence = String.duplicate("`", longest + 1)
    fence <> (code[:language] || "") <> "\n" <> text <> "\n" <> fence
  end

  defp block(%{text: text}), do: marked("", text)

  # `text` between its marks, with a backslash at its first mark when the parser would not read it
  # back as it is. A text that begins with a letter always is, so the parser is not asked.
  defp marked(before, text, behind \\ "")

  defp marked(before, <<letter, _rest::binary>> = text, behind)
       when letter in ?a..?z or letter in ?A..?Z or letter > 127,
       do: before <> text <> behind

  defp marked(before, text, behind) do
    written = before <> text <> behind

    case Parser.parse(Parser.Markdown, written) do
      {:ok, %{blocks: [%{text: ^text}]}} -> written
      {:ok, %{blocks: [%{items: [^text]}]}} -> written
      _another -> before <> Regex.replace(~r/\A\d*\K(?=[[:punct:]])/, text, "\\\\") <> behind
    end
  end

  # A pipe is escaped, and each backslash right before it, so `Parser.Markdown` reads the cell as it was.
  # A row is one line, so the lines of a cell become one.
  defp cell(text) do
    line = text |> String.split(~r/\R+/u) |> Enum.map_join(" ", &String.trim/1)
    Regex.replace(~r/(?<!\\)(\\*)\|/, line, "\\1\\1\\|")
  end

  ## The job

  @doc """
  Runs the job of `capture` as `actor`: the first four steps, each written and told as it is
  reached, then the fifth asks, or places the note when the capture was given a place.
  Answers the capture as it ends.
  """
  @spec run(KnowledgeCapture.t(), map() | nil) :: {:ok, KnowledgeCapture.t()}
  def run(%KnowledgeCapture{} = capture, actor) do
    meta = %{site_id: capture.site_id, source: capture.source}

    :telemetry.span(@span, meta, fn ->
      ended = steps(capture, acting(actor, capture.site_id))

      {{:ok, ended},
       Map.merge(meta, %{
         kept: not is_nil(ended.note_id),
         held: held?(ended),
         outcome: ended.state
       })}
    end)
  end

  defp acting(nil, _site_id), do: nil

  defp acting(actor, site_id) do
    case AdminSite.master?(actor) do
      true -> AdminSite.acting(actor, site_id)
      false -> actor
    end
  end

  defp steps(capture, nil),
    do: failed(capture, "fetch", gettext("Whoever captured it is gone."), [], given(capture, nil))

  defp steps(capture, actor) do
    again? = Enum.any?(capture.steps, &(&1["key"] == "summarize"))

    enriching = %{
      site_id: capture.site_id,
      actor: actor,
      via: :capture,
      by_itself: is_binary(capture.knowledge_source_id),
      again: again?
    }

    capture = advance(capture, %{steps: [step("fetch", "running", running_said(capture))]})

    context = %{
      actor: actor,
      site_id: capture.site_id,
      write_out: if(not enriching.by_itself, do: %{actor_id: actor.id, started_by_kind: :person})
    }

    case read(capture.source, Map.put(capture.input || %{}, "title", capture.title), context) do
      {:ok, %{doubt: doubt} = read} when not is_nil(doubt) and enriching.by_itself ->
        fetched = fetched_step(capture, read, words(read.text))
        why = gettext("Left out: {$reason}.", reason: Worth.text(doubt))
        failed(capture, "clean", why, [fetched], read.title)

      {:ok, read} ->
        enriched(capture, read, enriching)

      {:error, sentence} ->
        failed(capture, "fetch", sentence, [], given(capture, actor))
    end
  end

  defp running_said(%{source: "link"}), do: "fetching"
  defp running_said(_capture), do: "reading"

  defp enriched(capture, read, %{actor: actor} = context) do
    fetched = fetched_step(capture, read, words(read.text))
    cleaned = cleaned_step(read)

    capture =
      advance(capture, %{
        title: read.title,
        kind: read.kind,
        steps: [fetched, cleaned, step("summarize", "running", "summarizing")]
      })

    facts = facts(read, context)
    summarized = summarized(facts)

    capture =
      advance(capture, %{
        steps: [
          fetched,
          cleaned,
          summarized,
          step("tag", "running", "tagging")
        ]
      })

    tags = Enum.take(Enum.uniq(read.tags ++ facts.tags), @max_tags)
    done = [fetched, cleaned, summarized, tagged(facts, tags)]
    capture = advance(capture, %{steps: done ++ [step("embed", "running", "keeping")]})

    keep = fn context ->
      with {:ok, note} <- kept(capture, read, facts, tags, actor, context),
           do: {:ok, Ash.Resource.put_metadata(note, :text, read.text)}
    end

    case asked(capture, keep, done, actor) do
      {:ok, ended} -> ended
      {:error, sentence} -> failed(capture, "embed", sentence, done, capture.title)
    end
  end

  defp words(text), do: text |> String.split() |> length()

  defp fetched_step(%{source: "link"}, read, words),
    do:
      step("fetch", "done", "fetched", %{"kb" => max(div(read.size, 1024), 1), "words" => words})

  defp fetched_step(_capture, %{seconds: seconds}, words) when is_integer(seconds),
    do:
      step("fetch", "done", "written_out", %{
        "minutes" => max(round(seconds / 60), 1),
        "words" => words
      })

  defp fetched_step(capture, _read, words) do
    from = (capture.input || %{})["from"]
    values = %{"words" => words}

    step(
      "fetch",
      "done",
      "read",
      if(is_binary(from), do: Map.put(values, "from", String.slice(from, 0, 120)), else: values)
    )
  end

  defp cleaned_step(%{doubt: doubt} = read) when not is_nil(doubt) do
    %{read | doubt: nil} |> cleaned_step() |> put_in(["values", "doubt"], to_string(doubt))
  end

  defp cleaned_step(%{left_out: nil}), do: step("clean", "done", "as_written")

  defp cleaned_step(%{left_out: left_out, failed: failed}) do
    whys = left_out |> Enum.frequencies_by(& &1["why"]) |> Enum.sort_by(&elem(&1, 1), :desc)

    step("clean", "done", if(left_out == [], do: "clean", else: "left_out"), %{
      "left_out" => length(left_out),
      "whys" => Map.new(whys),
      "failed" => Enum.join(failed, ", ")
    })
  end

  defp facts(read, context) do
    {:ok, parsed} = Parser.parse(Parser.Markdown, read.text)
    settings = Index.settings()
    pieces = Chunker.pieces(Chunker.for_key(settings.chunker), parsed.blocks, settings.sizes)

    Enricher.run(
      %{title: read.title, summary: nil, language: read.language, tags: [], private: []},
      pieces,
      context
    )
  end

  defp summarized(%{summary: summary} = facts) when is_binary(summary) and summary != "" do
    case facts[:summary_by] do
      :model -> step("summarize", "done", "model_summary", facts[:asked] || %{})
      :first_lines -> step("summarize", "done", "first_lines", why(facts))
      nil -> step("summarize", "done", "summary")
    end
  end

  defp summarized(facts), do: step("summarize", "done", "no_summary", why(facts))

  defp tagged(facts, []), do: step("tag", "done", no_tags(facts), why(facts))

  defp tagged(%{tags_by: :model, tags: [_tag | _more] = own} = facts, tags) do
    step(
      "tag",
      "done",
      "model_tags",
      Map.merge(facts[:asked] || %{}, %{
        "tags" => Enum.join(tags, ", "),
        "model_tags" => Enum.join(own, ", ")
      })
    )
  end

  defp tagged(_facts, tags), do: step("tag", "done", "tagged", %{"tags" => Enum.join(tags, ", ")})

  defp no_tags(%{tags_by: :model}), do: "model_no_tags"
  defp no_tags(_facts), do: "no_tags"

  # Why the model's words were not used, as a step keeps it: a reason's name or a sentence.
  defp why(%{why: why}), do: %{"why" => to_string(why)}
  defp why(_facts), do: %{}

  defp kept(capture, read, facts, tags, actor, context) do
    private = Enum.filter(facts.private, &(&1 in Index.settings().hold))

    args =
      %{
        memory_id: nil,
        scope: :personal,
        kind: read.kind,
        title: read.title,
        text: read.text,
        source: read.source && String.slice(read.source, 0, 300),
        summary: facts.summary && String.slice(facts.summary, 0, 1000),
        tags: tags,
        language: facts.language
      }
      |> then(fn args ->
        case capture.hold_private and private != [] do
          true -> Map.put(args, :hold, held_sentence(private))
          false -> args
        end
      end)

    KnowledgeNote
    |> Ash.Changeset.for_create(:add, args,
      actor: actor,
      tenant: capture.site_id,
      context:
        Map.merge(context, %{
          captured: true,
          from_outside: read.words == :outside,
          left_out: read.left_out,
          dated_on: read.dated_on
        })
    )
    |> Ash.create()
    |> case do
      {:ok, note} -> {:ok, note}
      {:error, error} -> {:error, sentence(error)}
    end
  end

  defp held_sentence(private),
    do:
      gettext("It looks private ({$names}), so it waits for a person.",
        names: Index.private_names(private)
      )

  # The capture asks its person where the note belongs, a held one too (`capture_asks`): nobody
  # else is told of it before that answer (`KnowledgeNoteHeld`).
  defp asked(%{asked_place: nil} = capture, keep, done, actor) do
    with {:ok, note} <- keep.(%{capture_asks: true}),
         do: {:ok, asking(capture, note, done, alike(note, actor))}
  end

  # Whoever started it said where it belongs, before anyone knew what it holds: the note is kept
  # and placed in one transaction, so one that waits is never without its request. A place that
  # cannot be had keeps the note in the notebook, a held one asking there, and the capture asks.
  defp asked(%{asked_place: place} = capture, keep, done, actor) do
    picked = %{memory_id: capture.memory_id, workflow_id: capture.workflow_id, known: true}

    [KnowledgeNote, KnowledgeCapture]
    |> Ash.transact(fn ->
      with {:ok, note} <- keep.(%{capture_asks: true}),
           do: capture |> asking(note, done) |> place(place, actor, picked)
    end)
    |> case do
      {:ok, {:ok, placed}} ->
        {:ok, placed}

      {:error, _sentence} ->
        with {:ok, note} <- keep.(%{}), do: {:ok, asking(capture, note, done)}
    end
  end

  # One that waits for a person is not put beside another note: its text is for nobody yet.
  defp alike(%{state: :fresh} = note, actor),
    do: Alike.of(note, Ash.Resource.get_metadata(note, :text), actor) || %{}

  defp alike(_held, _actor), do: %{}

  defp asking(capture, note, done, alike \\ %{}) do
    embed =
      case note.state do
        :needs_approval -> step("embed", "waiting", "held", %{"why" => note.held_reason})
        _fresh -> step("embed", "running", "embedding")
      end

    advance(capture, %{
      note_id: note.id,
      state: :asking,
      steps: done ++ [embed, step("place", "running", "asking", alike)]
    })
  end

  # A capture that fails before its source found a title is named by what the person gave: a
  # link's address (`address/1`), a file's name, the first line of a text. Its input is cleared.
  defp given(%{title: title}, _actor) when is_binary(title), do: title
  defp given(capture, actor), do: capture.input |> input() |> given_title(capture.site_id, actor)

  defp given_title(%{url: url}, _site_id, _actor) when is_binary(url),
    do: url |> String.trim() |> address()

  defp given_title(%{media_id: id}, site_id, actor) when is_binary(id) and is_map(actor) do
    case Ash.get(MishkaCmsCore.Runtime.Media, id, actor: actor, tenant: site_id) do
      {:ok, media} -> String.slice(media.name, 0, 200)
      {:error, _gone_or_refused} -> nil
    end
  end

  defp given_title(%{text: text}, _site_id, _actor) when is_binary(text) do
    case Source.Text.first_line(text) do
      "" -> nil
      line -> line
    end
  end

  defp given_title(_input, _site_id, _actor), do: nil

  defp failed(capture, key, sentence, done, title) do
    advance(capture, %{
      state: :failed,
      title: title,
      failure: String.slice(sentence, 0, 500),
      input: nil,
      steps: done ++ [step(key, "failed", "failed", %{"sentence" => sentence})]
    })
  end

  defp step(key, state, said, values \\ %{}),
    do: %{"key" => key, "state" => state, "said" => said, "values" => values}

  defp advance(capture, changes) do
    capture
    |> Ash.Changeset.for_update(:advance, changes, tenant: capture.site_id, authorize?: false)
    |> Ash.update!()
  end

  ## Where it belongs

  @doc """
  Places the note of `capture` (the fifth step) as `actor`, who captured it:

    * `:personal`, "Only me": it stays in their notebook. One held because it looks private waits
      no longer: nobody else finds it, so their own choice is enough (`KnowledgeNote :keep_mine`),
      unless a source captured it by itself, which no person has looked at yet;
    * `:site`, "The whole site": it stays in their notebook, for them alone, and asks to be
      shared with the site's own memory, or with the shared memory the capture's `memory_id`
      names (a source's, #238) (`MishkaAutomation.KnowledgeShareRequest`, #235);
    * `:project`, "The project", and `:workflow`, "This workflow": it goes to the project memory
      `memory_id` names (the one the capture offered when none is given, or the only one they
      may add to), as the project's note or as `workflow_id`'s
      (`MishkaAutomation.KnowledgeNote :place`). A held one goes there held and asks for that place
      in the same transaction, unless they may share notes themselves
      (`MishkaAutomation.Knowledge.Share.may_share?/1`).

  The note and the capture change together or not at all; the capture's metadata `waits` says
  whether its note still waits for a person. `known: true` in `picked` says the place
  was given before the text was read, so it answers nothing about what was found in it.

  The capture is then saved and its input forgotten. Answers the capture, or the sentence that
  says why not (a choice the person must still make answers `{:error, :choose}`, one placed or
  cancelled meanwhile `{:error, :answered}`).
  """
  @spec place(KnowledgeCapture.t(), atom(), map(), map()) ::
          {:ok, KnowledgeCapture.t()} | {:error, String.t() | :choose | :answered}
  def place(capture, place, actor, picked \\ %{})

  def place(%{state: state}, _place, _actor, _picked) when state != :asking,
    do: {:error, gettext("It is not waiting for where it belongs.")}

  def place(%{by_id: by_id}, _place, %{id: id}, _picked) when by_id != id,
    do: {:error, gettext("Only who captured it says where it belongs.")}

  def place(capture, :personal, actor, picked),
    do: together(capture, :personal, actor, %{}, fn -> only_me(capture, actor, picked) end)

  def place(capture, :site, actor, _picked),
    do: together(capture, :site, actor, %{}, fn -> ask_site(capture, actor) end)

  def place(capture, place, actor, picked) when place in [:project, :workflow] do
    workflow_id = if place == :workflow, do: picked[:workflow_id] || capture.workflow_id

    with {:ok, memory_id} <- project_memory(capture, actor, picked[:memory_id]),
         :ok <- if(place == :workflow and is_nil(workflow_id), do: {:error, :choose}, else: :ok) do
      together(
        capture,
        place,
        actor,
        %{memory_id: memory_id, workflow_id: workflow_id},
        fn -> placed_note(capture, actor, memory_id, workflow_id, picked) end
      )
    end
  end

  def place(_capture, _place, _actor, _picked),
    do: {:error, gettext("Pick where it belongs.")}

  # The note's own step (`move`, which answers the note, or nil when it is left as it is) and the
  # end of the capture, in one transaction.
  defp together(capture, place, actor, picked, move) do
    [KnowledgeNote, KnowledgeCapture]
    |> Ash.transact(fn ->
      with {:ok, note} <- move.(), do: finished(capture, place, actor, note, picked)
    end)
    |> ended()
  end

  # A note that waits for nobody is left as it is; one of a capture told not to hold what looks
  # private is let be found too, since its index would hold it back.
  defp only_me(capture, actor, picked) do
    case held?(capture) or not capture.hold_private do
      true ->
        with {:ok, note} <- captured(capture, actor), do: mine(capture, note, actor, picked)

      false ->
        {:ok, nil}
    end
  end

  defp mine(%{knowledge_source_id: id}, %{state: :needs_approval} = note, actor, %{known: true})
       when is_binary(id),
       do: KnowledgeNoteHeld.opened(note, actor)

  defp mine(%{knowledge_source_id: id}, note, _actor, %{known: true}) when is_binary(id),
    do: {:ok, note}

  defp mine(_capture, %{state: state} = note, actor, _picked)
       when state in [:needs_approval, :fresh],
       do: MishkaAutomation.Scope.update(note, :keep_mine, %{}, actor)

  # Marked old on its page while its capture asked.
  defp mine(_capture, note, _actor, _picked), do: {:ok, note}

  defp captured(capture, actor),
    do: Ash.get(KnowledgeNote, capture.note_id, actor: actor, tenant: capture.site_id)

  defp project_memory(_capture, _actor, memory_id) when is_binary(memory_id), do: {:ok, memory_id}

  defp project_memory(capture, actor, nil) do
    case {capture.memory_id, project_memories(actor, capture.site_id)} do
      {offered, memories} when is_binary(offered) ->
        if Enum.any?(memories, &(&1.id == offered)), do: {:ok, offered}, else: one(memories)

      {nil, memories} ->
        one(memories)
    end
  end

  defp one([%{id: id}]), do: {:ok, id}
  defp one([]), do: {:error, gettext("There is no project memory you may add notes to.")}
  defp one(_many), do: {:error, :choose}

  @doc "The project memories `actor` may add notes to on `site_id`, by name. One read."
  @spec project_memories(map(), String.t()) :: [MishkaAutomation.KnowledgeMemory.t()]
  def project_memories(actor, site_id),
    do:
      actor
      |> MishkaAutomation.Knowledge.NoteForm.writable(site_id)
      |> Enum.filter(&(&1.kind == :project))

  defp placed_note(capture, actor, memory_id, workflow_id, picked) do
    with {:ok, note} <- captured(capture, actor) do
      note
      |> Ash.Changeset.for_update(:place, %{memory_id: memory_id, workflow_id: workflow_id},
        actor: actor,
        tenant: capture.site_id,
        context: %{captured: true, chosen: picked[:known] != true}
      )
      |> Ash.update()
    end
  end

  # "The whole site": the note stays in the notebook and asks to be shared with the site's own
  # memory, or the shared memory the capture names (#235). A held one that asked for the notebook
  # it waits in, since an edit or a place it could not have, asks for the site instead.
  defp ask_site(capture, actor) do
    with {:ok, note} <-
           Ash.get(KnowledgeNote, capture.note_id, tenant: capture.site_id, authorize?: false),
         {:ok, shared} <- shared_memory(capture),
         {:ok, note} <-
           if(waits?(note), do: KnowledgeNoteHeld.close(note, [:held]), else: {:ok, note}) do
      asked = %{
        origin: :kept,
        to_scope: :site,
        to_memory_id: shared.id,
        why: note.held_reason,
        owner_asked: asked_by_hand?(capture, note)
      }

      KnowledgeNoteHeld.opened(note, asked, actor)
    end
  end

  # Its person answered where it belongs, or gave a source that memory, which asks for each of its
  # pages. One a source found that looks private is a text nobody has looked at yet.
  defp asked_by_hand?(%{knowledge_source_id: id}, note) when is_binary(id), do: not waits?(note)
  defp asked_by_hand?(_capture, _note), do: true

  defp shared_memory(%{memory_id: id, site_id: site_id}) when is_binary(id) do
    case Ash.get(MishkaAutomation.KnowledgeMemory, id, tenant: site_id, authorize?: false) do
      {:ok, %{kind: :shared} = memory} -> {:ok, memory}
      _other -> MishkaAutomation.Knowledge.site_memory(site_id)
    end
  end

  defp shared_memory(capture), do: MishkaAutomation.Knowledge.site_memory(capture.site_id)

  # The fourth step of a held note that waits no longer goes on as any other's: it is indexed now.
  defp finished(capture, place, actor, note, picked),
    do: placed(capture, place, actor, note, "placed_" <> Atom.to_string(place), picked)

  defp placed(capture, place, actor, note, said, picked) do
    steps =
      Enum.map(capture.steps, fn
        %{"key" => "place"} ->
          step("place", "done", said)

        %{"said" => "held"} = step ->
          if(waits?(note), do: step, else: step("embed", "running", "embedding"))

        step ->
          step
      end)

    capture
    |> Ash.Changeset.for_update(
      :placed,
      Map.merge(%{place: place, steps: steps}, picked),
      actor: actor,
      tenant: capture.site_id,
      authorize?: false
    )
    |> Ash.update()
    |> case do
      {:ok, saved} -> {:ok, Ash.Resource.put_metadata(saved, :waits, waits?(note))}
      {:error, error} -> {:error, error}
    end
  end

  defp waits?(%{state: :needs_approval}), do: true
  defp waits?(_note), do: false

  @doc "Whether the note of `capture` was held when it was captured and nobody let it be found since."
  @spec held?(KnowledgeCapture.t()) :: boolean()
  def held?(%{steps: steps}), do: Enum.any?(steps || [], &(&1["said"] == "held"))

  @doc """
  Cancels `capture` where it asks where it belongs, as `actor`, who captured it: it ends
  `:cancelled` and its note is archived, so nothing it kept is found (the note's page can bring
  it back). Answers the capture, `{:error, :answered}` when it was placed or cancelled meanwhile
  (another tab, a second press), or the sentence that says why not.
  """
  @spec cancel(KnowledgeCapture.t(), map()) ::
          {:ok, KnowledgeCapture.t()} | {:error, String.t() | :answered}
  def cancel(%{state: state}, _actor) when state != :asking, do: {:error, :answered}

  def cancel(%{by_id: by_id}, %{id: id}) when by_id != id,
    do: {:error, gettext("Only who captured it may cancel it.")}

  def cancel(capture, actor) do
    with {:ok, cancelled} <-
           capture
           |> Ash.Changeset.for_update(:cancel, %{},
             actor: actor,
             tenant: capture.site_id,
             authorize?: false
           )
           |> Ash.update()
           |> ended(),
         :ok <- archived(capture, actor) do
      {:ok, cancelled}
    end
  end

  @doc """
  Takes the failed or cancelled capture `id` off `actor`'s own list on `site_id`, nil for a master on
  every site: `:ok`, also when it is gone already, or `{:error, sentence}` for one that is under way or kept. A note stays.
  """
  @spec dismiss(String.t(), map(), String.t() | nil) :: :ok | {:error, String.t()}
  def dismiss(id, actor, site_id) do
    KnowledgeCapture
    |> Scope.reading(actor, site_id)
    |> Ash.Query.filter(id == ^id)
    |> Ash.read_one()
    |> case do
      {:ok, %{state: state} = capture} when state in [:failed, :cancelled] ->
        Ash.destroy(capture,
          action: :dismiss,
          actor: Scope.on_site(actor, capture.site_id),
          tenant: capture.site_id
        )

      {:ok, nil} ->
        :ok

      _under_way_or_kept ->
        {:error, gettext("Only a capture that failed or was cancelled can be removed.")}
    end
  end

  @doc "Whether the cleaners left something out of a captured text whose note is kept: the note's page shows it."
  @spec left_out?(KnowledgeCapture.t()) :: boolean()
  def left_out?(%{note_id: id, steps: steps}) when is_binary(id),
    do: Enum.any?(steps || [], &match?(%{"key" => "clean", "said" => "left_out"}, &1))

  def left_out?(_capture), do: false

  @doc "The note the capture's own looks like (`MishkaAutomation.Knowledge.Alike`), while it asks where it belongs, or nil."
  @spec alike(KnowledgeCapture.t()) :: Alike.t() | nil
  def alike(%{state: :asking, steps: steps}) do
    Enum.find_value(steps || [], fn
      %{"key" => "place", "values" => %{"note_id" => _id} = alike} -> alike
      _step -> nil
    end)
  end

  def alike(_capture), do: nil

  @doc """
  Puts the text of `capture` in the note it looks like, as a new version, as `actor`, who
  captured it and may write that note; the capture's own note is archived. All of it or nothing.
  Answers as `place/4`.
  """
  @spec replace(KnowledgeCapture.t(), map()) ::
          {:ok, KnowledgeCapture.t()} | {:error, String.t() | :answered}
  def replace(%{by_id: by_id}, %{id: id}) when by_id != id,
    do: {:error, gettext("Only who captured it says where it belongs.")}

  def replace(capture, actor) do
    case alike(capture) do
      nil ->
        {:error, :answered}

      %{"note_id" => id} ->
        [KnowledgeNote, KnowledgeCapture]
        |> Ash.transact(fn -> replaced(capture, id, actor) end)
        |> ended()
    end
  end

  defp replaced(capture, id, actor) do
    opts = [actor: actor, tenant: capture.site_id]

    with {:own, {:ok, %{current_version: version} = new}} <-
           {:own, Ash.get(KnowledgeNote, capture.note_id, [load: [:current_version]] ++ opts)},
         {:ok, %{current_version: before} = old} <-
           Ash.get(KnowledgeNote, id, [load: [current_version: [:left_out]]] ++ opts),
         {text, left_out} =
           LeftOut.again(version.text, version.left_out, before && before.left_out),
         input = %{
           text: text,
           summary: new.summary,
           what_changed: gettext("The page was captured again.")
         },
         context = %{
           captured: true,
           from_outside: new.from_outside,
           left_out: left_out,
           dated_on: version.dated_on
         },
         {:ok, old} <- MishkaAutomation.Scope.update(old, :edit, input, actor, context: context),
         :ok <- archived(capture, actor, gettext("Its text went to the note it looked like.")) do
      placed(capture, scope_place(old), actor, old, "replaced", %{note_id: old.id})
    else
      # Its own note is gone: it was answered meanwhile.
      {:own, _gone} -> {:ok, :answered}
      {:error, error} -> {:error, error}
    end
  end

  defp scope_place(%{scope: scope}) when scope in [:personal, :site, :workflow], do: scope
  defp scope_place(_note), do: :project

  defp archived(capture, actor, why \\ nil)
  defp archived(%{note_id: nil}, _actor, _why), do: :ok

  defp archived(capture, actor, why) do
    with {:ok, note} <-
           Ash.get(KnowledgeNote, capture.note_id, actor: actor, tenant: capture.site_id),
         :ok <-
           Scope.destroy(note, :archive, actor, %{
             why: why || gettext("Its capture was cancelled.")
           }) do
      :ok
    else
      {:error, error} -> {:error, sentence(error)}
    end
  end

  # The end of a capture's placing: a capture that no longer asks (placed or cancelled meanwhile)
  # is `:answered`, so a page that showed it says nothing twice.
  defp ended({:ok, {:ok, :answered}}), do: {:error, :answered}
  defp ended({:ok, {:ok, capture}}), do: {:ok, capture}
  defp ended({:ok, capture}), do: {:ok, capture}

  defp ended({:error, error}) do
    case error |> Map.get(:errors, [error]) |> Enum.any?(&match?(%StaleRecord{}, &1)) do
      true -> {:error, :answered}
      false -> {:error, sentence(error)}
    end
  end

  ## What a page shows

  @doc """
  The capture `actor` has under way on `site_id` today, still running or asking where it belongs,
  with its `progress`, or `nil`; with no site, a master's on any site. One read, and the three of `progress/1` when there is one.
  """
  @spec current(map(), String.t() | nil) :: KnowledgeCapture.t() | nil
  def current(actor, site_id) do
    KnowledgeCapture
    |> Ash.Query.for_read(if(site_id, do: :today, else: :master_today), %{},
      actor: actor,
      tenant: site_id
    )
    |> Ash.Query.filter(state in [:running, :asking] and is_nil(knowledge_source_id))
    |> Ash.Query.limit(1)
    |> Ash.read!(page: false)
    |> List.first()
  end

  @doc """
  How far the notes of `captures` are kept and embedded, for the fourth step and the pill of
  "Captured today": `%{capture_id => %{state:, embedded:, pieces:}}`, `state` one of
  `:indexing`, `:embedding`, `:embedded`, `:words` (no embedder is set), `:held`, `:failed`,
  `:archived`.
  Three reads for any number of captures, of one site or of several: their items, their pieces and the
  vectors of the sites' live spaces. A note that left search may be archived, which one more read says
  (`:archived`). A capture placed for the whole site also carries `share:`, the state
  of its note's newest share request (`:open`, `:approved`, `:kept_narrow`, `:taken_back`), and
  `shared_to:`, the place an approval picked, in one more read when the page has one.
  """
  @spec progress([KnowledgeCapture.t()]) :: %{String.t() => map()}
  def progress([]), do: %{}

  def progress(captures) do
    note_ids = for %{note_id: id} <- captures, is_binary(id), do: id

    items =
      KnowledgeItem
      |> behind(captures)
      |> Ash.Query.filter(note_id in ^note_ids)
      |> Ash.Query.select([:id, :note_id, :state, :pieces_count, :failure])
      |> Ash.read!(page: false)
      |> Map.new(&{&1.note_id, &1})

    pieces =
      case Map.values(items) do
        [] ->
          %{}

        found ->
          item_ids = Enum.map(found, & &1.id)

          KnowledgePiece
          |> behind(captures)
          |> Ash.Query.filter(
            item_id in ^item_ids or
              (fragment("? <> '{}'", also) and fragment("? && ?::uuid[]", also, ^item_ids))
          )
          |> Ash.Query.select([:id, :item_id, :site_id, :also])
          |> Ash.read!(page: false)
          |> Enum.flat_map(fn piece ->
            Enum.map([piece.item_id | piece.also], &{&1, {piece.site_id, piece.id}})
          end)
          |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      end

    states =
      pieces
      |> Map.values()
      |> List.flatten()
      |> MishkaAutomation.Knowledge.Embedding.piece_states()

    pieces = Map.new(pieces, fn {item_id, own} -> {item_id, Enum.map(own, &elem(&1, 1))} end)
    shares = shares(captures)
    archived = archived_notes(captures, Enum.filter(note_ids, &out?(items[&1])))

    Map.new(captures, fn capture ->
      progress =
        case capture.note_id in archived do
          true -> %{state: :archived, embedded: 0, pieces: 0}
          false -> item_progress(capture, items[capture.note_id], pieces, states)
        end

      {capture.id, Map.merge(progress, Map.get(shares, capture.note_id, %{}))}
    end)
  end

  # The system's read of what is behind `captures`: on their site, or past it when they are of several.
  defp behind(resource, captures) do
    tenant =
      case Enum.uniq_by(captures, & &1.site_id) do
        [%{site_id: site_id}] -> site_id
        _several -> nil
      end

    Ash.Query.for_read(resource, :engine_read, %{}, tenant: tenant, authorize?: false)
  end

  # A note that left search has no item yet, or one that is gone: old, archived or held.
  defp out?(nil), do: true
  defp out?(%{state: state}), do: state == :gone

  defp archived_notes(_captures, []), do: []

  defp archived_notes(captures, note_ids) do
    KnowledgeNote
    |> behind(captures)
    |> Ash.Query.filter(id in ^note_ids and state == :archived)
    |> Ash.Query.select([:id])
    |> Ash.read!(page: false)
    |> Enum.map(& &1.id)
  end

  # The newest share request of each note a capture placed for the whole site: kept for its person
  # alone until someone answers (#235), so the pill follows the answer.
  defp shares(captures) do
    case for(%{place: :site, note_id: id} <- captures, is_binary(id), do: id) do
      [] ->
        %{}

      note_ids ->
        MishkaAutomation.KnowledgeShareRequest
        |> behind(captures)
        |> Ash.Query.filter(note_id in ^note_ids)
        |> Ash.Query.select([:id, :note_id, :state, :decided_scope, :inserted_at])
        |> Ash.Query.sort(inserted_at: :asc)
        |> Ash.read!(page: false)
        |> Map.new(&{&1.note_id, %{share: &1.state, shared_to: &1.decided_scope}})
    end
  end

  defp item_progress(capture, item, pieces, states) do
    cond do
      held?(capture) and out?(item) -> %{state: :held, embedded: 0, pieces: 0}
      is_nil(item) -> %{state: :indexing, embedded: 0, pieces: 0}
      item.state == :failed -> %{state: :failed, embedded: 0, pieces: 0, failure: item.failure}
      item.state in [:stale, :indexing] -> %{state: :indexing, embedded: 0, pieces: 0}
      true -> counted(Map.get(pieces, item.id, []), states)
    end
  end

  defp counted(ids, states) do
    marks = Enum.map(ids, &Map.get(states, &1, :words))
    embedded = Enum.count(marks, &(&1 == :embedded))

    state =
      cond do
        marks == [] or Enum.all?(marks, &(&1 == :words)) -> :words
        embedded == length(marks) -> :embedded
        true -> :embedding
      end

    %{state: state, embedded: embedded, pieces: length(marks)}
  end

  @doc """
  The five steps of `capture` as a page draws them, the fourth with its `progress/1`: each
  `%{key:, label:, state:, said:}`, `state` one of `"done"`, `"running"`, `"waiting"`,
  `"failed"`; a step not reached yet is `"waiting"` with no sentence.
  """
  @spec shown(KnowledgeCapture.t(), map() | nil) :: [map()]
  def shown(capture, progress) do
    kept = Map.new(capture.steps || [], &{&1["key"], &1})

    Enum.map(@steps, fn key ->
      step = embedded(kept[key], progress)

      %{
        key: key,
        label: label(key, capture.source),
        state: (step && step["state"]) || "waiting",
        said: step && said(step)
      }
    end)
  end

  @doc """
  What happened to `capture` before it asked where it belongs, in the words of its steps, with its
  `progress/1`: "It was summarized, tagged and embedded." when a model did both and its pieces
  hold vectors, else each step's own sentence, so the card never says more than was done. Where
  one reason holds for the summary and for the tags, it is said once.
  """
  @spec told(KnowledgeCapture.t(), map() | nil) :: String.t()
  def told(capture, progress) do
    kept = Map.new(capture.steps || [], &{&1["key"], &1})
    [summary, tags, embed] = for key <- ~w(summarize tag embed), do: embedded(kept[key], progress)

    case {summary["said"], tags["said"], embed["said"]} do
      {"model_summary", "model_tags", "embedded"} ->
        gettext("It was summarized, tagged and embedded.")

      _less ->
        [summary, if(same_reason?(summary, tags), do: nil, else: tags), embed]
        |> Enum.map(&(&1 |> said() |> String.trim_trailing(".")))
        |> Enum.reject(&(&1 == ""))
        |> Enum.map_join(" ", &(&1 <> "."))
    end
  end

  defp same_reason?(%{"said" => summary, "values" => why}, %{"said" => "no_tags", "values" => why}),
       do: summary in ["first_lines", "no_summary"]

  defp same_reason?(_summary, _tags), do: false

  defp embedded(%{"key" => "embed", "state" => "running"} = step, %{state: state} = progress) do
    case state do
      :embedded ->
        step("embed", "done", "embedded", %{"pieces" => progress.pieces})

      :words ->
        step("embed", "done", "words", %{})

      :embedding ->
        step("embed", "running", "counting", Map.take(stringed(progress), ~w(embedded pieces)))

      :failed ->
        step("embed", "failed", "failed", %{"sentence" => progress[:failure] || ""})

      _indexing ->
        step
    end
  end

  defp embedded(step, _progress), do: step

  defp stringed(map), do: Map.new(map, fn {key, value} -> {Atom.to_string(key), value} end)

  @doc "The name of step `key` as the page says it; the first is Read for anything but a link."
  @spec label(String.t(), String.t()) :: String.t()
  def label("fetch", "link"), do: gettext("Fetch")
  def label("fetch", _source), do: gettext("Read")
  def label("clean", _source), do: gettext("Clean")
  def label("summarize", _source), do: gettext("Summarize")
  def label("tag", _source), do: gettext("Tag")
  def label("embed", _source), do: gettext("Embed")
  def label("place", _source), do: gettext("Ask where it belongs")

  @doc """
  How much the cleaners left out and why ("Left out 3: 2 × Said twice, 1 × No words in it"), from how often each reason was
  given (`%{"Said twice" => 2, "No words in it" => 1}`).
  """
  @spec left_out_text(%{String.t() => pos_integer()}) :: String.t()
  def left_out_text(whys) when whys == %{}, do: gettext("Nothing is left out")

  def left_out_text(whys) do
    reasons =
      whys
      |> Enum.sort_by(&{-elem(&1, 1), elem(&1, 0)})
      |> Enum.map_join(", ", fn {why, count} -> "#{count} × #{LeftOut.why(why)}" end)

    gettext("Left out {$count}: {$reasons}",
      count: whys |> Map.values() |> Enum.sum(),
      reasons: reasons
    )
  end

  @doc """
  Why a captured text may not be worth keeping, as its Clean step found it, in the reader's words
  (`MishkaAutomation.Knowledge.Worth.text/1`), or nil.
  """
  @spec doubt(KnowledgeCapture.t()) :: String.t() | nil
  def doubt(%{steps: steps}) do
    Enum.find_value(steps || [], fn
      %{"key" => "clean", "values" => %{"doubt" => doubt}} -> Worth.text(doubt)
      _step -> nil
    end)
  end

  @doc """
  Who wrote the summary and the tags a captured note began with, from the steps of its capture:
  `%{by: :model, wrote: [:summary, :tags], model:, cost:, unpriced:, at:}` with what the one question
  cost and when it was answered (each nil for a capture kept before it was), `%{by: :first_lines}`, or nil when its
  source gave them.
  """
  @spec written([map()] | nil) :: map() | nil
  def written(steps) do
    kept = Map.new(steps || [], &{&1["key"], &1})
    [summary, tags] = for key <- ~w(summarize tag), do: kept[key] || %{}

    wrote =
      for {part, "model_" <> what} <- [{:summary, summary["said"]}, {:tags, tags["said"]}],
          what in ["summary", "tags"],
          do: part

    case {wrote, summary["said"]} do
      {[_part | _more], _said} -> asked(wrote, summary["values"], tags["values"])
      {[], "first_lines"} -> %{by: :first_lines}
      {[], _said} -> nil
    end
  end

  defp asked(wrote, of_summary, of_tags) do
    values = Map.merge(of_tags || %{}, of_summary || %{})

    %{
      by: :model,
      wrote: wrote,
      model: values["model"],
      cost: values["cost"],
      unpriced: values["unpriced"] || 0,
      at: answered_at(values["at"])
    }
  end

  defp answered_at("" <> at) do
    case DateTime.from_iso8601(at) do
      {:ok, at, _offset} -> at
      {:error, _not_a_time} -> nil
    end
  end

  defp answered_at(_not_kept), do: nil

  @doc "What a step says it did, in the reader's language."
  @spec said(map()) :: String.t()
  def said(%{"said" => said, "values" => values}), do: said(said, values || %{})
  def said(_step), do: ""

  defp said("fetching", _values), do: gettext("Fetching it once")
  defp said("reading", _values), do: gettext("Reading it")

  defp said("fetched", values),
    do:
      gettext("Fetched once: {$kb} KB, {$words} words",
        kb: values["kb"],
        words: values["words"]
      )

  defp said("read", values), do: gettext("{$words} words read", words: values["words"])

  defp said("written_out", values),
    do:
      gettext(
        ".input {$minutes :number}\n.match $minutes\none {{Written out, 1 minute}}\n* {{Written out, {$minutes} minutes}}",
        minutes: values["minutes"]
      )

  defp said("as_written", _values), do: gettext("Kept as it is written")

  defp said("clean", values),
    do: [gettext("Nothing to leave out"), stopped(values)] |> Enum.join()

  defp said("left_out", %{"whys" => whys} = values), do: left_out_text(whys) <> stopped(values)

  defp said("summarizing", _values), do: gettext("Summarizing")
  defp said("summary", _values), do: gettext("Its own summary kept")
  defp said("model_summary", _values), do: gettext("Summary by the model")

  defp said("first_lines", %{"why" => why}),
    do: gettext("First lines kept: {$why}", why: reason(why))

  defp said("first_lines", _values), do: gettext("First lines kept, no model is set")
  defp said("no_summary", %{"why" => why}), do: gettext("No summary: {$why}", why: reason(why))
  defp said("no_summary", _values), do: gettext("No summary, no model is set")
  defp said("tagging", _values), do: gettext("Tagging")
  defp said("tagged", values), do: gettext("Tagged {$tags}", tags: values["tags"])

  defp said("model_tags", values),
    do: gettext("Tagged by the model: {$tags}", tags: values["model_tags"])

  defp said("model_no_tags", _values), do: gettext("No tags found by the model")
  defp said("no_tags", %{"why" => why}), do: gettext("No tags found: {$why}", why: reason(why))
  defp said("no_tags", _values), do: gettext("No tags found, no model is set")
  defp said("keeping", _values), do: gettext("Keeping it in your notebook")
  defp said("embedding", _values), do: gettext("Cutting it into pieces")

  defp said("counting", values),
    do:
      gettext("Embedding {$embedded} of {$pieces}",
        embedded: values["embedded"],
        pieces: values["pieces"]
      )

  defp said("embedded", values),
    do:
      gettext(
        ".input {$pieces :number}\n.match $pieces\none {{1 piece embedded}}\n* {{{$pieces} pieces embedded}}",
        pieces: values["pieces"]
      )

  defp said("words", _values), do: gettext("Found by its words, no embedder is set")
  defp said("held", values), do: values["why"] || gettext("It waits for a person.")
  defp said("asking", _values), do: gettext("Waiting for you")
  defp said("placed_workflow", _values), do: gettext("Saved to this workflow")
  defp said("placed_project", _values), do: gettext("Saved to the project")
  defp said("replaced", _values), do: gettext("Put in the note it looked like")
  defp said("placed_personal", _values), do: gettext("Kept for you alone")

  defp said("placed_site", _values),
    do: gettext("Kept for you alone. It asks to be shared with everyone on this site.")

  defp said("failed", values), do: values["sentence"] || gettext("It could not be captured.")
  defp said(_said, _values), do: ""

  defp stopped(%{"failed" => failed}) when failed not in [nil, ""],
    do:
      ". " <>
        gettext("It stopped with an error and changed nothing: {$cleaners}", cleaners: failed)

  defp stopped(_values), do: ""

  defp reason("private"), do: gettext("it looks private, so no model was asked")
  defp reason("late"), do: gettext("the model took too long")
  defp reason("again"), do: gettext("the capture started again after it had asked the model")
  defp reason(sentence), do: sentence
end
