# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeSourceCase do
  @moduledoc """
  The contract of a linked source (`MishkaAutomation.Knowledge.Source`) as one `use` line in a
  developer's own suite, and the assertions that prove its records are searched only as their
  own read allows:

      defmodule MyDocs.KnowledgeTest do
        use MishkaAutomation.Test.KnowledgeSourceCase, source: MyDocs.Knowledge.Pages

        test "a draft is never indexed, a locked page only for who may open it", ctx do
          source = assert_linked_source(MyDocs.Knowledge.Pages)

          assert_indexed(source, site.id, published)
          refute_indexed(source, site.id, draft)
          assert_readable(source, member, site.id, locked)
          refute_readable(source, visitor, site.id, locked)
        end
      end

  `source:` is the module, or the plain map a package hands on `"knowledge:sources"`. The test
  the case writes checks it meets the contract: it builds, its resource is an Ash resource with
  that read action, its title and text are attributes, and its `url` and `reach` are a list or
  `{module, function, args}`. The assertions need only the developer's own resource and data:

    * `assert_indexed/3` and `refute_indexed/3`: the record is, or is not, read by the system
      through the source's read action, which is what Knowledge indexes (a draft never is), with
      some text;
    * `assert_readable/4` and `refute_readable/4`: the read as that person answers the record, or
      not, which is what search asks of every candidate before it answers it;
    * `assert_reach/3`: the record's reach tags, so a reader who may read it is not filtered out
      before ranking (a tag wider than the read only costs a refill).

  For the whole path through Automation's index and search, `MishkaAutomation.Test.Knowledge`'s
  `linked_memory!/3`, `sweep!/1`, `search/3` and `refute_leaks/2`.
  """

  use ExUnit.CaseTemplate

  import ExUnit.Assertions

  alias MishkaAutomation.Knowledge.Source

  using opts do
    source = Keyword.fetch!(opts, :source)

    quote do
      import MishkaAutomation.Test.KnowledgeSourceCase

      test "the linked source meets its contract" do
        assert_linked_source(unquote(source))
      end
    end
  end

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

  defp checked(facts, module) do
    case Source.check(facts, module) do
      {:ok, source} ->
        assert source.source.mode == :linked
        source

      {:error, reason} ->
        flunk("the linked source does not meet its contract: " <> reason)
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
