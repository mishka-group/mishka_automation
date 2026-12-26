# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.Links do
  @moduledoc """
  "Open the record" of a saved receipt (#82): the admin page of the record its operation changed,
  for the person who reads the receipt (`link/2`).

  Who says the page, the first that knows it:

    1. an extension, on `"automation:receipt:links"` (`MishkaAutomation.Events.receipt_links/0`). A
       hook is handed `%{site_id:, operation:, resource:, action:, subject_id:, link: nil}` and
       answers the map with `link: %{label: "Open the post", path: "/admin/..."}` when the record
       is one of its own; it leaves `link` as it found it otherwise;
    2. a page, a layout, a component and an error page open in the editor, at the address the cards
       of the Agent hub use (`MishkaCmsCore.Runtime.Authoring.Section.editor_url/3`), and a workflow
       opens on its own page;
    3. any other record whose gervaz table names a page of the dashboard as its `route` (redirects,
       users) opens that list: "Open its list". A route with a part to fill in (`/sections/:id`) is
       no page.

  Only a path on the site is kept: it starts with one `/` (never `//` or a backslash, so it cannot
  leave the site) and is at most 2,000 characters. Anything else, or no answer, is no link: the
  page shows the subject id as text to copy.

  A link is for whoever may open its page: the entry of the sidebar the path is under says who
  (`MishkaCmsCore.Sidebar.opens?/2`; a `:id` in the entry's path stands for any part), and a section of the editor its own permissions. The record is
  then read once, as the person: one they may not read has no link, and one that is gone or
  archived answers `:deleted` (a second read, made only then, tells the two apart).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Resource.Info
  alias MishkaAutomation.{Events, Workflow}
  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Runtime.Authoring.Section
  alias MishkaCmsCore.Sidebar
  alias MishkaGervaz.Resource.Info.Table

  require Logger

  @event Events.receipt_links()
  @sections Map.new(Section.names(), &{Section.resource(&1), &1})

  @doc "The event the link is asked on."
  @spec event() :: String.t()
  def event, do: @event

  @doc """
  The link `user` gets to the record `receipt` names, `%{label:, path:}`; `:deleted` when the record
  is gone, nil when there is no page or it is not theirs to open.
  """
  @spec link(map(), map()) :: %{label: String.t(), path: String.t()} | :deleted | nil
  def link(%{subject_id: id} = receipt, user) when is_binary(id) and id != "" do
    resource = resource(receipt.resource)

    with %{path: path} = link <- asked(receipt) || page(resource, id, user),
         true <- opens?(user, path) do
      case seen(resource, id, user) do
        :gone -> :deleted
        :hidden -> nil
        _here -> link
      end
    else
      _none -> nil
    end
  end

  def link(_receipt, _user), do: nil

  defp asked(receipt) do
    asked = %{
      site_id: receipt.site_id,
      operation: receipt.operation,
      resource: receipt.resource,
      action: receipt.action,
      subject_id: receipt.subject_id,
      link: nil
    }

    case MishkaInstaller.Event.Hook.call(@event, asked) do
      %{link: nil} -> nil
      %{link: link} -> kept(link, receipt.operation)
      _other -> nil
    end
  end

  defp kept(%{label: label, path: "/" <> rest = path}, operation)
       when is_binary(label) and label != "" and byte_size(path) <= 2_000 do
    case String.starts_with?(rest, ["/", "\\"]) or String.contains?(path, ["\\", "\n", "\r"]) do
      true -> dropped(operation)
      false -> %{label: label, path: path}
    end
  end

  defp kept(_link, operation), do: dropped(operation)

  defp dropped(operation) do
    Logger.warning("dropped a receipt link that is not a path on the site, of #{operation}")
    nil
  end

  # The core keeps the resource by its module's name. It is looked for among those the tools know, so
  # no module is made of a kept text; nil for a resource of an extension that is gone.
  defp resource(name) when is_binary(name) and name != "" do
    Catalog.tools()
    |> Stream.map(& &1.resource)
    |> Stream.concat([Workflow | Map.keys(@sections)])
    |> Enum.find(&(is_atom(&1) and not is_nil(&1) and inspect(&1) == name))
  end

  defp resource(_name), do: nil

  defp page(nil, _id, _user), do: nil

  defp page(Workflow, id, _user),
    do: %{label: gettext("Open the record"), path: Routes.workflow_path(id)}

  defp page(resource, id, user) when is_map_key(@sections, resource) do
    section = Map.fetch!(@sections, resource)

    case {Section.allowed?(user, section), Section.editor_url(section, id)} do
      {false, _url} -> nil
      {true, nil} -> list(Section.list_path(section))
      {true, url} -> %{label: gettext("Open the record"), path: url}
    end
  end

  defp page(resource, _id, _user) do
    route = Table.route(resource)

    if is_binary(route) and not String.contains?(route, "/:") and
         Enum.any?(entries(), &(&1.path == route)),
       do: list(route)
  end

  defp list(path), do: %{label: gettext("Open its list"), path: path}

  # The entry with the longest path the link is under judges it; one under no entry is judged by
  # its own page. The dashboard's home is above every page and judges only itself.
  defp opens?(user, path) do
    parts = path |> URI.parse() |> Map.fetch!(:path) |> parts()

    entries()
    |> Enum.filter(&(&1.key != Sidebar.home().key and under?(parts, parts(&1.path))))
    |> Enum.max_by(&byte_size(&1.path), fn -> nil end)
    |> case do
      nil -> true
      entry -> Sidebar.opens?(user, entry.path)
    end
  end

  defp under?(_parts, []), do: true
  defp under?([_any | parts], [":" <> _name | entry]), do: under?(parts, entry)
  defp under?([part | parts], [part | entry]), do: under?(parts, entry)
  defp under?(_parts, _entry), do: false

  defp entries, do: Enum.filter(Sidebar.collect().items, &is_binary(&1.path))

  defp parts(path), do: String.split(path, "/", trim: true)

  defp seen(nil, _id, _user), do: :unknown

  defp seen(resource, id, user) do
    case read(resource, user) do
      :unknown -> :unknown
      opts -> found(resource, id, opts)
    end
  end

  defp found(resource, id, opts) do
    case one(resource, id, opts) do
      {:ok, nil} -> gone(one(resource, id, Keyword.put(opts, :authorize?, false)))
      {:ok, %{archived_at: %DateTime{}}} -> :gone
      {:ok, _record} -> :here
      {:error, _refused} -> :hidden
    end
  end

  defp gone({:ok, nil}), do: :gone
  defp gone(_there), do: :hidden

  defp one(resource, id, opts),
    do: Ash.get(resource, id, [not_found_error?: false, load: []] ++ opts)

  defp read(Workflow, user), do: [action: :read_any, actor: user]

  defp read(resource, user) do
    with {:ok, opts} <- Section.read_opts(resource, user),
         opts = Keyword.delete(opts, :load),
         %{type: :read} <- reader(resource, opts[:action]) do
      opts
    else
      _none -> :unknown
    end
  end

  defp reader(resource, nil), do: Info.primary_action(resource, :read)
  defp reader(resource, action), do: Info.action(resource, action)
end
