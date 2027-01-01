# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.Table do
  @moduledoc """
  The table of runs, as the Runs page (#29) draws it and One workflow's Runs tab (#56) draws it
  again for one workflow: `MishkaAutomation.Run`'s gervaz table
  (`MishkaAutomation.Resources.Fragments.RunsAdmin`) in the design's rows
  (`MishkaAutomationWeb.Templates.RunRows`), with what other extensions add to it.

      parts = Run.Table.parts("automation.workflow.runs", %{actor: user, site_id: site_id})

      <Run.Table.table id="workflow-runs" current_user={@current_user} url_state={@url_state} parts={@parts}>
        <:filters :let={table}>… the page's own filter row, the table's filters drawn with
          MishkaAutomationWeb.PageFilters.filter/1 …</:filters>
        <:head>… the card's heading …</:head>
        <:foot :let={counts}>… One workflow's foot: counts.shown, the rows the view shows …</:foot>
      </Run.Table.table>

  The page builds `url_state` with `MishkaCmsCoreWeb.Live.Admin.UrlNames` and `names/1`, and keeps
  its filters in its own address: `q`, `state`, `project`, `by`, `mode`, `range`, and `workflow` for one
  workflow's runs.

  ## What other extensions add

  A plugin on `"dashboard:page_parts"` (`MishkaCmsCoreWeb.Live.Admin.PageParts`) adds to the page
  `"automation.runs"` or `"automation.workflow.runs"`:

    * `:column`, a cell drawn after the table's own in every row, its label as the header; its
      `loads` are read with the rows;
    * `:row_action`, a button at the end of a row; pressing it sends the page `"runs_row_action"`
      with the part's `key` and the run's `id`, and the page runs the part's `handle` with them
      (`handle_row_action/3`);
    * `:filter`, a control in the page's filter row, drawn with the address's value of its key
      (`value`); the value stays in the address under its key and reaches the read as `extra`,
      which the plugin filters on through `"automation:runs:filters"`
      (`MishkaAutomation.Run.List.extra/2`);
    * `:header_action`, a button in the page's head.

  A page asks for them once, when it mounts (`parts/2`), never per render.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaCmsCoreWeb.Live.Admin.PageParts

  @pages [MishkaAutomation.Events.runs_page(), MishkaAutomation.Events.workflow_runs_page()]
  @slots [:column, :row_action, :filter, :header_action]

  @typedoc "The parts of a runs page, by slot."
  @type parts :: %{
          column: [PageParts.Part.t()],
          row_action: [PageParts.Part.t()],
          filter: [PageParts.Part.t()],
          header_action: [PageParts.Part.t()],
          context: map(),
          page: String.t() | nil
        }

  @doc "The pages a runs table is drawn on, by their PageParts key."
  @spec pages() :: [String.t()]
  def pages, do: @pages

  @doc """
  The parts of `page` that `context`'s actor sees, by slot, with the context itself and the page
  (`:page`), which tells the rows which of the two pages draws them.
  """
  @spec parts(String.t(), map()) :: parts()
  def parts(page, context) when page in @pages do
    @slots
    |> Map.new(&{&1, PageParts.all(page, &1, context)})
    |> Map.merge(%{context: context, page: page})
  end

  @doc "No parts: what a page draws before it has asked."
  @spec none() :: parts()
  def none, do: @slots |> Map.new(&{&1, []}) |> Map.merge(%{context: %{}, page: nil})

  @doc """
  What the rows load for the columns other extensions add, on both pages, for `user`. The table
  asks once per read (its `on_load` hook).
  """
  @spec loads(map() | nil) :: list()
  def loads(user) do
    context = %{actor: user, site_id: user && user.site_id}

    @pages
    |> Enum.flat_map(&PageParts.all(&1, :column, context))
    |> PageParts.loads()
  end

  @doc """
  Runs the row action the page heard (`"runs_row_action"`, with `"key"` and `"id"`): the part's
  `handle` with the socket and the params. A key no part has leaves the socket as it is.
  """
  @spec handle_row_action(Phoenix.LiveView.Socket.t(), parts(), map()) ::
          Phoenix.LiveView.Socket.t()
  def handle_row_action(socket, parts, %{"key" => key} = params),
    do: PageParts.handle(parts.row_action, key, socket, params)

  def handle_row_action(socket, _parts, _params), do: socket

  @doc """
  The `UrlNames` names of the table, for a page whose address holds the filters as #29 names
  them; `extra` are the keys of the `:filter` parts the page drew, packed into one value (`x`).
  """
  @spec names() :: keyword()
  def names,
    do: [prefix: "rn", filters: [:q, :state, :site, :project, :by, :mode, :range, :workflow, :x]]

  @doc """
  The address's parameters for the table, with the values of the `:filter` parts packed into `x`
  (the read hands them to their plugins as `extra`).
  """
  @spec params(map(), parts()) :: map()
  def params(params, parts) do
    extra =
      for %{key: key} <- parts.filter,
          value = params[key],
          is_binary(value) and value != "",
          into: %{},
          do: {key, value}

    case map_size(extra) do
      0 -> Map.delete(params, "x")
      _some -> Map.put(params, "x", URI.encode_query(extra))
    end
  end

  @doc "The choices of the State filter, each as `{label, value}`."
  @spec state_options() :: [{String.t(), String.t()}]
  def state_options,
    do: [
      {gettext("Running"), "running"},
      {gettext("Waiting for a person"), "waiting"},
      {gettext("Waits: something is off"), "needs"},
      {gettext("Held by a budget"), "budget"},
      {gettext("Failed"), "failed"},
      {gettext("Finished well"), "finished"},
      {gettext("Finished after asking a person"), "asked"},
      {gettext("Finished with a warning"), "warned"},
      {gettext("Stopped by a person"), "stopped"},
      {gettext("Skipped while a connection is refused"), "skipped"},
      {gettext("Sandbox"), "sandbox"}
    ]

  @doc "The choices of the Started by filter, each as `{label, value}`."
  @spec starter_options() :: [{String.t(), String.t()}]
  def starter_options do
    words = %{
      "hand" => gettext("A person, by hand"),
      "schedule" => gettext("A schedule"),
      "event" => gettext("A CMS event"),
      "chat" => gettext("A chat message"),
      "webhook" => gettext("A webhook"),
      "signal" => gettext("A signal"),
      "workflow" => gettext("Another workflow")
    }

    Enum.map(RunList.starters(), fn {word, _kind} -> {words[word], word} end)
  end

  @doc "The choices of the How it ran filter, each as `{label, value}` (`MishkaAutomation.Run.List.modes/0`)."
  @spec mode_options() :: [{String.t(), String.t()}]
  def mode_options do
    words = %{"durable" => gettext("Durable"), "memory" => gettext("In memory, kept as a sample")}
    Enum.map(RunList.modes(), &{words[&1], &1})
  end

  @doc """
  The counts of the table's State filter (`MishkaAutomation.Run.List.state_counts/2`), which the
  table holds in `filter_counts`, as the async result a `MishkaCmsCoreWeb.Live.Admin.Panel` block
  draws: loading until the table's first count lands. `table` is what the `filters` and `head`
  slots are handed.
  """
  @spec counts_async(map()) :: struct()
  def counts_async(%{state: %{filter_counts: %{state: %{} = counts}}}),
    do: Phoenix.LiveView.AsyncResult.ok(counts)

  def counts_async(_table), do: Phoenix.LiveView.AsyncResult.loading()

  @doc "The table: gervaz's table of runs, with the page's filter row and the card's heading."
  attr(:id, :string, required: true)
  attr(:current_user, :map, required: true)
  attr(:url_state, :map, required: true)
  attr(:parts, :map, default: nil)
  slot(:filters)

  slot(:head,
    doc: "Above the rows, handed the table (`%{state: state, static: static, myself: myself}`)."
  )

  slot(:foot, doc: "Under the rows, handed the table's counts; One workflow's Runs tab draws it.")

  @spec table(map()) :: Phoenix.LiveView.Rendered.t()
  def table(assigns) do
    assigns = assign(assigns, :parts, assigns.parts || none())

    ~H"""
    <.live_component
      module={MishkaGervaz.Table.Web.Live}
      id={@id}
      resource={MishkaAutomation.Run}
      current_user={@current_user}
      url_state={@url_state}
    >
      <:filter_actions :let={table} parts={@parts}>{render_slot(@filters, table)}</:filter_actions>
      <:before_table :let={table}>{render_slot(@head, table)}</:before_table>
      <:table_footer :let={counts}>{render_slot(@foot, counts)}</:table_footer>
    </.live_component>
    """
  end
end
