# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeShareLog do
  @moduledoc """
  Keeps in a `MishkaAutomation.KnowledgeShareRequest`'s `past` what its other fields are about to
  lose, oldest first, for the history on the Sharing tab of its note:

    * `step: :undo`: the answer taken back (`approved` with its `scope`, or `kept_narrow`, who, when
      and why), then who undid it and when;
    * `step: :again`: the approval whose look-again date came, then that it came;
    * `step: :take_back`: who took the request back and when.

  No query of its own: it writes with the step's own update.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(%{data: request} = changeset, opts, context) do
    lines = opts |> Keyword.fetch!(:step) |> lines(request, context.actor)
    Changeset.force_change_attribute(changeset, :past, request.past ++ lines)
  end

  defp lines(:undo, request, actor), do: [answer(request), now("undone", actor)]
  defp lines(:again, request, _actor), do: [answer(request), now("again", nil)]
  defp lines(:take_back, _request, actor), do: [now("taken_back", actor)]

  defp answer(request) do
    line(%{
      "what" => Atom.to_string(request.state),
      "scope" => request.decided_scope && Atom.to_string(request.decided_scope),
      "why" => request.answer_reason,
      "by_id" => request.decided_by_id,
      "at" => request.decided_at && DateTime.to_iso8601(request.decided_at)
    })
  end

  defp now(what, actor) do
    line(%{
      "what" => what,
      "by_id" => actor && Map.get(actor, :id),
      "at" => DateTime.to_iso8601(DateTime.utc_now())
    })
  end

  defp line(fields), do: Map.reject(fields, fn {_key, value} -> is_nil(value) end)
end
