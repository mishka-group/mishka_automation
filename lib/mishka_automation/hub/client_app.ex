# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ClientApp do
  @moduledoc """
  The app an agent says it is, so a card it raises can say "Claude Code" and not only the key's name.

  ## The app of a call

  Several agents may share a key, so a call has the app of its own session (`named/3`), never the one
  another session of the key gave: the one the message itself names, else the one its session began
  with. The hub keeps no session. The id it gives with the answer to `initialize` holds the app
  (`session/1`), signed for that key, and a client sends it back with every later request. An
  `initialize` that names no app, or that the door refused, gives no such id, and the calls after it
  have no app: their card says the key alone.

  ## The app on the key's page

  `MishkaAutomation.HubClient`'s `app` is the last one an agent with the key said (`note/2`), for the
  key's page alone.

  An MCP client names itself in `clientInfo`: in the `params` of `initialize`, and in
  `params._meta["io.modelcontextprotocol/clientInfo"]` of any request of the 2026-07-28 version.
  `note/2` reads it from one message the door already took (`MishkaAutomation.Hub.Message`) and
  writes the app's label, in one update and no read, only when it differs from the one kept, so a
  client that keeps its name costs no write at all, and a message that names no app costs nothing.

  The label is the one of the agents the "Connect an agent" guides list (`"hub:connect"`,
  `MishkaAutomation.Hub.Connect.agents/0`) whose key the name spells (`claude-code` and
  `claude_code` both match `Claude Code`), else the client's own `title`, else its `name`, as a card
  may show it (`MishkaAutomation.Hub.Asked.own_name/1`).
  """

  require Ash.Query
  require Logger

  alias MishkaAutomation.Hub.{Asked, Caller, Connect}
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.HubClient

  @meta "io.modelcontextprotocol/clientInfo"
  @salt "mishka automation hub session "

  @doc """
  Keeps on `caller`'s key or sign-in the app `message` names, when it names one other than the
  kept one; `:ok` either way. A write that fails logs one warning and the call goes on.
  """
  @spec note(Caller.t(), map()) :: :ok
  def note(%Caller{client_id: id, client_app: kept, site_id: site_id}, message)
      when is_binary(id) and is_map(message) do
    case message |> info() |> label() do
      nil -> :ok
      ^kept -> :ok
      app -> write(id, site_id, app)
    end
  end

  def note(_caller, _message), do: :ok

  @doc """
  `caller` with the app of the session `message` came in, `session` being the `mcp-session-id` it
  carries: nil when that session named none. An `initialize` begins a session, so it has only the app
  it names itself.
  """
  @spec named(Caller.t(), map(), String.t() | nil) :: Caller.t()
  def named(%Caller{} = caller, message, session) when is_map(message),
    do: %{
      caller
      | client_app: message |> info() |> label() || begun_with(caller, message, session)
    }

  @doc """
  The id of the session `caller` begins (`named/3`): it holds the caller's app, signed for its key or
  sign-in; nil when it named none.
  """
  @spec session(Caller.t()) :: String.t() | nil
  def session(%Caller{client_id: id, client_app: app}) when is_binary(id) and is_binary(app),
    do: Phoenix.Token.sign(endpoint(), @salt <> id, {Ash.UUIDv7.generate(), app})

  def session(_caller), do: nil

  defp begun_with(_caller, %{"method" => "initialize"}, _session), do: nil

  defp begun_with(%{client_id: id}, _message, session)
       when is_binary(id) and is_binary(session) do
    case Phoenix.Token.verify(endpoint(), @salt <> id, session, max_age: :infinity) do
      {:ok, {_session, app}} -> app
      {:error, _not_ours} -> nil
    end
  end

  defp begun_with(_caller, _message, _session), do: nil

  defp endpoint, do: Application.fetch_env!(:mishka_cms_core, :endpoint)

  @doc """
  The label a person reads for a `clientInfo` map, as the moduledoc says; nil for no name:
  `%{"name" => "my-agent", "title" => "My Agent"}` reads "My Agent".
  """
  @spec label(map() | nil) :: String.t() | nil
  def label(%{"name" => "" <> name} = info) when name != "" do
    key = name |> String.downcase() |> String.replace("-", "_")

    Connect.agents()
    |> Enum.find(&(&1.key == key))
    |> case do
      %Connect{label: label} -> Gettext.dgettext(MishkaCmsCore.Gettext, "default", label)
      nil -> Asked.own_name(info["title"]) || Asked.own_name(name)
    end
  end

  def label(_info), do: nil

  defp info(%{"method" => "initialize", "params" => %{"clientInfo" => info}}), do: info
  defp info(%{"params" => %{"_meta" => %{@meta => info}}}), do: info
  defp info(_message), do: nil

  defp write(id, site_id, app) do
    HubClient
    |> Ash.Query.filter(id == ^id)
    |> Ash.bulk_update(:note_app, %{app: app},
      tenant: site_id,
      authorize?: false,
      strategy: :atomic,
      return_errors?: true
    )
    |> case do
      %Ash.BulkResult{status: :success} ->
        :ok

      %Ash.BulkResult{errors: errors} ->
        Logger.warning(
          "[MishkaAutomation.Hub] could not keep a client's app: #{Raised.kinds(errors)}"
        )

        :ok
    end
  end
end
