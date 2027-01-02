# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.FormWindow do
  @moduledoc """
  One of the workflow builder's forms (#33) in a window: its head, the gervaz form
  (`MishkaAutomation.Builder.Edits`) and its footer. It is opened by a toolbar button (`AddPipe`,
  `AddLoop` below, a `{:window, module}` of `MishkaAutomationWeb.Builder.WorkflowKind`) or by the
  Step and Group rail tabs (`open/2`). A line dragged back to
  an earlier group on the canvas opens `AddLoop` (`MishkaAutomationWeb.Builder.Document.new_edge/4`);
  the builder hands the line's ends as `params: %{from: from, to: to}`, and the form starts on
  them.

  The window is never taller than the screen: its head and its foot (Cancel and the form's button)
  stay, and only the body between them scrolls. The body is a gervaz panel body
  (`data-role="gervaz-panel-body"`), so a search select's open list takes its place in the body's
  flow and the body scrolls to it, never hanging past the window over the foot.

  The form's choices and first values come from the open draft (`defaults/3`). When the form saves,
  its `after_save` hook hands the saved edit here (`update/2` with `saved`), and the window makes
  its op through the editor's session (`MishkaCmsBuilder.DocumentSession.apply_op/3`), so the
  kind's `check/3`, the undo history and the autosave all see it, selects what it changed and
  keeps it in view on the canvas (`MishkaCmsBuilderWeb.Live.KindHost.reveal/1`), says the form's
  sentence, and closes.

  ## Telemetry

    * `[:mishka_cms, :automation_builder, :edited]` when a form's change was made or refused, with
      the measurement `:count` (1) and the metadata `:form`, `:workflow_id` and `:outcome`
      (`:made` or `:refused`).
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{SetupForm, Typed}
  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaAutomation.ScriptLanguages
  alias MishkaAutomationWeb.Builder.{EditorHelp, TriggerPart, Values}
  alias MishkaAutomationWeb.Builder.FormWindow.Frame
  alias MishkaAutomationWeb.Builder.Parts
  alias MishkaAutomationWeb.Components
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilderWeb.Live.KindHost
  alias MishkaGervaz.UIAdapters.Tailwind
  alias Phoenix.LiveView.JS

  @resources %{
    rename_step: MishkaAutomation.Builder.Rename,
    rename_group: MishkaAutomation.Builder.Rename,
    move_step: MishkaAutomation.Builder.MoveStep,
    value_pick: MishkaAutomation.Builder.ValuePick,
    add_pipe: MishkaAutomation.Builder.AddPipe,
    add_loop: MishkaAutomation.Builder.AddPipe
  }

  @doc "Opens the form `form` about the part `subject` in the builder's window, for a button of a rail tab."
  @spec open(atom(), String.t()) :: :ok
  def open(form, subject),
    do: KindHost.open_window(__MODULE__, %{form: form, subject: subject})

  @impl true
  def update(%{saved: record}, socket), do: {:ok, made(socket, record)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign(Map.take(assigns[:params] || %{}, [:form, :subject]))
      |> assign_new(:subject, fn -> nil end)
      |> assign_new(:params, fn -> nil end)
      |> assign_new(:module, fn -> __MODULE__ end)

    {:ok, new_socket}
  end

  defp made(%{assigns: %{session: session, current_user: user, form: form}} = socket, record) do
    outcome =
      applied(form, session.token, record,
        actor: user,
        params: %{"id" => session.resource_id}
      )

    :telemetry.execute([:mishka_cms, :automation_builder, :edited], %{count: 1}, %{
      form: form,
      workflow_id: session.resource_id,
      outcome: if(match?({:ok, _}, outcome), do: :made, else: :refused)
    })

    case outcome do
      {:ok, _session} ->
        if record.select, do: DocumentSession.select(session.token, record.select, :canvas)
        reveal(record.select)
        KindHost.close_window()
        Parts.say(socket, :info, record.said)

      {:error, reason} ->
        Parts.say(socket, :error, refusal(reason))
    end
  end

  # History calls a setting by its path, so a value written into one is named as the toast says it.
  defp applied(:value_pick, token, %{op: op, said: said}, opts),
    do: DocumentSession.apply_ops(token, [op], String.trim_trailing(said, "."), opts)

  defp applied(_form, token, %{op: op}, opts), do: DocumentSession.apply_op(token, op, opts)

  # A change can move what it chose (a new loop widens the gap its pipe runs under), so the canvas
  # is asked to keep it in view once the change is drawn.
  defp reveal({_type, id}) when is_binary(id), do: KindHost.reveal(id)
  defp reveal(_none), do: :ok

  defp refusal(reason) when is_binary(reason), do: reason
  defp refusal(_reason), do: gettext("That change could not be made.")

  @doc """
  What the form `form` starts with, read from the draft (`graph`): the subject, its name, the
  group it is in, and the groups and values to choose from.

  The groups of "+ Condition" and "+ Loop" are the top-level ones only: a group inside another
  has no pipes. Their "When this value" offers, for each group a pipe may leave (`readable`, by
  the group's id), the values a rule may read there: what the trigger started the run with (the
  run's `input`, offered once; a trigger is not a step) and the result of each step in that group
  or in a group that runs before it along the draft's pipes, loops left out. A step inside a
  for-each group, at any depth, is never offered: its result is one item's, gone after the group's
  join; a together group's steps are.
  """
  @spec defaults(atom(), Graph.t(), String.t() | nil) :: map()
  def defaults(form, graph, subject) do
    groups =
      for container <- graph.containers,
          form not in [:add_pipe, :add_loop] or is_nil(container.parent),
          do: {container.label, container.id}

    item = subject && Graph.get(graph, subject)

    home =
      case form in [:add_pipe, :add_loop] do
        true -> item |> home(graph) |> top(graph, [])
        false -> home(item, graph)
      end

    form
    |> started(item, home, groups)
    |> Map.merge(%{groups: groups})
    |> with_readable(form, graph)
    |> with_values(form, graph, subject)
  end

  defp with_readable(defaults, form, graph) when form in [:add_pipe, :add_loop] do
    # What a loop's expression box offers, by the group the form picks it to leave.
    places =
      for %{id: id, parent: nil} <- graph.containers,
          into: %{},
          do: {id, EditorHelp.place(:loop, graph, id)}

    Map.merge(defaults, %{readable: readable(graph), help: %{loop: {:from, places}}})
  end

  defp with_readable(defaults, _form, _graph), do: defaults

  # Per top-level group, the values a pipe's rule leaving it may read.
  defp readable(graph) do
    for {id, nodes} <- Values.readable(graph), into: %{} do
      {id, nodes |> Enum.map(&value_of/1) |> Enum.uniq_by(&elem(&1, 1))}
    end
  end

  defp value_of(node) do
    case TriggerPart.trigger?(node) do
      true -> {gettext("{$trigger} · what it started with", trigger: node.label), "input"}
      false -> {gettext("{$step} · result", step: node.label), "steps.#{node.id}.output"}
    end
  end

  defp home(%Graph.Node{container: container}, _graph), do: container
  defp home(%Graph.Container{id: id}, _graph), do: id
  defp home(_none, %{containers: [%{id: id} | _rest]}), do: id
  defp home(_none, _graph), do: nil

  # The top-level group holding the group `id`, the only kind a pipe leaves.
  defp top(id, graph, seen) do
    case Graph.get(graph, id) do
      %Graph.Container{parent: parent} when is_binary(parent) ->
        if id in seen, do: id, else: top(parent, graph, [id | seen])

      _top_or_gone ->
        id
    end
  end

  defp started(:rename_step, item, _home, _groups),
    do: %{subject: item.id, of: "step", name: item.label}

  defp started(:rename_group, item, _home, _groups),
    do: %{subject: item.id, of: "group", name: item.label}

  defp started(:move_step, item, home, _groups),
    do: %{subject: item.id, name: item.label, from: home, to: home}

  defp started(:value_pick, item, _home, _groups) do
    fields = text_fields(item)

    %{
      subject: item.id,
      name: item.label,
      fields: fields,
      field: fields |> List.first({nil, nil}) |> elem(1),
      texts: texts(item),
      at: ["settings"]
    }
  end

  defp started(:add_pipe, _item, home, groups),
    do: %{
      loop: false,
      from: home,
      to: other(groups, home),
      is: "eq"
    }

  defp started(:add_loop, _item, home, _groups),
    do:
      Map.merge(MishkaAutomation.Builder.Edits.loop_defaults(), %{
        loop: true,
        from: home,
        to: home,
        while: "value",
        language: ScriptLanguages.default(),
        is: "eq"
      })

  @doc """
  The settings of the step `node` that take a `{{path}}`, as `{label, key}`: those its Setup draws
  as a text or a text box, or that its own form names (`c:MishkaAutomation.Builder.SetupForm.value_keys/0`).
  """
  @spec text_fields(Graph.Node.t() | nil) :: [{String.t(), String.t()}]
  def text_fields(%Graph.Node{type: type, data: data}) do
    case Typed.setup_defaults(type, (data || %{})["settings"] || %{}) do
      {:ok, defaults} ->
        takes = SetupForm.ask(defaults.form, :value_keys, [], nil)

        for key <- Typed.setup_keys(defaults), takes_value?(key, takes) do
          {to_string(key[:label] || key[:name]), to_string(key[:name])}
        end

      :error ->
        []
    end
  end

  def text_fields(_node), do: []

  defp takes_value?(key, nil), do: key[:type] in [:text, :textarea]
  defp takes_value?(key, names), do: to_string(key[:name]) in names

  defp texts(%Graph.Node{data: data}) do
    for {key, value} <- (data || %{})["settings"] || %{},
        is_binary(value),
        into: %{},
        do: {to_string(key), value}
  end

  defp with_values(defaults, :value_pick, graph, subject) do
    values =
      for value <- Values.earlier(graph, subject),
          do: {"#{value.from} · #{value.path} · #{value.kind}", value.path}

    Map.put(defaults, :values, values)
  end

  defp with_values(defaults, _form, _graph, _subject), do: defaults

  defp other(groups, home) do
    Enum.find_value(groups, home, fn {_label, id} -> id != home && id end)
  end

  # The script languages "Add a loop" offers its expression in (`ScriptLanguages.offered/3`).
  defp languages(%{form: form} = assigns) when form in [:add_pipe, :add_loop] do
    session = assigns.session
    site_id = (session.meta || %{})[:site_id] || session.site_id
    ScriptLanguages.offered(site_id, assigns[:current_user])
  end

  defp languages(_assigns), do: []

  @impl true
  def render(assigns) do
    graph = assigns.session.document
    assigns = assign(assigns, :subject, assigns.subject || chosen(assigns.session.selection))
    item = assigns.subject && Graph.get(graph, assigns.subject)

    assigns =
      assign(assigns,
        resource: Map.fetch!(@resources, assigns.form),
        form_id: "#{assigns.id}-#{assigns.form}",
        head: head(assigns.form, item),
        defaults:
          assigns.form
          |> defaults(graph, assigns.subject)
          |> Map.merge(ends(assigns.params))
          |> Map.put(:script_writer?, ScriptWriter.writer?(assigns[:current_user]))
          |> Map.put(:languages, languages(assigns))
          |> Map.put(:notify, {assigns.module, assigns.id}),
        alone?: assigns.form == :move_step and not match?([_, _ | _], graph.containers),
        pipe?: assigns.form in [:add_pipe, :add_loop]
      )

    ~H"""
    <div id={@id} data-testid={"builder-form-#{@form}"}>
      <div class="group/window flex max-h-[calc(100dvh-64px)] w-full flex-col bg-(--pb-float) max-[680px]:h-dvh max-[680px]:max-h-none">
        <div class="flex flex-none items-start gap-[13px] px-6 pt-5 pb-3.5">
          <span class="grid size-[42px] flex-none place-items-center rounded-[13px] bg-(--pb-focus-soft) text-(--pb-focus)">
            <Components.glyph name={@head.icon} size={19} />
          </span>
          <div class="min-w-0 flex-1">
            <h2 class="m-0 text-[19px] leading-[1.45] font-semibold text-(--pb-ink)">
              {@head.title}
            </h2>
            <p class="m-0 text-[12.5px] font-medium text-(--pb-text-hint)">{@head.sub}</p>
          </div>
        </div>
        <div
          class="min-h-0 flex-1 overflow-y-auto px-6 pb-2"
          data-testid="builder-form-body"
          data-role="gervaz-panel-body"
          phx-mounted={JS.focus_first(to: "#" <> @form_id <> "-form")}
        >
          <p
            :if={@alone?}
            data-testid="builder-form-alone"
            class="rounded-[11px] bg-(--pb-focus-soft) px-3 py-2.5 text-[12.5px] font-semibold text-(--pb-focus)"
          >
            {gettext("There is only one group. Add a group first.")}
          </p>
          <Parts.form_ground :if={not @alone?}>
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={@form_id}
              resource={@resource}
              current_user={@current_user}
              submit={:external}
              notify_dirty
              defaults={@defaults}
            />
          </Parts.form_ground>
        </div>
        <div
          data-testid="builder-form-foot"
          class="flex flex-none flex-wrap items-center gap-2 rounded-b-[20px] bg-(--pb-subtle) px-6 py-3.5"
        >
          <p
            :if={@pipe?}
            class="m-0 flex-[1_1_200px] text-[11.5px] font-semibold text-(--pb-text-hint)"
          >
            {gettext("It goes into the draft. Nothing is live until you publish.")}
          </p>
          <span class="flex-auto"></span>
          <button
            type="button"
            data-testid="builder-form-cancel"
            phx-click={KindHost.leave_window()}
            class="h-10 rounded-[11px] border border-(--pb-border) bg-(--pb-float) px-3.5 text-[12.5px] font-bold text-(--pb-text-2) hover:bg-(--pb-subtle)"
          >
            {gettext("Cancel")}
          </button>
          <button
            :if={not @alone?}
            type="submit"
            form={@form_id <> "-form"}
            data-testid="builder-form-save"
            class={[
              "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,var(--pb-focus-from-2),var(--pb-focus))] px-[18px] text-[13px] font-bold text-(--pb-on-signal) shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95",
              Frame.until_ready(),
              Tailwind.working_class()
            ]}
          >
            {@head.button}
          </button>
        </div>
      </div>
    </div>
    """
  end

  # A pipe form opened by a line dragged on the canvas starts on the line's two groups.
  defp ends(%{from: from, to: to}), do: %{from: from, to: to}
  defp ends(%{"from" => from, "to" => to}), do: %{from: from, to: to}
  defp ends(_none), do: %{}

  # A toolbar's form starts on what is chosen on the canvas.
  defp chosen({:container, id}), do: id
  defp chosen({:node, id}), do: id
  defp chosen(_selection), do: nil

  defp head(:rename_step, _item) do
    %{
      icon: "edit",
      title: gettext("Rename the step"),
      sub: gettext("The name shows in the canvas view, in runs and on cards."),
      button: gettext("Rename")
    }
  end

  defp head(:rename_group, _item) do
    %{
      icon: "edit",
      title: gettext("Rename the group"),
      sub: gettext("A group is one stage of the pipeline."),
      button: gettext("Rename")
    }
  end

  defp head(:move_step, item) do
    %{
      icon: "route",
      title: gettext("Move \"{$step}\" to another group", step: item && item.label),
      sub: gettext("It goes to the end of that group. You can also drag it in the canvas view."),
      button: gettext("Move it")
    }
  end

  defp head(:value_pick, item) do
    %{
      icon: "plus",
      title: gettext("Value from a step"),
      sub:
        gettext("\"{$step}\" reads it when it runs, from what a step before it gave.",
          step: item && item.label
        ),
      button: gettext("Add the value")
    }
  end

  defp head(:add_pipe, _item) do
    %{
      icon: "branch",
      title: gettext("Add a condition and a pipe"),
      sub: gettext("A group goes on to another group when a value fits."),
      button: gettext("Add the pipe")
    }
  end

  defp head(:add_loop, _item) do
    %{
      icon: "loop",
      title: gettext("Add a loop"),
      sub: gettext("A group sends the run back to an earlier group, with a cap."),
      button: gettext("Add the loop")
    }
  end
end

defmodule MishkaAutomationWeb.Builder.FormWindow.AddPipe do
  @moduledoc ~s(The toolbar's "+ Condition": "Add a condition and a pipe" in the builder's window.)
  use Phoenix.LiveComponent

  alias MishkaAutomationWeb.Builder.FormWindow

  @impl true
  def update(assigns, socket),
    do: FormWindow.update(Map.merge(assigns, %{form: :add_pipe, module: __MODULE__}), socket)

  @impl true
  def render(assigns), do: FormWindow.render(assigns)
end

defmodule MishkaAutomationWeb.Builder.FormWindow.AddLoop do
  @moduledoc ~s(The toolbar's "+ Loop": "Add a loop" in the builder's window.)
  use Phoenix.LiveComponent

  alias MishkaAutomationWeb.Builder.FormWindow

  @impl true
  def update(assigns, socket),
    do: FormWindow.update(Map.merge(assigns, %{form: :add_loop, module: __MODULE__}), socket)

  @impl true
  def render(assigns), do: FormWindow.render(assigns)
end

defmodule MishkaAutomationWeb.Builder.FormWindow.RemoveStart do
  @moduledoc """
  The window the Step tab of a start opens before it removes a start other lines meet into
  (`MishkaAutomationWeb.Builder.StepRail`): it names the start and each line that loses its way in
  (`lines`, `MishkaAutomationWeb.Builder.TriggerPart.meeting/2`), and says that the steps only it
  reached stay, unreached, as the Audit shows. "Remove the start" and "Keep it" go to the rail
  that opened it (`rail`, `{module, id}`), which removes the start as one undo step or closes it.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Components
  alias Phoenix.LiveView.JS

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :rail_id, "#" <> elem(assigns.rail, 1))

    ~H"""
    <div
      id={@id}
      data-testid="builder-remove-start"
      data-pb-modal
      class="fixed inset-0 z-[90] flex items-center justify-center bg-(--pb-scrim)/[.42] px-6 py-8 max-[560px]:p-0"
      phx-window-keydown={JS.push("close_form", target: @rail_id)}
      phx-key="Escape"
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-labelledby={@id <> "-title"}
        phx-click-away={JS.push("close_form", target: @rail_id)}
        class="flex max-h-[calc(100dvh-64px)] w-full max-w-[520px] flex-col rounded-[20px] bg-(--pb-float) shadow-[0_30px_80px_rgba(23,22,26,0.32)] max-[560px]:h-full max-[560px]:max-h-none max-[560px]:rounded-none"
      >
        <div class="flex flex-none items-start gap-[13px] px-6 pt-5 pb-3.5">
          <span class="grid size-[42px] flex-none place-items-center rounded-[13px] bg-(--pb-danger-soft-6) text-(--pb-danger)">
            <Components.glyph name="trash" size={19} />
          </span>
          <div class="min-w-0 flex-1">
            <h2
              id={@id <> "-title"}
              class="m-0 text-[19px] leading-[1.45] font-semibold text-(--pb-ink)"
            >
              {gettext("Remove the start \"{$start}\"?", start: @start)}
            </h2>
            <p class="m-0 text-[12.5px] font-medium text-(--pb-text-hint)">
              {gettext(
                ".input {$count :number}\n.match $count\none {{This line meets into its line and loses its way in:}}\n* {{These lines meet into its line and lose their way in:}}",
                count: length(@lines)
              )}
            </p>
          </div>
        </div>
        <div class="min-h-0 flex-1 overflow-y-auto" data-testid="builder-remove-start-body">
          <ul class="m-0 flex list-none flex-col gap-1.5 px-6 pb-3">
            <li
              :for={line <- @lines}
              data-testid="builder-remove-start-line"
              class="rounded-[11px] border border-(--pb-danger-line) bg-(--pb-danger-soft-6) px-3 py-2 text-[12.5px] font-semibold text-(--pb-danger-6)"
            >
              {line}
            </li>
          </ul>
          <p class="m-0 px-6 pb-4 text-[11.5px] font-medium text-(--pb-text-hint)">
            {gettext(
              "The steps only this start reaches stay in the draft, unreached, and the Audit names them. Press ⌘Z to bring the start back."
            )}
          </p>
        </div>
        <div class="flex flex-none flex-wrap items-center justify-end gap-2 rounded-b-[20px] bg-(--pb-subtle) px-6 py-3.5">
          <button
            type="button"
            data-testid="builder-remove-start-keep"
            phx-click={JS.push("close_form", target: @rail_id)}
            class="h-10 rounded-[11px] border border-(--pb-border) bg-(--pb-float) px-3.5 text-[12.5px] font-bold text-(--pb-text-2) hover:bg-(--pb-subtle)"
          >
            {gettext("Keep it")}
          </button>
          <button
            type="button"
            data-testid="builder-remove-start-confirm"
            phx-click={JS.push("confirm_remove_start", target: @rail_id)}
            class="h-10 rounded-[11px] bg-(--pb-danger) px-[18px] text-[13px] font-bold text-(--pb-on-signal) hover:opacity-95"
          >
            {gettext("Remove the start")}
          </button>
        </div>
      </div>
    </div>
    """
  end
