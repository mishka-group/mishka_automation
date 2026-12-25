# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.PickWindow do
  @moduledoc """
  The window "Pick its tools" of an API on the MCP hub, opened from its page's head and its Tools
  tab: every operation its OpenAPI file lists (`MishkaAutomation.HubOperationRow`), found by a word,
  a tag or whether it is a tool, with "Make them tools" and "Take them out" for the rows ticked.

  A press saves at once as the reader (`MishkaAutomation.HubServer :pick`), and the hub reads the
  tools again. Rows the press cannot change are left as they are: an operation that cannot be a
  tool, or is one already. The page hears `{:operations_picked, {:ok, :add | :drop, count}}` or
  `{:operations_picked, {:error, sentence}}` and says it (`said/1`); a refused press keeps the ticks.

  ## Test ids

  `hub-operations-window`, `hub-operations-count`, `hub-operations-done`, `hub-operation` (with
  `data-operation`), `hub-operation-state` (with `data-state`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Servers.OpenApi
  alias MishkaAutomation.Hub.Servers.OpenApi.Description
  alias MishkaAutomation.{HubOperationRow, HubServer}
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.{Picked, Windows}
  alias MishkaGervaz.Errors

  @id "hub-operations-window"
  @table "hub-operations"
  @pills %{
    tool: %{bg: "bg-[#e9f6ef]", fg: "text-[#1f7a4d]", dot: "bg-[#2f9e68]"},
    free: %{bg: "bg-[#f2f1ec]", fg: "text-[#5c5a54]", dot: "bg-[#cfcdc6]"},
    left: %{bg: "bg-[#fdf4e3]", fg: "text-[#8a5a12]", dot: "bg-[#d99a2b]"},
    gone: %{bg: "bg-[#fbeef1]", fg: "text-[#a23a52]", dot: "bg-[#d0566f]"}
  }

  @doc "The window's id, for `MishkaCmsCoreWeb.Live.Admin.Windows.open/2` and `close/2`."
  @spec id() :: String.t()
  def id, do: @id

  @doc "The id of the table's component in the `round`th window the page opened."
  @spec table(non_neg_integer()) :: String.t()
  def table(round), do: "#{@table}-#{round}"

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:server, :map, required: true)

  @doc "The window on `server`, the page's API."
  def window(assigns) do
    assigns =
      assign(assigns,
        id: @id,
        table: table(assigns.round),
        rows: HubOperationRow,
        count: length(OpenApi.picks(assigns.server)),
        most: OpenApi.limits().max_tools
      )

    ~H"""
    <UIAdapter.window
      id={@id}
      icon="server"
      title={gettext("Pick the tools of \"{$name}\"", name: @server.name)}
      sub={
        gettext(
          "Tick operations of its OpenAPI file, then make them tools or take them out. The words are the service's own."
        )
      }
      request_close={Windows.ask_close(@id)}
      class="sm:w-[min(900px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id={@table}
        resource={@rows}
        current_user={@user}
        fixed_filters={%{server: @server.id}}
      />
      <:footer>
        <span
          class="flex-auto text-[12px] font-medium text-[#6f6d68]"
          data-testid="hub-operations-count"
          data-count={@count}
        >
          {gettext("{$count :number} of at most {$most :number} are picked.",
            count: @count,
            most: @most
          )}
        </span>
        <Components.action_button
          variant={:primary}
          phx-click={Windows.ask_close(@id)}
          data-testid="hub-operations-done"
        >
          {gettext("Done")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  ## The cells

  @doc "An operation: its title over its method and address, and the tool's name under them."
  def operation_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="flex min-w-0 flex-col" data-testid="hub-operation" data-operation={@record.name}>
      <span class="truncate text-[12.5px] font-semibold text-[#17161a]" title={@record.title}>
        {@record.title || @record.name}
      </span>
      <span
        class={["truncate text-[11px] text-[#6f6d68]", Components.mono_font()]}
        title={@record.path}
      >
        {(@record.path && "#{@record.method} #{@record.path}") || @record.name}
      </span>
    </span>
    """
  end

  @doc "The operation's first tag, or a dash."
  def tag_cell(record) do
    assigns = %{record: record}

    ~H"""
    <Components.chip :if={@record.tag}>{@record.tag}</Components.chip>
    <span :if={!@record.tag} class="text-[12px] text-[#6f6d68]">—</span>
    """
  end

  @doc "Whether the operation is a tool, can be one, or why it cannot."
  def state_cell(record) do
    entry = Map.put(@pills[record.state], :label, state_text(record.state))
    assigns = %{record: record, entry: entry}

    ~H"""
    <span
      class="flex flex-col items-start gap-1"
      data-testid="hub-operation-state"
      data-state={@record.state}
    >
      <Components.pill entry={@entry} />
      <span :if={@record.why} class="text-[11.5px] font-medium text-[#6f6d68]">
        {Description.reason(@record.why)}
      </span>
    </span>
    """
  end

  defp state_text(:tool), do: gettext("A tool")
  defp state_text(:free), do: gettext("Not a tool")
  defp state_text(:left), do: gettext("Can't be a tool")
  defp state_text(:gone), do: gettext("No longer in the file")

  ## The filters

  @doc "The choices of the filter by whether an operation is a tool."
  @spec state_options() :: [{String.t(), String.t()}]
  def state_options do
    [
      {gettext("Picked"), "tool"},
      {gettext("Not a tool"), "free"},
      {gettext("Can't be a tool"), "left"}
    ]
  end

  @doc "Keeps the tag filter's choices to the server the window is open on."
  @spec tags(Ash.Query.t(), map()) :: Ash.Query.t()
  def tags(query, state), do: Ash.Query.set_argument(query, :server, server_id(state))

  defp server_id(state), do: state.filter_values[:server]

  ## The two presses

  @doc "Makes the ticked rows tools (`:add`) or takes them out (`:drop`), and tells the page."
  @spec pick(:add | :drop, Picked.selected(), map()) :: :reload | :ok
  def pick(way, selected, state) do
    with {:ok, rows} <- Picked.records(selected, state),
         {:ok, names} <- names(way, rows),
         {:ok, _server} <- save(way, names, state) do
      send(self(), {:operations_picked, {:ok, way, length(names)}})
      :reload
    else
      {:error, error} ->
        send(self(), {:operations_picked, {:error, sentence(error)}})
        :ok
    end
  end

  defp names(way, rows) do
    case {way, for(row <- rows, moves?(way, row), do: row.name)} do
      {:add, []} -> {:error, gettext("None of them can become a tool.")}
      {:drop, []} -> {:error, gettext("None of them is a tool.")}
      {_way, names} -> {:ok, names}
    end
  end

  defp moves?(:add, row), do: row.state == :free
  defp moves?(:drop, row), do: row.picked

  defp save(way, names, %{current_user: user} = state) do
    with {:ok, server} <- server(server_id(state), user) do
      server
      |> Ash.Changeset.for_update(:pick, %{way => names}, actor: user, tenant: server.site_id)
      |> Ash.update()
    end
  end

  defp server(id, %{site_id: nil} = user),
    do: Ash.get(HubServer, id, action: :master_get, actor: user)

  defp server(id, user), do: Ash.get(HubServer, id, actor: user, tenant: user.site_id)

  defp sentence(text) when is_binary(text), do: text
  defp sentence(error), do: Errors.extract_error_message(error, HubServer)

  @doc "What the page says once `count` operations were made tools, or taken out."
  @spec said(:add | :drop, non_neg_integer()) :: String.t()
  def said(:add, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 operation becomes a tool. The hub reads it now.}}\n* {{{$count} operations become tools. The hub reads them now.}}",
        count: count
      )

  def said(:drop, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 operation is no tool any more.}}\n* {{{$count} operations are no tools any more.}}",
        count: count
      )
end
