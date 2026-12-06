# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Parts do
  @moduledoc "Small pieces the workflow builder's rail tabs share."
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilderWeb.Live.KindHost

  @doc """
  Says `message` as a toast on the builder page (#33's confirmation sentences) and hands `socket`
  back. A rail tab, a window or a form hook runs in the page's process, but its own `put_flash/3`
  does not reach the page's toasts; `MishkaCmsBuilderWeb.Live.KindHost.flash/2` does.
  """
  @spec say(Phoenix.LiveView.Socket.t(), :info | :error, String.t()) ::
          Phoenix.LiveView.Socket.t()
  def say(socket, kind, message) do
    KindHost.flash(kind, message)
    socket
  end

  @doc """
  Makes what the page has chosen (`session.selection`) the editor session's choice too
  (`MishkaCmsBuilder.DocumentSession.select/3`), so a library press, which reads the session
  (`MishkaAutomationWeb.Builder.TriggerPart.chosen/2`), knows what is chosen. The page keeps
  its own choice and the session only follows it; nothing is written when they already agree.
  Each rail tab calls it when it is drawn.
  """
  @spec share_selection(map()) :: :ok
  def share_selection(%{token: token, selection: selection}) when is_binary(token) do
    case DocumentSession.fetch(token) do
      {:ok, %{selection: ^selection}} ->
        :ok

      {:ok, _other} ->
        DocumentSession.select(token, selection, :canvas)
        :ok

      :error ->
        :ok
    end
  end

  def share_selection(_session), do: :ok

  @doc """
  Applies `op` to the draft through the editor's session (its `check/3`, undo history and
  autosave), as the rail tab's signed-in admin, and says `said` when it is made, or the refusal
  when it is not. Hands `socket` back.
  """
  @spec apply_op(Phoenix.LiveView.Socket.t(), map(), String.t() | nil) ::
          Phoenix.LiveView.Socket.t()
  def apply_op(%{assigns: %{session: session}} = socket, op, said) do
    case DocumentSession.apply_op(session.token, op,
           actor: socket.assigns.current_user,
           params: %{"id" => session.resource_id}
         ) do
      {:ok, _session} when is_binary(said) -> say(socket, :info, said)
      {:ok, _session} -> socket
      {:error, reason} when is_binary(reason) -> say(socket, :error, reason)
      {:error, _reason} -> say(socket, :error, gettext("That change could not be made."))
    end
  end

  @doc """
  The press of a rail's Rename: the builder opens its name field over the Inspector's name at once,
  in the browser (`pb:graph-rename` on `#pb-kind-inspector-name`), with the focus in it, and the
  name goes back through the canvas's `tree_rename`, so nothing typed lands in a field behind it.
  """
  @spec rename() :: Phoenix.LiveView.JS.t()
  def rename, do: Phoenix.LiveView.JS.dispatch("pb:graph-rename", to: "#pb-kind-inspector-name")

  attr(:id, :string, required: true)
  attr(:click, :any, required: true, doc: "the event's name, or a `Phoenix.LiveView.JS`")
  attr(:value, :string, default: nil, doc: "sent as `form`")
  attr(:target, :any, default: nil)
  attr(:danger, :boolean, default: false)
  slot(:inner_block, required: true)

  @doc "A small button of a rail head: Rename, Move, Remove."
  def small(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      phx-click={@click}
      phx-value-form={@value}
      phx-target={@target}
      class={[
        "h-7 rounded-[8px] border px-2.5 text-[11px] font-bold",
        (@danger && "border-[#f0d5dc] bg-white text-[#a23a52] hover:bg-[#fbeef1]") ||
          "border-[#ecebe6] bg-white text-[#3a382f] hover:bg-[#faf9f6]"
      ]}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end
end
