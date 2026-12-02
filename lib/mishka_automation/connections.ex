# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Connections do
  @moduledoc """
  The one place a connection's secret is sealed and opened (`MishkaAutomation.Connection`).

    * `seal/1` seals a secret with the endpoint's `secret_key_base` (`Phoenix.Token.encrypt/4`),
      the way the core seals a `:secret` setting (`MishkaCmsCore.Settings`). Rotating
      `secret_key_base` makes saved secrets unreadable; they are typed again.
    * `sign/3` is called by a step while it runs, and only then: it finds the run's connection by
      its name, checks it may be used (not paused, not ended, of a kind that is sent, the request
      going to its own host) and answers the request's address and the headers its kind adds. What
      it answers goes on that one request; it is never written to a row, a line or a page.
    * `used/2` writes down, after the request, when it was used and whether the other side
      refused it (401 or 403), which the Settings part shows as its health.

  A sandbox run never reaches `sign/3`: `MishkaAutomation.Engine.Sandbox` answers in place of a
  step with an outside effect, so a recorded call opens no secret.

  ## Telemetry

    * `[:mishka_cms, :automation_connection, :opened]` each time a step opens a secret, with
      `:site_id`, `:run_id` and `:connection` (its name, never the secret).
    * `[:mishka_cms, :automation_connection, :refused]` when `sign/3` refuses, with `:site_id`,
      `:run_id`, `:connection` and `:why` (`:missing`, `:paused`, `:ended`, `:not_sent`,
      `:other_host`, `:unreadable`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Connection, Plugins, Run}

  @salt "mishka automation connection"

  @typedoc "What a step sends with a connection: the full address and the headers its kind adds."
  @type signed :: %{url: String.t(), headers: %{optional(String.t()) => String.t()}}

  @doc false
  @spec seal(String.t()) :: String.t()
  def seal(secret) when is_binary(secret), do: Phoenix.Token.encrypt(endpoint(), @salt, secret)

  @doc """
  The names of the connections of `site_id` a step may send, for the builder's picker, as
  `{name, name}`; read as `actor`.
  """
  @spec choices(String.t() | nil, map() | nil) :: [{String.t(), String.t()}]
  def choices(nil, _actor), do: []

  def choices(site_id, actor) do
    sent = for info <- Plugins.infos(:connection_kinds), info.module.sends?(), do: info.key

    Connection
    |> Ash.Query.filter(kind in ^sent)
    |> Ash.Query.sort(name: :asc)
    |> Ash.Query.select([:name])
    |> Ash.read!(tenant: site_id, actor: actor)
    |> Enum.map(&{to_string(&1.name), to_string(&1.name)})
  end

  @doc """
  The address and headers of a request a step of the run `run_id` sends with the connection
  `name` to `url` (a full address on the connection's host, or a path under its `base_url`), or
  the sentence that says why it may not.
  """
  @spec sign(String.t(), String.t(), String.t() | nil) ::
          {:ok, signed(), Connection.t()} | {:error, String.t()}
  def sign(run_id, name, url) do
    {:ok, run} = Ash.get(Run, run_id, action: :read_any, authorize?: false)
    meta = %{site_id: run.site_id, run_id: run_id, connection: name}

    with {:ok, connection} <- found(run.site_id, name),
         {:ok, kind} <- usable(connection),
         {:ok, address} <- address(connection, url),
         {:ok, secret} <- opened(connection) do
      :telemetry.execute([:mishka_cms, :automation_connection, :opened], %{}, meta)

      {:ok, %{url: address, headers: kind.headers(settings(kind, connection), secret)},
       connection}
    else
      {:error, why, sentence} ->
        :telemetry.execute(
          [:mishka_cms, :automation_connection, :refused],
          %{},
          Map.put(meta, :why, why)
        )

        {:error, sentence}
    end
  end

  @doc "Writes down that `connection` was used, refused when the other side answered `status` 401 or 403."
  @spec used(Connection.t(), integer() | nil) :: :ok
  def used(connection, status) do
    connection
    |> Ash.Changeset.for_update(:used, %{refused: status in [401, 403]}, authorize?: false)
    |> Ash.update!(tenant: connection.site_id, authorize?: false)

    :ok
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
        sent(kind, kind.sends?(), name)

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
    case Phoenix.Token.decrypt(endpoint(), @salt, sealed, max_age: :infinity) do
      {:ok, secret} when is_binary(secret) ->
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
    case kind.settings() do
      nil ->
        nil

      module ->
        {:ok, built} = module.builder(connection.options)
        built
    end
  end

  defp endpoint, do: Application.fetch_env!(:mishka_cms_core, :endpoint)
end