end

defmodule MishkaAutomationWeb.Builder.FormWindow.Frame do
  @moduledoc """
  The frame of a builder window that opens on its own form, not on an edit of the draft: the
  head (icon, title, the line under it), the Gervaz form, and the foot with Cancel and the
  form's button. It is as tall as the screen lets it be, on a phone the whole screen, and what does not
  fit scrolls between the head and the foot. `MishkaAutomationWeb.Builder.FormWindow.Publish`,
  `MishkaAutomationWeb.Builder.FormWindow.RenameWorkflow` and
  `MishkaAutomationWeb.Builder.Preview.Window` draw it, and
  `MishkaAutomationWeb.Builder.FormWindow.RunInMemory`, which asks a yes or no (`press`).
  """
  use Phoenix.Component

  alias MishkaAutomationWeb.Components
  alias MishkaCmsBuilderWeb.Live.KindHost
  alias MishkaGervaz.UIAdapters.Tailwind
  alias Phoenix.LiveView.JS

  attr(:id, :string, required: true)
  attr(:icon, :string, required: true)
  attr(:title, :string, required: true)
  attr(:sub, :string, required: true)
  attr(:form_id, :string, required: true, doc: "the Gervaz form's id; its button sends it")
  attr(:button, :string, required: true, doc: "`nil` draws none: there is nothing to send")
  attr(:note, :string, default: nil, doc: "a line in the foot, before the buttons")

  attr(:held, :string,
    default: nil,
    doc: "why its button cannot be pressed now, said in the foot"
  )

  attr(:press, JS,
    default: nil,
    doc: "what the button does itself, in a window with nothing to fill in and so no form"
  )

  attr(:rest, :global)
  slot(:inner_block, required: true, doc: "the Gervaz form")

  @doc "The window."
  def frame(assigns) do
    ~H"""
    <div
      id={@id}
      class="group/window flex max-h-[calc(100dvh-64px)] w-full flex-col bg-(--pb-float) max-[680px]:h-dvh max-[680px]:max-h-none"
      {@rest}
    >
      <div class="flex flex-none items-start gap-[13px] px-6 pt-5 pb-3.5">
        <span class="grid size-[42px] flex-none place-items-center rounded-[13px] bg-(--pb-focus-soft) text-(--pb-focus)">
          <Components.glyph name={@icon} size={19} />
        </span>
        <div class="min-w-0 flex-1">
          <h2 class="m-0 text-[19px] leading-[1.45] font-semibold text-(--pb-ink)">{@title}</h2>
          <p
            class="m-0 text-[12.5px] font-medium text-(--pb-text-hint)"
            data-testid="builder-window-sub"
          >
            {@sub}
          </p>
        </div>
      </div>
      <div
        class="min-h-0 flex-1 overflow-y-auto px-6 pb-2"
        data-testid="builder-window-body"
        data-role="gervaz-panel-body"
        phx-mounted={JS.focus_first(to: "#" <> @form_id <> "-form")}
      >
        {render_slot(@inner_block)}
      </div>
      <div
        class="flex flex-none flex-wrap items-center gap-2 rounded-b-[20px] bg-(--pb-subtle) px-6 py-3.5"
        data-testid="builder-window-foot"
      >
        <p
          :if={@held || @note}
          class="m-0 flex-[1_1_200px] text-[11.5px] font-semibold text-(--pb-text-hint)"
        >
          {@held || @note}
        </p>
        <span class="flex-auto"></span>
        <button
          type="button"
          data-testid="builder-window-cancel"
          phx-click={KindHost.leave_window()}
          class="h-10 rounded-[11px] border border-(--pb-border) bg-(--pb-float) px-3.5 text-[12.5px] font-bold text-(--pb-text-2) hover:bg-(--pb-subtle)"
        >
          {if @button,
            do: Gettext.gettext(MishkaCmsCore.Gettext, "Cancel"),
            else: Gettext.gettext(MishkaCmsCore.Gettext, "Close")}
        </button>
        <button
          :if={@button}
          type={if @press, do: "button", else: "submit"}
          form={if !@press, do: @form_id <> "-form"}
          phx-click={@press}
          disabled={@held != nil}
          title={@held}
          data-testid="builder-window-save"
          class={[
            "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,var(--pb-focus-from-2),var(--pb-focus))] px-[18px] text-[13px] font-bold text-(--pb-on-signal) shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95 disabled:cursor-not-allowed disabled:opacity-50!",
            !@press && until_ready(),
            Tailwind.working_class()
          ]}
        >
          {@button}
        </button>
      </div>
    </div>
    """
  end

  @doc """
  The classes of a window's button that sends its Gervaz form from outside it: dulled and not
  pressable until the form is drawn (the window, `group/window`, holds a `<form>`), so a press made
  while the form still loads is never lost.
  """
  @spec until_ready() :: String.t()
  def until_ready,
    do:
      "pointer-events-none opacity-60 group-has-[form]/window:pointer-events-auto group-has-[form]/window:opacity-100"
