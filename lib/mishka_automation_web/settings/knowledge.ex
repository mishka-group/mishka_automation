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
  site it embedded, its tokens and cost so far, and why its last batch failed. A model that builds
  beside the live one shows how far it got, and why it waits to go live when a plugin holds it.
  The form (`MishkaAutomation.Knowledge.Page.EmbeddingForm`) picks an installed embedder, one of
  its models and the connection with its key, and answers what a start would embed and cost (See
  what it costs waits until a model is picked, and the form opens on the live model, Cancel of a
  price too); Start
  asks first, then starts the space (`KnowledgeSpace :start`): live at once on a site with none,
  else built beside the live one and swapped in when whole. Turn off and Stop building ask first
  (`KnowledgeSpace :turn_off`); search is by words again.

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

  Live: the page follows the site's spaces (`MishkaAutomation.MishkaAutomation.Topics.knowledge_spaces/1`) and hands
  each broadcast here, so the numbers move while a model embeds; a reranker changed elsewhere
  arrives as the site's setting.

  ## Test ids

  `settings-knowledge`, `settings-knowledge-pick-site`, `settings-knowledge-embeddings`,
  `settings-knowledge-state`, `settings-knowledge-live`, `settings-knowledge-building`,
  `settings-knowledge-failure`, `settings-knowledge-held`, `settings-knowledge-turn-off`,
  `settings-knowledge-stop`, `settings-knowledge-estimate-form`, `settings-knowledge-see-cost`,
  `settings-knowledge-estimate`, `settings-knowledge-start`, `settings-knowledge-estimate-cancel`,
  `settings-knowledge-reranker`, `settings-knowledge-reranker-state`,
  `settings-knowledge-reranker-turn-on`, `settings-knowledge-reranker-cancel`,
  `settings-knowledge-reranker-save`, `settings-knowledge-reranker-off`,
  `settings-knowledge-reading-part`, `settings-knowledge-reading-state`,
  `settings-knowledge-reading`, `settings-knowledge-reading-off`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.{Embedder, Embedding, Parser, Reranker, Spaces}
  alias MishkaAutomation.Knowledge.Page.{EmbeddingForm, RerankerForm}
  alias MishkaAutomation.KnowledgeSpace
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaGervaz.Errors
  alias MishkaGervaz.Toast

  @impl true
  def mount(socket),
    do:
      {:ok,
       assign(socket,
         round: 0,
         reranker_round: 0,
         reranker_open: false,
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
    do: assign(socket, estimate: asked, round: socket.assigns.round + 1)

  defp heard(socket, :knowledge_started),
    do: socket |> assign(estimate: nil, round: socket.assigns.round + 1) |> read()

  defp heard(socket, {:form_saved, :create, %RerankerForm{} = picked}) do
    Toast.send_toast(
      :ok,
      gettext("Search orders its best hits with {$model} now. The eval suite runs again.",
        model: picked.model
      )
    )

    socket |> closed_reranker() |> read()
  end

  defp heard(socket, :knowledge_reranker_off), do: socket |> closed_reranker() |> read()

  defp heard(socket, {:settings_changed, "automation.knowledge.reranker"}), do: read(socket)
  defp heard(socket, :knowledge_read), do: read(socket)

  defp heard(socket, %Phoenix.Socket.Broadcast{topic: "automation:knowledge_space:" <> _rest}),
    do: read(socket)

  defp heard(socket, _message), do: socket

  # The site's spaces with their progress and its reranker: three counts and the node's settings;
  # and the parsers this server can run, with no query.
  defp read(%{assigns: %{context: %{site_id: site_id}}} = socket) when is_binary(site_id),
    do:
      assign(socket,
        status: Embedding.status(site_id),
        reranker: Reranker.site(site_id),
        parsers: Parser.states()
      )

  defp read(socket), do: assign(socket, status: nil, reranker: nil, parsers: Parser.states())

  # A fresh reranker form on the next opening, so a refusal or a half-filled pick does not stay.
  defp closed_reranker(socket),
    do: socket |> assign(reranker_open: false) |> update(:reranker_round, &(&1 + 1))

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
      body: start_text(asked.estimate, socket.assigns.status),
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
    do: {:noreply, assign(socket, estimate: nil, round: socket.assigns.round + 1)}

  def handle_event("knowledge_turn_off", %{"id" => id}, socket) do
    socket.assigns.status
    |> space_of(id)
    |> ask_off(socket.assigns.context, socket.assigns.id)

    {:noreply, socket}
  end

  def handle_event("knowledge_reranker_open", _params, socket) do
    new_socket =
      socket
      |> assign(reranker_open: true)
      |> update(:reranker_round, &(&1 + 1))

    {:noreply, new_socket}
  end

  def handle_event("knowledge_reranker_cancel", _params, socket),
    do: {:noreply, closed_reranker(socket)}

  def handle_event("knowledge_reranker_off", _params, socket) do
    context = socket.assigns.context
    part = socket.assigns.id

    confirm = [
      title: gettext("Turn the reranker off?"),
      body:
        gettext(
          "Search answers the order of meaning and words again. The eval suite runs again, so its numbers show the change."
        ),
      tone: :warn,
      confirm_label: gettext("Turn it off"),
      cancel_label: gettext("Cancel")
    ]

    off = fn page_socket ->
      case Reranker.off(context.actor, context.site_id) do
        :ok ->
          send_update(__MODULE__, id: part, heard: :knowledge_reranker_off)
          Toast.push(page_socket, :warn, gettext("The reranker is off."))

        {:error, sentence} ->
          Toast.push(page_socket, :error, sentence)
      end
    end

    send(self(), {:settings_ask, confirm, off})
    {:noreply, socket}
  end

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
        form_id: "knowledge-embedding-#{assigns.round}",
        reranker_form: "knowledge-reranker-#{assigns.reranker_round}"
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
          {gettext("Embeddings and the reranker are one site's. Pick a site in Settings for.")}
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
        testid="settings-knowledge-embeddings"
      >
        <:tools>
          <Frame.pill
            tone={(@status && @status.live && :ok) || :mute}
            label={state_label(@status)}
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
          <Frame.facts rows={space_rows(@status.live, @status.pieces)} />
          <Frame.note :if={@status.live.space.failure} testid="settings-knowledge-failure">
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
          <Frame.facts rows={space_rows(@status.building, @status.pieces)} />
          <Frame.note :if={@status.building.space.held} testid="settings-knowledge-held">
            {gettext("It waits to go live: {$why}", why: @status.building.space.held)}
          </Frame.note>
          <Frame.note :if={@status.building.space.failure} testid="settings-knowledge-failure">
            {gettext("The last batch failed: {$why} It is tried again within the hour.",
              why: @status.building.space.failure
            )}
          </Frame.note>
        </section>

        <section class="mt-3" data-testid="settings-knowledge-estimate-form">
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
              defaults={embedding_defaults(@estimate, @status, @site_id)}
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
        </section>

        <section
          :if={@estimate}
          class="mk-in mt-3 rounded-xl border border-[#f0e1b8] bg-[#fdf8ea] px-4 py-3"
          data-testid="settings-knowledge-estimate"
        >
          <div class="text-[13px] font-bold text-[#17161a]">
            {gettext(
              ".input {$n :number}\n.match $n\none {{{$model} would embed 1 piece, about {$tokens} tokens.}}\n* {{{$model} would embed {$n} pieces, about {$tokens} tokens.}}",
              n: @estimate.estimate.pieces,
              model: @estimate.model,
              tokens: Frame.number(@estimate.estimate.tokens)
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

      <Frame.part
        :if={@site_id}
        title={gettext("Reranker")}
        sub={
          gettext(
            "A model that reads the question beside each of the best hits and orders them again. It sees only what the reader may already find."
          )
        }
        testid="settings-knowledge-reranker"
      >
        <:tools>
          <Frame.pill
            tone={(@reranker && :ok) || :mute}
            label={(@reranker && gettext("On: {$model}", model: @reranker.model)) || gettext("Off")}
            testid="settings-knowledge-reranker-state"
          />
          <Components.action_button
            :if={@reranker}
            phx-click="knowledge_reranker_off"
            phx-target={@myself}
            variant={:danger_outline}
            class="h-8! text-[12.5px]!"
            data-testid="settings-knowledge-reranker-off"
          >
            {gettext("Turn off")}
          </Components.action_button>
        </:tools>
        <div :if={is_nil(@reranker) and not @reranker_open} class="mt-3 flex justify-end">
          <Components.action_button
            phx-click="knowledge_reranker_open"
            phx-target={@myself}
            class="h-8! text-[12.5px]!"
            data-testid="settings-knowledge-reranker-turn-on"
          >
            {gettext("Turn on a reranker")}
          </Components.action_button>
        </div>
        <div :if={@reranker || @reranker_open} class="mt-3">
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@reranker_form}
            resource={RerankerForm}
            current_user={@context.actor}
            submit={:external}
            defaults={reranker_defaults(@reranker, @site_id)}
          />
        </div>
        <div :if={@reranker || @reranker_open} class="mt-2 flex flex-wrap justify-end gap-2">
          <Components.action_button
            :if={is_nil(@reranker)}
            phx-click="knowledge_reranker_cancel"
            phx-target={@myself}
            class="h-8! text-[12.5px]!"
            data-testid="settings-knowledge-reranker-cancel"
          >
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@reranker_form <> "-form"}
            class="h-8! text-[12.5px]!"
            data-testid="settings-knowledge-reranker-save"
          >
            {(@reranker && gettext("Save the reranker")) || gettext("Turn it on")}
          </Components.action_button>
        </div>
      </Frame.part>
    </div>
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

  defp state_label(%{live: %{space: %{model: model}}}), do: gettext("On: {$model}", model: model)
  defp state_label(_status), do: gettext("Off: search by words")

  defp space_rows(%{space: space, embedded: embedded, share: share}, pieces) do
    [
      {gettext("Embeds with"), embedder_label(space.embedder)},
      {gettext("Embedded"),
       gettext("{$embedded} of {$pieces} pieces ({$share}%)",
         embedded: Frame.number(embedded),
         pieces: Frame.number(pieces),
         share: share
       )},
      {gettext("Tokens so far"), Frame.number(space.tokens)},
      {gettext("Cost so far"), spent(space)}
    ]
  end

  # Words a model with no known price embedded cost something nobody knows; a local model's cost 0.
  defp spent(space) do
    case not Decimal.gt?(space.cost, 0) and space.tokens > 0 and is_nil(price(space)) do
      true -> gettext("not known for this model")
      false -> dollars(space.cost)
    end
  end

  defp price(space) do
    with {:ok, embedder} <- Embedder.fetch(space.embedder),
         {:ok, model} <- Embedder.model(embedder, space.settings || %{}, space.model) do
      model[:price]
    else
      :error -> nil
    end
  end

  defp estimate_rows(estimate) do
    [
      {gettext("Cost"),
       (is_number(estimate.cost) && dollars(estimate.cost)) || gettext("not known for this model")},
      {gettext("Size of a vector"),
       (estimate.dimensions && Frame.number(estimate.dimensions)) ||
         gettext("learned from its first answer")},
      {gettext("Searched"),
       (estimate.indexed? && gettext("through an index")) ||
         gettext("by reading every vector: bigger than the index takes")}
    ]
  end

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
      model: asked.model,
      connection: asked.connection
    }

  defp embedding_defaults(_none, %{live: %{space: space}}, site_id),
    do: %{
      site_id: site_id,
      embedder: space.embedder,
      model: space.model,
      connection: (space.settings || %{})["connection"]
    }

  defp embedding_defaults(_none, _status, site_id), do: %{site_id: site_id}

  defp reranker_defaults(%{key: key, model: model, settings: settings}, site_id),
    do: %{site_id: site_id, reranker: key, model: model, connection: settings["connection"]}

  defp reranker_defaults(_off, site_id), do: %{site_id: site_id}

  defp embedder_label(key) do
    case Embedder.fetch(key) do
      {:ok, module} -> module.info().label
      :error -> key
    end
  end

  defp dollars(%Decimal{} = cost), do: cost |> Decimal.to_float() |> dollars()

  defp dollars(cost) when is_number(cost) and cost > 0 and cost < 0.0001,
    do: gettext("under $0.0001")

  defp dollars(cost) when is_number(cost),
    do: gettext("${$cost :number maximumFractionDigits=4}", cost: cost)

  defp dollars(_cost), do: gettext("$0")

  defp start_text(estimate, %{live: %{space: %{model: live}}}),
    do:
      gettext(
        "It embeds {$pieces} pieces beside {$live}, about {$cost}. Search goes on with {$live} until the new model has every piece, then swaps in one step.",
        pieces: Frame.number(estimate.pieces),
        live: live,
        cost: cost_text(estimate.cost)
      )

  defp start_text(estimate, _status),
    do:
      gettext(
        "It embeds {$pieces} pieces, about {$cost}. Search finds by meaning at once, the rest by words until each piece is embedded.",
        pieces: Frame.number(estimate.pieces),
        cost: cost_text(estimate.cost)
      )

  defp cost_text(cost) when is_number(cost), do: dollars(cost)
  defp cost_text(_cost), do: gettext("a cost not known for this model")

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
