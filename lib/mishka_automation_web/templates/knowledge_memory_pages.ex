# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.KnowledgeMemoryPages do
  @moduledoc """
  The Notes list of a memory of a linked system on Knowledge, its card pressed: the template of
  `MishkaAutomation.KnowledgeItem`'s view `:memory_pages`. One row per page the memory searches
  where it is: its title, its address (a link when it is one of the site's paths or a web
  address) and whether it is in search yet (In search, Waits, Failed with why, Skipped). The
  pages are read only here; they are written in their own system. A page that is indexed or
  starts to wait changes live.

  ## Test ids

  `knowledge-memory-pages`, `knowledge-memory-page` (with `data-state`),
  `knowledge-memory-page-title`, `knowledge-memory-page-address`, `knowledge-memory-pages-skeleton`,
  `knowledge-memory-pages-empty`, `knowledge-memory-pages-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @impl true
  def name, do: :knowledge_memory_pages

  @impl true
  def label, do: gettext("Pages of a memory")

  @impl true
  def icon, do: "hero-book-open"

  @impl true
  def description, do: gettext("The pages a memory of a linked system searches where they are")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assign(assigns, :loading?, state.loading == :loading and state.loading_type != :more)

    ~H"""
    <div id={@static.id} data-testid="knowledge-memory-pages">
      <div
        :if={@loading?}
        class="mk-late flex flex-col gap-1.5"
        data-testid="knowledge-memory-pages-skeleton"
      >
        <span :for={_ <- 1..3} class="mk-skel h-[52px] rounded-xl"></span>
      </div>
      <div :if={@failed?}>{render_error(assigns)}</div>
      <div
        :if={!@empty? or @loading?}
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={[
          "overflow-hidden rounded-xl border border-[#ecebe6] bg-white",
          @loading? && "mk-stale"
        ]}
      >
        <.render_item :for={{id, record} <- @stream} id={id} record={record} />
      </div>
      <div
        :if={@empty? and !@failed? and !@loading?}
        class="rounded-xl border border-dashed border-[#e1dfd8] px-4 py-5 text-center text-xs font-semibold text-[#6f6d68]"
        data-testid="knowledge-memory-pages-empty"
      >
        {gettext("No page is indexed yet. They show here after their first index.")}
      </div>
      <div
        :if={@state.has_more?}
        class="mt-2.5 flex justify-center"
        data-testid="knowledge-memory-pages-more"
      >
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show more pages")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    page = assigns.record

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(page))
      |> assign(:look, look(page.state))
      |> assign(:href, href(page.address))

    ~H"""
    <div
      id={@id}
      class={[
        "flex items-center gap-2.5 border-t border-[#f0efea] px-3 py-2.5 first:border-t-0 max-[640px]:flex-wrap",
        @new? && "[animation:mk-in_.3s]"
      ]}
      data-testid="knowledge-memory-page"
      data-state={@record.state}
    >
      <span class="flex size-[30px] flex-none items-center justify-center rounded-[9px] bg-[#eef1fb] text-[#3d55b8]">
        <Components.glyph name="doc" size={14} />
      </span>
      <span class="min-w-0 flex-auto">
        <span
          class="block truncate text-[13px] font-bold text-[#17161a]"
          data-testid="knowledge-memory-page-title"
        >
          {@record.title || gettext("A page")}
        </span>
        <a
          :if={@href}
          href={@href}
          target="_blank"
          rel="noopener noreferrer"
          class="block truncate font-mono text-[10.5px] text-[#4f4bcc] no-underline hover:underline"
          data-testid="knowledge-memory-page-address"
        >
          {@record.address}
        </a>
        <span
          :if={!@href && @record.address}
          class="block truncate font-mono text-[10.5px] text-[#6f6d68]"
          data-testid="knowledge-memory-page-address"
        >
          {@record.address}
        </span>
        <span
          :if={@record.state == :failed}
          class="block text-[11px] font-medium [overflow-wrap:anywhere] text-[#a23a52]"
        >
          {@record.failure || gettext("It could not be indexed")}
        </span>
      </span>
      <span class={[
        "flex-none rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold",
        @look.pill
      ]}>
        {@look.text}
      </span>
    </div>
    """
  end

  defp look(:fresh), do: %{text: gettext("In search"), pill: "bg-[#e7f5ee] text-[#177a53]"}
  defp look(:failed), do: %{text: gettext("Failed"), pill: "bg-[#fbecef] text-[#a23a52]"}
  defp look(:skipped), do: %{text: gettext("Skipped"), pill: "bg-[#f2f1ec] text-[#5c5a54]"}
  defp look(_waiting), do: %{text: gettext("Waits"), pill: "bg-[#fdf3dc] text-[#8a5a00]"}

  @doc """
  The link a page's address opens: one of the site's own paths (`/blog/refunds`) or a web
  address; nothing for anything else, such as `//elsewhere` or `javascript:`.
  """
  @spec href(String.t() | nil) :: String.t() | nil
  def href("//" <> _rest), do: nil
  def href("/" <> _rest = path), do: path

  def href(address) when is_binary(address) do
    case URI.new(address) do
      {:ok, %URI{scheme: scheme, host: host}}
      when scheme in ["http", "https"] and is_binary(host) ->
        address

      _other ->
        nil
    end
  end

  def href(_address), do: nil

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-1.5" data-testid="knowledge-memory-pages-skeleton">
      <span :for={_ <- 1..3} class="mk-skel h-[52px] rounded-xl"></span>
    </div>
    """
  end
end
