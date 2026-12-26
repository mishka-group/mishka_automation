# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Parts do
  @moduledoc "Small pieces the workflow builder's rail tabs share."
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.PipeKind
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilderWeb.Live.{KindHost, Shell}
  alias MishkaCmsCore.Localized

  @doc """
  Says `message` as a toast on the builder page (#33's confirmation sentences) and hands `socket`
  back. A rail tab, a window or a form hook runs in the page's process, but its own `put_flash/3`
  does not reach the page's toasts; `MishkaCmsBuilderWeb.Live.KindHost.flash/3` does. With
  `undo: true` the toast carries an Undo button for the change it reports, made as one undo step.
  """
  @spec say(Phoenix.LiveView.Socket.t(), :info | :error, String.t(), keyword()) ::
          Phoenix.LiveView.Socket.t()
  def say(socket, kind, message, opts \\ []) do
    KindHost.flash(kind, message, opts)
    socket
  end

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
  Runs `change` on `socket` when this page may change the draft; a page that only watches, looks at
  a version or runs a preview says why instead (`MishkaCmsBuilder.DocumentSession.locked/2`) and
  hands `socket` back as it is. For what a rail opens or writes outside the session, which refuses
  its own changes by itself.
  """
  @spec if_editing(
          Phoenix.LiveView.Socket.t(),
          String.t(),
          (Phoenix.LiveView.Socket.t() -> Phoenix.LiveView.Socket.t())
        ) :: Phoenix.LiveView.Socket.t()
  def if_editing(socket, token, change) do
    case DocumentSession.locked(token) do
      nil -> change.(socket)
      sentence -> say(socket, :error, sentence)
    end
  end

  @doc """
  Opens a rail's form again on what is saved, after a change of it was refused: `keep`, the
  rail's own way of keeping the form's first values, is run with the next round.
  """
  @spec reopened(
          Phoenix.LiveView.Socket.t(),
          (Phoenix.LiveView.Socket.t(), non_neg_integer() -> Phoenix.LiveView.Socket.t())
        ) :: Phoenix.LiveView.Socket.t()
  def reopened(%{assigns: %{kept: %{round: round}}} = socket, keep),
    do: socket |> assign(:kept, nil) |> keep.(round + 1)

  def reopened(socket, _keep), do: socket

  @doc """
  Takes a rail's open window and question (`closed`, the assigns they are closed with) off a page
  that may not change the draft any more, so none is left to save on an older draft later.
  """
  @spec close_when_watching(Phoenix.LiveView.Socket.t(), keyword()) ::
          Phoenix.LiveView.Socket.t()
  def close_when_watching(%{assigns: %{session: session}} = socket, closed) do
    case DocumentSession.locked(session.token) do
      nil -> socket
      _watching -> assign(socket, closed)
    end
  end

  attr(:form, :string, required: true, doc: "the gervaz form's id")
  attr(:defaults, :map, required: true, doc: "the form's defaults, with its `opened`")
  attr(:mark, :integer, required: true, doc: "the mark of what the form shows")

  @doc """
  The hidden `_base` a typed form sends with each change
  (`MishkaAutomation.Builder.Typed.writable/2`): what the form was typed over, so one that comes
  back after a dropped connection never writes its old text over a newer one. It stands beside the
  form, so it follows each save while the form keeps what is being typed.
  """
  def base(assigns) do
    ~H"""
    <input
      type="hidden"
      id={"#{@form}-base"}
      form={"#{@form}-form"}
      name="_base"
      value={Typed.base(@defaults, @mark)}
    />
    """
  end

  slot(:inner_block, required: true)

  @doc """
  What a gervaz form of the builder stands on. The builder's dark theme changes colour tokens and a
  form draws with colours of its own, so here it keeps the light ones and turns itself dark
  (`MishkaCmsBuilderWeb.Live.Shell.island/0`). The one being filled in lies over what follows it, so
  an open list is never cut by the next form.
  """
  def form_ground(assigns) do
    ~H"""
    <div
      data-pb-island
      data-role="automation-form-ground"
      class={["relative min-w-0 [[data-theme=dark]_&]:focus-within:z-10", Shell.island()]}
    >
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc """
  The press of a rail's Rename: the builder opens its name field over the Inspector's name at once,
  in the browser (`pb:graph-rename` on `#pb-kind-inspector-name`), with the focus in it, and the
  name goes back through the canvas's `tree_rename`, so nothing typed lands in a field behind it.
  The browser opens no field on a page that may not change the draft (`editable?`, which the builder
  gives a rail), so the press asks the rail there (`"rename"`), which says why.
  """
  @spec rename(boolean()) :: Phoenix.LiveView.JS.t() | String.t()
  def rename(false), do: "rename"

  def rename(true),
    do: Phoenix.LiveView.JS.dispatch("pb:graph-rename", to: "#pb-kind-inspector-name")

  attr(:id, :string, required: true)
  attr(:click, :any, required: true, doc: "the event's name, or a `Phoenix.LiveView.JS`")
  attr(:value, :string, default: nil, doc: "sent as `form`")
  attr(:target, :any, default: nil)
  attr(:danger, :boolean, default: false)
  attr(:rest, :global, include: ~w(disabled))
  slot(:inner_block, required: true)

  @doc """
  A small button of a rail head: Rename, Move, Remove. Given `disabled`, it is greyed and takes no
  press; its reason goes under it, named by `aria-describedby`.
  """
  def small(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      phx-click={@click}
      phx-value-form={@value}
      phx-target={@target}
      class={[
        "h-7 shrink-0 whitespace-nowrap rounded-[8px] border px-2.5 text-[11px] font-bold disabled:cursor-not-allowed disabled:opacity-60",
        (@danger &&
           "border-(--pb-danger-line) bg-(--pb-float) text-(--pb-danger) enabled:hover:bg-(--pb-danger-soft-6)") ||
          "border-(--pb-border) bg-(--pb-float) text-(--pb-text-2) enabled:hover:bg-(--pb-subtle)"
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  @doc """
  What a try in the sandbox keeps from happening, given the steps it runs for real
  (`MishkaAutomation.Engine.Sandbox.Ready.for_real/1`): each one that calls its model, which may
  cost money, or acts outside is named.
  """
  @spec sandbox_promise(%{model: [String.t()], outside: [String.t()]}) :: String.t()
  def sandbox_promise(%{model: [], outside: []}),
    do: gettext("Every outside action is only written down: nothing is published, sent or paid.")

  def sandbox_promise(%{model: models, outside: outside}) do
    [calls(models), acts(outside), gettext("Every other outside action is only written down.")]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp calls([]), do: nil

  defp calls(names),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$names} really calls its model, which may cost money.}}\n* {{{$names} really call their models, which may cost money.}}",
        count: length(names),
        names: named(names)
      )

  defp acts([]), do: nil

  defp acts(names),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$names} runs for real and reaches outside.}}\n* {{{$names} run for real and reach outside.}}",
        count: length(names),
        names: named(names)
      )

  defp named(names), do: Enum.map_join(names, ", ", &~s("#{&1}"))

  attr(:lines, :list, required: true, doc: "`MishkaAutomation.Engine.Sandbox.Ready` lines")

  @doc """
  What to set up before a sandbox try (`MishkaAutomation.Engine.Sandbox.Ready`), a warning marked
  as one. Nothing when there are no lines.
  """
  def sandbox_lines(assigns) do
    ~H"""
    <ul
      :if={@lines != []}
      class="mb-3 flex list-none flex-col gap-1.5 p-0"
      data-testid="sandbox-ready"
    >
      <li
        :for={line <- @lines}
        data-level={line.level}
        class={[
          "rounded-[8px] border px-2.5 py-1.5 text-[11.5px] font-medium",
          (line.level == :warning &&
             "border-(--pb-warning-line) bg-(--pb-warning-soft) text-(--pb-warning)") ||
            "border-(--pb-border) bg-(--pb-float) text-(--pb-text-2)"
        ]}
      >
        <span :if={line.level == :warning} class="font-bold">{gettext("Before you try:")}</span>
        {line.text}
        <span :if={line.steps != []} data-testid="sandbox-ready-steps">
          {gettext(
            ".input {$count :number}\n.match $count\none {{Step: {$names}.}}\n* {{Steps: {$names}.}}",
            count: length(line.steps),
            names: Enum.join(line.steps, ", ")
          )}
        </span>
      </li>
    </ul>
    """
  end

  attr(:changes, :list,
    required: true,
    doc: "`MishkaAutomation.Resources.Calculations.VersionChanges.named/2`"
  )

  attr(:same, :string, required: true, doc: "what it says when nothing changed")

  @doc """
  What one version changed against another, one line a kind: "Adds 2 steps: Fetch, Write",
  "Changes the pipes". The Publish window and Compare draw it.
  """
  def changes(assigns) do
    ~H"""
    <p :if={@changes == []} class="m-0 text-[11.5px] font-medium text-(--pb-text-hint)">
      {@same}
    </p>
    <ul :if={@changes != []} class="m-0 flex list-none flex-col gap-1 p-0">
      <li
        :for={change <- @changes}
        data-testid="version-change"
        data-kind={change.kind}
        class="text-[12px] font-medium text-(--pb-text-2)"
      >
        {change_line(change)}
      </li>
    </ul>
    """
  end

  @doc "One line of `changes/1`."
  @spec change_line(%{kind: atom(), names: [String.t()]}) :: String.t()
  def change_line(%{kind: :steps_added, names: names}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Adds 1 step: {$names}}}\n* {{Adds {$count} steps: {$names}}}",
        names: joined(names),
        count: length(names)
      )

  def change_line(%{kind: :steps_removed, names: names}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Removes 1 step: {$names}}}\n* {{Removes {$count} steps: {$names}}}",
        names: joined(names),
        count: length(names)
      )

  def change_line(%{kind: :steps_changed, looser: names} = change),
    do:
      "#{change |> Map.delete(:looser) |> change_line() |> ended()} " <>
        gettext("Held less strictly than before: {$names}.", names: joined(names))

  def change_line(%{kind: :steps_changed, stricter: names} = change),
    do:
      "#{change |> Map.delete(:stricter) |> change_line() |> ended()} " <>
        gettext("Held more strictly than before: {$names}.", names: joined(names))

  def change_line(%{kind: :steps_changed, names: names}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Changes 1 step: {$names}}}\n* {{Changes {$count} steps: {$names}}}",
        names: joined(names),
        count: length(names)
      )

  def change_line(%{kind: :groups_changed, names: names}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Changes 1 group: {$names}}}\n* {{Changes {$count} groups: {$names}}}",
        names: joined(names),
        count: length(names)
      )

  def change_line(%{kind: :trigger_changed}), do: gettext("Changes how it starts")
  def change_line(%{kind: :pipes_changed}), do: gettext("Changes the pipes")

  def change_line(%{kind: :ways_changed, ways: ways}), do: Enum.map_join(ways, " ", &way_line/1)

  def change_line(%{kind: :settings_changed}), do: gettext("Changes its limits or inputs")
  def change_line(%{kind: :about_changed}), do: gettext("Changes its name or description")

  defp ended(line), do: String.trim_trailing(line, ".") <> "."

  defp way_line(%{step: step, on: on, to: nil}),
    do:
      gettext("After {$step} a run now ends on {$outcomes}.", step: step, outcomes: outcomes(on))

  defp way_line(%{step: step, on: on, to: to}),
    do:
      gettext("After {$step} a run now goes on to {$next} on {$outcomes} too.",
        step: step,
        next: to,
        outcomes: outcomes(on)
      )

  defp outcomes(on), do: Localized.list(Enum.map(on, &PipeKind.name/1))

  defp joined(names), do: Enum.join(names, ", ")
end
