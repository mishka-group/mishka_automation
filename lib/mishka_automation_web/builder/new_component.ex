# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.NewComponent do
  @moduledoc """
  A new component a decision card asks for (#412): what it draws, then its markup, so a person says yes to
  what they have seen. The same in the talk of the page editor and in Decisions.

  `component` is what the call gave (`MishkaAutomation.Builder.NewComponent`), `site_id` the card's site. It
  is drawn once, aside, with sample words in the site's own colours, in a frame that reaches nothing of this
  page (`MishkaCmsCore.Runtime.RuntimePreview`). One that cannot be drawn says so and still shows its markup.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.NewComponent
  alias MishkaCmsCore.Runtime.CspNonce
  alias MishkaGervaz.Messages

  @impl true
  def mount(socket), do: {:ok, assign(socket, :drawn, :loading)}

  @impl true
  def update(assigns, socket) do
    first? = not is_map_key(socket.assigns, :component)
    socket = assign(socket, assigns)
    %{component: component, site_id: site_id} = socket.assigns
    nonce = CspNonce.current()

    if first? and connected?(socket),
      do:
        {:ok,
         Messages.start_async(socket, :draw, fn ->
           NewComponent.preview(component, site_id, nonce)
         end)},
      else: {:ok, socket}
  end

  @impl true
  def handle_async(:draw, {:ok, drawn}, socket), do: {:noreply, assign(socket, :drawn, drawn)}

  def handle_async(:draw, {:exit, _why}, socket),
    do: {:noreply, assign(socket, :drawn, {:error, gettext("The preview could not be drawn.")})}

  @impl true
  def render(assigns) do
    ~H"""
    <div
      id={@id}
      class="mt-2 overflow-hidden rounded-[10px] border border-current/15"
      data-testid="new-component"
    >
      <p class="m-0 px-2.5 py-1.5 text-[11.5px] font-bold" dir="auto">{@component["name"]}</p>
      <p
        :if={@drawn == :loading}
        class="m-0 border-t border-current/15 px-2.5 py-3 text-[11.5px] font-medium"
      >
        {gettext("Draws the preview…")}
      </p>
      <p
        :if={match?({:error, _sentence}, @drawn)}
        class="m-0 border-t border-current/15 px-2.5 py-3 text-[11.5px] font-medium"
        data-testid="new-component-undrawn"
      >
        {elem(@drawn, 1)}
      </p>
      <iframe
        :if={match?({:ok, _document}, @drawn)}
        srcdoc={elem(@drawn, 1)}
        sandbox="allow-scripts"
        title={gettext("Preview of {$name}, with sample words", name: @component["name"])}
        class="block h-56 w-full border-0 border-t border-current/15 bg-white"
        data-testid="new-component-preview"
      ></iframe>
      <details class="border-t border-current/15" open>
        <summary class="cursor-pointer px-2.5 py-1.5 text-[11.5px] font-bold">
          {gettext("The markup")}
        </summary>
        <pre
          class="m-0 max-h-56 overflow-auto whitespace-pre-wrap break-words px-2.5 pb-2.5 font-mono text-[11px] leading-[1.55]"
          dir="ltr"
          tabindex="0"
          data-testid="new-component-markup"
          phx-no-format
        >{@component["template"]}</pre>
      </details>
      <p
        :if={takes(@component) != ""}
        class="m-0 border-t border-current/15 px-2.5 py-1.5 text-[11.5px] font-medium"
        dir="auto"
        data-testid="new-component-takes"
      >
        {gettext("Where it is placed it takes: {$names}", names: takes(@component))}
      </p>
    </div>
    """
  end

  defp takes(component) do
    names = for %{"name" => "" <> name} <- List.wrap(component["attributes"]), do: name
    Enum.join(names, ", ")
  end
end
