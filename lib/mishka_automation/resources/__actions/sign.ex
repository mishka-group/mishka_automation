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
      a kind that is sent, the request going to its own host), that this run may use it ("Who may
      use it": its workflow is of one of the connection's projects, or is the workflow of the person
      who added it for "Only me"; a run that started by itself only when "Runs that start by
      themselves" is on; fewer calls than "Calls a minute, at most" in the last minute) and answers `%{url:, attach:,
      connection:, workflow_id:}`: the request's address and a function that signs the step's `Req.Request`
      with the kind's `attach/3` (`MishkaAutomation.ConnectionKind`). The secret stays inside that
      function, for that one request; it is never written to a row, a line or a page. A refusal is an
      `Ash.Error.Invalid` whose message is the sentence a person reads, and whose `vars` carry
      `why` (below).

  A sandbox run never reaches it: `MishkaAutomation.Engine.Sandbox` answers in place of a step
  with an outside effect, so a recorded call opens no secret.

  ## Telemetry

    * `[:mishka_cms, :automation_connection, :opened]` each time a step opens a secret, with
      `:site_id`, `:run_id` and `:connection` (its name, never the secret).
    * `[:mishka_cms, :automation_connection, :refused]` when it refuses, with `:site_id`,
      `:run_id`, `:connection` and `:why` (`:missing`, `:paused`, `:ended`, `:not_sent`,
      `:other_host`, `:in_the_clear` (an address without https), `:unreadable`, `:not_here` (not for
      this workflow), `:unattended`, `:busy` (over its calls a minute)).

  A run of a workflow the connection is not for fails with "This connection may not be used
  here."; the run's workflow is read (its project and owner) only when the connection names who
  may use it, and the last minute's calls are counted only when it has a limit. Such a refusal
  (`:not_here`, `:unattended`) counts toward the workflow skipping its runs while the connection
  is refused (`MishkaAutomation.Connection.Skips`, ADR 0020).
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias Ash.Error.Action.InvalidArgument
  alias MishkaAutomation.{Connection, ConnectionCall, Plugins, Run, Workflow}
  alias MishkaAutomation.Connection.{Address, Skips}
  alias MishkaCmsCore.Runtime.Idna

  @salt "mishka automation connection"
  @final [:not_here, :unattended]

  @doc "`secret` sealed for a connection's row (`MishkaCmsCore.Settings.seal/2`, under its own purpose)."
  @spec seal(String.t()) :: String.t()
  def seal(secret) when is_binary(secret), do: MishkaCmsCore.Settings.seal(secret, @salt)

  @impl Ash.Resource.Actions.Implementation
  def run(%{arguments: %{run_id: run_id, name: name} = arguments}, _opts, _context) do
    {:ok, run} = Ash.get(Run, run_id, action: :read_any, authorize?: false)
    meta = %{site_id: run.site_id, run_id: run_id, connection: name}

    with {:ok, connection} <- found(run.site_id, name),
         {:ok, kind} <- usable(connection),
         :ok <-
           connection
           |> allowed(run.started_by_kind, fn -> workflow_of(run) end)
           |> counted(connection, run),
         :ok <- in_limit(connection),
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

        {:error, InvalidArgument.exception(field: :name, message: sentence, vars: [why: why])}
    end
  end

  # A refusal of "Who may use it" counts toward the workflow skipping its runs (ADR 0020).
  defp counted({:error, why, _sentence} = refused, connection, run) when why in @final do
    Skips.refused(connection, %{workflow_id: run.workflow_id, run: run.id, sandbox: run.sandbox})
    refused
  end

  defp counted(allowed, _connection, _run), do: allowed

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
    with {:ok, kind} <- usable(connection),
         {:ok, address} <- address(connection, nil),
         {:ok, secret} <- opened(connection) do
      settings = settings(kind, connection)
      {:ok, %{url: address, attach: &kind.attach(&1, settings, secret)}}
    else
      {:error, :not_sent, _sentence} ->
        with {:ok, _secret} <- opened(connection), do: {:ok, :not_sent}

      {:error, why, sentence} ->
        {:error, why, sentence}
    end
  end

  @doc """
  The connection `name` of `site_id` opened for memory runs (#142, ADR 0017): `{:ok, %{connection:,
  attach:}}`, `attach` signing a request with its kind's `attach/3`, the secret inside it, or
  `{:error, why, sentence}` as the action refuses. One read; `MishkaAutomation.Memory.Connections`
  keeps the answer in this node's memory until the connection changes, so a memory run reads no
  row. It tells `[:mishka_cms, :automation_connection, :opened]` with `:site_id`, `:connection`
  and `run_id: nil`.
  """
  @spec for_memory(String.t(), String.t()) ::
          {:ok, %{connection: Connection.t(), attach: (Req.Request.t() -> Req.Request.t())}}
          | {:error, atom(), String.t()}
  def for_memory(site_id, name) do
    with {:ok, connection} <- found(site_id, name),
         {:ok, kind} <- usable(connection),
         {:ok, _address} <- address(connection, nil),
         {:ok, secret} <- opened(connection) do
      meta = %{site_id: site_id, run_id: nil, connection: name}
      :telemetry.execute([:mishka_cms, :automation_connection, :opened], %{}, meta)
      settings = settings(kind, connection)
      kept = %{connection | sealed_secret: nil}
      {:ok, %{connection: kept, attach: &kind.attach(&1, settings, secret)}}
    end
  end

  @doc """
  The connection `name` of `site_id` opened for a model call made through a library that signs
  in itself (Knowledge's `req_llm` embedder, `MishkaAutomation.Knowledge.Embedder.ReqLlm`, which
  hands ReqLLM its key): `{:ok, %{connection:, secret:}}`, or `{:error, why, sentence}` as the
  action refuses. One read. The caller passes `secret` to that one call and keeps it nowhere:
  no row, no line, no telemetry, no answer. It tells
  `[:mishka_cms, :automation_connection, :opened]` with `:site_id`, `:connection` and
  `run_id: nil`.

  `url` is the address the call goes to, when it is not the connection's own: a secret is opened
  only for its connection's host, so one that goes elsewhere is refused (`:other_host`,
  `address_of/2`) before the secret is opened. Nor is one opened that is not for the whole site
  (`:not_here`): a model call is made for whoever runs a step of the site, and asks nothing more
  of "Who may use it" (ADR 0042). `hosts` are the hosts a model may run on inside this network,
  which take the key over plain http (`MishkaAutomation.Connection.Address`).
  """
  @spec for_model(String.t(), String.t(), String.t() | nil, [String.t()]) ::
          {:ok, %{connection: Connection.t(), secret: String.t()}}
          | {:error, atom(), String.t()}
  def for_model(site_id, name, url \\ nil, hosts \\ []) do
    with {:ok, connection} <- found(site_id, name),
         {:ok, _kind} <- usable(connection),
         :ok <- for_site(connection),
         {:ok, _address} <- address(connection, url, hosts),
         {:ok, secret} <- opened(connection) do
      meta = %{site_id: site_id, run_id: nil, connection: name}
      :telemetry.execute([:mishka_cms, :automation_connection, :opened], %{}, meta)
      {:ok, %{connection: %{connection | sealed_secret: nil}, secret: secret}}
    end
  end

  defp for_site(%Connection{who: :site}), do: :ok

  defp for_site(connection),
    do:
      {:error, :not_here,
       plain(
         "default",
         gettext_noop(
           "The connection \"{$name}\" is not for the whole site, so no model call uses it. Set Who may use it to Everyone on the site in its settings, or give the provider another key."
         ),
         name: to_string(connection.name)
       )}

  @doc """
  The address a request of `connection` to `url` goes to: `{:ok, address}`, `url` put under the
  connection's own address when it is a path, or `{:error, :other_host, sentence}` when it would
  leave that host, or `{:error, :in_the_clear, sentence}` when it would go there without https
  (`MishkaAutomation.Connection.Address`). The host is compared and answered in its ACE form
  (`MishkaCmsCore.Runtime.Idna.url/1`), the one the request goes to: a `base_url` of
  `https://bücher.example` signs `https://xn--bcher-kva.example/...`, written either way.
  """
  @spec address_of(Connection.t(), String.t() | nil) ::
          {:ok, String.t()} | {:error, :other_host | :in_the_clear, String.t()}
  def address_of(connection, url), do: address(connection, url)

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
         plain(
           "default",
           gettext_noop("The connection \"{$name}\" is not on this site any more."),
           name: name
         )}
    end
  end

  defp usable(%Connection{health: :paused} = connection),
    do:
      {:error, :paused,
       plain("default", gettext_noop("The connection \"{$name}\" is paused."),
         name: to_string(connection.name)
       )}

  defp usable(%Connection{health: :ended} = connection),
    do:
      {:error, :ended,
       plain("default", gettext_noop("The connection \"{$name}\" has ended."),
         name: to_string(connection.name)
       )}

  defp usable(%Connection{kind: key} = connection) do
    name = to_string(connection.name)

    case Plugins.fetch(:connection_kinds, key) do
      {:ok, kind} ->
        sent(kind, Plugins.values(kind).sends?, name)

      :error ->
        {:error, :not_sent,
         plain(
           "default",
           gettext_noop("The connection \"{$name}\" signs in a way no plugin knows now."),
           name: name
         )}
    end
  end

  @doc """
  Whether a run started by `kind` (`:person`, `:webhook`, `:event`, …) of the workflow `workflow`
  answers may use `connection` ("Who may use it", see the moduledoc): `:ok`, or `{:error, why,
  sentence}` with `why` `:unattended` or `:not_here`. `workflow` is a function answering the
  workflow's `project_id` and `owner_id`, called only when the connection names who may use it.
  A memory run (`MishkaAutomation.Memory.Connections`) asks it as a durable run does.
  """
  @spec allowed(Connection.t(), atom() | nil, (-> map())) :: :ok | {:error, atom(), String.t()}
  def allowed(%Connection{unattended: false} = connection, kind, workflow)
      when kind != :person do
    case for_workflow(connection, workflow) do
      :ok ->
        {:error, :unattended,
         plain(
           "default",
           gettext_noop(
             "The connection \"{$name}\" may not be used by a run that started by itself."
           ),
           name: to_string(connection.name)
         )}

      refused ->
        refused
    end
  end

  def allowed(connection, _kind, workflow), do: for_workflow(connection, workflow)

  @doc "The `project_id` and `owner_id` of the workflow `workflow_id` of `site_id`: one read."
  @spec workflow_of(String.t(), String.t()) :: map() | nil
  def workflow_of(site_id, workflow_id) do
    Workflow
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false, tenant: site_id)
    |> Ash.Query.filter(id == ^workflow_id)
    |> Ash.Query.select([:id, :project_id, :owner_id])
    |> Ash.read_one!(authorize?: false, tenant: site_id)
  end

  defp workflow_of(%Run{workflow_id: id, site_id: site_id}), do: workflow_of(site_id, id)

  defp for_workflow(%Connection{who: :site}, _workflow), do: :ok

  defp for_workflow(%Connection{} = connection, workflow) do
    case may_use?(connection, workflow.()) do
      true -> :ok
      false -> {:error, :not_here, gettext("This connection may not be used here.")}
    end
  end

  defp may_use?(%Connection{who: :projects, project_ids: ids}, %{project_id: project}),
    do: project in ids

  defp may_use?(%Connection{who: :owner, owner_id: owner}, %{owner_id: owner})
       when is_binary(owner),
       do: true

  defp may_use?(_connection, _workflow), do: false

  @doc """
  The refusal of `connection` over its "Calls a minute, at most": `{:error, :busy, sentence}`.
  """
  @spec busy(Connection.t()) :: {:error, :busy, String.t()}
  def busy(connection) do
    {:error, :busy,
     plain(
       "default",
       gettext_noop(
         "The connection \"{$name}\" made its {$count} calls of this minute. The step tries again after it."
       ),
       name: to_string(connection.name),
       count: connection.calls_per_minute
     )}
  end

  defp in_limit(%Connection{calls_per_minute: nil}), do: :ok

  defp in_limit(%Connection{id: id, site_id: site_id, calls_per_minute: most} = connection) do
    since = DateTime.add(DateTime.utc_now(), -60, :second)

    ConnectionCall
    |> Ash.Query.filter(connection_id == ^id and source == :step and at > ^since)
    |> Ash.count!(authorize?: false, tenant: site_id)
    |> case do
      count when count < most -> :ok
      _over -> busy(connection)
    end
  end

  defp sent(kind, true, _name), do: {:ok, kind}

  defp sent(_kind, false, name),
    do:
      {:error, :not_sent,
       plain(
         "default",
         gettext_noop("The connection \"{$name}\" checks what comes in; a step cannot send it."),
         name: name
       )}

  # The request's address with its host in ACE form (`MishkaCmsCore.Runtime.Idna.url/1`), as the
  # request goes out, so a Unicode `base_url` and its `xn--` spelling are the same host.
  defp address(%Connection{base_url: base} = connection, url, hosts \\ []) do
    with {:ok, ascii} <- Idna.url(base),
         {:ok, full} <- ascii |> joined(url) |> Idna.url(),
         true <- same_host?(URI.parse(ascii), URI.parse(full)),
         {:https, :ok} <- {:https, Address.check(full, hosts)} do
      {:ok, full}
    else
      {:https, _in_the_clear} ->
        {:error, :in_the_clear,
         plain(
           "default",
           gettext_noop(
             "The address of the connection \"{$name}\" has no https. Change it in Settings: a secret is never sent in the clear."
           ),
           name: to_string(connection.name)
         )}

      _elsewhere ->
        {:error, :other_host,
         plain("default", gettext_noop("The connection \"{$name}\" may be sent only to {$host}."),
           name: to_string(connection.name),
           host: Idna.display(URI.parse(base).host)
         )}
    end
  end

  defp joined(base, blank) when blank in [nil, ""], do: base
  defp joined(base, "/" <> _path = url), do: base <> url
  defp joined(_base, url), do: url

  defp same_host?(%URI{scheme: scheme, host: host, port: port}, %URI{
         scheme: scheme,
         host: host,
         port: port
       }),
       do: true

  defp same_host?(_base, _full), do: false

  defp opened(%Connection{sealed_secret: sealed} = connection) do
    case MishkaCmsCore.Settings.open(sealed, @salt) do
      secret when is_binary(secret) ->
        {:ok, secret}

      _unreadable ->
        {:error, :unreadable,
         plain(
           "default",
           gettext_noop(
             "The secret of \"{$name}\" cannot be opened: the server's key changed. Type it again in Settings."
           ),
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
