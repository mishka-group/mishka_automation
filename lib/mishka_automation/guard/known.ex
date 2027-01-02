# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.Known do
  @moduledoc """
  Whether a writer is one a person of the site knows at a door (#392): a row of `MishkaAutomation.GuardWriter`, kept in
  memory so a message asks no query for it. Knowing somebody lifts their day's number (`known_day`) and takes their
  new account as old. It never takes the mark off their words: a reader still reads them first.

  A server reads the writers of a door once a day, at the first message of the day that names a writer, into the table of
  `MishkaAutomation.Guard.Counts`. One added or taken away is told to every server, which reads them again
  (`changed/1`).
  """

  require Ash.Query

  alias MishkaAutomation.Guard.Counts
  alias MishkaAutomation.{GuardWriter, SiteClock}

  @table Counts
  @topic "automation:guard:known"

  @doc "The topic on which every server hears that the writers of a door changed."
  @spec topic() :: String.t()
  def topic, do: @topic

  @doc "Whether the writer of the hash `writer` is known at the door of the trigger `trigger_id`."
  @spec known?(String.t(), String.t(), String.t()) :: boolean()
  def known?(site_id, trigger_id, writer) do
    day = SiteClock.today(site_id)

    case :ets.lookup(@table, {:writers, trigger_id}) do
      [{_key, ^day}] -> :ok
      _not_today -> read(site_id, trigger_id, day)
    end

    :ets.member(@table, {:writer, trigger_id, writer})
  end

  defp read(site_id, trigger_id, day) do
    writers =
      GuardWriter
      |> Ash.Query.filter(trigger_id == ^trigger_id)
      |> Ash.Query.select([:writer])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Enum.map(&{{:writer, trigger_id, &1.writer}, true})

    forget(trigger_id)
    :ets.insert(@table, [{{:writers, trigger_id}, day} | writers])
  end

  @doc "The writers of the door of `trigger_id` changed: every server reads them again."
  @spec changed(String.t()) :: :ok
  def changed(trigger_id) do
    forget(trigger_id)
    Phoenix.PubSub.broadcast(MishkaCmsCore.PubSub, @topic, {:known_writers, trigger_id})
  end

  @doc "This server forgets the writers of the door of `trigger_id`."
  @spec forget(String.t()) :: :ok
  def forget(trigger_id) do
    :ets.delete(@table, {:writers, trigger_id})
    :ets.match_delete(@table, {{:writer, trigger_id, :_}, :_})
    :ok
  end
end
