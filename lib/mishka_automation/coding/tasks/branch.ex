# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Branch do
  @moduledoc """
  Names the branch of a new coding task, from its number, its first words and six letters nobody
  can guess: `auto/341-sitemap-misses-pages-of-the-3f9a1c`. Only small letters, digits and dashes, so
  it can never be read as an option or another branch. It keeps that branch for good. A task with no
  repository has none. A task that names no fix rounds gets the site's (`MishkaAutomation.Coding.settings/1`).
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Coding

  @words 5
  @most 60

  @doc """
  Whether `name` is a branch this site named.

      iex> alias MishkaAutomation.Coding.Tasks.Branch
      iex> {Branch.ours?("auto/341-feed-3f9a1c"), Branch.ours?("main")}
      {true, false}
  """
  @spec ours?(String.t()) :: boolean()
  def ours?(name), do: String.starts_with?(name, "auto/")

  @impl true
  def change(changeset, _opts, _context) do
    site_id = Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant

    changeset
    |> branch(Changeset.get_attribute(changeset, :repository))
    |> rounds(Changeset.get_attribute(changeset, :rounds), site_id)
  end

  defp branch(changeset, nil), do: changeset

  defp branch(%{data: %{branch: named}} = changeset, _repository) when is_binary(named),
    do: changeset

  defp branch(changeset, _repository),
    do: Changeset.force_change_attribute(changeset, :branch, name(changeset))

  defp rounds(changeset, nil, site_id),
    do: Changeset.force_change_attribute(changeset, :rounds, Coding.settings(site_id).rounds)

  defp rounds(changeset, _named, _site_id), do: changeset

  defp name(changeset) do
    [
      Changeset.get_attribute(changeset, :number),
      changeset |> Changeset.get_attribute(:title) |> words(),
      3 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower)
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("-")
    |> then(&("auto/" <> &1))
  end

  defp words(title) when is_binary(title) do
    case MishkaSlug.slugify(title) do
      {:ok, slug} ->
        ~r/[a-z0-9]+/
        |> Regex.scan(slug)
        |> Enum.take(@words)
        |> Enum.join("-")
        |> String.slice(0, @most)
        |> String.trim("-")

      _nothing ->
        ""
    end
  end

  defp words(_none), do: ""
end
