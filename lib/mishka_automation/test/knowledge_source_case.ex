# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeSourceCase do
  @moduledoc """
  The contract of a linked source (`MishkaAutomation.Knowledge.Source`) as one `use` line in a
  developer's own suite, and the assertions that prove its records are searched only as their
  own read allows:

      defmodule MyDocs.KnowledgeTest do
        use MishkaAutomation.Test.KnowledgeSourceCase, async: true, module: MyDocs.Knowledge.Pages

        test "a draft is never indexed, a locked page only for who may open it" do
          site_id = Ash.UUID.generate()
          member = %{id: Ash.UUID.generate()}
          source = assert_linked_source(MyDocs.Knowledge.Pages)
          published = MyDocs.page!(site_id, title: "Refunds")
          draft = MyDocs.page!(site_id, title: "Soon", published: false)
          locked = MyDocs.page!(site_id, title: "Ours", owner_id: member.id)

          assert_indexed(source, site_id, published)
          refute_indexed(source, site_id, draft)
          assert_readable(source, member, site_id, locked)
          refute_readable(source, nil, site_id, locked)
        end
      end

  `module:` is the module, or the plain map a package hands on `"knowledge:sources"`. The test
  the case writes checks it meets the contract: it builds, its resource is an Ash resource with
  that read action, its title is an attribute and its text attributes or calculations, and its
  `url` and `reach` are a list or `{module, function, args}`. The assertions need only the developer's own resource and data:

    * `assert_indexed/3` and `refute_indexed/3`: the record is, or is not, read by the system
      through the source's read action, which is what Knowledge indexes (a draft never is), with
      some text;
    * `assert_readable/4` and `refute_readable/4`: the read as that person answers the record, or
      not, which is what search asks of every candidate before it answers it;
    * `assert_reach/3`: the record's reach tags, so a reader who may read it is not filtered out
      before ranking (a tag wider than the read only costs a refill).

  For the whole path through Automation's index and search, `MishkaAutomation.Test.Knowledge`'s
  `linked_memory!/3`, `sweep!/1`, `search/3` and `refute_leaks/2`.

  ## A capturing source

  The same `use` line with a capturing source (`mode: :capture`, #237) writes its contract test
  instead: it builds, it has `fetch/2`, and its `check/1`, when it has one, refuses an empty input
  with a sentence. `assert_captured/3` then fetches one input and asserts what a note is made of:

      defmodule MyExtension.TicketSourceTest do
        use MishkaAutomation.Test.KnowledgeSourceCase, module: MyExtension.Knowledge.Ticket

        test "a ticket is kept by its number" do
          context = %{actor: MyExtension.desk_user(), site_id: Ash.UUID.generate()}
          captured = assert_captured(MyExtension.Knowledge.Ticket, %{number: 7}, context)
          assert captured.title == "The printer is out of paper"
        end
      end

  For the whole capture, its five steps and where its note goes, `MishkaAutomation.Test.Knowledge`'s
  `capture!/4`.
  """

  use ExUnit.CaseTemplate

  import ExUnit.Assertions

  alias MishkaAutomation.Knowledge.Source

  using opts do
    source = Keyword.fetch!(opts, :module)

    quote do
      import MishkaAutomation.Test.KnowledgeSourceCase

      test "the source meets its contract" do
        assert_source(unquote(source))
      end
    end
  end

  @doc """
  Asserts `module_or_map` meets the contract of its mode, linked or capturing (see the moduledoc),
  and answers the source as Knowledge keeps it.
  """
  @spec assert_source(module() | map()) :: Source.source()
  def assert_source(module) when is_atom(module) do
    case Code.ensure_loaded?(module) and function_exported?(module, :__contract_values__, 0) and
           Map.get(module.__contract_values__(), :mode) do
      :capture -> assert_capturing_source(module)
      _linked -> assert_linked_source(module)
    end
  end

  def assert_source(%{mode: :capture} = map), do: checked(map, nil, :capture)
  def assert_source(map) when is_map(map), do: assert_linked_source(map)

  @doc """
  Asserts `module` meets the capturing source contract: it builds as a capturing source, has
  `fetch/2`, and its `check/1`, when it has one, refuses an empty input with a sentence.
  """
  @spec assert_capturing_source(module()) :: Source.source()
  def assert_capturing_source(module) when is_atom(module) do
    assert Code.ensure_loaded?(module) and function_exported?(module, :__contract_values__, 0),
           "#{inspect(module)} does not use MishkaAutomation.Knowledge.Source"

    source = checked(module.__contract_values__(), module, :capture)

    if function_exported?(module, :check, 1) do
      assert {:error, sentence} = module.check(%{}),
             "#{inspect(module)}.check/1 takes an empty input; it should say what is missing"

      assert is_binary(sentence) and sentence != "",
             "#{inspect(module)}.check/1 refuses with a sentence a person reads"
    end

    source
  end

  @doc """
  Asserts the capturing `module` fetches `input` as `context`'s person (`%{actor:, site_id:}`)
  into what a note is made of: a title and some text, in a format Knowledge reads. Answers it.
  """
  @spec assert_captured(module(), map(), map()) :: map()
  def assert_captured(module, input, context) do
    assert {:ok, %{title: title, text: text} = captured} = module.fetch(input, context),
           "#{inspect(module)}.fetch/2 did not answer {:ok, %{title: _, text: _}}"

    assert is_binary(title) and String.trim(title) != "", "the capture has no title"
    assert is_binary(text) and text != "", "the capture has no text"

    assert readable_format?(captured),
           "the capture's format is :markdown, :html or :text, or it names a media_type"

    captured
  end

  defp readable_format?(%{media_type: media_type}) when is_binary(media_type), do: true

  defp readable_format?(captured),
    do: Map.get(captured, :format) in [:markdown, :html, :text, nil]

  @doc """
  Asserts `module_or_map` meets the linked source contract (see the moduledoc), and answers the
  source as Knowledge keeps it.
  """
  @spec assert_linked_source(module() | map()) :: Source.source()
  def assert_linked_source(module) when is_atom(module) do
    assert Code.ensure_loaded?(module) and function_exported?(module, :__contract_values__, 0),
           "#{inspect(module)} does not use MishkaAutomation.Knowledge.Source"

    checked(module.__contract_values__(), module)
  end

  def assert_linked_source(map) when is_map(map), do: checked(map, nil)

  defp checked(facts, module, mode \\ :linked) do
    case Source.check(facts, module) do
      {:ok, source} ->
        assert source.source.mode == mode, "the source is not #{mode}"
        source

      {:error, reason} ->
        flunk("the #{mode} source does not meet its contract: " <> reason)
    end
  end

  @doc "Asserts the system reads `record` through the source's read on `site_id`, with some text."
  @spec assert_indexed(Source.source(), String.t(), map()) :: map()
  def assert_indexed(source, site_id, %{id: id}) do
    case Source.record(source, site_id, id) do
      {:ok, found} ->
        assert Source.text(source, found).text != "", "record #{id} has no text to index"
        found

      :gone ->
        flunk("record #{id} is not read by the source's read, so it is never indexed")
    end
  end

  @doc "Asserts the system does not read `record` through the source's read: it is never indexed."
  @spec refute_indexed(Source.source(), String.t(), map()) :: :ok
  def refute_indexed(source, site_id, %{id: id}) do
    assert Source.record(source, site_id, id) == :gone,
           "record #{id} is read by the source's read, so it would be indexed"

    :ok
  end

  @doc "Asserts the source's read, as `actor` on `site_id`, answers `record`."
  @spec assert_readable(Source.source(), map() | nil, String.t(), map()) :: :ok
  def assert_readable(source, actor, site_id, record) do
    assert readable?(source, actor, site_id, record),
           "record #{record.id} is not answered to its reader, so search would refuse it"

    :ok
  end

  @doc "Asserts the source's read, as `actor` on `site_id`, does not answer `record`."
  @spec refute_readable(Source.source(), map() | nil, String.t(), map()) :: :ok
  def refute_readable(source, actor, site_id, record) do
    refute readable?(source, actor, site_id, record),
           "record #{record.id} is answered to a reader who may not read it"

    :ok
  end

  @doc "Asserts `record`'s reach tags are `tags`, in any order."
  @spec assert_reach(Source.source(), map(), [String.t()]) :: :ok
  def assert_reach(source, record, tags) do
    assert Enum.sort(Source.reach(source, record)) == Enum.sort(tags)
    :ok
  end

  defp readable?(source, actor, site_id, record) do
    reader = %MishkaAutomation.Knowledge.Reader{actor: actor, site_id: site_id}
    hit = %{source: source.source.key, record_id: record.id}

    case Source.allowed([hit], reader, [source]) do
      {[_kept], []} -> true
      {[], [_refused]} -> false
    end
  end
end
