# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubOperationRow do
  @moduledoc """
  The rows of the window "Pick its tools" of an API on the MCP hub: every operation its description
  lists (`MishkaAutomation.HubServer`'s `offered`), twenty a page, found by a word of its name, its
  title or its address, and kept to one tag or one `state`:

    * `:tool` is a tool, or becomes one at the next read;
    * `:free` can be picked;
    * `:left` cannot be a tool, and `why` is the reason's code
      (`MishkaAutomation.Hub.Servers.OpenApi.Description.reason/1`);
    * `:gone` was picked, and the description no longer lists it.

  `picked` says a person can take it out, whatever its state: one that is gone, or cannot be a tool
  any more, keeps its pick until they do.

  It keeps nothing: its read (`Ash.DataLayer.Simple`) hands the data layer the rows of one server,
  read as its actor with one query, so a person sees only the servers they see on the hub. `:tags`
  are the tags of the same rows, for the filter. The window and its two actions are
  `MishkaAutomationWeb.Hub.PickWindow`'s.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    authorizers: [Ash.Policy.Authorizer],
    primary_read_warning?: false

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Hub.Servers.OpenApi
  alias MishkaAutomation.HubServer
  alias MishkaAutomationWeb.Hub.PickWindow
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @per 20
  @most 100
  @states [:tool, :free, :left, :gone]

  mishka_gervaz do
    table do
      identity do
        name :hub_operations
        route "/admin/dashboard/automation/hub"
        stream_name :hub_operations
      end

      source do
        actions do
          read :read
          get :read
          destroy :read
        end
      end

      columns do
        column :title do
          static true
          requires [:id, :name, :title, :method, :path]
          label fn -> dgettext("mishka_gervaz", "Operation") end
          render &PickWindow.operation_cell/1

          ui do
            width "minmax(220px,2fr)"
          end
        end

        column :tag do
          static true
          requires [:tag]
          label fn -> dgettext("mishka_gervaz", "Tag") end
          render &PickWindow.tag_cell/1
        end

        column :state do
          static true
          requires [:state, :why]
          label fn -> dgettext("mishka_gervaz", "Tool") end
          render &PickWindow.state_cell/1
        end
      end

      filters do
        filter :server, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :server, value) end
        end

        filter :q, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :q, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
            placeholder fn -> dgettext("mishka_gervaz", "A name or an address…") end
          end
        end

        filter :of_tag, :relation do
          resource MishkaAutomation.HubOperationRow
          load_action :tags
          mode :search
          min_chars 1
          display_field :tag
          search_field :tag
          load &PickWindow.tags/2
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :tag, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Tag") end
            placeholder fn -> dgettext("mishka_gervaz", "Every tag") end
            extra %{clearable: true}
          end
        end

        filter :of_state, :select do
          options &PickWindow.state_options/0
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :state, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Tool") end
            prompt dgettext_noop("mishka_gervaz", "All of them")
          end
        end
      end

      row do
        selectable true
      end

      bulk_actions do
        action :make_tools do
          handler &PickWindow.pick(:add, &1, &2)

          ui do
            label fn -> dgettext("mishka_gervaz", "Make them tools") end
          end
        end

        action :take_out do
          handler &PickWindow.pick(:drop, &1, &2)

          ui do
            label fn -> dgettext("mishka_gervaz", "Take them out") end
          end
        end
      end

      pagination do
        type :load_more
        page_size @per
        max_page_size @most

        ui do
          show_total false
        end
      end

      url_sync do
        enabled false
      end

      empty_state message:
                    dgettext_noop("mishka_gervaz", "The hub has not read its operations yet"),
                  filtered_message: dgettext_noop("mishka_gervaz", "Nothing here matches"),
                  icon: "list"

      error_state message: dgettext_noop("mishka_gervaz", "Its operations could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "The operations an API's description lists, in its order, with those that are tools: one read of its server."
      primary? true
      argument :server, :uuid
      argument :q, :string, constraints: [max_length: 120]
      argument :tag, :string, constraints: [max_length: 200]
      argument :state, :atom, constraints: [one_of: @states]

      pagination offset?: true,
                 required?: false,
                 countable: false,
                 default_limit: @per,
                 max_page_size: @most

      prepare build(sort: [:place])

      prepare fn query, context ->
        Ash.Query.before_action(query, &__MODULE__.read_rows(&1, context.actor))
      end
    end

    read :tags do
      description "The tags of the operations of one API, for the window's filter."
      argument :server, :uuid

      pagination offset?: true, required?: false, default_limit: @per, max_page_size: @most
      prepare build(sort: [:tag])

      prepare fn query, context ->
        Ash.Query.before_action(query, &__MODULE__.read_tags(&1, context.actor))
      end
    end
  end

  policies do
    policy always() do
      authorize_if {AccessPermissions, permissions: HubServer.readers()}
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    attribute :id, :string, primary_key?: true, allow_nil?: false, public?: true
    attribute :place, :integer, public?: true
    attribute :name, :string, public?: true
    attribute :title, :string, public?: true
    attribute :method, :string, public?: true
    attribute :path, :string, public?: true
    attribute :tag, :string, public?: true
    attribute :state, :atom, public?: true, constraints: [one_of: @states]
    attribute :picked, :boolean, public?: true, default: false
    attribute :why, :string, public?: true
  end

  @doc "Hands the data layer the rows `query` asks for, read as `actor`."
  @spec read_rows(Ash.Query.t(), map() | nil) :: Ash.Query.t()
  def read_rows(query, actor) do
    asked = query.arguments
    word = String.downcase(asked[:q] || "")

    rows =
      for row <- rows(asked[:server], actor),
          asked[:tag] in [nil, row.tag],
          kept?(row, asked[:state]),
          said?(row, word),
          do: row

    Ash.DataLayer.Simple.set_data(query, rows)
  end

  @doc "Hands the data layer one row a tag of the server `query` names, read as `actor`."
  @spec read_tags(Ash.Query.t(), map() | nil) :: Ash.Query.t()
  def read_tags(query, actor) do
    tags =
      for %{tag: tag} when is_binary(tag) <- rows(query.arguments[:server], actor),
          uniq: true,
          do: struct(__MODULE__, id: tag, tag: tag)

    Ash.DataLayer.Simple.set_data(query, tags)
  end

  defp kept?(_row, nil), do: true
  defp kept?(row, :tool), do: row.picked
  defp kept?(row, asked), do: row.state == asked

  defp said?(_row, ""), do: true

  defp said?(row, word) do
    [row.name, row.title, row.path]
    |> Enum.any?(&(is_binary(&1) and String.contains?(String.downcase(&1), word)))
  end

  defp rows(nil, _actor), do: []
  defp rows(_server_id, nil), do: []

  defp rows(server_id, actor) do
    case server(server_id, actor) do
      {:ok, %{} = server} -> of_server(server)
      _none -> []
    end
  end

  defp server(id, %{site_id: nil} = actor), do: one(id, :master_get, actor: actor)
  defp server(id, actor), do: one(id, :read, actor: actor, tenant: actor.site_id)

  defp one(id, action, opts) do
    HubServer
    |> Ash.Query.for_read(action, %{}, opts)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :picked, :tools, :offered])
    |> Ash.read_one()
  end

  defp of_server(server) do
    picks = OpenApi.picks(server)
    picked = Map.from_keys(picks, true)
    listed = Map.new(server.offered, &{&1["name"], true})

    gone =
      for name <- picks,
          not is_map_key(listed, name),
          do: %{id: name, name: name, state: :gone, picked: true}

    (gone ++ Enum.map(server.offered, &row(&1, picked)))
    |> Enum.with_index()
    |> Enum.map(fn {row, place} -> struct(__MODULE__, Map.put(row, :place, place)) end)
  end

  # The one left out for its name has the name of another, so its row and its pick are not that one's.
  defp row(%{"left" => "same_name"} = operation, _picked) do
    address = :erlang.phash2({operation["method"], operation["path"]})
    %{shown(operation) | id: "#{operation["name"]}-#{address}"}
  end

  defp row(operation, picked),
    do: %{shown(operation) | picked: is_map_key(picked, operation["name"])} |> stands()

  defp shown(operation) do
    %{
      id: operation["name"],
      name: operation["name"],
      title: operation["title"],
      method: operation["method"],
      path: operation["path"],
      tag: operation["tag"],
      why: operation["left"],
      state: :left,
      picked: false
    }
  end

  defp stands(%{why: nil, picked: true} = row), do: %{row | state: :tool}
  defp stands(%{why: nil} = row), do: %{row | state: :free}
  defp stands(row), do: row
end
