# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.KnowledgeCapturedToday do
  @moduledoc """
  Capture's "Captured today" (#237, board Knowledge), the template of
  `MishkaAutomation.KnowledgeCapture`'s `:knowledge_captured_today` table: one row a capture of
  the person today, with its kind's tile, its title, what it is ("Link · summary and 2 tags",
  "Chat message · Telegram · Newsroom"), a pill of how far it got ("Embedding 6 of 9", "Saved to
  Project", "Asks: share with the site?") and its time. A row with a note opens it. A new
  capture slides in at the top. One that failed or was cancelled has Remove, which takes the row
  away and no note with it.

  ## Test ids

  `knowledge-captured`, `knowledge-captured-row` (with `data-state` and `data-pill`),
  `knowledge-captured-remove`, `knowledge-captured-skeleton`, `knowledge-captured-empty`, `knowledge-captured-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Knowledge.Share
  alias MishkaAutomation.SiteClock
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Helpers, as: WebHelpers
  alias MishkaAutomationWeb.Knowledge.Words
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @tones %{
    ok: "bg-[#edf7f1] text-[#177a53]",
    run: "bg-[#f2f1fc] text-[#4f4bcc]",
    ask: "bg-[#fdf3dc] text-[#8a5a00]",
    bad: "bg-[#fbeef1] text-[#a23a52]",
    gone: "bg-[#f2f1ec] text-[#5c5a54]"
  }

  @impl true
  def name, do: :knowledge_captured_today

  @impl true
  def label, do: gettext("Captured today")

  @impl true
  def icon, do: "hero-inbox-arrow-down"

  @impl true
  def description, do: gettext("The person's captures of today, one row each")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assign(assigns, :loading?, state.loading == :loading and state.loading_type != :more)

    ~H"""
    <div id={@static.id} data-testid="knowledge-captured">
      <div
        :if={@loading?}
        class="mk-late flex flex-col gap-[7px]"
        data-testid="knowledge-captured-skeleton"
      >
        <span :for={_ <- 1..3} class="mk-skel h-[48px] rounded-xl"></span>
      </div>
      <div :if={@failed?}>{render_error(assigns)}</div>
      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["flex flex-col gap-[7px]", @loading? && "mk-stale"]}
      >
        <.render_item
          :for={{id, record} <- @stream}
          id={id}
          record={record}
          static={@static}
          state={@state}
        />
      </div>
      <div
        :if={@empty? and !@failed? and !@loading?}
        class="rounded-xl border border-dashed border-[#dcdbf5] bg-white px-3 py-3 text-center text-xs font-semibold text-[#6f6d68]"
        data-testid="knowledge-captured-empty"
      >
        {gettext(
          "Nothing captured today. A link, a text, a file or a chat message saved here shows up in this list."
        )}
      </div>
      <div
        :if={@state.has_more?}
        class="mt-2 flex justify-center"
        data-testid="knowledge-captured-more"
      >
        <Helpers.load_more static={@static} state={@state} myself={@myself} />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    capture = assigns.record
    {tone, pill} = pill(capture)

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(capture))
      |> assign(:site, WebHelpers.row_site(capture, assigns.state))
      |> assign(:kind, Words.kind(capture.kind))
      |> assign(:pill, pill)
      |> assign(:tone, Map.fetch!(@tones, tone))
      |> assign(:sub, sub(capture))

    ~H"""
    <div id={@id} class="flex items-center gap-1.5">
      <.link
        navigate={@record.note_id && Routes.knowledge_note_path(@record.note_id)}
        class={[
          "mk-card flex min-w-0 flex-auto items-center gap-2.5 rounded-xl border border-[#e4e2f7] bg-white px-3 py-[9px] text-inherit no-underline",
          is_nil(@record.note_id) && "pointer-events-none",
          @new? && "[animation:mk-in_.3s]"
        ]}
        data-testid="knowledge-captured-row"
        data-state={@record.state}
        data-pill={@pill}
      >
        <span class={[
          "flex size-7 flex-none items-center justify-center rounded-lg",
          @kind.tile
        ]}>
          <Components.glyph name={@kind.icon} size={14} />
        </span>
        <span class="min-w-0 flex-auto">
          <span class="block truncate text-[12.5px] font-bold text-[#17161a]">
            {title(@record)}
          </span>
          <span class="block truncate text-[11px] font-medium text-[#6f6d68]">{@sub}</span>
          <span :if={@site} class="block truncate">
            <Components.site_label name={@site} testid="knowledge-captured-site" />
          </span>
        </span>
        <span class={[
          "flex-none whitespace-nowrap rounded-full px-2 py-[3px] text-[10.5px] font-bold",
          @tone
        ]}>
          {@pill}
        </span>
        <span class={["flex-none text-[11px] text-[#6f6d68]", Components.mono_font()]}>
          {SiteClock.text(@record.inserted_at, "%H:%M")}
        </span>
      </.link>
      <button
        :if={@record.state in [:failed, :cancelled]}
        type="button"
        phx-click="knowledge_capture_remove"
        phx-value-id={@record.id}
        aria-label={gettext("Remove \"{$title}\" from this list", title: title(@record))}
        title={gettext("Remove from this list")}
        class="mk-b2 flex size-8 flex-none cursor-pointer items-center justify-center rounded-[9px] border-0 bg-[#f2f1ec] text-[#5c5a54]"
        data-testid="knowledge-captured-remove"
      >
        <Components.glyph name="x" size={13} />
      </button>
    </div>
    """
  end

  @doc """
  The pill of a capture and its tone (`:ok`, `:run`, `:ask`, `:bad`, `:gone`): how far it got,
  with the embedding counted up while it lasts, and "Archived" once its note is.
  """
  @spec pill(map()) :: {atom(), String.t()}
  def pill(%{state: :running} = capture), do: {:run, running(capture)}
  def pill(%{state: :failed}), do: {:bad, gettext("Could not be captured")}
  def pill(%{state: :cancelled}), do: {:bad, gettext("Cancelled")}
  def pill(%{progress: %{state: :archived}}), do: {:gone, gettext("Archived")}

  def pill(%{progress: %{state: :embedding} = progress}),
    do:
      {:run,
       gettext("Embedding {$embedded} of {$pieces}",
         embedded: progress.embedded,
         pieces: progress.pieces
       )}

  def pill(%{progress: %{state: :held}}), do: {:ask, gettext("Waits for a person")}
  def pill(%{state: :asking}), do: {:ask, gettext("Asks: where does it belong?")}

  def pill(%{place: :site, progress: %{share: :approved, shared_to: place}}),
    do: {:ok, gettext("Shared with {$place}", place: Share.shared_with(place))}

  def pill(%{place: :site, progress: %{share: share}}) when share in [:kept_narrow, :taken_back],
    do: {:ok, gettext("Kept for you alone")}

  def pill(%{place: :site}), do: {:ask, gettext("Asks: share with the site?")}
  def pill(%{place: :project}), do: {:ok, gettext("Saved to Project")}
  def pill(%{place: :workflow}), do: {:ok, gettext("Saved to the workflow")}
  def pill(_saved), do: {:ok, gettext("Saved")}

  defp running(%{steps: steps, source: source}) do
    case Enum.find(Enum.reverse(steps || []), &(&1["state"] == "running")) do
      %{"key" => key} -> MishkaAutomation.Knowledge.Capture.label(key, source)
      nil -> gettext("Capturing")
    end
  end

  # A capture is named by its note's title; one still running before it has one is "Capturing…",
  # and one that ended without one (its job stopped) by its source.
  defp title(%{title: title}) when is_binary(title), do: title
  defp title(%{state: state}) when state in [:running, :asking], do: gettext("Capturing…")
  defp title(capture), do: source_name(capture.source)

  # "Link · summary and 2 tags", "Chat message · Telegram · Newsroom": the source, then where it
  # came from when the source says, else what the steps found; a failed one says why.
  defp sub(%{state: :failed, failure: failure} = capture) when is_binary(failure),
    do: source_name(capture.source) <> " · " <> failure

  defp sub(capture) do
    found = Map.new(capture.steps || [], &{&1["key"], &1})
    from = get_in(found, ["fetch", "values", "from"])

    [source_name(capture.source), from || findings(found)]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  defp findings(found) do
    summary? = get_in(found, ["summarize", "said"]) in ["first_lines", "model_summary", "summary"]

    tags =
      case get_in(found, ["tag", "values", "tags"]) do
        line when is_binary(line) and line != "" -> length(String.split(line, ", "))
        _none -> 0
      end

    case {summary?, tags} do
      {false, 0} ->
        nil

      {true, 0} ->
        gettext("summary")

      {summary?, tags} ->
        words =
          gettext(".input {$count :number}\n.match $count\none {{1 tag}}\n* {{{$count} tags}}",
            count: tags
          )

        if summary?, do: gettext("summary and {$tags}", tags: words), else: words
    end
  end

  defp source_name("link"), do: gettext("Link")
  defp source_name("text"), do: gettext("Pasted text")
  defp source_name("file"), do: gettext("File")
  defp source_name("chat_message"), do: gettext("Chat message")

  defp source_name(key) do
    case MishkaAutomation.Knowledge.Source.fetch(key) do
      {:ok, %{source: source}} -> source.label
      :error -> key
    end
  end
end
