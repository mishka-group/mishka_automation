# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Knowledge do
  @moduledoc """
  The Knowledge part of the Settings page (#236, #243): where the built-in memory system's drawer
  on Knowledge sends a person with Open its settings. One site's, so on All sites it asks for a
  site.

  **Model for embeddings.** Whether search finds notes by meaning as well as by their words: the
  site's live space (`MishkaAutomation.KnowledgeSpace`), its embedder and model, how much of the
  site it embedded, what Knowledge spent this month (its embeds, reranks and recordings, the number By model of
  Trust > Budgets shows, `MishkaAutomation.Spend.Budgets.knowledge/3`), and why its last batch failed. A model that builds
  beside the live one shows how far it got, and why it waits to go live when a plugin holds it.
  The form (`MishkaAutomation.Knowledge.Page.EmbeddingForm`) picks an installed embedder, one of
  the site's model providers that can embed and one of its models, and answers what a start would
  embed and cost (See
  what it costs waits until a model is picked, and the form opens on the live model, Cancel of a
  price too); Start
  asks first, then starts the space (`KnowledgeSpace :start`): live at once on a site with none,
  else built beside the live one and swapped in when whole. Turn off and Stop building ask first
  (`KnowledgeSpace :turn_off`); search is by words again. A live or building model that cannot be
  called as it is kept (its provider is gone, turned off or was never named) says why, and what to
  pick; the same for the reranker.

  **Reading files.** Every installed parser (`MishkaAutomation.Knowledge.Parser.states/0`) with
  Read or Off, and for one that is off its sentence, which names what to install (the core's PDF
  parser needs Poppler's `pdftotext`). It is the server's, so it shows on All sites too, and it
  is checked at each read of the part (a `PATH` lookup, no query), so a tool installed later shows at once.

  **Reranker.** Which installed reranker orders the best hits again, and its model
  (`MishkaAutomation.Knowledge.Page.RerankerForm`, `MishkaAutomation.Knowledge.Reranker.pick/3`).
  It is optional: while it is off its form is not on the page, so nothing of it is asked or
  checked until the person presses Turn on a reranker, and Cancel closes it again. Turn it on
  saves it; while it is on the form changes it with Save the reranker, and Turn off asks first
  (`Reranker.off/2`). Each change runs the site's eval suite again.

  **Model for voice notes.** Which model of the site's providers writes a recording out when it is
  kept in Capture, and what a minute costs (`MishkaAutomation.Knowledge.Page.VoiceForm`,
  `MishkaAutomation.Knowledge.VoiceModel.pick/3`), in the reranker's shape: off until a person turns
  it on, and while it is off a recording is refused. The part is not shown when no installed parser
  writes recordings out (`VoiceModel.parser/0`).

  Live: the page follows the site's spaces (`MishkaAutomation.MishkaAutomation.Topics.knowledge_spaces/1`) and hands
  each broadcast here, so the numbers move while a model embeds; a reranker or a model for
  voice notes changed elsewhere arrives as the site's setting, and a model provider connected, changed or removed changes what the
  forms offer.

  ## Test ids

  `settings-knowledge`, `settings-knowledge-pick-site`, `settings-knowledge-embeddings`,
  `settings-knowledge-pick`, `settings-knowledge-state`, `settings-knowledge-live`, `settings-knowledge-building`,
  `settings-knowledge-failure`, `settings-knowledge-held`, `settings-knowledge-waits`
  (why its next batch waits: a budget with no room), `settings-knowledge-turn-off`,
  `settings-knowledge-stop`, `settings-knowledge-estimate-form`, `settings-knowledge-see-cost`,
  `settings-knowledge-estimate`, `settings-knowledge-start`, `settings-knowledge-estimate-cancel`,
  `settings-knowledge-reranker`, `settings-knowledge-reranker-state`,
  `settings-knowledge-reranker-pick`, `settings-knowledge-reranker-turn-on`, `settings-knowledge-reranker-cancel`,
  `settings-knowledge-reranker-save`, `settings-knowledge-reranker-off`, the same with
  `settings-knowledge-voice` for the model for voice notes,
  `settings-knowledge-reading-part`, `settings-knowledge-reading-state`,
  `settings-knowledge-reading`, `settings-knowledge-reading-off`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.{Embedder, Embedding, Parser, Reranker, Spaces, VoiceModel}
  alias MishkaAutomation.Knowledge.Page.{EmbeddingForm, Picks, RerankerForm, VoiceForm}
  alias MishkaAutomation.KnowledgeSpace
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Spend.{Budgets, Words}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Leave
  alias MishkaGervaz.Errors
  alias MishkaGervaz.Messages
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.JS

  @impl true
  def mount(socket),
    do:
      {:ok,
       assign(socket,
         round: 0,
         rounds: %{"reranker" => 0, "voice" => 0},
         open: MapSet.new(),
         listed: %{},
         asked: MapSet.new(),
         without: [],
         offers: %{knowledge_embedders: %{}, knowledge_rerankers: %{}, knowledge_parsers: %{}},
         models: %{},
         estimate: nil,
         status: nil
       )}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> Frame.given(assigns)
      |> read()

    {:ok, new_socket}
  end

  defp heard(socket, {:form_saved, :create, %EmbeddingForm{} = asked}),
    do: again(socket, asked)

  defp heard(socket, :knowledge_started),
    do: socket |> again(nil) |> read()

  defp heard(socket, {:form_saved, :create, %RerankerForm{} = picked}) do
    Toast.send_toast(
      :ok,
      gettext("Search orders its best hits with {$model} now. The eval suite runs again.",
        model: picked.model
      )
    )

    socket |> closed("reranker") |> read()
  end

  defp heard(socket, {:form_saved, :create, %VoiceForm{} = picked}) do
    Toast.send_toast(
      :ok,
      gettext("Capture writes recordings out with {$model} now.", model: picked.model)
    )

    socket |> closed("voice") |> read()
  end

  defp heard(socket, {:knowledge_off, which}), do: socket |> closed(which) |> read()

  defp heard(socket, {:settings_changed, "automation.knowledge." <> key})
       when key in ["reranker", "voice_model"],
       do: read(socket)

  defp heard(socket, :knowledge_read), do: read(socket)

  # A batch that ended moves the numbers alone; a space that started, swapped or ended is read whole.
  defp heard(
         %{assigns: %{context: %{site_id: site_id}, status: %{} = before}} = socket,
         %Phoenix.Socket.Broadcast{topic: "automation:knowledge_space:" <> _rest}
       )
       when is_binary(site_id) do
    status = Embedding.status(site_id)

    if spaces(status) == spaces(before),
      do: assign(socket, status: status, month: month(socket)),
      else: read(socket)
  end

  defp heard(socket, {:settings_moved, kinds}) do
    if :models in kinds, do: read(socket), else: socket
  end

  defp heard(socket, _message), do: socket

  # The site's spaces with their progress, its reranker and its voice model: three counts and the node's settings,
  # and the last day it answered of a model that cannot be called (one query, only then);
  # the model each of them names, found as a call finds it; what the site's model providers offer the
  # three forms (two queries each); and the parsers this server can run, with no query.
  defp read(%{assigns: %{context: %{site_id: site_id, actor: actor}}} = socket)
       when is_binary(site_id) do
    status = Embedding.status(site_id)
    reranker = Reranker.site(site_id)
    voice = VoiceModel.site(site_id)

    assign(socket,
      status: status,
      month: month(socket),
      reranker: reranker,
      voice: voice,
      voice_parser: VoiceModel.parser(),
      models: %{
        live: status.live && space_model(status.live.space, actor),
        building: status.building && space_model(status.building.space, actor),
        reranker:
          reranker &&
            Reranker.model(reranker.module, Map.put(reranker, :site_id, site_id), reranker.model),
        voice: voice && VoiceModel.model(voice, site_id)
      },
      offers:
        Map.new(
          [:knowledge_embedders, :knowledge_rerankers, :knowledge_parsers],
          &{&1, Picks.offers(&1, site_id)}
        ),
      parsers: Parser.states()
    )
    |> listed()
    |> without()
  end

  defp read(socket),
    do:
      assign(socket,
        status: nil,
        month: nil,
        reranker: nil,
        voice: nil,
        voice_parser: nil,
        parsers: Parser.states()
      )

  # A provider that names no embedding model here is asked for its own list, once while the page is
  # open and never by the first, unconnected draw; what it answered goes into the forms' offers.
  defp listed(%{assigns: %{context: %{site_id: site_id}, offers: offers} = assigns} = socket) do
    unlisted =
      for {plugin, slug} <- Picks.unlisted(offers.knowledge_embedders),
          connected?(socket),
          key = {site_id, plugin, slug},
          key not in assigns.asked,
          do: key

    socket
    |> with_listed(assigns.listed)
    |> assign(asked: MapSet.union(assigns.asked, MapSet.new(unlisted)))
    |> then(&Enum.reduce(unlisted, &1, fn key, socket -> list(socket, key) end))
  end

  defp list(socket, {site_id, plugin, slug} = key),
    do:
      Messages.start_async(socket, {:listed, key}, fn -> Picks.listed(plugin, site_id, slug) end)

  # `listed`: the models each provider named, by the site, the embedder and the provider.
  defp with_listed(%{assigns: %{context: %{site_id: site_id}, offers: offers}} = socket, listed) do
    here =
      for {{^site_id, plugin, slug}, models} <- listed, into: %{}, do: {{plugin, slug}, models}

    embedders = Picks.with_listed(offers.knowledge_embedders, here)
    assign(socket, listed: listed, offers: %{offers | knowledge_embedders: embedders})
  end

  # With no provider that embeds, the connected ones are read, and named under the form.
  defp without(%{assigns: %{context: %{site_id: site_id}, offers: offers}} = socket) do
    case offers.knowledge_embedders |> Map.values() |> Enum.uniq() do
      [[]] -> assign(socket, without: Picks.without(site_id))
      _some -> assign(socket, without: [])
    end
  end

  # What a provider listed. With no list its models are typed by their id, as the form says.
  @impl true
  def handle_async({:listed, key}, {:ok, {:ok, models}}, socket) do
    new_socket = with_listed(socket, Map.put(socket.assigns.listed, key, models))
    {:noreply, new_socket}
  end

  def handle_async({:listed, _key}, _not_read, socket), do: {:noreply, socket}

  defp month(%{assigns: %{context: context}}),
    do: Budgets.knowledge(context.site_id, context.actor)

  defp spaces(%{live: live, building: building}),
    do: {live && live.space.id, building && building.space.id}

  defp space_model(space, actor) do
    found =
      case Embedder.fetch(space.embedder) do
        {:ok, embedder} -> called(embedder, space)
        :error -> {:error, gettext("Its embedder is not installed now.")}
      end

    case unusable(found) do
      nil -> found
      why -> {:error, since(why, Budgets.knowledge_last(space.site_id, actor, space.model))}
    end
  end

  # Since when a model is silent: the last day it answered, where it ever did.
  defp since(why, nil), do: why

  defp since(why, day),
    do:
      gettext("{$why} It last answered on {$day}.",
        why: why,
        day: Localized.date(day, :yMMMd)
      )

  # A model kept without a provider is picked all the same, so it is said of this model, not that
  # nothing is picked.
  defp called(embedder, space) do
    case Picks.provides?(embedder) and (space.settings || %{})["provider"] in [nil, ""] do
      true ->
        {:error,
         gettext(
           "No model provider is picked for this model, so it embeds nothing now and search goes by words. Pick one under \"Change the model\", or turn it off."
         )}

      false ->
        Embedder.model(embedder, space, space.model)
    end
  end

  # A fresh form on the next opening, so a refusal or a half-filled pick does not stay.
  defp closed(socket, which),
    do: socket |> update(:open, &MapSet.delete(&1, which)) |> fresh(which)

  defp fresh(socket, which) do
    Leave.forget(optional_id(which, socket.assigns.rounds[which]))
    update(socket, :rounds, &Map.update!(&1, which, fn round -> round + 1 end))
  end

  defp again(socket, estimate) do
    Leave.forget(embedding_id(socket.assigns))
    socket |> assign(:estimate, estimate) |> update(:round, &(&1 + 1))
  end

  defp embedding_id(%{round: round}), do: "knowledge-embedding-#{round}"
  defp optional_id(which, round), do: "knowledge-#{which}-#{round}"

  @doc "Whether the site searches by meaning (1 or 0): its live space, from the node's cache."
  @spec count(map()) :: non_neg_integer()
  def count(%{site_id: site_id}) when is_binary(site_id),
    do: (Spaces.live(site_id) && 1) || 0

  def count(_record), do: 0

  ## Presses

  @impl true
  def handle_event("knowledge_start", _params, %{assigns: %{estimate: %EmbeddingForm{}}} = socket) do
    asked = socket.assigns.estimate
    context = socket.assigns.context
    part = socket.assigns.id

    confirm = [
      title: gettext("Embed the site with {$model}?", model: asked.model),
      body: start_text(asked.estimate, socket.assigns.status, socket.assigns.models[:live]),
      tone: :warn,
      confirm_label: gettext("Start"),
      cancel_label: gettext("Cancel")
    ]

    start = fn page_socket ->
      context.actor
      |> start(context.site_id, asked)
      |> case do
        {:ok, space} ->
          send_update(__MODULE__, id: part, heard: :knowledge_started)
          Toast.push(page_socket, :ok, started_text(space))

        {:error, error} ->
          Toast.push(page_socket, :error, Errors.extract_error_message(error, MishkaAutomation))
      end
    end

    send(self(), {:settings_ask, confirm, start})
    {:noreply, socket}
  end

  def handle_event("knowledge_estimate_cancel", _params, socket),
    do: {:noreply, again(socket, nil)}

  def handle_event("knowledge_turn_off", %{"id" => id}, socket) do
    socket.assigns.status
    |> space_of(id)
    |> ask_off(socket.assigns.context, socket.assigns.id)

    {:noreply, socket}
  end

  def handle_event("knowledge_open", %{"which" => which}, socket)
      when which in ["reranker", "voice"] do
    new_socket =
      socket
      |> update(:open, &MapSet.put(&1, which))
      |> fresh(which)

    {:noreply, new_socket}
  end

  def handle_event("knowledge_cancel", %{"which" => which}, socket)
      when which in ["reranker", "voice"],
      do: {:noreply, closed(socket, which)}

  def handle_event("knowledge_off", %{"which" => which}, socket)
      when which in ["reranker", "voice"] do
    context = socket.assigns.context
    part = socket.assigns.id
    words = off_words(which)

    confirm = [
      title: words.title,
      body: words.body,
      tone: :warn,
      confirm_label: gettext("Turn it off"),
      cancel_label: gettext("Cancel")
    ]

    off = fn page_socket ->
      case words.off.(context.actor, context.site_id) do
        :ok ->
          send_update(__MODULE__, id: part, heard: {:knowledge_off, which})
          Toast.push(page_socket, :warn, words.done)

        {:error, sentence} ->
          Toast.push(page_socket, :error, sentence)
      end
    end

    send(self(), {:settings_ask, confirm, off})
    {:noreply, socket}
  end

  defp off_words("reranker"),
    do: %{
      off: &Reranker.off/2,
      title: gettext("Turn the reranker off?"),
      body:
        gettext(
          "Search answers the order of meaning and words again. The eval suite runs again, so its numbers show the change."
        ),
      done: gettext("The reranker is off.")
    }

  defp off_words("voice"),
    do: %{
      off: &VoiceModel.off/2,
      title: gettext("Turn the model for voice notes off?"),
      body:
        gettext(
          "Capture refuses a recording again. The notes that were written out stay as they are."
        ),
      done: gettext("The model for voice notes is off.")
    }

  defp ask_off(nil, _context, _part), do: :ok

  defp ask_off(space, context, part) do
    confirm = [
      title: off_title(space),
      body: off_text(space),
      tone: :danger,
      confirm_label: (space.state == :live && gettext("Turn it off")) || gettext("Stop it"),
      cancel_label: gettext("Cancel")
    ]

    off = fn page_socket ->
      context.actor
      |> turn_off(space)
      |> case do
        {:ok, _retired} ->
          send_update(__MODULE__, id: part, heard: :knowledge_read)
          Toast.push(page_socket, :warn, off_done(space))

        {:error, error} ->
          Toast.push(page_socket, :error, Errors.extract_error_message(error, MishkaAutomation))
      end
    end

    send(self(), {:settings_ask, confirm, off})
  end

  # A master who belongs to no site starts and turns off through the master's actions, naming the
  # site; a site admin, and a master the page hands as the picked site's admin
  # (`MishkaCmsCore.Accounts.AdminSite.acting/2`), through that site's own.
  defp start(%{site_id: nil} = actor, site_id, asked) do
    KnowledgeSpace
    |> Ash.Changeset.for_create(:master_start, Map.put(attrs(asked), :site_id, site_id),
      actor: actor
    )
    |> Ash.create()
  end

  defp start(actor, site_id, asked) do
    KnowledgeSpace
    |> Ash.Changeset.for_create(:start, attrs(asked), actor: actor, tenant: site_id)
    |> Ash.create()
  end

  defp attrs(asked), do: %{embedder: asked.embedder, model: asked.model, settings: asked.settings}

  defp turn_off(%{site_id: nil} = actor, space) do
    space
    |> Ash.Changeset.for_update(:master_turn_off, %{}, actor: actor)
    |> Ash.update()
  end

  defp turn_off(actor, space) do
    space
    |> Ash.Changeset.for_update(:turn_off, %{}, actor: actor, tenant: space.site_id)
    |> Ash.update()
  end

  defp space_of(%{live: %{space: %{id: id} = space}}, id), do: space
  defp space_of(%{building: %{space: %{id: id} = space}}, id), do: space
  defp space_of(_status, _id), do: nil

  ## Drawing

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        unread: Enum.count(assigns.parsers, & &1.sentence),
        site_id: assigns.context[:site_id],
        form_id: embedding_id(assigns)
      )

    ~H"""
    <div id={@id} class="flex flex-col gap-3.5">
      <Frame.part
        title={gettext("Knowledge")}
        sub={
          gettext(
            "How search finds notes: by meaning, with a model that embeds them, and with a reranker that orders the best hits again. With neither, search finds notes by their words."
          )
        }
        testid="settings-knowledge"
      >
        <Frame.note :if={is_nil(@site_id)} testid="settings-knowledge-pick-site">
          {gettext(
            "Embeddings, the reranker and the model for voice notes are one site's. Pick a site in Settings for."
          )}
        </Frame.note>
      </Frame.part>

      <Frame.part
        title={gettext("Reading files")}
        sub={
          gettext(
            "The formats a captured file or a linked record is read in. A format a tool reads needs that tool on this server, for every site."
          )
        }
        testid="settings-knowledge-reading-part"
      >
        <:tools>
          <Frame.pill
            tone={(@unread == 0 && :ok) || :warn}
            label={reading_label(@unread)}
            testid="settings-knowledge-reading-state"
          />
        </:tools>
        <Frame.facts rows={reading_rows(@parsers)} testid="settings-knowledge-reading" />
        <Frame.note
          :for={parser <- @parsers}
          :if={parser.sentence}
          testid="settings-knowledge-reading-off"
        >
          {parser.label}: {parser.sentence}
        </Frame.note>
      </Frame.part>

      <Frame.part
        :if={@site_id}
        title={gettext("Model for embeddings")}
        sub={
          gettext(
            "Each piece of a note is embedded once, so a search finds it by meaning. Search goes on by words while the model works, and while it changes."
          )
        }
        id="settings-knowledge-embeddings"
        testid="settings-knowledge-embeddings"
      >
        <:tools>
          <Frame.pill
            tone={state_tone(@status, @models)}
            label={state_label(@status, @models)}
            testid="settings-knowledge-state"
          />
        </:tools>

        <section
          :if={@status && @status.live}
          class="mt-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-4 py-3"
          data-testid="settings-knowledge-live"
        >
          <div class="flex flex-wrap items-center gap-2.5">
            <Frame.tile tone={:g} icon="spark" size={30} />
            <span class="min-w-0 flex-auto text-[13px] font-bold text-[#17161a]">
              {@status.live.space.model}
            </span>
            <Components.action_button
              :if={unusable(@models.live)}
              phx-click={JS.focus_first(to: "#settings-knowledge-change")}
              variant={:primary}
              class="h-8! text-[12.5px]!"
              data-testid="settings-knowledge-pick-another"
            >
              {gettext("Pick another model")}
            </Components.action_button>
            <Components.action_button
              phx-click="knowledge_turn_off"
              phx-value-id={@status.live.space.id}
              phx-target={@myself}
              variant={:danger_outline}
              class="h-8! text-[12.5px]!"
              data-testid="settings-knowledge-turn-off"
            >
              {gettext("Turn off")}
            </Components.action_button>
          </div>
          <Frame.facts rows={
            space_rows(@status.live, @status.pieces, @models.live, @offers) ++ [month_row(@month)]
          } />
          <Frame.note
            :if={why = is_nil(@status.building) && unusable(@models.live)}
            testid="settings-knowledge-pick"
          >
            {why}
          </Frame.note>
          <Frame.note
            :if={is_nil(@status.building) and @status.live.space.batch_held}
            testid="settings-knowledge-waits"
          >
            {waits(@status.live.space.batch_held)}
          </Frame.note>
          <Frame.note
            :if={is_nil(@status.building) and @status.live.space.failure}
            testid="settings-knowledge-failure"
          >
            {gettext("The last batch failed: {$why} It is tried again within the hour.",
              why: @status.live.space.failure
            )}
          </Frame.note>
        </section>

        <section
          :if={@status && @status.building}
          class="mt-3 rounded-xl border border-[#dcdbf5] bg-[#f6f5fe] px-4 py-3"
          data-testid="settings-knowledge-building"
        >
          <div class="flex flex-wrap items-center gap-2.5">
            <Frame.tile tone={:l} icon="spark" size={30} />
            <span class="min-w-0 flex-auto text-[13px] font-bold text-[#17161a]">
              {gettext("Building {$model} beside the live one: {$share}%",
                model: @status.building.space.model,
                share: @status.building.share
              )}
            </span>
            <Components.action_button
              phx-click="knowledge_turn_off"
              phx-value-id={@status.building.space.id}
              phx-target={@myself}
              class="h-8! text-[12.5px]!"
              data-testid="settings-knowledge-stop"
            >
              {gettext("Stop building")}
            </Components.action_button>
          </div>
          <Frame.facts rows={space_rows(@status.building, @status.pieces, @models.building, @offers)} />
          <Frame.note :if={why = unusable(@models.building)} testid="settings-knowledge-pick">
            {why}
          </Frame.note>
          <Frame.note :if={@status.building.space.held} testid="settings-knowledge-held">
            {gettext("It waits to go live: {$why}", why: @status.building.space.held)}
          </Frame.note>
          <Frame.note :if={@status.building.space.batch_held} testid="settings-knowledge-waits">
            {waits(@status.building.space.batch_held)}
          </Frame.note>
          <Frame.note :if={@status.building.space.failure} testid="settings-knowledge-failure">
            {gettext("The last batch failed: {$why} It is tried again within the hour.",
              why: @status.building.space.failure
            )}
          </Frame.note>
        </section>

        <section
          id="settings-knowledge-change"
          class="mt-3"
          data-testid="settings-knowledge-estimate-form"
        >
          <h3 class="m-0 text-[13px] font-bold text-[#17161a]">
            {(@status && @status.live && gettext("Change the model")) ||
              gettext("Start embedding")}
          </h3>
          <div class="mt-2">
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={@form_id}
              resource={EmbeddingForm}
              current_user={@context.actor}
              submit={:external}
              notify_dirty
              defaults={
                @estimate
                |> embedding_defaults(@status, @site_id)
                |> with_offers(:embedder, @offers.knowledge_embedders)
              }
            >
              <:body :let={form}>
                <MishkaGervaz.Form.Web.Live.group form={form} name={:model} />
                <div class="mt-2 flex justify-end">
                  <Components.action_button
                    type="submit"
                    disabled={not picked?(form)}
                    class="h-8! text-[12.5px]!"
                    data-testid="settings-knowledge-see-cost"
                  >
                    {gettext("See what it costs")}
                  </Components.action_button>
                </div>
              </:body>
            </.live_component>
          </div>
          <Frame.note :if={@without != []} testid="settings-knowledge-without">
            {without_text(@without)}
            <span :if={Enum.any?(@without, & &1.address?)}>
              {gettext(
                "When a service has one at another address of the same host, type that address on its page: Replace the key, then More."
              )}
            </span>
            <.link
              :for={provider <- @without}
              navigate={Routes.provider_path(provider.slug, "overview")}
              class="ml-1 font-semibold underline"
            >
              {gettext("Open {$provider}", provider: provider.name)}
            </.link>
          </Frame.note>
        </section>

        <section
          :if={@estimate}
          class="mk-in mt-3 rounded-xl border border-[#f0e1b8] bg-[#fdf8ea] px-4 py-3"
          data-testid="settings-knowledge-estimate"
        >
          <div class="text-[13px] font-bold text-[#17161a]">
            {gettext(
              ".input {$n :number}\n.match $n\none {{{$model} would embed 1 piece, about {$tokens} tokens, {$most} at most.}}\n* {{{$model} would embed {$n} pieces, about {$tokens} tokens, {$most} at most.}}",
              n: @estimate.estimate.pieces,
              model: @estimate.model,
              tokens: Localized.number(@estimate.estimate.tokens),
              most: Localized.number(@estimate.estimate.tokens_most)
            )}
          </div>
          <Frame.facts rows={estimate_rows(@estimate.estimate)} />
          <div class="mt-3 flex flex-wrap justify-end gap-2">
            <Components.action_button
              phx-click="knowledge_estimate_cancel"
              phx-target={@myself}
              class="h-8! text-[12.5px]!"
              data-testid="settings-knowledge-estimate-cancel"
            >
              {gettext("Cancel")}
            </Components.action_button>
            <Components.action_button
              variant={:primary}
              phx-click="knowledge_start"
              phx-target={@myself}
              class="h-8! text-[12.5px]!"
              data-testid="settings-knowledge-start"
            >
              {gettext("Start")}
            </Components.action_button>
          </div>
        </section>
      </Frame.part>

      <.optional
        :if={@site_id}
        which="reranker"
        title={gettext("Reranker")}
        sub={
          gettext(
            "A model that reads the question beside each of the best hits and orders them again. It sees only what the reader may already find."
          )
        }
        turn_on={gettext("Turn on a reranker")}
        save={gettext("Save the reranker")}
        on={@reranker}
        model={@models[:reranker]}
        open={MapSet.member?(@open, "reranker")}
        round={@rounds["reranker"]}
        resource={RerankerForm}
        actor={@context.actor}
        defaults={
          @reranker
          |> reranker_defaults(@site_id)
          |> with_offers(:reranker, @offers.knowledge_rerankers)
        }
        target={@myself}
      />

      <.optional
        :if={@site_id && @voice_parser}
        which="voice"
        title={gettext("Model for voice notes")}
        sub={
          gettext(
            "A model that writes out what is said in a recording kept in Capture, so the note is found by its words. The recording is sent to this provider alone. With none, a recording is refused."
          )
        }
        turn_on={gettext("Turn on a model for voice notes")}
        save={gettext("Save the model for voice notes")}
        on={@voice}
        model={@models[:voice]}
        open={MapSet.member?(@open, "voice")}
        round={@rounds["voice"]}
        resource={VoiceForm}
        actor={@context.actor}
        defaults={
          @voice
          |> voice_defaults(@site_id, @voice_parser)
          |> with_offers(:parser, @offers.knowledge_parsers)
        }
        target={@myself}
      />
    </div>
    """
  end

  attr(:which, :string, required: true)
  attr(:title, :string, required: true)
  attr(:sub, :string, required: true)
  attr(:turn_on, :string, required: true)
  attr(:save, :string, required: true)
  attr(:on, :any, required: true, doc: "What the site picked; nil while it is off.")
  attr(:model, :any, required: true, doc: "The picked model as a call finds it.")
  attr(:open, :boolean, required: true)
  attr(:round, :integer, required: true)
  attr(:resource, :atom, required: true)
  attr(:actor, :map, required: true)
  attr(:defaults, :map, required: true)
  attr(:target, :any, required: true)

  # A model the site may do without: its form is on the page only while it is on, or once a person
  # presses its Turn on.
  defp optional(assigns) do
    assigns =
      assign(assigns,
        testid: "settings-knowledge-" <> assigns.which,
        form: optional_id(assigns.which, assigns.round)
      )

    ~H"""
    <Frame.part title={@title} sub={@sub} testid={@testid}>
      <:tools>
        <Frame.pill
          tone={(@on && model_tone(@model)) || :mute}
          label={(@on && model_label(@on.model, @model)) || gettext("Off")}
          testid={@testid <> "-state"}
        />
        <Components.action_button
          :if={@on}
          phx-click="knowledge_off"
          phx-value-which={@which}
          phx-target={@target}
          variant={:danger_outline}
          class="h-8! text-[12.5px]!"
          data-testid={@testid <> "-off"}
        >
          {gettext("Turn off")}
        </Components.action_button>
      </:tools>
      <Frame.note :if={why = @on && unusable(@model)} testid={@testid <> "-pick"}>
        {why}
      </Frame.note>
      <div :if={is_nil(@on) and not @open} class="mt-3 flex justify-end">
        <Components.action_button
          phx-click="knowledge_open"
          phx-value-which={@which}
          phx-target={@target}
          class="h-8! text-[12.5px]!"
          data-testid={@testid <> "-turn-on"}
        >
          {@turn_on}
        </Components.action_button>
      </div>
      <div :if={@on || @open} class="mt-3">
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form}
          resource={@resource}
          current_user={@actor}
          submit={:external}
          notify_dirty
          defaults={@defaults}
        />
      </div>
      <div :if={@on || @open} class="mt-2 flex flex-wrap justify-end gap-2">
        <Components.action_button
          :if={is_nil(@on)}
          phx-click="knowledge_cancel"
          phx-value-which={@which}
          phx-target={@target}
          class="h-8! text-[12.5px]!"
          data-testid={@testid <> "-cancel"}
        >
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form <> "-form"}
          class="h-8! text-[12.5px]!"
          data-testid={@testid <> "-save"}
        >
          {(@on && @save) || gettext("Turn it on")}
        </Components.action_button>
      </div>
    </Frame.part>
    """
  end

  defp reading_label(0), do: gettext("Every format is read")

  defp reading_label(count),
    do:
      gettext(
        ".input {$n :number}\n.match $n\none {{1 format is off}}\n* {{{$n} formats are off}}",
        n: count
      )

  defp reading_rows(parsers),
    do:
      for(
        parser <- parsers,
        do: {parser.label, (parser.sentence && gettext("Off")) || gettext("Read")}
      )

  defp state_tone(%{live: %{}}, %{live: live}), do: model_tone(live)
  defp state_tone(_status, _models), do: :mute

  # The note under it says why and what to do, so the pill does not say it twice.
  defp state_label(%{live: %{space: %{model: model}}}, %{live: live}),
    do: model_label(model, live)

  defp state_label(_status, _models), do: gettext("Off: search by words")

  # A model kept earlier that cannot be called now is not on, whatever the site still holds of it.
  defp model_tone(found), do: if(unusable(found), do: :warn, else: :ok)

  defp model_label(model, found) do
    case unusable(found) do
      nil -> gettext("On: {$model}", model: model)
      _why -> gettext("Not working")
    end
  end

  defp waits(why),
    do:
      gettext(
        "Embedding waits, and keeps what it has done: {$why} It looks again every minute and goes on by itself once there is room.",
        why: why
      )

  defp space_rows(%{space: space, embedded: embedded, share: share}, pieces, model, offers) do
    [
      embeds_with(space, model, offers.knowledge_embedders),
      {gettext("Embedded"),
       gettext("{$embedded} of {$pieces} pieces ({$share}%)",
         embedded: Localized.number(embedded),
         pieces: Localized.number(pieces),
         share: share
       )}
    ]
  end

  # The site's Knowledge as By model counts it, so the two pages say one number.
  defp month_row(month),
    do:
      {gettext("Knowledge this month"),
       gettext(
         ".input {$count :number}\n.match $count\none {{{$cost}, 1 call}}\n* {{{$cost}, {$count} calls}}",
         cost: Words.cost(month.cost, month.unpriced_calls),
         count: month.calls
       )}

  # Who embeds now; a model that cannot be called embeds nothing, so the row names the model the
  # pieces kept so far were embedded with.
  defp embeds_with(space, model, offers) do
    case unusable(model) do
      nil -> {gettext("Embeds with"), embedder_label(space, offers)}
      _why -> {gettext("Embedded with"), space.model}
    end
  end

  # Why a model kept earlier cannot be called now, in its plugin's words; nil when it can.
  defp unusable({:ok, _model}), do: nil
  defp unusable({:error, sentence}), do: sentence
  defp unusable(_none), do: gettext("This model is not offered any more.")

  defp estimate_rows(estimate) do
    [
      {gettext("Cost"),
       (is_number(estimate.cost) && about(estimate)) || gettext("not known for this model")},
      {gettext("Size of a vector"),
       (estimate.dimensions && Localized.number(estimate.dimensions)) ||
         gettext("learned from its first answer")},
      {gettext("Searched"),
       (estimate.indexed? && gettext("through an index")) ||
         gettext("by reading every vector: bigger than the index takes")}
    ]
  end

  defp without_text(connected),
    do:
      gettext(
        ".input {$n :number}\n.match $n\none {{{$names} is connected, but has no model for search by meaning.}}\n* {{{$names} are connected, but have no model for search by meaning.}}",
        n: length(connected),
        names: Localized.list(Enum.map(connected, & &1.name))
      )

  # Whether the form holds a model, picked in the list or typed, so See what it costs may ask.
  defp picked?(%{state: %{form: %Phoenix.HTML.Form{} = form} = state}),
    do:
      Enum.any?([(state.field_values || %{})[:model], form[:model].value], &(&1 not in [nil, ""]))

  defp picked?(_form), do: false

  # The form opens on the model just priced, else on the site's saved choice (its live model), so
  # Cancel of a price puts the saved model back instead of an empty picker.
  defp embedding_defaults(%EmbeddingForm{} = asked, _status, site_id),
    do: %{
      site_id: site_id,
      embedder: asked.embedder,
      provider: asked.provider,
      model: asked.model,
      connection: asked.connection
    }

  defp embedding_defaults(_none, %{live: %{space: space}}, site_id),
    do: %{
      site_id: site_id,
      embedder: space.embedder,
      provider: (space.settings || %{})["provider"],
      model: space.model,
      connection: (space.settings || %{})["connection"]
    }

  defp embedding_defaults(_none, _status, site_id), do: %{site_id: site_id}

  defp reranker_defaults(%{key: key, model: model, settings: settings}, site_id),
    do: %{
      site_id: site_id,
      reranker: key,
      provider: settings["provider"],
      model: model,
      connection: settings["connection"]
    }

  defp reranker_defaults(_off, site_id), do: %{site_id: site_id}

  defp voice_defaults(nil, site_id, parser),
    do: %{site_id: site_id, parser: Plugins.key(parser)}

  defp voice_defaults(%{model: model, settings: settings}, site_id, parser),
    do: %{
      site_id: site_id,
      parser: Plugins.key(parser),
      provider: settings["provider"],
      model: model,
      price_minute: settings["price_minute"]
    }

  # What the form offers, read with the part. A pick kept on a provider that is not offered now (or
  # on none, as a space kept before spaces named one) starts empty, so nothing hidden is priced.
  defp with_offers(defaults, field, offers) do
    defaults = Map.put(defaults, :offers, offers)
    offered = offers[defaults[field]]

    case is_nil(offered) or Enum.any?(offered, &(&1.key == defaults[:provider])) do
      true -> defaults
      false -> Map.merge(defaults, %{provider: nil, model: nil})
    end
  end

  # The provider's name when the space works through one, else the embedder's.
  defp embedder_label(%{embedder: key, settings: settings}, offers) do
    slug = (settings || %{})["provider"]

    case {offers |> Map.get(key, []) |> Enum.find(&(&1.key == slug)), Embedder.fetch(key)} do
      {%{label: label}, _embedder} -> label
      {nil, {:ok, module}} -> slug || module.info().label
      {nil, :error} -> key
    end
  end

  defp dollars(%Decimal{} = cost), do: cost |> Decimal.to_float() |> dollars()

  defp dollars(cost) when is_number(cost) and cost > 0 and cost < 0.0001,
    do: gettext("under $0.0001")

  defp dollars(cost) when is_number(cost),
    do: gettext("${$cost :number maximumFractionDigits=4}", cost: cost)

  defp dollars(_cost), do: gettext("$0")

  # What a person may be billed at most, so the bill is no surprise.
  defp about(%{cost: cost, cost_most: most}) do
    case {dollars(cost), dollars(most)} do
      {same, same} -> same
      {about, most} -> gettext("about {$cost}, {$most} at most", cost: about, most: most)
    end
  end

  # What search does while the new model builds: as before with a live one that works, by words with
  # one that cannot be called.
  defp start_text(estimate, %{live: %{space: %{model: live}}}, found) do
    said = [
      pieces: Localized.number(estimate.pieces),
      live: live,
      cost: cost_text(estimate)
    ]

    case unusable(found) do
      nil ->
        gettext(
          "It embeds {$pieces} pieces beside {$live}, for {$cost}. Search goes on with {$live} until the new model has every piece, then swaps in one step.",
          said
        )

      _why ->
        gettext(
          "It embeds {$pieces} pieces beside {$live}, for {$cost}. {$live} does not work now, so search goes by words until the new model has every piece, then swaps in one step.",
          said
        )
    end
  end

  defp start_text(estimate, _status, _found),
    do:
      gettext(
        "It embeds {$pieces} pieces, for {$cost}. Search finds by meaning at once, the rest by words until each piece is embedded.",
        pieces: Localized.number(estimate.pieces),
        cost: cost_text(estimate)
      )

  defp cost_text(%{cost: cost} = estimate) when is_number(cost), do: about(estimate)
  defp cost_text(_estimate), do: gettext("a cost not known for this model")

  defp started_text(%{state: :live, model: model}),
    do:
      gettext("{$model} is embedding the site. Search finds by meaning from now on.",
        model: model
      )

  defp started_text(%{model: model}),
    do:
      gettext("{$model} is building beside the live model. It swaps in once it has every piece.",
        model: model
      )

  defp off_title(%{state: :live, model: model}),
    do: gettext("Turn off {$model}?", model: model)

  defp off_title(%{model: model}), do: gettext("Stop building {$model}?", model: model)

  defp off_text(%{state: :live}),
    do:
      gettext(
        "Search finds notes by their words alone again. Its vectors are deleted a little later; starting a model again embeds every note again."
      )

  defp off_text(_building),
    do: gettext("The live model stays. What the new one embedded so far is deleted.")

  defp off_done(%{state: :live}), do: gettext("Embeddings are off. Search is by words.")
  defp off_done(_building), do: gettext("The new model stopped. The live one stays.")
end
