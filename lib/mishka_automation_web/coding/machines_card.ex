# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.MachinesCard do
  @moduledoc """
  "Where agents run" (#40): the machines of a site, or of every site for a master on All sites, on
  the page Coding agents. A page of eight, found by name, the server runner first.

  A row opens its machine. One whose code ended unused is dashed: a press makes a new code. A site
  with no server runner shows that row dashed too, to whoever may pair one.

  ## Test ids

  `coding-machines`, `coding-machine` (with `data-machine` and `data-state`), `coding-machine-pair`,
  `coding-server-pair`, `coding-machines-search`, `coding-machines-pages`, `coding-machines-empty`,
  `coding-machines-loading`, `coding-machines-error`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.CodingMachine
  alias MishkaAutomationWeb.Coding.MachineWords
  alias MishkaAutomationWeb.{Components, Routes}

  @size 8

  @doc "The page `number` of the machines `user` may read whose name holds `q`. Two queries."
  @spec read(map(), String.t() | nil, pos_integer()) :: Ash.Page.Offset.t()
  def read(user, q, number) do
    action = if(user.site_id, do: :list, else: :master_list)
    page = [limit: @size, offset: (number - 1) * @size, count: true]

    CodingMachine
    |> Ash.Query.for_read(action, %{q: q}, actor: user, tenant: user.site_id)
    |> Ash.Query.load(MachineWords.loads())
    |> Ash.read!(page: page)
  end

  @doc "Whether the list shows that the site has no server runner: its first page, with no search."
  @spec no_server?(Ash.Page.Offset.t(), map(), String.t() | nil) :: boolean()
  def no_server?(%{offset: 0, results: machines}, %{site_id: site_id}, nil)
      when is_binary(site_id),
      do: not match?([%{kind: :server} | _rest], machines)

  def no_server?(_page, _user, _q), do: false

  attr(:page, :any, required: true, doc: "nil while it is read")
  attr(:failed?, :boolean, default: false)
  attr(:q, :string, default: nil)
  attr(:user, :map, required: true)
  attr(:may_write?, :boolean, required: true)

  @doc "The card."
  def card(assigns) do
    ~H"""
    <Components.card
      icon="laptop"
      title={gettext("Where agents run")}
      sub={
        gettext(
          "On the server through the runner, or on a developer's own machine. Press one to open it."
        )
      }
      testid="coding-machines"
    >
      <:tools>
        <form
          :if={@page && (@q || @page.count > @page.limit)}
          id="coding-machines-search-form"
          phx-change="coding_find"
          phx-submit="coding_find"
          role="search"
        >
          <input
            type="search"
            name="q"
            value={@q}
            phx-debounce="300"
            maxlength="40"
            placeholder={gettext("Search the machines")}
            aria-label={gettext("Search the machines")}
            class="h-9 w-[200px] rounded-[10px] border border-[#ecebe6] bg-white px-3 text-[12.5px] font-medium text-[#17161a]"
            data-testid="coding-machines-search"
          />
        </form>
      </:tools>

      <div
        :if={is_nil(@page) and !@failed?}
        class="flex flex-col gap-2"
        aria-busy="true"
        data-testid="coding-machines-loading"
      >
        <div :for={_ <- 1..3} class="mk-skel h-[62px] rounded-xl"></div>
      </div>

      <Components.list_state
        :if={@failed?}
        status={:error}
        title={gettext("The machines could not be read")}
        text={gettext("Nothing was changed.")}
        testid="coding-machines-error"
      >
        <:action>
          <Components.action_button phx-click="coding_retry">
            {gettext("Try again")}
          </Components.action_button>
        </:action>
      </Components.list_state>

      <div :if={@page} class="flex flex-col gap-2">
        <.pair_server :if={@may_write? and no_server?(@page, @user, @q)} />
        <.row
          :for={machine <- @page.results}
          machine={machine}
          site={(is_nil(@user.site_id) && machine.site.name) || nil}
          may_write?={@may_write?}
        />
        <p
          :if={@page.results == []}
          class="m-0 py-4 text-center text-[12.5px] font-medium text-[#6f6d68]"
          data-testid="coding-machines-empty"
        >
          {empty(@q)}
        </p>
        <Components.pager
          :if={@page.count > @page.limit}
          page={div(@page.offset, @page.limit) + 1}
          pages={ceil(@page.count / @page.limit)}
          event="coding_page"
          testid="coding-machines-pages"
        />
      </div>
    </Components.card>
    """
  end

  defp empty(nil),
    do: gettext("No machine is paired yet. Pair one, and its agent can take a task of this site.")

  defp empty(q), do: gettext("No machine is called \"{$q}\".", q: q)

  @row "mk-card flex w-full items-center gap-[11px] rounded-xl border px-3 py-2.5 text-left text-[#1b1a18] no-underline"

  attr(:machine, :map, required: true)
  attr(:site, :any, required: true)
  attr(:may_write?, :boolean, required: true)

  defp row(%{machine: %{state: :not_paired}, may_write?: true} = assigns) do
    assigns = assign(assigns, :row, @row)

    ~H"""
    <button
      type="button"
      phx-click="coding_code"
      phx-value-id={@machine.id}
      class={[@row, "cursor-pointer border-dashed border-[#c3c1f0] bg-[#faf9ff]"]}
      data-testid="coding-machine-pair"
      data-machine={@machine.id}
      data-state={@machine.state}
    >
      <.inside machine={@machine} site={@site} />
    </button>
    """
  end

  defp row(assigns) do
    assigns = assign(assigns, :row, @row)

    ~H"""
    <.link
      navigate={Routes.machine_path(@machine.id)}
      class={[@row, "border-[#ecebe6] bg-[#faf9f6]"]}
      data-testid="coding-machine"
      data-machine={@machine.id}
      data-state={@machine.state}
    >
      <.inside machine={@machine} site={@site} />
    </.link>
    """
  end

  attr(:machine, :map, required: true)
  attr(:site, :any, required: true)

  defp inside(assigns) do
    ~H"""
    <.tile icon={MachineWords.icon(@machine)} />
    <span class="min-w-0 flex-1">
      <span class="block text-[12.5px] font-bold text-[#17161a]">{@machine.name}</span>
      <span class="block text-[11.5px] font-medium text-[#6f6d68]">
        {MachineWords.line(@machine)}
        <Components.site_label :if={@site} name={@site} class="ms-1" />
      </span>
      <span class="mt-[5px] flex flex-wrap gap-1">
        <Components.chip :for={tag <- MachineWords.tags(@machine)}>{tag}</Components.chip>
      </span>
    </span>
    <span class="flex-none text-right">
      <Components.pill entry={MachineWords.state(@machine)} />
      <span class={["mt-[5px] block text-[10.5px] text-[#6f6d68]", Components.mono_font()]}>
        {MachineWords.load(@machine)}
      </span>
    </span>
    """
  end

  defp pair_server(assigns) do
    assigns = assign(assigns, :row, @row)

    ~H"""
    <button
      type="button"
      phx-click="coding_pair"
      phx-value-kind="server"
      class={[@row, "cursor-pointer border-dashed border-[#c3c1f0] bg-[#faf9ff]"]}
      data-testid="coding-server-pair"
    >
      <.tile icon="server" />
      <span class="min-w-0 flex-1">
        <span class="block text-[12.5px] font-bold text-[#17161a]">{gettext("Server runner")}</span>
        <span class="block text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            "Beside the CMS, as its own release. It also runs the server's checks. A site has one."
          )}
        </span>
      </span>
      <span class="flex-none rounded-[20px] bg-[#f2f1fc] px-[9px] py-[3px] text-[10.5px] font-bold text-[#4f4bcc]">
        {gettext("Pair it")}
      </span>
    </button>
    """
  end

  attr(:icon, :string, required: true)

  defp tile(assigns) do
    ~H"""
    <span class="flex h-[34px] w-[34px] flex-none items-center justify-center rounded-[10px] bg-[#eeedfb] text-[#4f4bcc]">
      <Components.glyph name={@icon} size={16} />
    </span>
    """
  end
end
