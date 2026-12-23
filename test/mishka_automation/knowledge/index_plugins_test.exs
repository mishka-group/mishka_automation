# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.IndexPluginsTest do
  @moduledoc """
  The index job's plugin points (#231): a parser an extension adds reads its own media type, a
  plugin on `"knowledge:item:before_index"` changes the text or skips the item with a reason, a
  plugin that raises fails the item on the safe side, a parser that fails leaves a sentence, and
  `"knowledge:item:indexed"` hears every item kept.
  """

  # `plug_in/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.Knowledge
  alias MishkaAutomation.Knowledge.{Index, Parser}

  @moduletag :capture_log

  defmodule OrgParser do
    @moduledoc false
    use MishkaAutomation.Knowledge.Parser,
      key: "test.org",
      label: "Org files",
      summary: "Reads an Org file's headings and text.",
      media_types: ["text/org"]

    @impl true
    def parse("BROKEN" <> _rest, _options), do: {:error, "The Org file is broken."}

    def parse(binary, _options) do
      blocks =
        binary
        |> String.split("\n", trim: true)
        |> Enum.map(fn
          "* " <> heading -> %{type: :heading, level: 1, text: heading}
          line -> %{type: :paragraph, text: line}
        end)

      {:ok, %{title: nil, language: nil, blocks: blocks}}
    end
  end

  defmodule OrgParsers do
    @moduledoc false
    def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [OrgParser]}}
  end

  defmodule NoDrafts do
    @moduledoc false
    def call(%{blocks: blocks} = data) do
      case Enum.any?(blocks, &(&1[:text] == "DRAFT")) do
        true -> {:reply, %{data | skip: "A draft is never indexed."}}
        false -> {:reply, %{data | blocks: Enum.reject(blocks, &(&1[:text] =~ "internal"))}}
      end
    end
  end

  defmodule Broken do
    @moduledoc false
    def call(_data), do: raise("broken plugin")
  end

  defmodule ByLine do
    @moduledoc false
    use MishkaAutomation.Knowledge.Chunker,
      key: "test.by_line",
      label: "One piece a line",
      summary: "Keeps every paragraph as its own piece."

    @impl true
    def chunk(blocks, _settings),
      do:
        for(%{type: :paragraph, text: text} <- blocks, do: %{text: text, heading_path: ["Lines"]})
  end

  defmodule ByLines do
    @moduledoc false
    def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [ByLine]}}
  end

  defmodule Glossary do
    @moduledoc false
    use MishkaAutomation.Knowledge.Enricher,
      key: "test.glossary",
      label: "Glossary words",
      summary: "Tags a text with the shop's glossary words it uses."

    @impl true
    def enrich(facts, pieces, _context) do
      found = for word <- ["refund", "invoice"], Enum.any?(pieces, &(&1.text =~ word)), do: word
      %{facts | tags: Enum.uniq(facts.tags ++ found)}
    end
  end

  defmodule Glossaries do
    @moduledoc false
    def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [Glossary]}}
  end

  defmodule Recording do
    @moduledoc false
    use MishkaAutomation.Knowledge.Source,
      key: "test.recording",
      label: "A recording",
      summary: "Hands on a recording.",
      mode: :capture,
      kind: :file

    @impl true
    def fetch(_input, _context),
      do: {:ok, %{text: "ID3" <> <<4, 0, 0>>, media_type: "audio/aiff"}}
  end

  defmodule Recordings do
    @moduledoc false
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [Recording]}}
  end

  defmodule Heard do
    @moduledoc false
    def call(data) do
      send(:index_plugins_test, {:indexed, data})
      {:reply, data}
    end
  end

  setup :automation_site

  setup %{site: site} do
    {:ok, memory} = Knowledge.site_memory(site.id)
    %{memory: memory}
  end

  defp note(ctx, text), do: note!(ctx.memory, title: "Note", text: text, actor: ctx.admin)

  test "a parser added in a test reads its media type, in the kind and in the index job", ctx do
    :ok = plug_in(:knowledge_parsers, OrgParsers)
    assert Parser.for_media_type("text/org") == OrgParser

    note = note(ctx, "* Refunds\nWithin 14 days.")
    Ash.Seed.update!(item(note), %{media_type: "text/org"})
    index!(ctx.site)

    assert [%{heading_path: ["Refunds"], text: "Within 14 days."}] = pieces(note)
  end

  test "a chunker added in a test cuts the items once the settings name it", ctx do
    :ok = plug_in(:knowledge_chunkers, ByLines)
    Application.put_env(:mishka_automation, Index, chunker: "test.by_line")
    on_exit(fn -> Application.delete_env(:mishka_automation, Index) end)

    note = note(ctx, "One.\n\nTwo.")
    index!(ctx.site)

    assert [%{text: "One.", heading_path: ["Lines"]}, %{text: "Two."}] = pieces(note)
  end

  test "a recording no parser names is refused with a plain sentence, never read as a text",
       ctx do
    :ok = plug_in(:knowledge_sources, Recordings)
    capture = capture!("test.recording", %{}, ctx.admin)

    assert {capture.state, capture.note_id} == {:failed, nil}

    assert capture.failure ==
             "A recording cannot be kept yet. Paste what is said in it as a text."
  end

  test "an enricher added in a test adds its tags to the item, after the person's own", ctx do
    :ok = plug_in(:knowledge_enrichers, Glossaries)

    note =
      note!(ctx.memory,
        title: "Money",
        text: "A refund follows the invoice.",
        tags: ["money"],
        actor: ctx.admin
      )

    index!(ctx.site)

    assert %{tags: ["money", "refund", "invoice"], summary: "A refund follows the invoice."} =
             item(note)
  end

  test "a parser that fails leaves the item failed with its sentence, and Skip takes it off the count",
       ctx do
    :ok = plug_in(:knowledge_parsers, OrgParsers)
    ref = watch_telemetry([Index.failed_event()])
    note = note(ctx, "BROKEN on purpose")
    Ash.Seed.update!(item(note), %{media_type: "text/org"})
    index!(ctx.site)

    assert %{state: :failed, failure: "The Org file is broken."} = item = item(note)
    assert_received {_failed, ^ref, %{count: 1}, %{reason: :unreadable}}

    count = fn ->
      MishkaAutomation.KnowledgeItem
      |> Ash.Query.for_read(:list, %{states: [:failed]}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.count!()
    end

    assert count.() == 1

    item
    |> Ash.Changeset.for_update(:skip, %{}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.update!()

    assert count.() == 0
  end

  test "a plugin before the index changes the text or skips the item with its reason", ctx do
    :ok = plug_in(Index.before_event(), NoDrafts)

    kept = note(ctx, "Public words.\n\nThe internal price list.")
    draft = note(ctx, "DRAFT")
    index!(ctx.site)

    assert [%{text: "Public words."}] = pieces(kept)

    assert %{state: :skipped, skip_reason: "A draft is never indexed.", skipped_by_id: nil} =
             item(draft)

    assert pieces(draft) == []
  end

  test "a plugin before the index that raises fails the item on the safe side", ctx do
    :ok = plug_in(Index.before_event(), Broken)
    note = note(ctx, "Words.")
    index!(ctx.site)

    assert %{state: :failed, failure: "A plugin could not check this text."} = item(note)
    assert pieces(note) == []
  end

  test "a plugin hears each item indexed, with its counts and no text", ctx do
    Process.register(self(), :index_plugins_test)
    :ok = plug_in(Index.indexed_event(), Heard)
    note = note(ctx, "One.\n\n## Two\n\nTwo.")
    index!(ctx.site)

    assert_received {:indexed,
                     %{pieces: 2, written: 2, kept: 0, item: %{note_id: note_id}} = data}

    assert note_id == note.id
    refute inspect(data) =~ "One."
  end
end
