# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.TestConnection do
  @moduledoc """
  "Test it" of a `MishkaAutomation.Connection` (#72), the change of its `:test` and
  `:master_test`: the connection's own check, then what it found is kept.

    * A connection that is sent asks its own address once with `GET`, signed by its kind as a
      step's request would be (`MishkaAutomation.Resources.Actions.Sign.for_test/1`), through
      `MishkaAutomation.StepType.Net` (the same address checks, no redirects).
    * A connection that only checks what comes in (a webhook secret) sends nothing: its check is
      that its secret still opens.

  The request goes out before the transaction, never inside it. The result is kept twice: the
  connection's `refused_at` is set by a 401 or 403 and cleared by any other answer (a call that got
  no answer leaves it as it was), and the call is written as a `MishkaAutomation.ConnectionCall`
  (`source: :test`, with who pressed it), so it is on top of the page's Calls. The record answered
  carries what came back in its metadata `:test`: `%{outcome:, status:, ms:, message:}`, and so
  does the changeset's context (`:connection_test`), for the connection's history
  (`MishkaAutomation.Resources.Changes.ConnectionHistory`).

  A paused connection is not tested: the action is refused with the sentence a person reads, and
  so is one whose secret cannot be opened or whose kind no plugin knows.

  ## Telemetry

    * `[:mishka_cms, :automation_connection, :tested]` after a test, with the measurement `:ms`
      and the metadata `:site_id`, `:connection_id` and `:outcome`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.{Connection, ConnectionCall}
  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.StepType.Net

  @tested [:mishka_cms, :automation_connection, :tested]
  @engine %{private: %{ash_oban?: true}}

  @doc "The telemetry event of a test, see the moduledoc."
  @spec tested_event() :: [atom()]
  def tested_event, do: @tested

  @impl true
  def change(changeset, _opts, context),
    do: Changeset.before_transaction(changeset, &check(&1, context.actor))

  defp check(%Changeset{data: %Connection{paused_at: paused}} = changeset, _actor)
       when not is_nil(paused),
       do: refuse(changeset, gettext("It is paused. Resume it first, then test it."))

  defp check(%Changeset{data: connection} = changeset, actor) do
    connection = Ash.load!(connection, :health, authorize?: false, lazy?: true)

    case tried(connection) do
      {:ok, test} -> kept(changeset, actor, test)
      {:error, sentence} -> refuse(changeset, sentence)
    end
  end

  defp tried(connection) do
    case Sign.for_test(connection) do
      {:ok, :not_sent} ->
        {:ok,
         %{
           outcome: :answered,
           status: nil,
           ms: nil,
           message: gettext("Its secret opens. It only checks what arrives, so nothing was sent.")
         }}

      {:ok, %{url: url, attach: attach}} ->
        started = System.monotonic_time(:millisecond)
        answer = Net.request(%{method: "GET", url: url, attach: attach, timeout_ms: 10_000})
        ms = System.monotonic_time(:millisecond) - started
        {:ok, result(answer, ms)}

      {:error, _why, sentence} ->
        {:error, sentence}
    end
  end

  defp result({:ok, %{status: status}}, ms) when status in [401, 403],
    do: %{outcome: :refused, status: status, ms: ms, message: refused_text(status)}

  defp result({:ok, %{status: status}}, ms),
    do: %{outcome: :answered, status: status, ms: ms, message: nil}

  defp result({:error, reason}, ms),
    do: %{outcome: :failed, status: nil, ms: ms, message: String.slice(reason, 0, 500)}

  defp refused_text(status),
    do:
      gettext("Refused again: %{status}. The other side does not take its secret.",
        status: status
      )

  defp kept(changeset, actor, test) do
    changeset
    |> Changeset.set_context(%{connection_test: test})
    |> refused(test.outcome)
    |> Changeset.after_action(fn _changeset, connection ->
      record!(connection, test, actor)
      tested(connection, test)
      {:ok, Ash.Resource.put_metadata(connection, :test, test)}
    end)
  end

  defp refused(changeset, :refused),
    do: Changeset.force_change_attribute(changeset, :refused_at, DateTime.utc_now())

  defp refused(changeset, :answered),
    do: Changeset.force_change_attribute(changeset, :refused_at, nil)

  defp refused(changeset, :failed), do: changeset

  defp record!(connection, test, actor) do
    ConnectionCall
    |> Changeset.for_create(
      :record,
      %{
        connection_id: connection.id,
        by_id: actor && actor.id,
        source: :test,
        method: (connection.base_url && "GET") || nil,
        path: path(connection.base_url),
        status: test.status,
        outcome: test.outcome,
        ms: test.ms,
        message: test.message
      },
      tenant: connection.site_id,
      context: @engine
    )
    |> Ash.create!()
  end

  defp tested(connection, test) do
    :telemetry.execute(@tested, %{ms: test.ms || 0}, %{
      site_id: connection.site_id,
      connection_id: connection.id,
      outcome: test.outcome
    })
  end

  defp path(nil), do: nil
  defp path(url), do: (URI.parse(url).path || "/") |> String.slice(0, 300)

  defp refuse(changeset, sentence),
    do: Changeset.add_error(changeset, field: :paused, message: sentence)
end
