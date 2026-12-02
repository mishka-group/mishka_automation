# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.StartedByText do
  @moduledoc """
  Who or what started a `MishkaAutomation.Run`, as #29's Started by column says it: "you, by hand"
  for the reader's own run, "<email>, by hand" for another person's, "<email> in <chat>" for a chat
  message, "the schedule", "a CMS event", and the name of a source, a webhook, a bot or a signal
  (`started_by_label`) or its kind's own words when it has none. It loads the person who started
  it, one query for the page's rows.
  """

  use Ash.Resource.Calculation
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def load(_query, _opts, _context),
    do: [:started_by_kind, :started_by_label, :started_by_id, started_by: [:email]]

  @impl true
  def calculate(runs, _opts, context) do
    me = context.actor && Map.get(context.actor, :id)
    Enum.map(runs, &text(&1, me))
  end

  @doc """
  The phrase of `run` for the reader whose id is `me`, from its `started_by_kind`,
  `started_by_label`, `started_by_id` and loaded `started_by` (with its `email`). A list read
  across every site loads those and calls this, since the calculation's own load reads the run
  again in its site.
  """
  @spec text(map(), String.t() | nil) :: String.t()
  def text(%{started_by_kind: :person, started_by_id: id}, me) when id != nil and id == me,
    do: gettext("you, by hand")

  def text(%{started_by_kind: :person} = run, _me),
    do: gettext("%{who}, by hand", who: who(run))

  def text(%{started_by_kind: :chat, started_by_label: chat} = run, _me) when is_binary(chat),
    do: gettext("%{who} in %{chat}", who: who(run), chat: chat)

  def text(%{started_by_kind: :schedule}, _me), do: gettext("the schedule")
  def text(%{started_by_kind: :event}, _me), do: gettext("a CMS event")
  def text(%{started_by_label: label}, _me) when is_binary(label), do: label
  def text(%{started_by_kind: :chat}, _me), do: gettext("a chat message")
  def text(%{started_by_kind: :webhook}, _me), do: gettext("a webhook")
  def text(%{started_by_kind: :bot}, _me), do: gettext("a bot")
  def text(%{started_by_kind: :signal}, _me), do: gettext("a signal")
  def text(_run, _me), do: gettext("a trigger")

  defp who(%{started_by: %{email: email}}) when not is_nil(email), do: to_string(email)
  defp who(_run), do: gettext("someone")
end
