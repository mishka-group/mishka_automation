# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.StartedByText do
  @moduledoc """
  Who or what started a `MishkaAutomation.Run`, as #29's Started by column says it: "you, by hand"
  for the reader's own run, "<name>, by hand" for another person's, "<name> in <chat>" for a chat
  message, "the schedule", "a CMS event", and the name of a source, a webhook, a bot or a signal
  (`started_by_label`) or its kind's own words when it has none. It loads the person who started
  it, one query for the page's rows, and a master who started one is named as
  `MishkaAutomation.People` says (one more query, only when such a run is read).
  """

  use Ash.Resource.Calculation
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def load(_query, _opts, _context),
    do: [:started_by_kind, :started_by_label, :started_by_id, started_by: [:email, :name]]

  @impl true
  def calculate(runs, _opts, context) do
    me = context.actor && Map.get(context.actor, :id)
    names = MishkaAutomation.People.names(runs, :started_by, context.actor)
    Enum.zip_with(runs, names, &text(&1, me, &2))
  end

  @doc """
  The phrase of `run` for the reader whose id is `me`, from its `started_by_kind`,
  `started_by_label`, `started_by_id` and loaded `started_by` (with its `email` and `name`), or `name`, the
  person's name when the caller has it (`MishkaAutomation.People.names/3`). A list read
  across every site loads those and calls this, since the calculation's own load reads the run
  again in its site.
  """
  @spec text(map(), String.t() | nil, String.t() | nil) :: String.t()
  def text(run, me, name \\ nil)

  def text(%{started_by_kind: :person, started_by_id: id}, me, _name) when id != nil and id == me,
    do: gettext("you, by hand")

  def text(%{started_by_kind: :person} = run, _me, name),
    do: gettext("%{who}, by hand", who: name || who(run))

  def text(%{started_by_kind: :chat, started_by_label: chat} = run, _me, name)
      when is_binary(chat),
      do: gettext("%{who} in %{chat}", who: name || who(run), chat: chat)

  def text(run, _me, _name), do: what(run)

  defp what(%{started_by_kind: :schedule}), do: gettext("the schedule")
  defp what(%{started_by_kind: :event}), do: gettext("a CMS event")
  defp what(%{started_by_label: label}) when is_binary(label), do: label
  defp what(%{started_by_kind: :chat}), do: gettext("a chat message")
  defp what(%{started_by_kind: :webhook}), do: gettext("a webhook")
  defp what(%{started_by_kind: :bot}), do: gettext("a bot")
  defp what(%{started_by_kind: :signal}), do: gettext("a signal")
  defp what(%{started_by_kind: :workflow}), do: gettext("another workflow")
  defp what(_run), do: gettext("a trigger")

  defp who(%{started_by: %{email: email} = person}) when not is_nil(email),
    do: MishkaAutomation.People.display(person)

  defp who(_run), do: gettext("someone")
end
