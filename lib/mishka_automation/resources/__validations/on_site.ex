# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.OnSite do
  @moduledoc """
  Holds a row's link to another row to its own site: the id in `field` names a row of `resource`
  read in the changeset's site (one count, by id), so another site's row is "not found" whatever
  id is typed. `where` narrows the row it may name (`[kind: ["api_key", "bearer"]]`: a value, none
  or one of a list), and `message` is the sentence under the field, a `gettext_noop/1` msgid of the
  core's default domain, translated when it is refused. A nil id passes (the attribute's
  own `allow_nil?` decides); a row with no site to read in is refused.

      validate {OnSite, field: :connection_id, resource: MishkaAutomation.Connection,
                where: [kind: ["api_key", "bearer"]],
                message: gettext_noop("Pick a key of this site.")}
  """

  use Ash.Resource.Validation

  require Ash.Query

  @impl true
  def init(opts) do
    case {opts[:field], opts[:resource], opts[:message]} do
      {field, resource, message}
      when is_atom(field) and is_atom(resource) and is_binary(message) ->
        {:ok, opts}

      _missing ->
        {:error, "OnSite needs :field, :resource and :message"}
    end
  end

  @impl true
  def validate(changeset, opts, _context) do
    site_id = changeset.to_tenant || Ash.Changeset.get_attribute(changeset, :site_id)

    case Ash.Changeset.get_attribute(changeset, opts[:field]) do
      nil -> :ok
      id -> found(opts, id, site_id)
    end
  end

  defp found(opts, id, site_id) when is_binary(site_id) do
    opts[:resource]
    |> Ash.Query.filter(id == ^id)
    |> narrowed(opts[:where] || [])
    |> Ash.exists(authorize?: false, tenant: site_id)
    |> case do
      {:ok, true} -> :ok
      _other -> refused(opts)
    end
  end

  defp found(opts, _id, _site_id), do: refused(opts)

  defp narrowed(query, where) do
    Enum.reduce(where, query, fn
      {field, values}, query when is_list(values) ->
        Ash.Query.filter(query, ^Ash.Expr.ref(field) in ^values)

      {field, nil}, query ->
        Ash.Query.filter(query, is_nil(^Ash.Expr.ref(field)))

      {field, value}, query ->
        Ash.Query.filter(query, ^Ash.Expr.ref(field) == ^value)
    end)
  end

  defp refused(opts),
    do:
      {:error,
       field: opts[:field],
       message: Gettext.dgettext(MishkaCmsCore.Gettext, "default", opts[:message])}
end
