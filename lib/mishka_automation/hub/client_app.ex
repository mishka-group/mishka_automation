# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ClientApp do
  @moduledoc """
  The app an agent says it is, kept on its key or sign-in (`MishkaAutomation.HubClient`'s `app`),
  so a card it raises can say "Claude Code" and not only the key's name.

  An MCP client names itself in `clientInfo`: in the `params` of `initialize`, and in
  `params._meta["io.modelcontextprotocol/clientInfo"]` of any request of the 2026-07-28 version.
  `note/2` reads it from one message the door already took (`MishkaAutomation.Hub.Message`) and
  writes the app's label, in one update and no read, only when it differs from the one kept, so a
  client that keeps its name costs no write at all, and a message that names no app costs nothing.

  The label is the one of the agents the "Connect an agent" guides list (`"hub:connect"`,
  `MishkaAutomation.Hub.Connect.agents/0`) whose key the name spells (`claude-code` and
  `claude_code` both match `Claude Code`), else the client's own `title`, else its `name`.
  """

  require Ash.Query
  require Logger

  alias MishkaAutomation.Hub.{Caller, Connect}
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.HubClient
  alias MishkaAutomation.Tools.Handed

  @meta "io.modelcontextprotocol/clientInfo"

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
      nil -> own(info)
    end
    |> String.slice(0, 80)
  end

  def label(_info), do: nil

  # The client's own words: on one line, with no letter nobody sees.
  defp own(%{"title" => "" <> title}) when title != "", do: Handed.clean(title)
  defp own(%{"name" => name}), do: Handed.clean(name)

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
