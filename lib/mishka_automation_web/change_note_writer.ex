# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ChangeNoteWriter do
  @moduledoc """
  The icon at the foot of a "What changed" field that lets a model write the text
  (`MishkaAutomation.ChangeNote`), with the gear beside it that picks another model for this one window.

  It is drawn around a gervaz form's own text area by `MishkaAutomationWeb.UIAdapter.textarea/1`, for a
  field whose `extra` holds a `writer`:

      field :note, :textarea do
        ui do
          extra fn state -> %{writer: state.defaults[:writer]} end
        end
      end

  and the page gives the form the writer in its `defaults`, one map kept as long as the form is:

      writer: %{
        form: "publish-note",
        field: :note,
        site_id: workflow.site_id,
        person: @current_user,
        write: {MishkaAutomation.Builder.PublishNote.Writer, :write, [workflow.id]}
      }

  `write` is called with the person and the id of the model they picked, or nil, after its own arguments,
  and answers `{:ok, text, wrote}`, `wrote` being which model it was (`MishkaAutomation.Spend.AnsweredBy.asked/1`),
  `{:ok, text}` where that is not known, or `{:error, sentence}`. It checks there that the person may have the
  note, at each press. A field with no writer is the plain text area.

  It only fills the field: nothing is saved. "Put mine back" gives back what the model's text took the place
  of, as long as nobody typed since. The page goes on while the model writes, and a text typed meanwhile
  stays: the model's is offered under it. When the answer is there the browser is asked first for what is
  still on its way from the keyboard (`put`), so no letter is lost. Once the window closes, the answer goes
  nowhere: the read under way ends by itself (`MishkaGervaz.Messages.start_read/3`).

  ## The focus

  The icon keeps the focus while the model writes and after: it is `aria-disabled`, never `disabled`, and
  the line that says so stands in the bar all the time, empty at first, since the browser moves a button, and
  takes the focus from it, when something new is drawn before it. LiveView never draws over a field somebody
  is in, so a field with the cursor gives it to the line that says it is done and gets it back once the text
  is drawn. A button that goes with its press hands the focus to the icon, and "Keep mine" to the field.

  Whether a model can write is read once, after the field is drawn (`MishkaAutomation.ChangeNote.standing/2`,
  three queries), and the site's models when the gear is pressed.

  ## Test ids

  `change-note-write` (`aria-disabled` with its reason as `title`, and with `aria-busy` while it writes),
  `change-note-busy` (the line that says it writes),
  `change-note-gear`, `change-note-set-up` (the link to Settings in the gear's place where no model is
  set), `change-note-models`, `change-note-said`, `change-note-undo`, `change-note-offer`,
  `change-note-take`, `change-note-leave`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{ChangeNote, Scope}
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomationWeb.{AnsweredBy, Components, Helpers, Routes, UIAdapter}
  alias MishkaGervaz.Form.Web.Live, as: Form
  alias MishkaGervaz.Messages
  alias Phoenix.LiveView.JS

  @page 20

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       standing: nil,
       may_set?: false,
       value: "",
       busy?: false,
       asked_on: "",
       ready: nil,
       written: nil,
       mine: nil,
       back?: false,
       offer: nil,
       wrote: nil,
       said: nil,
       row?: false,
       models: nil,
       default: nil,
       picked: nil,
       open?: false,
       search: "",
       shown: @page
     )}
  end

  @impl true
  def update(assigns, socket) do
    first? = not Map.has_key?(socket.assigns, :writer)

    new_socket =
      socket
      |> assign(Map.delete(assigns, :value))
      |> assign(:picks?, ChangeNote.picks?(assigns.writer.site_id))
      |> valued(text(assigns.value))

    {:ok, if(first? and connected?(socket), do: read_standing(new_socket), else: new_socket)}
  end

  # A text that is neither the one before nor the model's is the person's own, and ends the way back.
  defp valued(%{assigns: %{value: same}} = socket, same), do: socket

  defp valued(%{assigns: %{written: same, back?: true}} = socket, same),
    do: socket |> assign(value: same, back?: false) |> cursor_back()

  defp valued(%{assigns: %{written: same}} = socket, same), do: assign(socket, :value, same)
  defp valued(socket, value), do: assign(socket, value: value, mine: nil, back?: false)

  defp text(nil), do: ""
  defp text(value), do: to_string(value)

  # Who may set a model is asked only where there is none.
  defp read_standing(%{assigns: %{writer: %{site_id: site_id, person: person}}} = socket) do
    Messages.start_read(socket, :standing, fn ->
      case ChangeNote.standing(site_id, person) do
        {:error, :no_model, _sentence} = none ->
          {none, Scope.may?(MishkaAutomation.ModelJob, :set, person, site_id)}

        standing ->
          {standing, false}
      end
    end)
  end

  defp read_models(%{assigns: %{writer: %{site_id: site_id}}} = socket),
    do: Messages.start_read(socket, :models, fn -> ChangeNote.models(site_id) end)

  ## What a person presses

  @impl true
  def handle_event("write", _params, %{assigns: %{standing: :ok, busy?: false}} = socket) do
    %{writer: %{write: {module, function, args}, person: person}, picked: picked} = socket.assigns

    new_socket =
      socket
      |> assign(busy?: true, asked_on: socket.assigns.value, offer: nil, said: nil)
      |> Messages.start_read(:write, fn -> apply(module, function, args ++ [person, picked]) end)

    {:noreply, new_socket}
  end

  def handle_event("write", _params, %{assigns: %{standing: {:error, _why, sentence}}} = socket),
    do: {:noreply, assign(socket, :said, {:error, sentence})}

  def handle_event("put", _params, %{assigns: %{ready: text}} = socket) when is_binary(text) do
    case socket.assigns do
      %{value: same, asked_on: same} -> {:noreply, put_written(socket, text)}
      _typed_meanwhile -> {:noreply, socket |> offer(text) |> cursor_back()}
    end
  end

  def handle_event("take", _params, %{assigns: %{offer: text}} = socket) when is_binary(text),
    do: {:noreply, put_written(socket, text)}

  def handle_event("leave", _params, socket), do: {:noreply, assign(socket, :offer, nil)}

  def handle_event("undo", _params, %{assigns: %{mine: mine}} = socket) when is_binary(mine) do
    fill(socket, mine)
    {:noreply, assign(socket, mine: nil, written: nil, said: nil)}
  end

  ## The model for this window

  def handle_event("gear", _params, %{assigns: %{row?: true}} = socket),
    do: {:noreply, socket |> shut() |> assign(:row?, false)}

  def handle_event("gear", _params, %{assigns: %{standing: :ok, picks?: true}} = socket),
    do: {:noreply, socket |> assign(row?: true, open?: true) |> read_models()}

  def handle_event("relation_focus", _params, socket),
    do: {:noreply, assign(socket, :open?, true)}

  def handle_event("relation_search", %{"value" => term}, socket) when is_binary(term),
    do: {:noreply, assign(socket, open?: true, search: String.trim(term), shown: @page)}

  def handle_event("relation_load_more", _params, socket),
    do: {:noreply, update(socket, :shown, &(&1 + @page))}

  def handle_event("relation_close_dropdown", _params, socket), do: {:noreply, shut(socket)}

  def handle_event("relation_select", %{"id" => id}, %{assigns: %{models: [_ | _]}} = socket) do
    case List.keymember?(socket.assigns.models, id, 1) do
      true -> {:noreply, socket |> shut() |> assign(:picked, id)}
      false -> {:noreply, shut(socket)}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp shut(socket), do: assign(socket, open?: false, search: "", shown: @page)

  ## What comes back

  @impl true
  def handle_async(name, result, socket) do
    case Messages.read_answered(socket, name) do
      {:stale, stale_socket} -> {:noreply, stale_socket}
      {:fresh, fresh_socket} -> {:noreply, known(fresh_socket, name, result)}
    end
  end

  defp known(socket, :write, {:ok, {:ok, text, wrote}}),
    do: socket |> assign(:wrote, wrote) |> answered({:ok, text})

  defp known(socket, :write, {:ok, answer}),
    do: socket |> assign(:wrote, nil) |> answered(answer)

  defp known(socket, :write, {:exit, _reason}) do
    sentence = gettext("The model gave no answer. Write it yourself, or try again.")
    answered(socket, {:error, sentence})
  end

  defp known(socket, :standing, {:ok, {standing, may_set?}}),
    do: assign(socket, standing: standing, may_set?: may_set?)

  defp known(socket, :models, {:ok, %{models: models, default: default}}),
    do: assign(socket, models: models, default: default)

  defp known(socket, _name, {:exit, _reason}), do: socket

  defp answered(%{assigns: %{value: same, asked_on: same}} = socket, {:ok, text}) do
    wrapper = socket.assigns.id

    js =
      JS.focus(to: "##{wrapper}:has(textarea:focus) [data-role=change-note-said]")
      |> JS.push("put", target: socket.assigns.myself)

    socket |> assign(:ready, text) |> Helpers.exec_js(wrapper, js)
  end

  defp answered(socket, {:ok, text}), do: offer(socket, text)

  defp answered(socket, {:error, sentence}),
    do: assign(socket, busy?: false, said: {:error, sentence})

  defp offer(socket, text), do: assign(socket, ready: nil, busy?: false, offer: text)

  # Once the text is drawn the cursor goes back to the field that gave it away, and only there.
  defp cursor_back(%{assigns: %{id: id}} = socket) do
    js = JS.focus(to: "##{id}:has([data-role=change-note-said]:focus) textarea")
    Helpers.exec_js(socket, id, js)
  end

  # A text the model wrote before is not the person's own, so a second press keeps what was.
  defp put_written(%{assigns: %{value: value, written: written, mine: mine}} = socket, text) do
    new_socket =
      assign(socket,
        busy?: false,
        ready: nil,
        offer: nil,
        written: text,
        mine: if(value == written, do: mine, else: own(value)),
        back?: value != text,
        said: {:ok, gettext("A model wrote it. Read it before you go on.")}
      )

    case value do
      ^text ->
        cursor_back(new_socket)

      _other ->
        fill(new_socket, text)
        new_socket
    end
  end

  defp own(value), do: if(String.trim(value) == "", do: nil, else: value)

  defp fill(%{assigns: %{writer: %{form: form, field: field}}}, text),
    do: Form.put_values(form, %{field => text})

  ## The field

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        why: why(assigns.standing),
        picker: picker(assigns),
        to_icon: JS.focus(to: "##{assigns.id}-write")
      )

    ~H"""
    <div id={@id} class="min-w-0" data-testid="change-note">
      <div class="overflow-hidden rounded-[11px] border border-[#e2e0d9] bg-white transition-shadow has-[textarea:focus]:border-[#c3c1f0] has-[textarea:focus]:shadow-[0_0_0_3px_rgba(91,87,214,0.1)]">
        {render_slot(@inner_block, if(@busy?, do: 0))}
        <div class="flex h-9 items-center gap-1 px-1.5" data-testid="change-note-bar">
          <span
            id={@id <> "-busy"}
            role="status"
            class="ms-1.5 min-w-0 truncate text-[11.5px] font-medium text-[#6f6d68]"
            data-testid="change-note-busy"
          >
            <span :if={@busy?}>{gettext("A model writes it…")}</span>
          </span>
          <span class="flex-auto"></span>
          <button
            type="button"
            id={@id <> "-write"}
            phx-click="write"
            phx-target={@myself}
            aria-label={gettext("Write it with a model")}
            aria-disabled={to_string(@standing != :ok or @busy?)}
            aria-busy={to_string(@busy?)}
            aria-describedby={@why && @id <> "-why"}
            title={@why || gettext("A model compares the two versions and writes it for you")}
            class={[
              icon_class(),
              (@standing == :ok && "cursor-pointer text-[#4f4bcc] hover:bg-[#f2f1fc]") ||
                "cursor-default text-[#bdbab3]"
            ]}
            data-testid="change-note-write"
          >
            <span
              :if={@busy?}
              class="size-[14px] animate-spin rounded-full border-2 border-[#dcdaf7] border-t-[#5b57d6] motion-reduce:animate-none"
            ></span>
            <Components.glyph :if={not @busy?} name="spark" size={16} />
          </button>
          <span :if={@why} id={@id <> "-why"} class="sr-only">{@why}</span>
          <button
            :if={@picks? and @standing == :ok}
            type="button"
            phx-click="gear"
            phx-target={@myself}
            aria-label={gettext("Pick the model for this note")}
            aria-expanded={to_string(@row?)}
            aria-controls={@id <> "-models"}
            title={gettext("Pick the model for this note")}
            class={[
              icon_class(),
              "cursor-pointer hover:bg-[#f7f6f3]",
              ((@row? or @picked not in [nil, @default]) && "text-[#4f4bcc]") || "text-[#8a877f]"
            ]}
            data-testid="change-note-gear"
          >
            <Components.glyph name="cog" size={15} />
          </button>
          <.link
            :if={@may_set?}
            href={Routes.settings_path("models")}
            aria-label={gettext("Set a model in Settings")}
            title={gettext("Set a model in Settings")}
            class={[icon_class(), "text-[#4f4bcc] hover:bg-[#f2f1fc]"]}
            data-testid="change-note-set-up"
          >
            <Components.glyph name="cog" size={15} />
          </.link>
        </div>
      </div>
      <div
        :if={@row?}
        id={@id <> "-models"}
        class="mt-1.5"
        phx-mounted={JS.focus(to: "##{@id}-model")}
        data-testid="change-note-models"
      >
        <label
          id={@id <> "-model-label"}
          for={@id <> "-model"}
          class="mb-1 block text-[11.5px] font-bold text-[#3a382f]"
        >
          {gettext("Model for this note")}
        </label>
        {UIAdapter.search_select(@picker)}
      </div>
      <div
        id={@id <> "-said"}
        data-role="change-note-said"
        tabindex="-1"
        class={[
          "flex flex-wrap items-center gap-x-2.5 gap-y-1 text-[11.5px] leading-[1.45] font-medium outline-none",
          (@said || @mine) && "mt-1.5"
        ]}
        role={if match?({:error, _sentence}, @said), do: "alert", else: "status"}
        data-testid="change-note-said"
      >
        <span :if={@said} class={said_class(@said)}>{elem(@said, 1)}</span>
        <.link :if={@said && @may_set?} href={Routes.settings_path("models")} class={link_class()}>
          {gettext("Set a model in Settings")}
        </.link>
        <button
          :if={@mine && is_nil(@offer)}
          type="button"
          phx-click={@to_icon |> JS.push("undo", target: @myself)}
          class={link_class()}
          data-testid="change-note-undo"
        >
          <Components.glyph name="undo" size={13} /> {gettext("Put mine back")}
        </button>
      </div>
      <AnsweredBy.line
        :if={@wrote && (@offer || match?({:ok, _sentence}, @said))}
        id={@id <> "-by"}
        by={@wrote.by}
        at={@wrote.at}
        cost={@wrote.cost}
        site_id={@writer.site_id}
        testid="change-note-by"
      />
      <div id={@id <> "-offer"} role="status">
        <div
          :if={@offer}
          class="mt-1.5 rounded-[10px] border border-[#dcdaf7] bg-[#f7f6fe] px-3 py-2 text-[12px] font-medium text-[#3a382f]"
          data-testid="change-note-offer"
        >
          <p class="m-0 text-[11.5px] text-[#6f6d68]">
            {gettext("You typed while the model wrote, so yours stays. It wrote:")}
          </p>
          <p class="m-0 mt-0.5 break-words" dir="auto">{@offer}</p>
          <div class="mt-1.5 flex flex-wrap gap-3">
            <button
              type="button"
              phx-click={@to_icon |> JS.push("take", target: @myself)}
              class={link_class()}
              data-testid="change-note-take"
            >
              {gettext("Use this one")}
            </button>
            <button
              type="button"
              phx-click={JS.focus(to: "##{@id} textarea") |> JS.push("leave", target: @myself)}
              class={link_class()}
              data-testid="change-note-leave"
            >
              {gettext("Keep mine")}
            </button>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp why({:error, _why, sentence}), do: sentence
  defp why(_standing), do: nil

  defp icon_class,
    do:
      "grid size-7 flex-none place-items-center rounded-[8px] outline-none focus-visible:shadow-[0_0_0_3px_rgba(91,87,214,0.25)] pointer-coarse:size-9"

  defp link_class,
    do:
      "inline-flex cursor-pointer items-center gap-1 text-[11.5px] font-bold text-[#4f4bcc] hover:underline"

  defp said_class({:error, _sentence}), do: "text-[#a5294a]"
  defp said_class({:ok, _sentence}), do: "text-[#6f6d68]"

  # The models as gervaz's combobox takes them, the one of the job marked; nil until the gear is pressed.
  defp picker(%{row?: false}), do: nil

  defp picker(assigns) do
    %{models: models, default: default, search: search, shown: shown} = assigns
    marked = Enum.map(models || [], &marked(&1, default))
    found = Providers.found(marked, (search != "" && search) || nil, &elem(&1, 0))
    value = assigns.picked || default

    %{
      __changed__: nil,
      id: assigns.id <> "-model",
      name: "change_note_model",
      filter_name: "change_note_model",
      table_id: assigns.id,
      myself: assigns.myself,
      options: Enum.take(found, shown),
      value: value,
      selected_options: Enum.filter(marked, &(elem(&1, 1) == value)),
      placeholder: gettext("Search the models…"),
      has_more?: length(found) > shown,
      loading?: is_nil(models),
      dropdown_open?: assigns.open? and models != nil,
      search_term: search,
      empty_text: gettext("No model matches"),
      min_chars: 1,
      debounce: 200
    }
  end

  defp marked({label, id}, id), do: {gettext("{$model} (default)", model: label), id}
  defp marked(model, _default), do: model
end
