# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.KnowledgeShareRead do
  @moduledoc """
  What a `MishkaAutomation.KnowledgeShareRequest` says to the person who reads it, by the rule of its
  card (`MishkaAutomation.Decisions.Audience`), in the request's own query:

    * `says: :title`, the title of its note for who reads the note itself or, while the request
      waits, its card; nil for anyone else, so a filter or a sort by it tells them nothing;
    * `says: :decidable`, whether they may approve it or keep it narrow now.

  A read with no actor is said neither.

      calculate :note_title, :string, {MishkaAutomation.Resources.Calculations.KnowledgeShareRead, says: :title}
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Decisions.Audience

  @impl true
  def init(opts) do
    case opts[:says] in [:title, :decidable] do
      true -> {:ok, opts}
      false -> {:error, "KnowledgeShareRead needs `says:`, `:title` or `:decidable`."}
    end
  end

  @impl true
  def expression(opts, %{actor: %{id: id, site_id: _site} = actor}) when is_binary(id) do
    %{person_id: id, person_site_id: site_id} = Audience.args(actor)
    said(opts[:says], Audience.person(id, site_id))
  end

  def expression(opts, _context) do
    case opts[:says] do
      :title -> expr(type(nil, :string))
      :decidable -> expr(false)
    end
  end

  defp said(:title, person) do
    expr(
      if exists(card, ^Audience.reads_share(person)) do
        title_of_note
      end
    )
  end

  defp said(:decidable, person),
    do: expr(exists(card, state == :open and ^Audience.decides_share(person)))
end
