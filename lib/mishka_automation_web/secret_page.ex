# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SecretPage do
  @moduledoc """
  A page a key or a secret is typed on: an error of it leaves nothing that was typed in the log.

      on_mount(MishkaAutomationWeb.SecretPage)

  When a LiveView crashes, OTP reports its last message (the event's params) and its state (its
  forms), and an exception's own text or a call's arguments may repeat a value too. A key that is
  only being typed is known to nobody, so it cannot be cut out by its value as
  `MishkaAutomation.AI.Auth` cuts the key of a call in flight. Instead the page's process is marked
  in its `:logger` metadata, and a primary `:logger` filter (`log_filter/2`) writes each of its
  error events again from what holds no value: the page, the exception's name and the stacktrace
  with arities, or, for an error the page lived through (a plugin that raised), the function that
  logged it. The event's `crash_reason`, which error trackers read, is written the same way.

  The filter is a map match for every other event of the node. `:logger` drops a filter that
  raised, so each page that opens adds it again when it is missing.

  Two things are outside it. A task the page starts is a process of its own, so a page gives it
  nothing that was typed: a save runs in the page's process. And a supervisor's own report of the page's exit is off in Elixir unless the host sets
  `handle_sasl_reports: true`.

  The events of such a page are not logged either: `log: false`, on the page itself.
  """

  import Phoenix.LiveView, only: [connected?: 1]

  alias MishkaAutomation.Helpers.LogFilter

  @levels [:error, :critical, :alert, :emergency]

  @doc "The `on_mount` hook: marks the page's process once it is connected."
  @spec on_mount(:default, map() | :not_mounted_at_router, map(), Phoenix.LiveView.Socket.t()) ::
          {:cont, Phoenix.LiveView.Socket.t()}
  def on_mount(:default, _params, _session, socket) do
    if connected?(socket), do: marked(socket.view)
    {:cont, socket}
  end

  defp marked(view) do
    :ok = LogFilter.ensure(__MODULE__, {&__MODULE__.log_filter/2, nil})
    :logger.update_process_metadata(%{mishka_automation_secret_page: inspect(view)})
  end

  @doc """
  The primary `:logger` filter: an error event of a marked page written again with no value in it,
  every other event as it is.
  """
  @spec log_filter(:logger.log_event(), term()) :: :logger.log_event()
  def log_filter(
        %{level: level, meta: %{mishka_automation_secret_page: page} = meta} = event,
        _config
      )
      when level in @levels do
    {name, stacktrace} = event |> reason() |> named(meta)

    error = %RuntimeError{
      message:
        "#{name} in #{page}. Its text, last message and state are left out: a key or a secret is typed on this page."
    }

    %{
      event
      | msg: {:string, Exception.format(:error, error, stacktrace)},
        meta: Map.put(meta, :crash_reason, {error, stacktrace})
    }
  end

  def log_filter(event, _config), do: event

  # Elixir's translator has put the reason in `crash_reason`; a report it has not read holds it.
  defp reason(%{meta: %{crash_reason: reason}}), do: reason
  defp reason(%{msg: {:report, %{reason: reason}}}), do: reason
  defp reason(_event), do: nil

  defp named({reason, stacktrace}, _meta) when is_list(stacktrace),
    do: {name(reason), Enum.flat_map(stacktrace, &frame/1)}

  defp named(nil, %{mfa: {module, function, arity}} = meta),
    do:
      {"An error logged by #{Exception.format_mfa(module, function, arity)}",
       [{module, function, arity, meta |> Map.take([:file, :line]) |> Map.to_list()}]}

  defp named(reason, _meta), do: {name(reason), []}

  # Erlang's own errors (`{:badmatch, value}`) named as Elixir names them.
  defp name(reason) do
    case Exception.normalize(:error, reason) do
      %ErlangError{} -> "A crash"
      %module{} -> inspect(module)
    end
  end

  defp frame({module, function, arity, location}),
    do: [{module, function, arity(arity), place(location)}]

  defp frame({function, arity, location}), do: [{function, arity(arity), place(location)}]
  defp frame(_other), do: []

  defp arity(arguments) when is_list(arguments), do: length(arguments)
  defp arity(arity), do: arity

  defp place(location) when is_list(location), do: Keyword.take(location, [:file, :line])
  defp place(_location), do: []
end
