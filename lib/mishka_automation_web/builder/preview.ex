# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Preview do
  @moduledoc """
  The workflow builder's Preview (`MishkaCmsCore.Builder.Kind.Document`'s `preview/4`): a sandbox
  run of the draft, drawn live on the canvas.

  The builder saves the draft, refuses while it has errors, then opens the kind's `preview form`
  (`MishkaAutomationWeb.Builder.Preview.Window`: the sample input and why, with the sandbox
  stated), runs `builder:preview:document`, and calls `preview(:start, params, …)`, which starts
  `MishkaAutomation.Run`'s `:start` with `sandbox: true`, `draft: true`, the start the form
  chose (`start_key`) and, when the form says "Ask me" for people's steps, `ask_people: true`, as
  the actor: the run begins at that start and walks its line; it
  keeps the draft it ran, and every outside action is only written down. It answers the run's
  topics (`MishkaAutomation.Topics.run/1`), which the builder follows; each message goes to
  `MishkaAutomationWeb.Builder.Live.overlay/3`, which draws the step dots, the pipes walked, the
  bar's line and "Open the run".

  `preview(:stop, …)` ("Back to editing") cancels the actor's sandbox runs of this workflow that
  have not ended; the dots they drew stay. The builder page that called it then reads the latest
  run again (`{:kind_overlay, :opened}` to itself, `MishkaCmsBuilderWeb.Live.KindHost`), so the run
  log at the canvas's foot says the run was stopped at once. A run that could not be stopped is
  said, not hidden.

  ## Telemetry

    * `[:mishka_cms, :automation_builder, :preview]` when a preview starts or stops, with the
      measurement `:count` (1) and the metadata `:workflow_id`, `:phase` (`:start` or `:stop`)
      and `:outcome` (`:ok` or `:refused`).
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Builder.{Publishing, TryInput}
  alias MishkaAutomation.{Run, Topics}
  alias MishkaAutomationWeb.Builder.{Document, Library, TriggerPart}
  alias MishkaAutomationWeb.Run.Words
  alias MishkaCmsBuilder.Graph

  @doc "Starts or stops the try of the draft the builder has open (`ctx.id`)."
  @spec preview(:start | :stop, map(), map(), map()) ::
          {:ok, %{topics: [String.t()], said: String.t()}} | {:error, String.t()}
  def preview(phase, params, _document, %{id: id, actor: actor} = ctx) when is_binary(id) do
    outcome =
      with {:ok, workflow} <- Publishing.workflow(id, actor) do
        run(phase, params, workflow, ctx)
      end

    :telemetry.execute([:mishka_cms, :automation_builder, :preview], %{count: 1}, %{
      workflow_id: id,
      phase: phase,
      outcome: if(match?({:ok, _}, outcome), do: :ok, else: :refused)
    })

    outcome
  end

  def preview(_phase, _params, _document, _ctx),
    do: {:error, gettext("This workflow could not be read.")}

  defp run(:start, params, workflow, %{actor: actor}) do
    attrs = %{
      workflow_id: workflow.id,
      input: param(params, :input) || %{},
      reason: param(params, :reason),
      start_key: param(params, :start_key),
      sandbox: true,
      draft: true,
      ask_people: param(params, :people) in [:ask, "ask"]
    }

    case MishkaAutomation.Scope.create(Run, :start, attrs, actor, workflow.site_id) do
      {:ok, run} ->
        {:ok,
         %{
           topics: Topics.run(run.id),
           said: gettext("Sandbox run {$number} started.", number: Words.number(run))
         }}

      {:error, error} ->
        {:error, MishkaGervaz.Errors.extract_error_message(error, Run)}
    end
  end

  defp run(:stop, _params, workflow, %{actor: actor}) do
    opts = [actor: actor, tenant: workflow.site_id]

    Run
    |> Ash.Query.filter(
      workflow_id == ^workflow.id and sandbox == true and started_by_id == ^actor.id and
        state in [:queued, :running, :waiting]
    )
    |> Ash.read(opts)
    |> case do
      {:ok, []} ->
        {:ok, %{topics: [], said: gettext("Back to editing.")}}

      {:ok, runs} ->
        cancelled =
          Enum.map(runs, &MishkaAutomation.Scope.update(&1, :cancel, %{reason: stopped()}, actor))

        send(self(), {:kind_overlay, :opened})
        said_stopped(Enum.find(cancelled, &match?({:error, _error}, &1)))

      {:error, error} ->
        {:error, MishkaGervaz.Errors.extract_error_message(error, Run)}
    end
  end

  defp said_stopped(nil),
    do: {:ok, %{topics: [], said: gettext("The sandbox run was stopped. Back to editing.")}}

  defp said_stopped({:error, error}),
    do: {:error, MishkaGervaz.Errors.extract_error_message(error, Run)}

  defp stopped, do: gettext("Stopped from the builder's Preview.")

  defp param(params, key), do: Map.get(params, key) || Map.get(params, Atom.to_string(key))

  @doc """
  What the Preview's form opens with for the workflow the builder has open, tried by `actor`: its
  id, the names of its draft's input (its input shape's fields, else the names its steps read under
  `input`, else `input`) with each box's placeholder (`MishkaAutomation.Schema.input_rows/3`), filled
  with a real example (`MishkaAutomation.Builder.TryInput`), its starts
  as the form's
  choices (`{name, key}`, the main one first), which it asks only when there are more than one,
  and whether its draft has a step that asks a person (`asks_people?`), when it asks how such
  steps are answered.
  The start chosen first is `start_key` when it is one of them, else the one of the trigger or start
  group selected on the canvas (`session.selection`), else the main one.
  """
  @spec defaults(map(), map() | nil, String.t() | nil) :: map()
  def defaults(%{resource_id: id, document: document} = session, actor \\ nil, start_key \\ nil) do
    draft = Document.to_draft(document)
    asks_people? = Enum.any?(document.nodes, &(Library.kind(&1.type) == :human))

    starts =
      for {key, name} <- Document.start_names(document), do: {name, key}

    keys = Enum.map(starts, &elem(&1, 1))

    start_key =
      if start_key in keys,
        do: start_key,
        else: chosen_start(Map.get(session, :selection), document, keys) || List.first(keys)

    draft
    |> TryInput.fill(get_in(document.meta, ["draft", "inputs"]), %{
      site_id: site_id(session),
      workflow_id: id,
      actor: actor,
      start_key: start_key
    })
    |> Map.merge(%{
      workflow_id: id,
      asks_people?: asks_people?,
      starts: starts,
      start_key: start_key
    })
  end

  @doc "The site of the workflow the builder `session` has open."
  @spec site_id(map()) :: String.t() | nil
  def site_id(session),
    do: (Map.get(session, :meta) || %{})[:site_id] || Map.get(session, :site_id)

  # The start of the part chosen on the canvas: a trigger is its own start's key, a group the
  # start of the trigger in it (a start group). Anything else, or no choice, is the main start.
  defp chosen_start({:node, id}, document, keys) do
    case Graph.get(document, id) do
      %Graph.Node{} = node -> if TriggerPart.trigger?(node) and id in keys, do: id
      _gone -> nil
    end
  end

  defp chosen_start({:container, id}, document, keys) do
    Enum.find_value(document.nodes, fn node ->
      if TriggerPart.trigger?(node) and node.container == id and node.id in keys, do: node.id
    end)
  end

  defp chosen_start(_selection, _document, _keys), do: nil
end

defmodule MishkaAutomationWeb.Builder.Preview.Window do
  @moduledoc """
  The window the workflow builder's Preview opens first (`preview form {:window, …}`): "Try the
  draft in the sandbox", the Gervaz form of `MishkaAutomation.Builder.TryDraft` (sample input,
  how people's steps are answered when the draft has any, why), the sandbox stated in its head, and over it what to set up before the try
  (`MishkaAutomation.Engine.Sandbox.Ready`), warnings first. Another start picked in the form fills its
  boxes for that one and keeps the rest that was typed. When the form saves, its input, reason, start and people choice go to the
  builder (`MishkaCmsBuilderWeb.Live.KindHost.preview/1`), which starts the preview.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.Sandbox.Ready
  alias MishkaAutomationWeb.Builder.FormWindow.Frame
  alias MishkaAutomationWeb.Builder.{Parts, Preview}
  alias MishkaCmsBuilderWeb.Live.KindHost

  @impl true
  def update(%{saved: record}, socket) do
    KindHost.preview(%{
      "input" => record.input,
      "reason" => record.reason,
      "start_key" => record.start_key,
      "people" => record.people
    })

    {:ok, socket}
  end

  def update(%{started: form}, %{assigns: %{session: session, id: id}} = socket) do
    typed =
      for name <- ~w(people reason)a, given = form[to_string(name)], into: %{}, do: {name, given}

    filled =
      session
      |> Preview.defaults(socket.assigns[:current_user], form["start_key"])
      |> Map.merge(typed)

    send_update(MishkaGervaz.Form.Web.Live,
      id: form_id(id),
      reset: true,
      defaults: form_defaults(filled, id)
    )

    {:ok, assign(socket, :filled, filled)}
  end

  # The boxes are filled once, as the window opens: a value read again would be a query a draw.
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign_new(:filled, fn -> Preview.defaults(assigns.session, assigns[:current_user]) end)

    {:ok, new_socket}
  end

  @impl true
  def render(assigns) do
    draft = MishkaAutomationWeb.Builder.Document.to_draft(assigns.session.document)

    assigns =
      assign(assigns,
        form_id: form_id(assigns.id),
        ready: Ready.lines(draft, site_id: Preview.site_id(assigns.session)),
        promise: draft |> Ready.for_real() |> Parts.sandbox_promise(),
        defaults: form_defaults(assigns.filled, assigns.id)
      )

    ~H"""
    <div data-testid="builder-preview-window">
      <Frame.frame
        id={"#{@id}-frame"}
        icon="play"
        title={gettext("Try the draft in the sandbox")}
        sub={gettext("It runs the draft as it is now.") <> " " <> @promise}
        form_id={@form_id}
        button={gettext("Start the try")}
        note={
          gettext(
            "The canvas shows each step as it runs. Nothing can be changed until you go back to editing."
          )
        }
      >
        <Parts.sandbox_lines lines={@ready} />
        <Parts.form_ground>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@form_id}
            resource={MishkaAutomation.Builder.TryDraft}
            current_user={@current_user}
            submit={:external}
            notify_dirty
            defaults={@defaults}
          />
        </Parts.form_ground>
      </Frame.frame>
    </div>
    """
  end

  defp form_id(id), do: "#{id}-try"
  defp form_defaults(filled, id), do: Map.put(filled, :notify, {__MODULE__, id})
end
