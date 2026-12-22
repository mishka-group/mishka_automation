# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.ModelPick do
  @moduledoc """
  A model picked from a long list, in a gervaz form's own field: a button that says the model
  chosen and opens a list to search, 20 at a time (`page/0`). The jobs of the Settings page draw it
  in place of a select once more models than that may take a job
  (`MishkaAutomationWeb.FieldTypes.JobRows`).

  The search looks in every model, not only in those shown, and reads nothing. The choices are
  radios of the form under `name`, so a pick is a change of the form like any other; a hidden input
  before them holds the value while its radio is not drawn. The search box is no part of the form:
  typing in it is no change to save, and Enter in it saves nothing.

      <.live_component module={ModelPick} id="site-jobs-0-default-model" name="form[jobs][default][model]"
        value={@model} fixed={[{"No model", ""}]} models={@models} label="Model of the job Default"
        testid="settings-job-default-model" />

  ## Test ids

  `<testid>` (the button), `<testid>-search`, `<testid>-choice` (`data-value`), `<testid>-more`,
  `<testid>-none`.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers, as: Params
  alias Phoenix.LiveView.JS

  @page 20

  # The arrow of gervaz's selects (`MishkaAutomationWeb.UIAdapter`), at this button's height.
  @arrow "pe-6 bg-[linear-gradient(45deg,transparent_50%,#8a877f_50%),linear-gradient(135deg,#8a877f_50%,transparent_50%)] bg-[position:calc(100%-13px)_13px,calc(100%-8px)_13px] bg-[size:5px_5px] bg-no-repeat"

  @doc "How many models the list shows at a time, and the most a plain select holds."
  @spec page() :: pos_integer()
  def page, do: @page

  @impl true
  def mount(socket), do: {:ok, socket |> assign(:disabled, false) |> closed()}

  @impl true
  def handle_event("toggle", _params, %{assigns: %{open?: false}} = socket),
    do: {:noreply, assign(socket, :open?, true)}

  def handle_event("toggle", _params, socket), do: {:noreply, closed(socket)}
  def handle_event("close", _params, socket), do: {:noreply, closed(socket)}

  def handle_event("search", %{"value" => text}, socket) do
    case Params.search_text(text) do
      same when same == socket.assigns.q -> {:noreply, socket}
      q -> {:noreply, assign(socket, q: q, shown: @page)}
    end
  end

  def handle_event("more", _params, socket), do: {:noreply, update(socket, :shown, &(&1 + @page))}
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp closed(socket), do: assign(socket, open?: false, q: nil, shown: @page)

  @impl true
  def render(assigns) do
    %{fixed: fixed, models: models, value: value, q: q, shown: shown} = assigns
    found = Providers.found(models, q, &elem(&1, 0))

    assigns =
      assign(assigns,
        arrow: @arrow,
        chosen:
          Enum.find_value(fixed ++ models, value, fn {label, id} -> id == value && label end),
        choices: (q && Enum.take(found, shown)) || fixed ++ Enum.take(found, shown),
        more?: length(found) > shown
      )

    ~H"""
    <div id={@id} class="min-w-0" phx-click-away={@open? && "close"} phx-target={@myself}>
      <input type="hidden" id={@id <> "-value"} name={@name} value={@value} disabled={@disabled} />
      <button
        type="button"
        phx-click="toggle"
        phx-target={@myself}
        disabled={@disabled}
        aria-label={"#{@label}: #{@chosen}"}
        aria-expanded={to_string(@open?)}
        aria-controls={@id <> "-list"}
        class={[
          "block h-8 w-full min-w-0 cursor-pointer truncate rounded-[9px] border border-[#ecebe6] bg-white ps-2 text-left text-[11px] font-semibold text-[#17161a] outline-none",
          @arrow,
          Components.mono_font()
        ]}
        data-value={@value}
        data-testid={@testid}
      >
        {@chosen}
      </button>
      <div
        :if={@open? and not @disabled}
        id={@id <> "-list"}
        class="mt-1 overflow-hidden rounded-[9px] border border-[#ecebe6] bg-white"
        phx-window-keydown="close"
        phx-key="Escape"
        phx-target={@myself}
      >
        <div class="p-1.5" data-testid={@testid <> "-search"}>
          <input
            type="text"
            id={@id <> "-q"}
            form=""
            value={@q}
            autocomplete="off"
            aria-label={gettext("Search the models")}
            placeholder={gettext("Search the models…")}
            phx-keyup="search"
            phx-debounce="200"
            phx-target={@myself}
            phx-mounted={JS.focus()}
            class="mk-field h-8 w-full rounded-[9px] border border-[#ecebe6] bg-white px-2.5 text-[11.5px] font-medium text-[#3a382f] outline-none"
          />
        </div>
        <div role="radiogroup" aria-label={@label} class="max-h-60 overflow-y-auto">
          <label
            :for={{label, id} <- @choices}
            :key={id}
            class={[
              "flex cursor-pointer items-start gap-1.5 px-2.5 py-[7px] text-[11px] font-semibold hover:bg-[#f7f6f3]",
              (id == @value && "bg-[#f2f1fc] text-[#4f4bcc]") || "text-[#3a382f]",
              Components.mono_font()
            ]}
            data-value={id}
            data-testid={@testid <> "-choice"}
          >
            <input
              type="radio"
              name={@name}
              value={id}
              checked={id == @value}
              class="m-0 mt-0.5 size-3 flex-none accent-[#5b57d6]"
            />
            <span class="min-w-0 break-words">{label}</span>
          </label>
          <p
            :if={@choices == []}
            role="status"
            class="m-0 px-2.5 py-3 text-[11.5px] font-medium text-[#6f6d68]"
            data-testid={@testid <> "-none"}
          >
            {gettext("No model matches")}
          </p>
          <button
            :if={@more?}
            type="button"
            phx-click="more"
            phx-target={@myself}
            class="w-full cursor-pointer border-0 border-t border-[#f0efea] bg-white px-2.5 py-2 text-left text-[11.5px] font-bold text-[#4f4bcc]"
            data-testid={@testid <> "-more"}
          >
            {gettext("Show more models")}
          </button>
        </div>
      </div>
    </div>
    """
  end
end