end

defmodule MishkaAutomationWeb.Builder.FormWindow.Publish do
  @moduledoc """
  The window the builder's stage opens before it publishes a workflow (`stage publish {:window,
  …}` of `MishkaAutomationWeb.Builder.WorkflowKind`): "Publish v{n}", the Audit's four checks that
  sum the draft up, as the board's Publish tab lists them, what the publish changes
  since the live version, by name (`MishkaAutomation.Builder.Publishing.changes/1`; every step is
  new before the first publish), the Audit's warnings of the open draft (an error stops the
  builder before the window opens), what it still waits for (the first try in the sandbox, with
  "Try it now", and why the last press was refused, which each press brings into view and into
  focus; its button waits with it, and for what its examples and Safety hold), the note of what changed
  (`MishkaAutomation.Builder.PublishNote`), which a model writes when its icon is pressed
  (`MishkaAutomationWeb.ChangeNoteWriter`), and at its foot whether a run is in flight, which
  finishes on the live version (a sandbox run tries the draft, so it is not counted). When the form saves, the note goes to the builder
  (`MishkaCmsBuilderWeb.Live.KindHost.publish/1`), which runs its gates and publishes. The form
  starts again with the note that was sent, so a publish the builder refuses leaves the window
  with what the person typed. The workflow with its live version and newest number
  (`MishkaAutomation.Builder.Publishing.read/1`), its runs in flight and the Audit are read once,
  when the window opens.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Builder.{Publishing, PublishNote}
  alias MishkaAutomationWeb.Builder.{Document, Parts, WorkflowKind}
  alias MishkaAutomationWeb.Builder.FormWindow.Frame
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilderWeb.Live.{KindAudit, KindHost}
  alias Phoenix.LiveView.JS

  @impl true
  def update(%{choice: choice}, socket), do: {:ok, assign(socket, :choice, choice)}

  def update(%{saved: record}, socket) do
    given =
      for {name, value} <- socket.assigns.choice,
          name != :missing,
          into: %{},
          do: {to_string(name), value}

    KindHost.publish(Map.merge(given, %{"note" => record.note, "tell" => record.tell}))

    {:ok, socket |> assign(note: record.note, tell: record.tell) |> update(:press, &(&1 + 1))}
  end

  def update(assigns, socket) do
    ctx = %{id: assigns.session.resource_id, actor: assigns.current_user}

    new_socket =
      socket
      |> assign(assigns)
      |> assign_new(:note, fn -> nil end)
      |> assign_new(:tell, fn -> true end)
      |> assign_new(:press, fn -> 0 end)
      |> assign_new(:choice, fn -> %{} end)
      |> assign_new(:read, fn -> Publishing.read(ctx) end)
      |> assign_new(:audit, fn -> audit(assigns.session, assigns.current_user) end)

    read = new_socket.assigns.read

    final_socket =
      new_socket
      |> assign_new(:stage, fn -> Map.take(read, [:live, :next, :changed?]) end)
      |> assign_new(:changes, fn -> Publishing.changes(read.workflow) end)
      |> assign_new(:running, fn -> in_flight(read.workflow, assigns.current_user) end)
      |> assign_new(:writer, fn -> writer(read.workflow, assigns) end)
      |> assign(waiting(new_socket.assigns.audit, assigns[:params]))

    {:ok, final_socket}
  end

  # Who writes the note when its icon is pressed (`MishkaAutomationWeb.ChangeNoteWriter`).
  defp writer(nil, _assigns), do: nil

  defp writer(workflow, assigns),
    do: PublishNote.Writer.writer(workflow, form_id(assigns.id), assigns.current_user)

  defp form_id(id), do: id <> "-note"

  # The four checks that sum the draft up, then what holds the publish, apart from what is only
  # worth knowing, and the builder's answer to the last press.
  # What Safety and its examples hold is said, and decided, in a box of its own
  # (`MishkaAutomationWeb.Evals.PublishCheck`).
  defp waiting(audit, params) do
    {boxed, listed} =
      Enum.split_with(audit, &(&1.rule in ~w(model_unsafe model_left_out examples)))

    {waits, warnings} =
      listed |> Enum.filter(&(&1.level == :warning)) |> Enum.split_with(&Publishing.holds?/1)

    [
      checks: Enum.filter(audit, &String.starts_with?(&1.rule, "ready_")),
      waits: waits,
      warnings: warnings,
      tips: Enum.filter(listed, &(&1.rule == "knowledge_waits")),
      refused: refused((params || %{})[:refused], waits, boxed)
    ]
  end

  # What the publish waits for stands below, each with its reason and its way out, so a refusal that
  # names one of them says it no second time.
  defp refused(nil, _waits, _boxed), do: nil

  defp refused(refused, waits, boxed) do
    said? = &Publishing.says_again?(refused, &1)

    cond do
      Enum.any?(waits, said?) ->
        gettext(
          ".input {$count :number}\n.match $count\none {{Not published yet. This comes first:}}\n* {{Not published yet. These {$count} things come first:}}",
          count: length(waits)
        )

      found = Enum.find(boxed, said?) ->
        gettext("Not published yet: {$why}.", why: found.message)

      true ->
        refused
    end
  end

  defp in_flight(%MishkaAutomation.Workflow{id: id, site_id: site_id}, actor) do
    MishkaAutomation.Run
    |> Ash.Query.filter(
      workflow_id == ^id and sandbox == false and state in [:held, :queued, :running, :waiting]
    )
    |> Ash.count(actor: actor, tenant: site_id)
    |> case do
      {:ok, count} -> count
      _unread -> 0
    end
  end

  defp in_flight(_workflow, _actor), do: 0

  # The Audit of the draft the builder has open: the Audit tab's own list, with what
  # `builder:audit:checks` plugins add (the AI steps' findings), so the two never say another
  # number; none without an open document.
  defp audit(%{document: %{} = document, document_module: module} = session, actor) do
    ctx = KindHost.ctx(actor, %{"id" => session.resource_id}, Map.get(session, :token))

    dumped = module.dump(document)

    KindAudit.findings(WorkflowKind, Document.problems(dumped, ctx), dumped, ctx)
  end

  defp audit(_session, _actor), do: []

  defp title(%{changed?: false, live: live}), do: gettext("v{$n} is live", n: live)
  defp title(%{next: next}), do: gettext("Publish v{$n}", n: next)

  defp sub(%{changed?: false, live: live}), do: Publishing.same_as(live)

  defp sub(_stage),
    do:
      gettext(
        "The draft becomes the next version. A version is never edited after it is published; every version is in History, under Versions."
      )

  @doc """
  Whether a run is in flight when `stage` (`MishkaAutomation.Builder.Publishing.stage/1`) is
  published: "No run is in flight. New runs use v3 at once.", or how many finish on the live
  version.
  """
  @spec flight(non_neg_integer(), map()) :: String.t()
  def flight(0, %{next: next}),
    do: gettext("No run is in flight. New runs use v{$n} at once.", n: next)

  def flight(running, %{live: live, next: next}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{One run is in flight. It finishes on v{$live}. New runs use v{$next}.}}\n* {{{$count} runs are in flight. They finish on v{$live}. New runs use v{$next}.}}",
        live: live || 0,
        next: next,
        count: running
      )

  # What the button waits for, by name: the first of what stands above, and how many more do.
  defp held(waits, choice) do
    case Enum.map(waits, & &1.message) ++ List.wrap(choice[:missing]) do
      [] ->
        nil

      [first] ->
        gettext("Not yet. {$what}.", what: String.trim_trailing(first, "."))

      [first | more] ->
        gettext(
          ".input {$count :number}\n.match $count\none {{Not yet. {$what}. One more thing above waits too.}}\n* {{Not yet. {$what}. {$count} more things above wait too.}}",
          what: String.trim_trailing(first, "."),
          count: length(more)
        )
    end
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :form_id, form_id(assigns.id))

    ~H"""
    <div data-testid="builder-publish-window">
      <Frame.frame
        id={"#{@id}-frame"}
        icon="check"
        title={title(@stage)}
        sub={sub(@stage)}
        form_id={@form_id}
        button={if @stage.changed?, do: gettext("Publish v{$n}", n: @stage.next)}
        note={if @stage.changed?, do: flight(@running, @stage)}
        held={held(@waits, @choice)}
        data-flight={@running}
      >
        <section
          :if={@refused || (@stage.changed? && @waits != [])}
          class="mb-3 rounded-[10px] border border-(--pb-danger-line) bg-(--pb-danger-soft-6) px-3 py-2.5 text-[11.5px] font-medium text-(--pb-danger)"
          data-testid="publish-waits"
        >
          <%!-- A new id for each press: focused as it is mounted, it scrolls into view. --%>
          <p
            :if={@refused}
            id={"#{@id}-refused-#{@press}"}
            role="alert"
            tabindex="-1"
            phx-mounted={JS.focus()}
            class="m-0 font-bold outline-none"
            data-testid="publish-refused"
          >
            {@refused}
          </p>
          <div :for={wait <- @waits} class={@refused && "mt-1.5"} data-testid="publish-wait">
            <p class="m-0">
              <span class="font-bold">{String.trim_trailing(wait.message, ".")}.</span>
              {wait[:detail]}
            </p>
            <p :if={wait[:suggestion]} class="m-0 text-(--pb-ink)" data-testid="publish-wait-do">
              {wait.suggestion}
            </p>
            <button
              :for={fix <- wait.fixes}
              type="button"
              phx-click="audit_fix"
              phx-value-rule={wait.rule}
              phx-value-fix={fix.fix}
              data-testid="publish-wait-fix"
              class="mt-1.5 inline-flex h-7 items-center rounded-[8px] border border-(--pb-danger-line) bg-(--pb-float) px-2.5 text-[11.5px] font-bold text-(--pb-ink)"
            >
              {fix.label}
            </button>
          </div>
        </section>
        <section
          :if={@stage.changed? && @checks != []}
          class="mb-3 flex flex-col gap-2"
          data-testid="publish-checks"
        >
          <div
            :for={check <- @checks}
            class={[
              "flex items-start gap-2.5 rounded-[12px] border px-3 py-2.5",
              (check.level == :ok && "border-(--pb-border) bg-(--pb-float)") ||
                "border-(--pb-warning-line) bg-(--pb-warning-soft)"
            ]}
            data-testid="publish-check"
            data-level={check.level}
          >
            <span
              aria-hidden="true"
              class={[
                "mt-1 size-2 flex-none rounded-full",
                (check.level == :ok && "bg-(--pb-success)") || "bg-(--pb-warning)"
              ]}
            ></span>
            <div class="min-w-0">
              <div class="text-[12.5px] font-bold text-(--pb-ink)">{check.message}</div>
              <div class="text-[11.5px] font-medium text-(--pb-text-3)">{check.detail}</div>
            </div>
          </div>
        </section>
        <.live_component
          :if={@stage.changed?}
          module={MishkaAutomationWeb.Evals.PublishCheck}
          id={"#{@id}-examples"}
          workflow_id={@session.resource_id}
          current_user={@current_user}
          editor?
          on_choice={fn choice -> send_update(__MODULE__, id: @id, choice: choice) end}
        />
        <section :if={@stage.changed?} class="mb-3" data-testid="publish-changes">
          <h3 class="m-0 mb-1 text-[12px] font-bold text-(--pb-ink)">
            {(@stage.live && gettext("Since v{$n}", n: @stage.live)) ||
              gettext("Nothing is live yet")}
          </h3>
          <Parts.changes
            changes={@changes}
            same={@stage.live && Publishing.same_as(@stage.live)}
          />
        </section>
        <section
          :if={@stage.changed? && @warnings != []}
          class="mb-3"
          data-testid="publish-warnings"
        >
          <h3 class="m-0 mb-1 text-[12px] font-bold text-(--pb-warning)">
            {gettext(
              ".input {$count :number}\n.match $count\none {{1 warning from the Audit}}\n* {{{$count} warnings from the Audit}}",
              count: length(@warnings)
            )}
          </h3>
          <ul class="m-0 flex list-none flex-col gap-1 p-0">
            <li
              :for={warning <- @warnings}
              data-testid="publish-warning"
              class="rounded-[8px] border border-(--pb-warning-line) bg-(--pb-warning-soft) px-2.5 py-1.5 text-[11.5px] font-medium text-(--pb-warning)"
            >
              <span class="font-bold">{warning.message}</span>
              <span :if={warning[:detail]}>{warning.detail}</span>
              <span
                :if={warning[:suggestion]}
                class="mt-0.5 block text-(--pb-ink)"
                data-testid="publish-warning-do"
              >
                {warning.suggestion}
              </span>
            </li>
          </ul>
        </section>
        <ul
          :if={@stage.changed? && @tips != []}
          class="m-0 mb-3 flex list-none flex-col gap-1 p-0"
          data-testid="publish-tips"
        >
          <li
            :for={tip <- @tips}
            data-testid="publish-tip"
            class="rounded-[8px] border border-(--pb-border) bg-(--pb-float) px-2.5 py-1.5 text-[11.5px] font-medium text-(--pb-ink)"
          >
            <span class="font-bold">{tip.message}.</span>
            {tip.detail}
            {tip.suggestion}
          </li>
        </ul>
        <Parts.form_ground :if={@stage.changed?}>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@form_id}
            resource={PublishNote}
            current_user={@current_user}
            submit={:external}
            notify_dirty
            defaults={%{notify: {__MODULE__, @id}, note: @note, tell: @tell, writer: @writer}}
          />
        </Parts.form_ground>
      </Frame.frame>
    </div>
    """
  end
end

defmodule MishkaAutomationWeb.Builder.FormWindow.RenameWorkflow do
  @moduledoc """
  "Rename the workflow" (#33), opened from the builder's title: its name and what it does
  (`MishkaAutomation.Builder.RenameWorkflow`). Once it is saved the window closes, the top bar and
  the browser tab read the new name (`MishkaCmsBuilderWeb.Live.KindHost.retitle/2`) and the
  sentence that says so stays as a toast; the page is not opened again. The History list gets a
  "Renamed to …" row (`MishkaCmsBuilder.DocumentSession.note/3`), which undo passes over, since the
  rename is written to the workflow at once.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Builder.FormWindow.Frame
  alias MishkaAutomationWeb.Builder.Parts
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilderWeb.Live.KindHost

  @impl true
  def update(%{saved: record}, socket) do
    DocumentSession.note(
      socket.assigns.session.token,
      plain("default", gettext_noop("Renamed to {$name}"), name: record.name)
    )

    KindHost.flash(:info, record.said)
    KindHost.retitle(record.name)
    KindHost.close_window()
    {:ok, socket}
  end

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign_new(:start, fn -> start(assigns.session, assigns.current_user) end)

    {:ok, new_socket}
  end

  defp start(session, actor) do
    meta = get_in(session.document.meta, ["draft", "meta"]) || %{}

    name =
      case Ash.get(Workflow, session.resource_id, action: :read_any, actor: actor) do
        {:ok, workflow} -> workflow.name
        {:error, _refused} -> meta["name"]
      end

    %{workflow_id: session.resource_id, name: name, description: meta["description"]}
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :form_id, "#{assigns.id}-rename")

    ~H"""
    <div data-testid="builder-rename-workflow">
      <Frame.frame
        id={"#{@id}-frame"}
        icon="edit"
        title={gettext("Rename the workflow")}
        sub={gettext("The name shows on every page and in every run of it.")}
        form_id={@form_id}
        button={gettext("Rename")}
      >
        <Parts.form_ground>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@form_id}
            resource={MishkaAutomation.Builder.RenameWorkflow}
            current_user={@current_user}
            submit={:external}
            notify_dirty
            defaults={Map.merge(@start, %{token: @session.token, notify: {__MODULE__, @id}})}
          />
        </Parts.form_ground>
      </Frame.frame>
    </div>
    """
  end
