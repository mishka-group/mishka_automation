# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.StepRail do
  @moduledoc """
  The Step tab of the workflow builder's rail (#33), opened when a step is chosen on the canvas.

  Its head names the step, its type and its group, with Rename, Move to another group and Remove
  the step (which asks first). Its chips:

    * **Setup**: the step type's own settings, a gervaz form drawn from the type's guarded_struct
      (`MishkaAutomation.Builder.StepSetup`), saved as you type;
    * **Guard**: what the workflow's level means for this step, its timeout and its tries
      (`MishkaAutomation.Builder.StepGuard`), saved as you type;
    * **Logs**: what the step did in its latest runs (`MishkaAutomationWeb.Builder.StepLogs`).

  When the trigger is chosen (`MishkaAutomationWeb.Builder.TriggerPart`), the tab sets up what it
  starts on ("Starts as"): the settings of its kind, and the workflow's own time limit for a run
  (`MishkaAutomation.Builder.RunLimit`), both saved as you type. It has no Rename, Move or
  Remove: a Triggers tile in the library sets another way to start.

  The typed forms keep their first values while the same step is chosen, so a change that comes
  back from the session does not start them over under the person typing. They start over when
  another step is chosen, when the trigger becomes another kind, when the canvas shows another
  snapshot (`MishkaAutomationWeb.Builder.Snapshot.looked/1`), so "Look at it" shows that
  version's fields, and when the step's data is changed from anywhere but these forms: the code
  drawer, undo and redo, a step of the History (`MishkaAutomation.Builder.Typed.edited/3`). The
  forms then open again under a new id with the step's values as they are now.

  Another extension adds a chip of its own as a rail tab on `builder:rails`, naming the kind's key
  in `editors` (`MishkaAutomationWeb.Builder.WorkflowKind`).
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Builder.Parts

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.{StepType, StepTypes}
  alias MishkaAutomationWeb.Builder.{FormWindow, Guard, Library, Snapshot, TriggerPart}
  alias MishkaAutomationWeb.Components
  alias MishkaCmsBuilder.{DocumentSession, Graph}

  @impl true
  def mount(socket),
    do: {:ok, assign(socket, chip: "setup", form: nil, removing?: false, kept: nil)}

  @impl true
  def update(%{form: nil}, socket), do: {:ok, assign(socket, :form, nil)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign(:step, selected(assigns.session))
      |> keep_defaults()

    {:ok, new_socket}
  end

  defp selected(%{selection: {:node, id}, document: graph}) do
    case Graph.get(graph, id) do
      %Graph.Node{} = node -> node
      _gone -> nil
    end
  end

  defp selected(_session), do: nil

  defp keep_defaults(%{assigns: %{step: nil}} = socket), do: assign(socket, :kept, nil)

  defp keep_defaults(
         %{assigns: %{step: step, kept: %{key: key} = kept, session: session}} = socket
       )
       when key != nil do
    case {kept_key(step, session), Typed.edited(session, kept.mark, step.data)} do
      {^key, :same} -> socket
      {^key, :typed} -> assign(socket, :kept, %{kept | mark: Typed.mark(step.data)})
      {^key, :moved} -> socket |> assign(:kept, nil) |> keep_defaults(kept.round + 1)
      _other -> keep_defaults(assign(socket, :kept, nil))
    end
  end

  defp keep_defaults(socket), do: keep_defaults(socket, 0)

  defp keep_defaults(
         %{assigns: %{step: step, session: session, current_user: user}} = socket,
         round
       ) do
    data = step.data || %{}

    base = %{
      token: session.token,
      actor: user,
      looked: Snapshot.looked(session),
      site_id: (session.meta || %{})[:site_id] || session.site_id,
      workflow_id: session.resource_id,
      subject: step.id
    }

    assign(socket, :kept, %{
      key: kept_key(step, session),
      mark: Typed.mark(step.data),
      round: round,
      id: step.id,
      run_limit:
        Map.merge(base, %{
          max_run_seconds: TriggerPart.run_limit(step),
          site_limit: site_limit(session)
        }),
      setup: base |> Map.merge(setup(step, data)) |> Map.put(:round, round),
      guard:
        Map.merge(base, %{
          timeout_seconds: data["timeout_seconds"] || 300,
          attempts: get_in(data, ["retry", "max_attempts"]) || 3,
          round: round
        })
    })
  end

  @doc "The site's run limit in words, what a workflow's own empty limit takes."
  @spec site_limit(map()) :: String.t()
  def site_limit(session) do
    site_id = (session.meta || %{})[:site_id] || session.site_id
    duration(MishkaAutomation.Defaults.get(site_id).runs.max_seconds)
  end

  @doc ~s(A run limit in words: "no limit", "1 day", "3 hours", "90 seconds".)
  @spec duration(non_neg_integer()) :: String.t()
  def duration(0), do: gettext("no limit")

  def duration(seconds) when rem(seconds, 86_400) == 0,
    do: ngettext("1 day", "%{count} days", div(seconds, 86_400))

  def duration(seconds) when rem(seconds, 3600) == 0,
    do: ngettext("1 hour", "%{count} hours", div(seconds, 3600))

  def duration(seconds), do: ngettext("1 second", "%{count} seconds", seconds)

  defp kept_key(%{type: "trigger"} = step, session),
    do: {step.id, TriggerPart.of_node(step)["type"], Snapshot.looked(session)}

  defp kept_key(step, session), do: {step.id, step.type, Snapshot.looked(session)}

  defp setup(%{type: "trigger"} = step, _data) do
    trigger = TriggerPart.of_node(step)

    %{
      settings_module: TriggerPart.settings_module(trigger),
      settings: trigger["settings"] || %{},
      path: ["trigger", "settings"]
    }
  end

  defp setup(step, data) do
    settings = data["settings"] || %{}

    case Typed.setup_defaults(step.type, settings) do
      {:ok, defaults} -> defaults
      :error -> %{form: Typed.setup_form(nil), settings_module: nil, settings: settings}
    end
  end

  @doc """
  The id of a typed form of the step `id`: `<prefix>-<id>` on the draft, another one while a
  snapshot is looked at (`looked`), so the snapshot's values draw in a form of their own and
  nothing picked on the draft's form lingers in it, and another for each time the step's data was
  changed outside the form (`round`), so the form opens again on the new values.
  """
  @spec form_id(String.t(), String.t(), String.t() | nil, non_neg_integer()) :: String.t()
  def form_id(prefix, id, looked, round \\ 0)
  def form_id(prefix, id, nil, round), do: again("#{prefix}-#{id}", round)

  def form_id(prefix, id, looked, round),
    do: again("#{prefix}-#{id}-look-#{:erlang.phash2(looked)}", round)

  defp again(id, 0), do: id
  defp again(id, round), do: "#{id}-r#{round}"

  @impl true
  def handle_event("chip", %{"chip" => chip}, socket),
    do: {:noreply, assign(socket, chip: chip, removing?: false)}

  def handle_event("open", %{"form" => "rename_step"}, socket),
    do: {:noreply, assign(socket, :form, :rename_step)}

  def handle_event("open", %{"form" => "move_step"}, socket),
    do: {:noreply, assign(socket, :form, :move_step)}

  def handle_event("close_form", _params, socket), do: {:noreply, assign(socket, :form, nil)}

  def handle_event("ask_remove", _params, socket),
    do: {:noreply, assign(socket, :removing?, true)}

  def handle_event("keep", _params, socket), do: {:noreply, assign(socket, :removing?, false)}

  def handle_event("remove", _params, %{assigns: %{step: step, session: session}} = socket) do
    outcome =
      DocumentSession.apply_op(session.token, %{"kind" => "remove_node", "id" => step.id},
        actor: socket.assigns.current_user,
        params: %{"id" => session.resource_id}
      )

    new_socket =
      case outcome do
        {:ok, _session} ->
          Parts.say(
            socket,
            :info,
            gettext(~s("%{step}" was removed from the draft. Press ⌘Z to bring it back.),
              step: step.label
            )
          )

        {:error, reason} ->
          Parts.say(socket, :error, if(is_binary(reason), do: reason, else: gettext("It stays.")))
      end

    {:noreply, assign(new_socket, :removing?, false)}
  end

  @impl true
  def render(%{step: nil} = assigns) do
    ~H"""
    <div id={@id} class="p-4 text-[12.5px] font-medium text-[#6f6d68]" data-testid="step-rail-empty">
      {gettext("Choose a step on the canvas to set it up.")}
    </div>
    """
  end

  def render(%{step: %{type: "trigger"}} = assigns) do
    trigger = TriggerPart.of_node(assigns.step)
    group = Graph.get(assigns.session.document, assigns.step.container)
    {tile, ink} = Library.colours("trigger")

    assigns =
      assign(assigns,
        trigger: trigger,
        group: group,
        tile: tile,
        ink: ink,
        icon: TriggerPart.icon(trigger["type"])
      )

    ~H"""
    <div id={@id} data-testid="trigger-rail" class="flex flex-col">
      <div class="flex items-start gap-2.5 border-b border-[#f0efea] px-4 py-3.5">
        <span
          class="grid size-9 flex-none place-items-center rounded-[10px]"
          style={"background:#{@tile};color:#{@ink}"}
        >
          <Components.glyph name={@icon} size={17} />
        </span>
        <div class="min-w-0 flex-1">
          <h3 class="m-0 truncate text-[14px] font-bold text-[#17161a]" data-testid="step-rail-name">
            {@step.label}
          </h3>
          <p class="m-0 truncate text-[11.5px] font-semibold text-[#6f6d68]">
            {gettext(~s(Trigger · starts the workflow in "%{group}"), group: @group && @group.label)}
          </p>
        </div>
      </div>

      <div class="px-4 py-3" data-testid="trigger-setup">
        <p class="mb-2 text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            "How a run of this workflow starts. To start it another way, press one of the Triggers in the library."
          )}
        </p>
        <p
          :if={is_nil(@kept.setup.settings_module)}
          class="text-[12px] font-medium text-[#6f6d68]"
        >
          {gettext("A person starts it by hand, or another workflow does. It has nothing to set up.")}
        </p>
        <.live_component
          :if={@kept.setup.settings_module}
          module={MishkaGervaz.Form.Web.Live}
          id={again("trigger-setup-#{@trigger["type"]}", @kept.round)}
          resource={MishkaAutomation.Builder.StepSetup}
          current_user={@current_user}
          submit={:external}
          defaults={@kept.setup}
        />
      </div>

      <div class="border-t border-[#f0efea] px-4 py-3" data-testid="trigger-run-limit">
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={again("trigger-run-limit", @kept.round)}
          resource={MishkaAutomation.Builder.RunLimit}
          current_user={@current_user}
          submit={:external}
          defaults={@kept.run_limit}
        />
      </div>
    </div>
    """
  end

  def render(assigns) do
    info = info(assigns.step.type)
    group = Graph.get(assigns.session.document, assigns.step.container)
    {tile, ink} = Library.colours(assigns.step.tone || "action")

    assigns =
      assign(assigns,
        info: info,
        group: group,
        tile: tile,
        ink: ink,
        level: assigns.session.meta[:level] || 2
      )

    ~H"""
    <div id={@id} data-testid="step-rail" class="flex flex-col">
      <div class="flex items-start gap-2.5 border-b border-[#f0efea] px-4 py-3.5">
        <span
          class="grid size-9 flex-none place-items-center rounded-[10px]"
          style={"background:#{@tile};color:#{@ink}"}
        >
          <Components.glyph name={@step.icon || "bolt"} size={17} />
        </span>
        <div class="min-w-0 flex-1">
          <h3 class="m-0 truncate text-[14px] font-bold text-[#17161a]" data-testid="step-rail-name">
            {@step.label}
          </h3>
          <p class="m-0 truncate text-[11.5px] font-semibold text-[#6f6d68]">
            <MishkaAutomationWeb.StepType.Parts.type_link
              :if={@step.type != "trigger"}
              key={@step.type}
              class="font-semibold"
              testid="step-rail-type"
            >
              {(@info && @info.label) || @step.type}
            </MishkaAutomationWeb.StepType.Parts.type_link>
            <span :if={@step.type == "trigger"}>{(@info && @info.label) || @step.type}</span>
            {gettext(~s(· in group "%{group}"), group: @group && @group.label)}
          </p>
          <div class="mt-2 flex flex-wrap gap-1.5">
            <Parts.small id="step-rename" click="open" value="rename_step" target={@myself}>
              {gettext("Rename")}
            </Parts.small>
            <Parts.small id="step-move" click="open" value="move_step" target={@myself}>
              {gettext("Move to another group")}
            </Parts.small>
            <Parts.small id="step-remove" click="ask_remove" target={@myself} danger>
              {gettext("Remove the step")}
            </Parts.small>
          </div>
        </div>
      </div>

      <div
        :if={@removing?}
        data-testid="step-remove-ask"
        class="m-3 rounded-[12px] border border-[#f0d5dc] bg-[#fbeef1] p-3"
      >
        <p class="m-0 text-[12.5px] font-bold text-[#a23a52]">
          {gettext(~s(Remove the step "%{step}"?), step: @step.label)}
        </p>
        <p class="mt-1 mb-2.5 text-[11.5px] font-medium text-[#7a3a48]">
          {gettext(
            "It leaves the draft. Steps after it that read its result will show a missing value until you fix them. The live version is not touched."
          )}
        </p>
        <div class="flex justify-end gap-2">
          <Parts.small id="step-remove-keep" click="keep" target={@myself}>
            {gettext("Keep it")}
          </Parts.small>
          <Parts.small id="step-remove-confirm" click="remove" target={@myself} danger>
            {gettext("Remove it")}
          </Parts.small>
        </div>
      </div>

      <div class="flex flex-wrap gap-1.5 px-4 pt-3" role="tablist">
        <button
          :for={{chip, label} <- chips()}
          type="button"
          role="tab"
          id={"step-chip-#{chip}"}
          aria-selected={to_string(chip == @chip)}
          phx-click="chip"
          phx-value-chip={chip}
          phx-target={@myself}
          class={[
            "h-7 rounded-[8px] border px-2.5 text-[11.5px] font-bold",
            (chip == @chip && "border-[#dcdbf5] bg-[#f2f1fc] text-[#4f4bcc]") ||
              "border-[#ecebe6] bg-white text-[#5c5a54]"
          ]}
        >
          {label}
        </button>
      </div>

      <div :if={@chip == "setup"} class="px-4 py-3" data-testid="step-setup">
        <p :if={@info} class="mb-2 text-[11.5px] font-medium text-[#6f6d68]">{@info.summary}</p>
        <p
          :if={is_nil(@kept.setup.settings_module)}
          class="text-[12px] font-medium text-[#6f6d68]"
        >
          {gettext("This step has nothing to set up.")}
        </p>
        <.live_component
          :if={@kept.setup.settings_module}
          module={MishkaGervaz.Form.Web.Live}
          id={form_id("step-setup", @step.id, @kept.setup.looked, @kept.round)}
          resource={@kept.setup.form}
          current_user={@current_user}
          submit={:external}
          defaults={@kept.setup}
        />
      </div>

      <div :if={@chip == "guard"} class="px-4 py-3" data-testid="step-guard">
        <Guard.level_box level={@level} info={@info} />
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={form_id("step-guard", @step.id, @kept.guard.looked, @kept.round)}
          resource={MishkaAutomation.Builder.StepGuard}
          current_user={@current_user}
          submit={:external}
          defaults={@kept.guard}
        />
      </div>

      <div :if={@chip == "logs"} class="px-4 py-3">
        <.live_component
          module={MishkaAutomationWeb.Builder.StepLogs}
          id={"step-logs-#{@step.id}"}
          step={@step}
          session={@session}
          current_user={@current_user}
        />
      </div>

      <.live_component
        :if={@form}
        module={FormWindow}
        id={"#{@id}-form"}
        form={@form}
        subject={@step.id}
        session={@session}
        current_user={@current_user}
        close={{__MODULE__, @id}}
      />
    </div>
    """
  end

  defp chips do
    [{"setup", gettext("Setup")}, {"guard", gettext("Guard")}, {"logs", gettext("Logs")}]
  end

  defp info(type) do
    case StepTypes.fetch(type) do
      {:ok, module} -> StepType.info(module)
      :error -> nil
    end
  end
end
