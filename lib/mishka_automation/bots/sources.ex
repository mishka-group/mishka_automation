# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Sources do
  @moduledoc """
  The notes a bot answered from (#59): of the note addresses its model named, only those a search of the
  same run really found, each with its title as the search gave it. An address the model made up, or one
  out of a note's text, is dropped, so a source always opens a note the bot read.
  """

  alias MishkaAutomation.AgentTurn
  alias MishkaAutomation.Bots.Body

  @search "knowledge.search"
  @most 10

  @typedoc "A source as the mailbox keeps it: the note's `title` and its `address` on the admin."
  @type source :: %{String.t() => String.t()}

  @doc "The sources of the run `run_id` of `site_id` among the addresses `named`. One query, none for no address."
  @spec of_run(String.t(), String.t(), [String.t()] | nil) :: [source()]
  def of_run(_run_id, _site_id, named) when named in [nil, []], do: []

  def of_run(run_id, site_id, named) when is_list(named) do
    found = found(run_id, site_id)

    named
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.uniq()
    |> Enum.filter(&is_map_key(found, &1))
    |> Enum.take(@most)
    |> Enum.map(&%{"address" => &1, "title" => found[&1]})
  end

  defp found(run_id, site_id) do
    AgentTurn
    |> Ash.Query.for_read(:of_step, %{run_id: run_id, step_id: Body.step_id()},
      tenant: site_id,
      authorize?: false
    )
    |> Ash.Query.select([:parts, :calls])
    |> Ash.read!()
    |> Enum.flat_map(&notes/1)
    |> Map.new()
  end

  # Only what the search tool answered: another tool's answer may hold an address somebody wrote.
  defp notes(%{parts: parts, calls: calls}) do
    searches =
      for %{"id" => id, "tool" => @search, "state" => "ran"} <- calls, into: MapSet.new(), do: id

    for %{"type" => "tool_result", "id" => id} = part <- parts,
        MapSet.member?(searches, id),
        {:ok, %{"hits" => hits}} <- [answer(part)],
        %{"cite" => %{"note" => address, "title" => title}} when is_binary(address) <- hits,
        do: {address, title}
  end

  defp answer(%{"content" => content}) when is_binary(content), do: JSON.decode(content)
  defp answer(_part), do: :error
end
