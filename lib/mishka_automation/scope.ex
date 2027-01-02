# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scope do
  @moduledoc """
  Which of an action's two twins a person runs, and with what, as Blog's and Document's pages pick
  them (`MishkaBlog.Dashboard.Scope.read_for/2`).

  Every write a person makes in Automation has a site action and a master action, as Blog's
  `{:master_publish, :publish}`:

    * a master (a user whose `site_id` is nil) runs `:master_<action>` with no tenant; the action
      takes the site from the record (`MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite`),
      or from the `site_id` it is given when it makes one;
    * anyone else runs `<action>` with the record's site as the tenant, which
      `MishkaCmsCore.Runtime.Resources.Validations.TenantContext` holds to their own site.

  A record a master changes is written with no tenant whatever read it, so one read under a
  site's tenant still goes to the master action.

      Scope.update(workflow, :pause, %{reason: "Redesign"}, actor)
      Scope.destroy(workflow, :destroy, actor)
      Scope.create(MishkaAutomation.Workflow, :duplicate, %{workflow_id: id}, actor, site_id)

  A page that shows a master every site acts on the site of the row that was pressed: `at/2` is who
  they are there, and `everywhere/1` reads one record whatever site the page has in its head.
  """

  alias MishkaCmsCore.Accounts.AdminSite

  @doc "Whether `actor` is a master: a user of no site."
  @spec master?(map() | nil) :: boolean()
  def master?(%{site_id: nil}), do: true
  def master?(_actor), do: false

  @doc """
  Who `actor` is on the site `site_id`: a master as that site's admin
  (`MishkaCmsCore.Accounts.AdminSite.acting/2`), anybody else themselves on their own site. Nil where they
  have no say, which reads as a record that is not there. No query.
  """
  @spec at(map() | nil, String.t() | nil) :: map() | nil
  def at(%{site_id: site_id} = actor, site_id) when is_binary(site_id), do: actor

  def at(actor, site_id) when is_binary(site_id),
    do: if(AdminSite.master?(actor), do: AdminSite.acting(actor, site_id))

  def at(_actor, _every_site), do: nil

  @doc """
  `actor` as who reads one record by its id, whatever site is picked: a master as one on All sites,
  anybody else themselves.
  """
  @spec everywhere(map()) :: map()
  def everywhere(actor),
    do: if(AdminSite.master?(actor), do: %{actor | site_id: nil}, else: actor)

  @doc "The twin of `action` that `actor` runs: `:master_<action>` for a master, else `action`."
  @spec action(map() | nil, atom()) :: atom()
  def action(actor, action) do
    if master?(actor), do: String.to_existing_atom("master_#{action}"), else: action
  end

  @doc """
  `actor` as they work with a record of the site `site_id` from a page of every site: a master is that
  site's admin (`MishkaCmsCore.Accounts.AdminSite.acting/2`), as if they had picked it, so its windows
  and forms are the site's. Anyone else stays who they are, so another site's id gains them nothing. Hand
  it the record's own `site_id`, never one a browser sent. No query.
  """
  @spec on_site(map(), String.t()) :: map()
  def on_site(%{site_id: nil} = actor, site_id) when is_binary(site_id) do
    if AdminSite.master?(actor), do: AdminSite.acting(actor, site_id), else: actor
  end

  def on_site(actor, _site_id), do: actor

  @doc "The options `actor` writes a record of `site_id` with: no tenant for a master."
  @spec opts(map() | nil, String.t() | nil) :: keyword()
  def opts(actor, site_id) do
    if master?(actor), do: [actor: actor], else: [actor: actor, tenant: site_id]
  end

  @doc """
  The read of `query` (or a resource) that `actor` looks at: `:read` under the site `site_id`, or with no
  site every site's rows, which is held to a master. Both keep to the resource's policies, so neither shows
  what the other would not.

  Every site's rows are read by `:every_site` where the resource has it, else by `:master_read`. A resource
  names it `:every_site` when the agents' tools that change a record by its id stay on the call's site, for a
  master too: a `:master_read` finds their record on any site (`MishkaAutomation.Hub.Tool.read_action/1`).

      MishkaAutomation.KnowledgeNote |> Scope.reading(actor, site_id) |> Ash.count!()
  """
  @spec reading(Ash.Query.t() | Ash.Resource.t(), map(), String.t() | nil) :: Ash.Query.t()
  def reading(query, actor, nil) do
    %{resource: resource} = query = Ash.Query.new(query)

    read =
      if Ash.Resource.Info.action(resource, :every_site), do: :every_site, else: :master_read

    Ash.Query.for_read(query, read, %{}, actor: actor)
  end

  def reading(query, actor, site_id),
    do: Ash.Query.for_read(query, :read, %{}, actor: actor, tenant: site_id)

  @doc """
  Runs the twin of the update `action` on `record` as `actor`; `opts` are more options of the
  changeset, such as its `context`.
  """
  @spec update(Ash.Resource.Record.t(), atom(), map(), map() | nil, keyword()) ::
          {:ok, Ash.Resource.Record.t()} | {:error, term()}
  def update(record, action, params \\ %{}, actor, opts \\ []) do
    record
    |> data(actor)
    |> Ash.Changeset.for_update(
      action(actor, action),
      params,
      opts(actor, record.site_id) ++ opts
    )
    |> Ash.update()
  end

  @doc """
  Runs the twin of the destroy `action` on `record` as `actor`; `opts` are `Ash.destroy/2`'s, as
  `return_notifications?: true` inside a transaction, which then answers `{:ok, notifications}`.
  """
  @spec destroy(Ash.Resource.Record.t(), atom(), map() | nil, map(), keyword()) ::
          :ok
          | {:ok, Ash.Resource.Record.t() | [Ash.Notifier.Notification.t()]}
          | {:error, term()}
  def destroy(record, action, actor, params \\ %{}, opts \\ []) do
    record
    |> data(actor)
    |> Ash.Changeset.for_destroy(action(actor, action), params, opts(actor, record.site_id))
    |> Ash.destroy(opts)
  end

  @doc """
  Runs the twin of the `:archive` of `record` as `actor`, a destroy that keeps the row
  (`AshArchival`), and answers the archived record.

      Scope.archive(workflow, %{reason: "Replaced"}, actor)
  """
  @spec archive(Ash.Resource.Record.t(), map(), map() | nil) ::
          {:ok, Ash.Resource.Record.t()} | {:error, term()}
  def archive(record, params \\ %{}, actor),
    do: destroy(record, :archive, actor, params, return_destroyed?: true)

  @doc """
  Runs the twin of the create `action` of `resource` as `actor` on the site `site_id`: a master's
  names the site in its `site_id`. `opts` are more options of the changeset, such as its `context`.
  """
  @spec create(Ash.Resource.t(), atom(), map(), map() | nil, String.t() | nil, keyword()) ::
          {:ok, Ash.Resource.Record.t()} | {:error, term()}
  def create(resource, action, params, actor, site_id, opts \\ []),
    do: resource |> made(action, params, actor, site_id, opts) |> Ash.create()

  @doc """
  What `create/5` would refuse `params` with, before anything is written: `:ok`, or the error of its
  checks and policies for `actor`. For what must not happen first for somebody who is refused, such as
  a call to another service with the site's key. A policy only the new row can answer (a role in its
  project) is not asked here, so ask that one yourself.
  """
  @spec allowed(Ash.Resource.t(), atom(), map(), map() | nil, String.t() | nil) ::
          :ok | {:error, Exception.t()}
  def allowed(resource, action, params, actor, site_id) do
    changeset = made(resource, action, params, actor, site_id, [])

    with %{valid?: true} <- changeset,
         {:ok, true} <- Ash.can(changeset, actor, return_forbidden_error?: true, maybe_is: true) do
      :ok
    else
      %{errors: errors} -> {:error, Ash.Error.to_error_class(errors)}
      {:ok, false, refusal} -> {:error, Ash.Error.to_error_class(refusal)}
      {:error, error} -> {:error, error}
    end
  end

  defp made(resource, action, params, actor, site_id, opts) do
    params = if master?(actor), do: Map.put(params, :site_id, site_id), else: params

    Ash.Changeset.for_create(
      resource,
      action(actor, action),
      params,
      opts(actor, site_id) ++ opts
    )
  end

  @doc """
  Whether `actor` may run the twin of the action `action` on `target`: a record, or a resource
  when it makes one, then on the site `site_id`.
  """
  @spec may?(Ash.Resource.Record.t() | Ash.Resource.t(), atom(), map() | nil, String.t() | nil) ::
          boolean()
  def may?(target, action, actor, site_id \\ nil) do
    site_id = if is_atom(target), do: site_id, else: target.site_id
    tenant = if master?(actor), do: nil, else: site_id
    Ash.can?({target, action(actor, action)}, actor, tenant: tenant)
  end

  defp data(record, actor) do
    if master?(actor), do: Ash.Resource.put_metadata(record, :tenant, nil), else: record
  end
end
