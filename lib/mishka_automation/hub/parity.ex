# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Parity do
  @moduledoc """
  Where the MCP hub answers less than the JSON:API (#225): for every domain with
  `AshJsonApi.Domain`, what one of its routes gives a person and a hub call of the same action
  does not. Each gap is one map with the resource, the action and its `kind`:

    * `:route`: a route's action is no hub tool and no `"agent:actions"` plugin skips it with a
      reason (`MishkaAutomation.Hub.Coverage`), so an agent cannot reach it at all;
    * `:fields`: a read route answers fields (`fields[type]`) the hub's `fields` does not take:
      a public attribute, calculation or aggregate the JSON:API shows (`show_field?/2`), none
      sensitive, which `MishkaAutomation.Hub.Tool.field_names/1` leaves out;
    * `:include`: a path of the resource's JSON:API `includes` the hub's `include` does not take,
      for a master or for anyone else (`MishkaAutomation.Hub.Tool.include_paths/2`), or one a
      site user takes whose `master_` twin the `includes` do not list, so a master cannot;
    * `:tenant`: a path a person who is not a master reaches whose relationship reads with a
      read that skips the tenant (`multitenancy :bypass`) and no filter pins it to the record's
      site (`site_id == parent(site_id)`), so it could answer records of another site.

  A sensitive attribute is never a gap: the hub never answers one, at any depth.

      Parity.gaps()
      #=> [%{app: :mishka_cms_core, resource: MishkaCmsCore.Runtime.Site, action: :master_read,
      #      kind: :include, detail: ["pages"]}, ...]

  Read from the compiled resources and the kept catalogue: no query.
  """

  alias MishkaAutomation.Hub.{Catalog, Coverage, Tool}
  alias MishkaCmsCore.Agent.Actions

  @type gap() :: %{
          app: atom(),
          resource: module(),
          action: atom() | nil,
          kind: :route | :fields | :include | :tenant,
          detail: [String.t()]
        }

  @doc "The gaps of every installed domain with JSON:API routes, see the moduledoc."
  @spec gaps() :: [gap()]
  def gaps, do: of(Coverage.domains(), Coverage.plugins(), Catalog.tools(), Coverage.above())

  @doc """
  The gaps of `domains` against `tools` (each `%{resource:, action:, master_action:}`), the
  actions `plugins` (`"agent:actions"` plugin modules) skip with a reason counting as reached, as do
  those `above` the one site a key works for (`MishkaAutomation.Hub.Coverage.above/0`). `gaps/0`
  hands it what is installed; a test or a script hands its own.
  """
  @spec of([module()], [module()], [map()], map()) :: [gap()]
  def of(domains, plugins, tools, above \\ %{}) do
    reached =
      tools
      |> Enum.flat_map(&[{&1.resource, &1.action}, {&1.resource, Map.get(&1, :master_action)}])
      |> MapSet.new()

    skipped =
      for plugin <- plugins,
          {resource, action, _reason} <- Actions.report(plugin).skipped,
          into: MapSet.new(Map.keys(above)),
          do: {resource, action}

    domains
    |> Enum.uniq()
    |> Enum.filter(&json_api?/1)
    |> Enum.flat_map(&domain_gaps(&1, MapSet.union(reached, skipped)))
    |> Enum.uniq()
  end

  @doc """
  `gaps` as Markdown lines, by application then resource: one line a gap, the resource, the
  action, what is missing.
  """
  @spec lines([gap()]) :: [String.t()]
  def lines(gaps),
    do:
      gaps
      |> Enum.sort_by(&{&1.app, inspect(&1.resource), &1.kind, to_string(&1.action)})
      |> Enum.map(&line/1)

  @doc "One gap as one line of text, as `lines/1` writes it."
  @spec line(gap()) :: String.t()
  def line(gap),
    do:
      "#{gap.app} #{inspect(gap.resource)}#{action_said(gap.action)} #{gap.kind}: " <>
        Enum.join(gap.detail, ", ")

  defp action_said(nil), do: ""
  defp action_said(action), do: " :#{action}"

  defp json_api?(domain),
    do: Spark.Dsl.is?(domain, Ash.Domain) and AshJsonApi.Domain in Spark.extensions(domain)

  defp domain_gaps(domain, reached) do
    app = Application.get_application(domain)

    for resource <- Ash.Domain.Info.resources(domain),
        gap <- resource_gaps(resource, domain, reached),
        do: Map.put(gap, :app, app)
  end

  defp resource_gaps(resource, domain, reached) do
    routes = AshJsonApi.Resource.Info.routes(resource, domain)

    route_gaps =
      for %{action: action} <- routes,
          not is_nil(action),
          not MapSet.member?(reached, {resource, action}),
          uniq: true,
          do: %{
            resource: resource,
            action: action,
            kind: :route,
            detail: ["no hub tool, no skip"]
          }

    reads = for %{action: action, action_type: :read} <- routes, uniq: true, do: action

    route_gaps ++ field_gaps(resource, reads) ++ include_gaps(resource, routes)
  end

  defp field_gaps(_resource, []), do: []

  defp field_gaps(resource, [read | _reads]) do
    tool = %Tool{name: "parity:check", resource: resource, action: read}
    twin = %{tool | as_master: true, master_action: read}
    taken = Tool.field_names(tool) ++ Tool.field_names(twin)

    case json_fields(resource) -- taken do
      [] -> []
      missing -> [%{resource: resource, action: read, kind: :fields, detail: said(missing)}]
    end
  end

  @doc """
  The fields a JSON:API read of `resource` may answer in `fields[type]`: its public attributes,
  calculations and aggregates that the resource shows (`AshJsonApi.Resource.Info.show_field?/2`),
  none sensitive. No query.
  """
  @spec json_fields(module()) :: [atom()]
  def json_fields(resource),
    do:
      for(
        %{name: name} = field <-
          Ash.Resource.Info.public_attributes(resource) ++
            Ash.Resource.Info.public_calculations(resource) ++
            Ash.Resource.Info.public_aggregates(resource),
        not Map.get(field, :sensitive?, false),
        AshJsonApi.Resource.Info.show_field?(resource, name),
        do: name
      )

  defp include_gaps(_resource, []), do: []

  defp include_gaps(resource, _routes) do
    listed = resource |> AshJsonApi.Resource.Info.includes() |> paths()
    tool = %Tool{name: "parity:check", resource: resource, action: nil}
    master = Tool.include_paths(%{tool | as_master: true}, :twin)
    others = Tool.include_paths(tool, :tenant)

    missing =
      for path <- listed, path not in master, path not in others, do: Enum.join(path, ".")

    masterless =
      for path <- others,
          path in listed,
          path not in master,
          plain?(path),
          twin = master_twin(resource, path),
          twin not in master,
          do: "#{Enum.join(path, ".")} (a master needs #{Enum.join(twin, ".")})"

    tenant =
      for path <- others, skips_tenant?(resource, path), do: Enum.join(path, ".")

    [
      %{resource: resource, action: nil, kind: :include, detail: missing ++ masterless},
      %{resource: resource, action: nil, kind: :tenant, detail: tenant}
    ]
    |> Enum.reject(&(&1.detail == []))
  end

  defp plain?(path),
    do: Enum.all?(path, &(not String.starts_with?(Atom.to_string(&1), ["master_", "tenant_"])))

  # The path a master's twin reads for `path`: each name its `master_` relationship when the
  # resource at that step has one.
  defp master_twin(_resource, []), do: []

  defp master_twin(resource, [name | rest]) do
    master = "master_#{name}"

    case Enum.find(
           Ash.Resource.Info.relationships(resource),
           &(Atom.to_string(&1.name) == master)
         ) do
      nil -> [name | master_twin(related(resource, name), rest)]
      twin -> [twin.name | master_twin(twin.destination, rest)]
    end
  end

  defp related(resource, name) do
    case Ash.Resource.Info.relationship(resource, name) do
      nil -> resource
      relationship -> relationship.destination
    end
  end

  @doc """
  Every path of an `includes` list (`[:tags, comments: [:author]]`) as a list of relationship
  names, each prefix its own path: `[[:tags], [:comments], [:comments, :author]]`.
  """
  @spec paths(list()) :: [[atom()]]
  def paths(includes), do: includes |> List.wrap() |> Enum.flat_map(&paths(&1, [])) |> Enum.uniq()

  defp paths({name, nested}, prefix) when is_atom(name) do
    path = prefix ++ [name]
    [path | nested |> List.wrap() |> Enum.flat_map(&paths(&1, path))]
  end

  defp paths(names, prefix) when is_list(names), do: Enum.flat_map(names, &paths(&1, prefix))
  defp paths(name, prefix) when is_atom(name), do: [prefix ++ [name]]

  @doc """
  Whether a relationship along `path` from `resource` reads a resource with a tenant by a read
  that skips it (`multitenancy :bypass` or `:bypass_all`). No query.
  """
  @spec skips_tenant?(module(), [atom()]) :: boolean()
  def skips_tenant?(_resource, []), do: false

  def skips_tenant?(resource, [name | rest]) do
    case Ash.Resource.Info.relationship(resource, name) do
      nil -> false
      relationship -> bypassed?(relationship) or skips_tenant?(relationship.destination, rest)
    end
  end

  defp bypassed?(%{destination: destination} = relationship) do
    read =
      case relationship.read_action do
        nil -> Ash.Resource.Info.primary_action(destination, :read)
        name -> Ash.Resource.Info.action(destination, name)
      end

    Ash.Resource.Info.multitenancy_strategy(destination) != nil and
      match?(%{multitenancy: bypass} when bypass in [:bypass, :bypass_all], read) and
      not pinned?(relationship.filter, site_pair(relationship))
  end

  # The destination's and the source's tenant attributes, which a relationship's filter
  # `site_id == parent(site_id)` pins to one site.
  defp site_pair(relationship),
    do:
      {Ash.Resource.Info.multitenancy_attribute(relationship.destination),
       Ash.Resource.Info.multitenancy_attribute(relationship.source)}

  defp pinned?(%Ash.Query.Call{name: :==, args: [left, right]}, pair),
    do: same_site?(left, right, pair) or same_site?(right, left, pair)

  defp pinned?(%Ash.Query.Call{name: :and, args: args}, pair),
    do: Enum.any?(args, &pinned?(&1, pair))

  defp pinned?(%Ash.Query.BooleanExpression{op: :and, left: left, right: right}, pair),
    do: pinned?(left, pair) or pinned?(right, pair)

  defp pinned?(%Ash.Query.Operator.Eq{left: left, right: right}, pair),
    do: same_site?(left, right, pair) or same_site?(right, left, pair)

  defp pinned?(_filter, _pair), do: false

  defp same_site?(
         %Ash.Query.Ref{attribute: own, relationship_path: []},
         %Ash.Query.Parent{expr: %Ash.Query.Ref{attribute: parent, relationship_path: []}},
         {own, parent}
       )
       when not is_nil(own) and not is_nil(parent),
       do: true

  defp same_site?(_left, _right, _pair), do: false

  defp said(names), do: Enum.map(names, &to_string/1)
end
