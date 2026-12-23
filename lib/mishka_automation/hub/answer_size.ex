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
    * **after it ran**, `fitted/2` keeps the records, from the first, whose JSON stays under
      `limits/0`'s `bytes`, at least one; the page then ends at the last one kept (`more`,
      `next_offset`, `end_keyset`). One record alone over it leaves out its related records, the
      last path first, never a field of its own.

  An answer that was cut says so in `note/1`'s sentence, with how to ask for less. An answer that
  was not costs nothing: Ash AI's JSON is measured as it came, and related records once.

  Each cap is a developer option:

      config :mishka_automation, :hub_answer, bytes: 200_000, related: 5_000

  A workflow's own tool step (`tool_step`) has no `bytes` cap: its records go to the next step, not
  to a model.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.Tool

  @bytes 200_000
  @related 5_000

  @typedoc "What was cut: the records kept of how many, the related paths left out, and those whose list goes on."
  @type cut() :: %{
          optional(:kept) => {pos_integer(), pos_integer()},
          optional(:page) => pos_integer(),
          optional(:left_out) => [String.t()],
          optional(:first_only) => [String.t()]
        }

  @doc "The caps, see the moduledoc: `bytes` of one answer, `related` records one page may load."
  @spec limits() :: [bytes: pos_integer(), related: pos_integer()]
  def limits do
    given = Application.get_env(:mishka_automation, :hub_answer, [])
    [bytes: Keyword.get(given, :bytes, @bytes), related: Keyword.get(given, :related, @related)]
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
  The records of `records` (their JSON data, `paths` the top relationships a call included) that
  fit in `bytes`, with what was cut: `{records, %{}}` when all do. See the moduledoc.
  """
  @spec fitted([map()], pos_integer() | :infinity, [String.t()]) :: {[map()], cut()}
  def fitted(records, :infinity, _paths), do: {records, %{}}

  def fitted(records, bytes, paths) do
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