end

defmodule MishkaAutomationWeb.Builder.FormWindow.RunInMemory do
  @moduledoc """
  "Run it in memory" (#146), the window the Audit's fix of `answer_durable` opens
  (`MishkaAutomationWeb.Builder.Audit.fix/5`): what a run in memory gives up, then one press that
  sets how the workflow runs. That is the workflow's own setting, never its draft's (ADR 0017), so
  it is written to the workflow at once, as its Settings tab writes it (`:update_settings`, which
  refuses a person who may not publish and a site whose memory runs are off), and undo of the
  History list passes over its row (`MishkaCmsBuilder.DocumentSession.note/3`). The window stays
  open instead, with "Undo", which puts it back to durable. Both hold from the next publish.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 2]

  alias MishkaAutomation.{Scope, Workflow}
  alias MishkaAutomationWeb.Builder.FormWindow.Frame
  alias MishkaCmsBuilder.DocumentSession
  alias Phoenix.LiveView.JS

  @impl true
  def mount(socket), do: {:ok, assign(socket, mode: :durable, refused: nil)}

  @impl true
  def handle_event("memory", _params, socket), do: {:noreply, switch(socket, :memory)}
  def handle_event("durable", _params, socket), do: {:noreply, switch(socket, :durable)}

  defp switch(%{assigns: %{session: session, current_user: actor}} = socket, mode) do
    with {:ok, workflow} <-
           Ash.get(Workflow, session.resource_id, action: :read_any, actor: actor),
         {:ok, _saved} <- Scope.update(workflow, :update_settings, %{run_mode: mode}, actor) do
      DocumentSession.note(session.token, noted(mode))
      assign(socket, mode: mode, refused: nil)
    else
      {:error, error} -> assign(socket, :refused, Workflow.States.message(error))
    end
  end

  defp noted(:memory), do: plain("default", gettext_noop("Runs in memory"))
  defp noted(:durable), do: plain("default", gettext_noop("Runs durable"))

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :form_id, "#{assigns.id}-memory")

    ~H"""
    <div data-testid="builder-run-in-memory" data-mode={@mode}>
      <Frame.frame
        id={"#{@id}-frame"}
        icon="bolt"
        title={title(@mode)}
        sub={gettext("How it runs, for the whole workflow. It holds from the next publish.")}
        form_id={@form_id}
        button={if @mode == :durable, do: gettext("Run it in memory")}
        press={JS.push("memory", target: @myself)}
      >
        <div id={@form_id <> "-form"}>
          <p class="m-0 pb-3 text-[13px] leading-[1.55] font-medium text-(--pb-text-2)">
            {gettext(
              "It answers the action that waits, and many runs go at once. It keeps no journal, never waits for a person, and a run in flight is lost if the server stops. The Audit then names each step that cannot run in memory."
            )}
          </p>
          <button
            :if={@mode == :memory}
            type="button"
            phx-click="durable"
            phx-target={@myself}
            data-testid="builder-run-in-memory-undo"
            class="mb-3 h-9 rounded-[10px] border border-(--pb-border) bg-(--pb-float) px-3 text-[12.5px] font-bold text-(--pb-text-2) hover:bg-(--pb-subtle)"
          >
            {gettext("Undo")}
          </button>
          <p
            :if={@refused}
            role="alert"
            data-testid="builder-run-in-memory-refused"
            class="m-0 mb-3 rounded-[11px] border border-(--pb-danger-line) bg-(--pb-danger-soft-6) px-3 py-2 text-[12.5px] font-semibold text-(--pb-danger-6)"
          >
            {@refused}
          </p>
        </div>
      </Frame.frame>
    </div>
    """
  end

  defp title(:durable), do: gettext("Run this workflow in memory?")
  defp title(:memory), do: gettext("This workflow runs in memory")
end
