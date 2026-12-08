# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.Sign do
  @moduledoc """
  The `:sign` action of `MishkaAutomation.Connection`, and the one place a connection's secret is
  sealed and opened.

    * `seal/1` seals a secret with the core's `MishkaCmsCore.Settings.seal/2`, the way a `:secret`
      setting is kept, under the connections' own purpose
      (`MishkaAutomation.Resources.Changes.ConnectionSetup` calls it). Rotating `secret_key_base`
      makes saved secrets unreadable; they are typed again.
    * The action is run by a step while it runs, and only then (`MishkaAutomation.sign_connection/4`):
      it finds the run's connection by its `name`, checks it may be used (not paused, not ended, of
      a kind that is sent, the request going to its own host) and answers `%{url:, attach:,
      connection:, workflow_id:}`: the request's address and a function that signs the step's `Req.Request`
      with the kind's `attach/3` (`MishkaAutomation.ConnectionKind`). The secret stays inside that
      function, for that one request; it is never written to a row, a line or a page. A refusal is an
      `Ash.Error.Invalid` whose message is the sentence a person reads.

  A sandbox run never reaches it: `MishkaAutomation.Engine.Sandbox` answers in place of a step
  with an outside effect, so a recorded call opens no secret.

  ## Telemetry

    * `[:mishka_cms, :automation_connection, :opened]` each time a step opens a secret, with
      `:site_id`, `:run_id` and `:connection` (its name, never the secret).
    * `[:mishka_cms, :automation_connection, :refused]` when it refuses, with `:site_id`,
      `:run_id`, `:connection` and `:why` (`:missing`, `:paused`, `:ended`, `:not_sent`,
      `:other_host`, `:unreadable`).
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Error.Action.InvalidArgument
  alias MishkaAutomation.{Connection, Plugins, Run}

  @salt "mishka automation connection"

  @doc "`secret` sealed for a connection's row (`MishkaCmsCore.Settings.seal/2`, under its own purpose)."
  @spec seal(String.t()) :: String.t()
  def seal(secret) when is_binary(secret), do: MishkaCmsCore.Settings.seal(secret, @salt)

  @impl Ash.Resource.Actions.Implementation
  def run(%{arguments: %{run_id: run_id, name: name} = arguments}, _opts, _context) do
    {:ok, run} = Ash.get(Run, run_id, action: :read_any, authorize?: false)
    meta = %{site_id: run.site_id, run_id: run_id, connection: name}

    with {:ok, connection} <- found(run.site_id, name),
         {:ok, kind} <- usable(connection),
         {:ok, address} <- address(connection, arguments[:url]),
         {:ok, secret} <- opened(connection) do
      :telemetry.execute([:mishka_cms, :automation_connection, :opened], %{}, meta)
      settings = settings(kind, connection)
      attach = &kind.attach(&1, settings, secret)

      {:ok, %{url: address, attach: attach, connection: connection, workflow_id: run.workflow_id}}
    else
      {:error, why, sentence} ->
        :telemetry.execute(
          [:mishka_cms, :automation_connection, :refused],
          %{},
          Map.put(meta, :why, why)
        )

        {:error, InvalidArgument.exception(field: :name, message: sentence)}
    end
  end

  @doc """
  The request a test of `connection` sends (`MishkaAutomation.Resources.Changes.TestConnection`):
  its own address, signed by its kind, as a step's would be. `{:ok, :not_sent}` for a kind that
  only checks what comes in, once its secret opens. `connection` carries its `health`.
  """
  @spec for_test(Connection.t()) ::
          {:ok, %{url: String.t(), attach: (Req.Request.t() -> Req.Request.t())}}
          | {:ok, :not_sent}
          | {:error, atom(), String.t()}
  def for_test(%Connection{} = connection) do
    with {:ok, secret} <- opened(connection),
         {:ok, kind} <- usable(connection) do
      settings = settings(kind, connection)
      {:ok, %{url: connection.base_url, attach: &kind.attach(&1, settings, secret)}}
    else
      {:error, :not_sent, _sentence} -> {:ok, :not_sent}
      {:error, why, sentence} -> {:error, why, sentence}
    end
  end

  defp found(site_id, name) do
    Connection
    |> Ash.Query.filter(name == ^name)
    |> Ash.Query.load(:health)
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %Connection{} = connection} ->
        {:ok, connection}

      _none ->
        {:error, :missing,
         gettext(~s(The connection "%{name}" is not on this site any more.), name: name)}
    end
  end

  defp usable(%Connection{health: :paused} = connection),
    do:
      {:error, :paused,
       gettext(~s(The connection "%{name}" is paused.), name: to_string(connection.name))}

  defp usable(%Connection{health: :ended} = connection),
    do:
      {:error, :ended,
       gettext(~s(The connection "%{name}" has ended.), name: to_string(connection.name))}

  defp usable(%Connection{kind: key} = connection) do
    name = to_string(connection.name)

    case Plugins.fetch(:connection_kinds, key) do
      {:ok, kind} ->
        sent(kind, Plugins.values(kind).sends?, name)

      :error ->
        {:error, :not_sent,
         gettext(~s(The connection "%{name}" signs in a way no plugin knows now.), name: name)}
    end
  end

  defp sent(kind, true, _name), do: {:ok, kind}

  defp sent(_kind, false, name),
    do:
      {:error, :not_sent,
       gettext(~s(The connection "%{name}" checks what comes in; a step cannot send it.),
         name: name
       )}

  defp address(%Connection{base_url: base} = connection, url) do
    base_uri = URI.parse(base)

    full =
      case url do
        blank when blank in [nil, ""] -> base
        "/" <> _path -> base <> url
        other -> other
      end

    case URI.parse(full) do
      %URI{scheme: scheme, host: host, port: port}
      when scheme == base_uri.scheme and host == base_uri.host and port == base_uri.port ->
        {:ok, full}

      _elsewhere ->
        {:error, :other_host,
         gettext(~s(The connection "%{name}" may be sent only to %{host}.),
           name: to_string(connection.name),
           host: base_uri.host
         )}
    end
  end

  defp opened(%Connection{sealed_secret: sealed} = connection) do
    case MishkaCmsCore.Settings.open(sealed, @salt) do
      secret when is_binary(secret) ->
        {:ok, secret}

      _unreadable ->
        {:error, :unreadable,
         gettext(
           ~s(The secret of "%{name}" cannot be opened: the server's key changed. Type it again in Settings.),
           name: to_string(connection.name)
         )}
    end
  end

  defp settings(kind, connection) do
    case Plugins.values(kind).settings do
      nil ->
        nil

      module ->
        {:ok, built} = module.builder(connection.options)
        built
    end
  end
end
