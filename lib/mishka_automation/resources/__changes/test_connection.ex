# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.TestConnection do
  @moduledoc """
  "Test it" of a `MishkaAutomation.Connection` (#72), the change of its `:test` and
  `:master_test`: the connection's own check, then what it found is kept.

    * A connection that is sent asks its own address once with `GET`, signed by its kind as a
      step's request would be (`MishkaAutomation.Resources.Actions.Sign.for_test/1`), through
      `MishkaAutomation.StepType.Net` (the same address checks, no redirects). A kind with a check
      of its own (`c:MishkaAutomation.ConnectionKind.check/2`) asks what it needs instead.
    * A connection that only checks what comes in (a webhook secret) sends nothing: its check is
      that its secret still opens.

  The request goes out before the transaction, never inside it. The result is kept twice: the
  connection's `refused_at` is set by a 401 or 403 and cleared by an answer that took the secret
  (`MishkaAutomation.Connection.Skips.verdict/1`: a 429, a 5xx and no answer are a `:failed` test
  that leaves it as it was and keeps when and why, `failed_at` and `failed_why`), `taken_at` is when
  the secret was last taken, its `last_used_at` is now, and the call is written as a `MishkaAutomation.ConnectionCall`
  (`source: :test`, with who pressed it), so it is on top of the page's Calls. The record answered
  carries what came back in its metadata `:test`: `%{outcome:, status:, ms:, message:}`, and so
  does the changeset's context (`:connection_test`), for the connection's history
  (`MishkaAutomation.Resources.Changes.ConnectionHistory`).

  A paused connection is not tested: the action is refused with the sentence a person reads, and
  so is one whose secret cannot be opened or whose kind no plugin knows.

  On a create (`on_save: true`) it runs only when the `check` argument is true ("Connect" on the
  Templates page, #34): the new connection is tested as it would be saved, before the
  transaction. When it answers, it is saved and the test kept as above; when it is refused or
  nothing comes back, nothing is saved and the save is refused under the secret with "The check
  failed: " and what the service said.

  On an update (`on_replace: true`) it runs only when the `check` argument is true and a new secret
  was typed ("Seal it and test" in Replace the secret, #72): the connection is tested with the new
  secret as it will be saved, before the transaction, and the secret is saved whatever the test
  says, since it is what the person gave; the test is kept as above (a 401 or 403 marks it
  refused), so the history holds `secret_replaced` and then `tested`. A connection that is paused
  is not tested.

  "Test it after saving" (the connection's `test_after_save`) tests it on every create and update
  where no `check` asked for the stricter test above: as it will be saved, before the transaction,
  and kept whatever it says, as a replaced secret's test is. A paused connection is not tested.

  With `trial: true` (the engine's `:try_again`, ADR 0020) it is the test "Test it" makes, by
  nobody, of a connection that workflows skip their runs for; a test that could not be sent
  changes nothing and refuses nothing.

  ## Telemetry

    * `[:mishka_cms, :automation_connection, :tested]` after a test, with the measurement `:ms`
      and the metadata `:site_id`, `:connection_id` and `:outcome`; `:connection_id` is nil for a
      check on save that failed, as nothing was saved.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidArgument
  alias MishkaAutomation.{Connection, ConnectionCall, Plugins}
  alias MishkaAutomation.Connection.Skips
  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.StepType.Net

  @tested [:mishka_cms, :automation_connection, :tested]
  @engine %{private: %{ash_oban?: true}}

  @doc "The telemetry event of a test, see the moduledoc."
  @spec tested_event() :: [atom()]
  def tested_event, do: @tested

  @impl true
  def change(changeset, opts, context) do
    after_save? = Changeset.get_attribute(changeset, :test_after_save) == true

    case {mode(opts), Changeset.get_argument(changeset, :check), after_save?} do
      {:on_save, true, _after_save?} ->
        Changeset.before_transaction(changeset, &on_save(&1, context.actor))

      {:test, _check, _after_save?} ->
        Changeset.before_transaction(changeset, &check(&1, context.actor))

      {:trial, _check, _after_save?} ->
        Changeset.before_transaction(changeset, &trial/1)

      {_on_write, _check, true} ->
        Changeset.before_transaction(changeset, &after_save(&1, context.actor))

      {:on_replace, true, false} ->
        Changeset.before_transaction(changeset, &on_replace(&1, context.actor))

      {_on_write, _unchecked, false} ->
        changeset
    end
  end

  defp mode(opts) do
    cond do
      opts[:on_save] -> :on_save
      opts[:on_replace] -> :on_replace
      opts[:trial] -> :trial
      true -> :test
    end
  end

  # A new connection checked on save: tested as it would be saved, and kept only when it passed.
  defp on_save(%Changeset{valid?: false} = changeset, _actor), do: changeset

  defp on_save(changeset, actor) do
    {:ok, connection} = Changeset.apply_attributes(changeset)

    case tried(%{connection | health: :ok}) do
      {:ok, %{outcome: :answered} = test} ->
        kept(changeset, actor, test)

      {:ok, test} ->
        tested(%{connection | id: nil, site_id: changeset.tenant}, test)
        failed(changeset, failed_text(test))

      {:error, sentence} ->
        failed(changeset, sentence)
    end
  end

  # A new secret checked once it is sealed: tested as it will be saved, and kept whatever the
  # test says, since it is what the person gave. Nothing is tested without a new secret, or when
  # the connection is (or stays) paused.
  defp on_replace(%Changeset{valid?: false} = changeset, _actor), do: changeset

  defp on_replace(changeset, actor) do
    {:ok, connection} = Changeset.apply_attributes(changeset)

    case {Changeset.changing_attribute?(changeset, :sealed_secret), connection.paused_at} do
      {true, nil} -> kept(changeset, actor, replaced_test(%{connection | health: :ok}))
      _untested -> changeset
    end
  end

  defp after_save(%Changeset{valid?: false} = changeset, _actor), do: changeset

  defp after_save(changeset, actor) do
    {:ok, connection} = Changeset.apply_attributes(changeset)

    case connection.paused_at do
      nil -> kept(changeset, actor, replaced_test(%{connection | health: :ok}))
      _paused -> changeset
    end
  end

  defp replaced_test(connection) do
    case tried(connection) do
      {:ok, test} -> test
      {:error, sentence} -> %{outcome: :failed, status: nil, ms: nil, message: sentence}
    end
  end

  defp failed_text(%{outcome: :refused, status: status}),
    do:
      plain(
        "default",
        gettext_noop(
          "The check failed: the service answered {$status} and does not take this secret."
        ),
        status: status
      )

  defp failed_text(%{message: message}),
    do: plain("default", gettext_noop("The check failed: {$why}"), why: message)

  defp failed(changeset, sentence),
    do:
      Changeset.add_error(changeset, InvalidArgument.exception(field: :secret, message: sentence))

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

  # The engine's trial of a connection that skips runs: kept like a test by nobody, and a test
  # that sent nothing changes nothing.
  defp trial(%Changeset{data: connection} = changeset) do
    connection = Ash.load!(connection, :health, authorize?: false, lazy?: true)

    case tried(connection) do
      {:ok, test} -> kept(changeset, nil, test)
      {:error, _sentence} -> changeset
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

      {:ok, signed} ->
        started = System.monotonic_time(:millisecond)
        found = connection |> own_check() |> asked(connection, signed)
        {:ok, Map.put(found, :ms, System.monotonic_time(:millisecond) - started)}

      # It was saved before https was asked for: its test fails and says so.
      {:error, :in_the_clear, sentence} ->
        {:ok, %{outcome: :failed, status: nil, ms: nil, message: sentence}}

      {:error, _why, sentence} ->
        {:error, sentence}
    end
  end

  # The kind, when it brings a check of its own.
  defp own_check(%Connection{kind: key}) do
    with {:ok, kind} <- Plugins.fetch(:connection_kinds, key),
         true <- Code.ensure_loaded?(kind) and function_exported?(kind, :check, 2) do
      kind
    else
      _one_request -> nil
    end
  end

  defp asked(nil, connection, %{url: url, attach: attach}) do
    result(
      Net.request(%{
        method: "GET",
        url: url,
        attach: attach,
        timeout_ms: 10_000,
        site_id: connection.site_id
      })
    )
  end

  defp asked(kind, connection, %{attach: attach}),
    do: kind.check(%{connection | sealed_secret: nil}, attach)

  defp result({:ok, %{status: status}}) do
    {outcome, message} = heard(Skips.verdict(status), status)
    %{outcome: outcome, status: status, message: message}
  end

  defp result({why, reason}) when why in [:refused, :error],
    do: %{outcome: :failed, status: nil, message: String.slice(reason, 0, 500)}

  defp heard(:taken, _status), do: {:answered, nil}
  defp heard(:refused, status), do: {:refused, refused_text(status)}

  defp heard(:unknown, status),
    do:
      {:failed,
       plain(
         "default",
         gettext_noop(
           "It answered {$status}, which says nothing about the secret. Try again in a while."
         ),
         status: status
       )}

  defp refused_text(status),
    do:
      plain(
        "default",
        gettext_noop("Refused again: {$status}. The other side does not take its secret."),
        status: status
      )

  defp kept(changeset, actor, test) do
    changeset
    |> Changeset.set_context(%{connection_test: test})
    |> Changeset.force_change_attribute(:last_used_at, used_at(changeset))
    |> ended(test)
    |> Changeset.after_action(fn _changeset, connection ->
      record!(connection, test, actor)
      tested(connection, test)
      {:ok, Ash.Resource.put_metadata(connection, :test, test)}
    end)
  end

  # A test made as the connection is created is no use of it yet: it has the row's own time.
  defp used_at(%{action_type: :create} = changeset),
    do: Changeset.get_attribute(changeset, :inserted_at) || DateTime.utc_now()

  defp used_at(_changeset), do: DateTime.utc_now()

  # What its health reads. No answer says nothing about the secret, so a refusal stays.
  defp ended(changeset, %{outcome: outcome, message: message}) do
    now = DateTime.utc_now()
    none = %{failed_at: nil, failed_why: nil}

    changes =
      case outcome do
        :answered -> Map.merge(none, %{taken_at: now, refused_at: nil})
        :refused -> Map.put(none, :refused_at, now)
        :failed -> %{failed_at: now, failed_why: message && String.slice(message, 0, 500)}
      end

    Changeset.force_change_attributes(changeset, changes)
  end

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
