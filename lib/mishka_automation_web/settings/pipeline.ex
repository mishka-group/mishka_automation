# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Pipeline do
  @moduledoc """
  The Step pipeline part of the Settings page (#31): the hooks every step passes through, in three
  lists around the step itself (before it, after it, if it fails), each hook with its priority
  (ten apart, a lower one first), its name, who adds it and a dot that says whether it is on.

  The arrows move a hook in its list and the dot switches it; both change a draft only, which
  "Save order and switches" keeps for the site (`MishkaAutomation.Settings.Pipeline.save/3`) and Discard
  drops. The engine calls the installed plugins' hooks in the saved order and skips the ones
  switched off, from the next step of every run (`MishkaAutomation.Settings.Pipeline.chain/2`).
  The engine's own acts cannot be switched off, and "Permission and site" always runs first. The
  hooks are `MishkaAutomation.Settings.Pipeline.hooks/1`'s: the engine's acts and the installed
  plugins' hooks.

  An order saved elsewhere, a plugin switched for the site, and a hook the installer starts or
  stops draw the lists again; a draft keeps what the person moved and switched in it
  (`MishkaAutomation.Settings.Pipeline.redrafted/2`).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Settings.Pipeline, as: SitePipeline
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaGervaz.Toast

  @places [:before, :after, :error]
  @follows ["automation.pipeline", Installed.off_key()]

  @impl true
  def mount(socket), do: {:ok, assign(socket, saved: nil, draft: nil)}

  @impl true
  def update(%{heard: {:settings_changed, key}}, socket) when key in @follows,
    do: {:ok, moved(socket)}

  def update(%{heard: {:settings_moved, kinds}}, socket) do
    case MapSet.member?(kinds, :plugins) do
      true -> {:ok, moved(socket)}
      false -> {:ok, socket}
    end
  end

  def update(%{heard: _message}, socket), do: {:ok, socket}

  def update(assigns, socket), do: {:ok, Frame.open(socket, assigns, :saved, &fresh/1)}

  defp fresh(socket),
    do: assign(socket, :saved, SitePipeline.hooks(socket.assigns.context[:site_id]))

  defp moved(%{assigns: %{draft: nil}} = socket), do: fresh(socket)

  defp moved(%{assigns: %{draft: draft}} = socket) do
    %{assigns: %{saved: saved}} = new_socket = fresh(socket)

    case SitePipeline.redrafted(saved, draft) do
      ^saved -> put_draft(new_socket, nil)
      next -> put_draft(new_socket, next)
    end
  end

  defp lists(%{draft: nil, saved: saved}), do: saved
  defp lists(%{draft: draft}), do: draft

  @impl true
  def handle_event("move", %{"place" => place, "at" => at, "by" => by}, socket) do
    with {:ok, place} <- place(place),
         {at, ""} <- Integer.parse(at),
         {by, ""} when by in [-1, 1] <- Integer.parse(by) do
      {:noreply, move(socket, place, at, by)}
    else
      _bad -> {:noreply, socket}
    end
  end

  def handle_event("flip", %{"place" => place, "at" => at}, socket) do
    with {:ok, place} <- place(place),
         {at, ""} <- Integer.parse(at) do
      {:noreply, flip(socket, place, at)}
    else
      _bad -> {:noreply, socket}
    end
  end

  def handle_event("discard", _params, %{assigns: %{draft: nil}} = socket) do
    Toast.send_toast(:info, gettext("There is nothing to discard."))
    {:noreply, socket}
  end

  def handle_event("discard", _params, socket) do
    Toast.send_toast(:info, gettext("The pipeline is as it was saved."))
    {:noreply, put_draft(socket, nil)}
  end

  def handle_event("save", _params, %{assigns: %{draft: nil}} = socket) do
    Toast.send_toast(:info, gettext("Nothing changed."))
    {:noreply, socket}
  end

  def handle_event("save", _params, socket) do
    %{context: context, draft: draft} = socket.assigns

    new_socket =
      case SitePipeline.save(context.actor, context.site_id, draft) do
        {:ok, _saved} ->
          Toast.send_toast(
            :ok,
            gettext("The pipeline is saved. It applies from the next step of every run.")
          )

          socket |> put_draft(nil) |> fresh()

        {:error, _refused} ->
          Toast.send_toast(:error, gettext("You may not change the pipeline of this site."))
          socket
      end

    {:noreply, new_socket}
  end

  defp place(place) do
    case Enum.find(@places, &(to_string(&1) == place)) do
      nil -> :error
      found -> {:ok, found}
    end
  end

  defp move(socket, place, at, by) do
    list = lists(socket.assigns)[place]

    case movable?(list, at, by) do
      :ok ->
        hook = Enum.at(list, at)
        moved = list |> List.delete_at(at) |> List.insert_at(at + by, hook)
        draft(socket, place, moved)

      {:refused, sentence} ->
        Toast.send_toast(:info, sentence)
        socket
    end
  end

  @doc """
  Whether the hook at `at` in `list` may move by `by` (-1 earlier, 1 later): the pinned one never
  moves and nothing goes before it, and the first and last stay where they are.
  """
  @spec movable?([map()], non_neg_integer(), -1 | 1) :: :ok | {:refused, String.t()}
  def movable?(list, at, by) do
    case Enum.at(list, at) do
      nil ->
        {:refused, gettext("It is already the last one.")}

      %{pin?: true} = hook ->
        {:refused, gettext("\"{$hook}\" always runs first.", hook: hook.name)}

      _hook ->
        moves(list, at, by)
    end
  end

  defp moves(_list, 0, -1), do: {:refused, gettext("It is already the first one.")}

  defp moves([%{pin?: true} = first | _rest], 1, -1),
    do: {:refused, gettext("Nothing may run before \"{$hook}\".", hook: first.name)}

  defp moves(list, at, 1) when at == length(list) - 1,
    do: {:refused, gettext("It is already the last one.")}

  defp moves(_list, _at, _by), do: :ok

  defp flip(socket, place, at) do
    list = lists(socket.assigns)[place]

    case Enum.at(list, at) do
      %{lock?: true, name: name} ->
        Toast.send_toast(
          :info,
          gettext("\"{$hook}\" is a hook of the engine. It cannot be switched off.", hook: name)
        )

        socket

      %{plugin_off?: true, by: by} ->
        Toast.send_toast(
          :info,
          gettext("Its plugin \"{$plugin}\" is off on this site. Turn the plugin on first.",
            plugin: by
          )
        )

        socket

      %{installer_off?: true} = hook ->
        Toast.send_toast(
          :info,
          gettext(
            "The installer stopped this hook on the server, for every site, so it cannot be turned on here. Whoever runs the server starts it again; its plugin's page shows its state."
          ),
          navigate: Routes.plugin_path(hook.plugin),
          link_label: gettext("Open its plugin")
        )

        socket

      %{} = hook ->
        draft(socket, place, List.replace_at(list, at, %{hook | on?: !hook.on?}))

      nil ->
        socket
    end
  end

  defp draft(socket, place, list) do
    next = Map.put(lists(socket.assigns), place, list)

    case next == socket.assigns.saved do
      true -> put_draft(socket, nil)
      false -> put_draft(socket, next)
    end
  end

  # The page counts an order not saved as it counts a form's changes, so leaving asks first.
  defp put_draft(socket, draft) do
    send(self(), {:form_dirty, "settings-pipeline", draft != nil})
    assign(socket, :draft, draft)
  end

  @impl true
  def render(assigns) do
    lists = lists(assigns)

    assigns =
      assign(assigns,
        lists: lists,
        total: lists |> Map.values() |> Enum.sum_by(&length/1),
        plugins: lists |> Map.values() |> List.flatten() |> MapSet.new(& &1.by) |> MapSet.size()
      )

    ~H"""
    <div id={@id}>
      <Frame.part
        title={gettext("The step pipeline")}
        sub={sub_text(@context[:site_id])}
        testid="settings-pipeline"
        wide
      >
        <:tools>
          <span
            :if={@draft}
            class="mk-in inline-flex items-center whitespace-nowrap rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]"
            data-testid="settings-pipeline-dirty"
          >
            {gettext("Order not saved")}
          </span>
          <Components.chip testid="settings-pipeline-count">
            {gettext("{$hooks} hooks from {$plugins} plugins", hooks: @total, plugins: @plugins)}
          </Components.chip>
          <Components.action_button
            phx-click="discard"
            phx-target={@myself}
            data-testid="settings-pipeline-discard"
          >
            {gettext("Discard")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            phx-click="save"
            phx-target={@myself}
            class="h-9! text-[12.5px]!"
            data-testid="settings-pipeline-save"
          >
            {gettext("Save order and switches")}
          </Components.action_button>
        </:tools>

        <%!-- Four in a row only where a hook's name has room for its longest word. --%>
        <div class="@container">
          <div class="mt-3.5 grid grid-cols-1 items-stretch gap-2.5 @lg:grid-cols-2 @3xl:grid-cols-[minmax(0,1fr)_124px_minmax(0,1fr)_minmax(0,1fr)]">
            <.hooks place={:before} list={@lists.before} myself={@myself} />
            <div
              class={[
                Components.dark_block_class(),
                "flex flex-col justify-center gap-1.5 rounded-xl p-3 text-center text-white"
              ]}
              data-testid="settings-pipeline-step"
            >
              <div class="text-[10px] font-bold uppercase tracking-[0.1em] text-[#a8a5a0]">
                {gettext("The step")}
              </div>
              <div class={["text-[15px] font-semibold", Components.space_font()]}>
                {gettext("exactly one")}
              </div>
              <div class="text-[11px] font-medium leading-normal text-[#b3b0a8]">
                {gettext("plain step, AI step, a person, or a whole sub-workflow")}
              </div>
            </div>
            <.hooks place={:after} list={@lists.after} myself={@myself} />
            <.hooks place={:error} list={@lists.error} myself={@myself} />
          </div>
        </div>

        <Frame.note>
          {gettext(
            "The number is the priority: a lower one runs first. A hook may stop the step, for example when the budget is used up. A green dot is on, a grey dot is off. Hooks of the engine cannot be switched off."
          )}
        </Frame.note>
      </Frame.part>
    </div>
    """
  end

  attr(:place, :atom, required: true)
  attr(:list, :list, required: true)
  attr(:myself, :any, required: true)

  defp hooks(assigns) do
    last = length(assigns.list) - 1
    first = List.first(assigns.list)

    rows =
      assigns.list
      |> Enum.with_index()
      |> Enum.map(fn {hook, at} ->
        %{
          hook: hook,
          at: at,
          up?: not hook.pin? and at > 0 and not (at == 1 and first.pin?),
          down?: not hook.pin? and at < last
        }
      end)

    assigns =
      assign(assigns, rows: rows, title: title(assigns.place), event: event(assigns.place))

    ~H"""
    <div
      class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-3"
      data-testid={"settings-pipeline-" <> to_string(@place)}
    >
      <div class="text-[12.5px] font-bold text-[#17161a]">{@title}</div>
      <div class={["text-[10px] text-[#4f4bcc]", Components.mono_font()]}>{@event}</div>
      <div class="mt-[9px] flex flex-col gap-1.5">
        <div
          :for={row <- @rows}
          class={[
            "flex items-center gap-[7px] rounded-[10px] border border-[#ecebe6] px-2 py-1.5",
            (row.hook.on? && "bg-white") || "bg-[#faf9f6]"
          ]}
          data-testid="settings-pipeline-hook"
          data-key={row.hook.key}
        >
          <span class="flex flex-none flex-col gap-0.5">
            <button
              type="button"
              phx-click="move"
              phx-value-place={@place}
              phx-value-at={row.at}
              phx-value-by="-1"
              phx-target={@myself}
              aria-label={gettext("Move it earlier")}
              class={[
                "flex h-3.5 w-[18px] cursor-pointer items-center justify-center rounded border-0 bg-[#f2f1ec] p-0",
                (row.up? && "text-[#3a382f]") || "text-[#cfcdc6]"
              ]}
              data-testid="settings-pipeline-up"
            >
              <Components.glyph name="chevd" size={10} stroke="2.6" class="rotate-180" />
            </button>
            <button
              type="button"
              phx-click="move"
              phx-value-place={@place}
              phx-value-at={row.at}
              phx-value-by="1"
              phx-target={@myself}
              aria-label={gettext("Move it later")}
              class={[
                "flex h-3.5 w-[18px] cursor-pointer items-center justify-center rounded border-0 bg-[#f2f1ec] p-0",
                (row.down? && "text-[#3a382f]") || "text-[#cfcdc6]"
              ]}
              data-testid="settings-pipeline-down"
            >
              <Components.glyph name="chevd" size={10} stroke="2.6" />
            </button>
          </span>
          <span class={[
            "flex-none text-[10.5px] font-semibold text-[#4f4bcc]",
            Components.mono_font()
          ]}>
            {(row.at + 1) * 10}
          </span>
          <span class="min-w-0 flex-auto">
            <span class={[
              "block break-words text-xs font-bold leading-snug",
              (row.hook.on? && "text-[#17161a]") || "text-[#8a877f]"
            ]}>
              {row.hook.name}
            </span>
            <span class="flex min-w-0 flex-wrap items-center gap-x-1.5 gap-y-0.5">
              <span class={[
                "min-w-0 break-words text-[10px] text-[#6f6d68]",
                Components.mono_font()
              ]}>
                {row.hook.by}
              </span>
            </span>
          </span>
          <button
            type="button"
            phx-click="flip"
            phx-value-place={@place}
            phx-value-at={row.at}
            phx-target={@myself}
            aria-pressed={to_string(row.hook.on?)}
            aria-label={flip_label(row.hook)}
            title={flip_label(row.hook)}
            class="flex h-[22px] w-[22px] flex-none cursor-pointer items-center justify-center rounded-md border-0 bg-transparent p-0"
            data-testid="settings-pipeline-flip"
          >
            <span class={[
              "h-[9px] w-[9px] rounded-full",
              (row.hook.on? && "bg-[#1f9d6b]") || "bg-[#cfcdc6]"
            ]}></span>
          </button>
        </div>
      </div>
    </div>
    """
  end

  defp title(:before), do: gettext("Before the step")
  defp title(:after), do: gettext("After the step")
  defp title(:error), do: gettext("If it fails")

  defp event(:before), do: "automation:step:before_run"
  defp event(:after), do: "automation:step:after_run"
  defp event(:error), do: "automation:step:on_error"

  defp flip_label(%{lock?: true}), do: gettext("A hook of the engine cannot be switched off")
  defp flip_label(%{on?: true}), do: gettext("Switch it off here")
  defp flip_label(_hook), do: gettext("Switch it on here")

  defp sub_text(nil),
    do:
      gettext(
        "Every step of every workflow passes through these hooks, in this order. A plugin adds a hook. Move one with the arrows, or switch it off for every site; a site that sets its own order keeps its own."
      )

  defp sub_text(_site_id),
    do:
      gettext(
        "Every step of every workflow passes through these hooks, in this order. A plugin adds a hook. Move one with the arrows, or switch it off for this site."
      )
end
