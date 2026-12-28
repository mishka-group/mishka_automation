# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Actions do
  @moduledoc """
  What a page does to one workflow, the same on the Workflows page (#28) and One workflow (#56):
  read it for the person, ask before it pauses, archives or deletes it
  (`MishkaCmsCoreWeb.Live.Admin.Ask`, with a reason or the name to type), do it, and say what
  happened in a toast with Undo (`MishkaGervaz.Toast`).

  A page that uses it answers the events the questions keep, `"do_pause"` and `"do_archive"`
  (`%{"id" => id, "reason" => reason}`) and `"do_delete"` (`%{"id" => id}`), and gervaz's
  `{:toast_undo, {action, ids}}`:

      def handle_event("do_pause", %{"id" => id, "reason" => reason}, socket),
        do: {:noreply, Actions.pause(socket, id, reason)}

      def handle_info({:toast_undo, {action, ids}}, socket),
        do: {:noreply, Actions.undo(socket, action, ids)}

  Every function takes the page's socket (with `current_user`, `Ask` and `Toast` attached) and
  answers it. A workflow the person may not read, or one gone, says "This workflow is not here any
  more." and changes nothing.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Builder.TryInput
  alias MishkaAutomation.Engine.{Lines, Needs}
  alias MishkaAutomation.Helpers.{RunStart, Value}
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Resources.Validations.{MayDelete, SiteOn}
  alias MishkaAutomation.{Scope, Workflow}
  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.Triggers.Waiting

  alias MishkaAutomation.Workflow.{
    Archived,
    Called,
    PutBack,
    Readable,
    StarterPermission
  }

  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaAutomationWeb.Undo
  alias MishkaCmsCoreWeb.Live.Admin.Ask
  alias MishkaGervaz.Toast

  @doc """
  Runs `fun` with the workflow `id` as the page's person reads it (with its run count, shown state
  and live version), or says it is not here.
  """
  @spec with_workflow(Phoenix.LiveView.Socket.t(), String.t(), (Workflow.t() ->
                                                                  Phoenix.LiveView.Socket.t())) ::
          Phoenix.LiveView.Socket.t()
  def with_workflow(socket, id, fun) do
    case Ash.get(Workflow, id,
           action: :read_any,
           actor: socket.assigns.current_user,
           load: [:run_count, :shown_state, :live_version]
         ) do
      {:ok, workflow} ->
        fun.(workflow)

      {:error, _not_found} ->
        toast(socket, :error, gettext("This workflow is not here any more."))
    end
  end

  @doc """
  The options of a read of `workflow`'s site for the page's person: its actor and the workflow's
  site. A write goes through `MishkaAutomation.Scope`, which picks the master twin for a master.
  """
  @spec opts(Phoenix.LiveView.Socket.t(), Workflow.t()) :: keyword()
  def opts(socket, workflow), do: [actor: socket.assigns.current_user, tenant: workflow.site_id]

  @doc ~s(Asks "Pause …?", with an optional reason; the answer runs the page's `"do_pause"`.)
  @spec ask_pause(Phoenix.LiveView.Socket.t(), Workflow.t()) :: Phoenix.LiveView.Socket.t()
  def ask_pause(socket, workflow) do
    confirm = [
      title: gettext("Pause \"{$name}\"?", name: workflow.name),
      body:
        gettext(
          "New runs will not start. A run that is going now finishes. Its triggers stay as they are, and you can turn it on again at any time."
        ) <> run_by(socket, [workflow]),
      tone: :warn,
      confirm_label: gettext("Pause it"),
      reason: [
        label: gettext("Why (shown to the others)"),
        placeholder: gettext("The site is being redesigned"),
        required: false
      ]
    ]

    Ask.ask(socket, confirm, workflow, "do_pause", %{"id" => workflow.id})
  end

  @doc "Pauses the workflow `id` with `reason` (blank for none), with Undo."
  @spec pause(Phoenix.LiveView.Socket.t(), String.t(), String.t() | nil) ::
          Phoenix.LiveView.Socket.t()
  def pause(socket, id, reason) do
    with_workflow(socket, id, fn workflow ->
      case Scope.update(workflow, :pause, %{reason: Value.blank(reason)}, actor(socket)) do
        {:ok, paused} ->
          toast(socket, :ok, gettext("\"{$name}\" is paused.", name: paused.name),
            undo: {:resume, [paused.id]}
          )

        {:error, error} ->
          refused(socket, error)
      end
    end)
  end

  @doc "Turns the paused workflow `id` on again."
  @spec resume(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def resume(socket, id) do
    with_workflow(socket, id, fn workflow ->
      case Scope.update(workflow, :resume, actor(socket)) do
        {:ok, on} ->
          socket
          |> Undo.forget(&(&1 == {:resume, [id]}))
          |> toast(:ok, gettext("\"{$name}\" is on again.", name: on.name))

        {:error, error} ->
          refused(socket, error)
      end
    end)
  end

  @doc ~s(Asks "Archive …?", with a needed reason; the answer runs the page's `"do_archive"`.)
  @spec ask_archive(Phoenix.LiveView.Socket.t(), Workflow.t()) :: Phoenix.LiveView.Socket.t()
  def ask_archive(socket, workflow) do
    confirm = [
      title: gettext("Archive \"{$name}\"?", name: workflow.name),
      body:
        archive_body(workflow.run_count || 0) <>
          ended_with([workflow]) <> run_by(socket, [workflow]),
      tone: :danger,
      confirm_label: gettext("Archive it"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("Replaced by a newer workflow"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, workflow, "do_archive", %{"id" => workflow.id})
  end

  defp archive_body(0),
    do:
      gettext(
        "It leaves this list and starts nothing. You can restore it from the Archived view."
      )

  defp archive_body(runs),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{It leaves this list and starts nothing. Its run is kept. You can restore it from the Archived view.}}\n* {{It leaves this list and starts nothing. Its {$count} runs are kept. You can restore it from the Archived view.}}",
        count: runs
      )

  @doc "What the question before an archive adds about the runs of `workflows` it ends, if any."
  @spec ended_with([Workflow.t()]) :: String.t()
  def ended_with(workflows) do
    case workflows |> Archived.ends() |> Archived.said() do
      "" -> ""
      said -> " " <> said
    end
  end

  @doc """
  What the question before a pause, an archive or a delete adds about the live workflows that run one of
  `workflows` (`MishkaAutomation.Workflow.Called.run_by/3`), if any.
  """
  @spec run_by(Phoenix.LiveView.Socket.t(), [Workflow.t()]) :: String.t()
  def run_by(socket, workflows) do
    workflows
    |> Enum.group_by(& &1.site_id, & &1.id)
    |> Enum.map_join(fn {site_id, ids} ->
      case Called.run_by(ids, site_id, actor(socket)) do
        nil -> ""
        said -> " " <> said
      end
    end)
  end

  @doc "Archives the workflow `id` with `reason`, with Undo."
  @spec archive(Phoenix.LiveView.Socket.t(), String.t(), String.t()) ::
          Phoenix.LiveView.Socket.t()
  def archive(socket, id, reason) do
    with_workflow(socket, id, fn workflow ->
      case Scope.archive(workflow, %{reason: reason}, actor(socket)) do
        {:ok, archived} ->
          toast(socket, :ok, gettext("\"{$name}\" was archived.", name: archived.name),
            undo: {:unarchive, [archived.id]}
          )

        {:error, error} ->
          refused(socket, error)
      end
    end)
  end

  @doc """
  Brings the archived workflow `id` back (`MishkaAutomation.Resources.Changes.Unarchive`): paused
  when it was published, a draft when it never was, and the toast says which.
  """
  @spec restore(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def restore(socket, id) do
    with_workflow(socket, id, fn workflow ->
      case Scope.update(workflow, :unarchive, actor(socket)) do
        {:ok, back} ->
          socket
          |> Undo.forget(&(&1 == {:unarchive, [id]}))
          |> toast(:ok, restored_words(back))

        {:error, error} ->
          refused(socket, error)
      end
    end)
  end

  @doc """
  Asks "Delete … for good?" with the workflow's name to type, when the page's person may delete
  `workflow` now (`MishkaAutomation.Resources.Validations.MayDelete.check/2`, with its loaded
  `run_count`); one with runs says they go with it, which a master may do at once. The answer runs the
  page's `"do_delete"` with `%{"id" => id}`. When it may not be deleted yet, a toast says why.
  """
  @spec ask_delete(Phoenix.LiveView.Socket.t(), Workflow.t()) :: Phoenix.LiveView.Socket.t()
  def ask_delete(socket, workflow) do
    case MayDelete.check(workflow, actor(socket)) do
      :ok ->
        confirm = [
          title: gettext("Delete \"{$name}\" for good?", name: workflow.name),
          body: delete_body(workflow.run_count || 0) <> run_by(socket, [workflow]),
          tone: :danger,
          answer: workflow.name,
          answer_label: gettext("Type the name of the workflow to confirm"),
          confirm_label: gettext("Delete it")
        ]

        Ask.ask(socket, confirm, workflow, "do_delete", %{"id" => workflow.id})

      {:error, error} ->
        toast(socket, :warn, error[:message])
    end
  end

  defp delete_body(0),
    do:
      gettext("This cannot be taken back. The draft, its versions and its settings are removed.")

  defp delete_body(runs),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{This cannot be taken back. Its 1 run is deleted with it, with its steps and journal, and so are the draft, its versions and its settings.}}\n* {{This cannot be taken back. Its {$count} runs are deleted with it, with their steps and journals, and so are the draft, its versions and its settings.}}",
        count: runs
      )

  @doc """
  Deletes `workflow` for good as the page's person, the master twin for a master
  (`MishkaAutomation.Scope`), and says so in a toast with `toast_opts`. Answers `{:ok, socket}`, or
  `{:error, socket}` with the refusal in a toast. Its row leaves a list through the table's own
  realtime (the workflow's `destroyed` broadcast).
  """
  @spec delete(Phoenix.LiveView.Socket.t(), Workflow.t(), keyword()) ::
          {:ok | :error, Phoenix.LiveView.Socket.t()}
  def delete(socket, workflow, toast_opts \\ []) do
    case Scope.destroy(workflow, :destroy, actor(socket)) do
      :ok ->
        deleted =
          toast(socket, :ok, gettext("\"{$name}\" was deleted.", name: workflow.name), toast_opts)

        {:ok, deleted}

      {:error, error} ->
        {:error, refused(socket, error)}
    end
  end

  defp restored_words(%Workflow{state: :draft, name: name}),
    do: gettext("\"{$name}\" is back in the list, as a draft.", name: name)

  defp restored_words(%Workflow{name: name}),
    do: gettext("\"{$name}\" is back in the list, paused.", name: name)

  @doc """
  Undoes a toast's action on the workflows `ids`: `:resume`, `:pause` or `:unarchive`, each one the
  person may change. An archive's Undo puts each back in the state it had, live again too
  (`MishkaAutomation.Workflow.PutBack`); a toast names one that stays paused, with its reason.
  """
  @spec undo(Phoenix.LiveView.Socket.t(), :resume | :pause | :unarchive, [String.t()]) ::
          Phoenix.LiveView.Socket.t()
  def undo(socket, action, ids) do
    workflows =
      Workflow
      |> Ash.Query.for_read(:read_any, %{}, actor: socket.assigns.current_user)
      |> Ash.Query.filter(id in ^ids)
      |> Ash.read!()

    undone(socket, workflows, action)
  end

  defp undone(socket, workflows, :unarchive) do
    workflows
    |> Enum.map(&PutBack.put_back(&1, actor(socket)))
    |> Enum.reduce(socket, fn
      {:paused, workflow, why}, socket -> toast(socket, :warn, stays_paused(workflow, why))
      _back_or_gone, socket -> socket
    end)
  end

  defp undone(socket, workflows, action) do
    each(socket, workflows, action)
    socket
  end

  defp stays_paused(%{name: name}, why),
    do:
      gettext("\"{$name}\" is back in the list, paused, as it could not go live again: {$why}",
        name: name,
        why: why
      )

  @doc """
  What a bulk action says after its count of `done` (the ids it changed): the ones of `workflows`
  that were in `state` before it, moved there in another tab or by another person, by name (the
  first three). `""` when there are none; one read when some were not changed.
  """
  @spec before(Phoenix.LiveView.Socket.t(), [Workflow.t()], [String.t()], atom()) :: String.t()
  def before(socket, workflows, done, state) do
    case Enum.map(workflows, & &1.id) -- done do
      [] -> ""
      left -> socket |> names_in(left, state) |> before_words(state)
    end
  end

  defp names_in(socket, ids, state) do
    Workflow
    |> Ash.Query.for_read(:read_any, %{}, actor: socket.assigns.current_user)
    |> Ash.Query.filter(id in ^ids and state == ^state)
    |> Ash.Query.select([:name])
    |> Ash.Query.sort(:name)
    |> Ash.read!()
    |> Enum.map(& &1.name)
  end

  defp before_words([], _state), do: ""

  defp before_words(names, state) do
    {first, more} = Enum.split(names, 3)
    " " <> before_text(state, Enum.join(first, ", ") <> more_text(length(more)))
  end

  defp before_text(:archived, names), do: gettext("Archived before this: {$names}.", names: names)
  defp before_text(:paused, names), do: gettext("Paused before this: {$names}.", names: names)
  defp before_text(:active, names), do: gettext("On before this: {$names}.", names: names)

  defp more_text(0), do: ""
  defp more_text(count), do: " " <> gettext("and {$count} more", count: count)

  @doc """
  Runs the update `action`, or `:archive`, with `params` on each of `workflows` as the page's
  person, the master twin for a master (`MishkaAutomation.Scope`); answers the ids it changed. One
  that moved since it was read is left as it is (`MishkaAutomation.Resources.Changes.StillThere`).
  """
  @spec each(Phoenix.LiveView.Socket.t(), [Workflow.t()], atom(), map()) :: [String.t()]
  def each(socket, workflows, action, params \\ %{}) do
    for workflow <- workflows,
        match?({:ok, _done}, act(workflow, action, params, actor(socket))),
        do: workflow.id
  end

  defp act(workflow, :archive, params, person), do: Scope.archive(workflow, params, person)
  defp act(workflow, action, params, person), do: Scope.update(workflow, action, params, person)

  @doc """
  Says a refused action in a toast, as `MishkaAutomation.Workflow.States.message/1` says it (a
  state that refuses the action, else gervaz's plain sentence); `:not_found` (a record that is
  gone) says "This record is no longer here."
  """
  @spec refused(Phoenix.LiveView.Socket.t(), term()) :: Phoenix.LiveView.Socket.t()
  def refused(socket, :not_found),
    do: refused(socket, %Ash.Error.Query.NotFound{resource: Workflow})

  def refused(socket, error),
    do: Toast.push(socket, :error, MishkaAutomation.Workflow.States.message(error))

  @doc """
  What the "Run now" form (`MishkaAutomation.Resources.Fragments.RunAdmin`) opens with for
  `workflow`: its id, the names of its input (its input shape's fields, else the names its steps
  read under `input` from the main start on, else `input`) with each box's placeholder
  (`MishkaAutomation.Builder.TryInput.asked/3`), and the
  sandbox, on for a draft and when `sandbox?` asks for it ("Try it in the sandbox"). A draft opens with
  the sample of the template it was made from; one that is live may be run for real, so its boxes stay
  empty. Given the `input` of an earlier run, its values fill the boxes (a value that is not text as
  JSON, sent as it was when nobody changes the box, `MishkaAutomation.Helpers.RunStart`), and a
  name the input shape lacks gets a row of its own, so the person can change any of them first. A
  value a run's record hides (`MishkaAutomation.Engine.Lines.hides?/1`: a password, a token) is
  never filled: its box is empty and its placeholder asks for it again.
  `stand_ins` (an earlier run's step answers) fill "Stand-in outputs", which a sandbox run takes.
  """
  @spec run_defaults(Workflow.t(), boolean(), map(), map()) :: map()
  def run_defaults(workflow, sandbox? \\ false, input \\ %{}, stand_ins \\ %{}) do
    %{definition: definition} = workflow.live_version || %{definition: Readable.of(workflow)}
    definition = definition || %{}
    shape = definition["inputs"]
    asked = TryInput.asked(definition, shape)
    free? = TryInput.free?(shape)
    rows = if free?, do: asked_rows(asked.rows, input), else: asked.rows
    named = MapSet.new(rows, & &1.name)

    input =
      if input == %{} and is_nil(workflow.live_version),
        do: Map.take(asked.sample, MapSet.to_list(named)),
        else: input

    {hidden, shown} = Map.split_with(input, &Lines.hides?(Map.new([&1])))
    more = for {name, value} <- Enum.sort(input), name not in named, do: RunStart.row(name, value)

    %{
      workflow_id: workflow.id,
      site_id: workflow.site_id,
      sandbox: sandbox? or workflow.state == :draft,
      input_rows: Enum.map(rows ++ more, &asked_again(&1, hidden)),
      free?: free?,
      file_id: Enum.find_value(rows, &(&1[:kind] == :file && input[&1.name])),
      input: Map.new(shown, fn {name, value} -> {name, RunStart.boxed(value)} end),
      input_given: shown
    }
    |> stand_ins(stand_ins)
  end

  defp asked_again(%{name: name} = row, hidden) when is_map_key(hidden, name),
    do: %{row | placeholder: gettext("Hidden, type it again")}

  defp asked_again(row, _hidden), do: row

  defp stand_ins(defaults, stand_ins) when map_size(stand_ins) == 0, do: defaults

  defp stand_ins(defaults, stand_ins),
    do: Map.put(defaults, :stand_ins, Lines.received(stand_ins))

  # An earlier run's values need no row for a name no step reads.
  defp asked_rows([%{name: "input", optional?: true}], input) when input != %{}, do: []
  defp asked_rows(rows, _input), do: rows

  @doc """
  What to set up before a sandbox run of `workflow` (`MishkaAutomation.Engine.Sandbox.Ready`), its
  live version's steps or its draft's, with the run's `stand_ins` when it has any.
  """
  @spec ready(Workflow.t(), map()) :: [MishkaAutomation.Engine.Sandbox.Ready.line()]
  def ready(workflow, stand_ins \\ %{}) do
    %{definition: definition} = workflow.live_version || %{definition: Readable.of(workflow)}

    MishkaAutomation.Engine.Sandbox.Ready.lines(definition || %{},
      stand_ins: stand_ins,
      site_id: workflow.site_id
    )
  end

  @doc """
  What a person reads before "Run now" starts a workflow with steps that ask a model: which ones,
  and that a run for real pays for their calls. A step a coding agent does
  (`MishkaAutomation.AI.StepType.OwnAgentFields`) is said apart, and only when a model of the site
  answers for an agent that does not come. nil when no step may ask one.
  """
  @spec models_note(Workflow.t()) :: String.t() | nil
  def models_note(workflow) do
    %{definition: definition} = workflow.live_version || %{definition: Readable.of(workflow)}

    asks =
      for %{"type" => type} = step <- (definition || %{})["steps"] || [],
          {:ok, module} <- [Plugins.fetch(:step_types, type)],
          Plugins.values(module).kind == :ai,
          do: {asks(step["settings"]), step["name"] || step["id"]}

    asks |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)) |> asked_note()
  end

  defp asked_note(%{always: names, instead: later}),
    do: calls_note(names) <> " " <> instead_note(later)

  defp asked_note(%{always: names}), do: calls_note(names)
  defp asked_note(%{instead: later}), do: instead_note(later)
  defp asked_note(_never), do: nil

  # Whether a step asks a model always, only when no agent takes its work, or never.
  defp asks(%{"work" => work, "if_off" => "stop"}) when work in ["mine", "server"], do: :never
  defp asks(%{"work" => work}) when work in ["mine", "server"], do: :instead
  defp asks(_settings), do: :always

  defp calls_note(names),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{This step calls a model, and a run outside the sandbox pays for it: {$names}.}}\n* {{These steps call a model, and a run outside the sandbox pays for each call: {$names}.}}",
        count: length(names),
        names: Enum.join(names, ", ")
      )

  defp instead_note(names),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{A coding agent does this step. Only when none takes it in time does a model of the site answer, and a run outside the sandbox pays for it: {$names}.}}\n* {{A coding agent does these steps. Only when none takes one in time does a model of the site answer, and a run outside the sandbox pays for it: {$names}.}}",
        count: length(names),
        names: Enum.join(names, ", ")
      )

  @doc """
  Why the page's person may not start `workflow` for real, said before the press
  (`MishkaAutomation.Workflow.StarterPermission`); nil when they may.
  """
  @spec start_refusal(Workflow.t(), map()) :: String.t() | nil
  def start_refusal(workflow, user) do
    with "" <> sentence <- StarterPermission.refusal(workflow, user),
         do: sentence <> " " <> gettext("You can still try it in the sandbox.")
  end

  @doc """
  Why nothing of `workflow` starts, a sandbox run included: Automation is off for its site, with who
  switched it off and why as `user` may read it; nil, with no query, while it is on.
  """
  @spec off_note(Workflow.t(), map()) :: String.t() | nil
  def off_note(%{site_id: site_id}, user) do
    with %{} = why <- Switch.why(site_id, user),
         do: Enum.join([SiteOn.refusal() | List.wrap(Frame.why_line(why))], " ")
  end

  @doc """
  What a person reads before "Run now" starts a run that will wait, since something each way through
  the live version needs is missing: "It will wait: "Publish a post" is off." (#348,
  `MishkaAutomation.Engine.Needs`); nil when nothing is.
  """
  @spec needs_note(Workflow.t()) :: String.t() | nil
  def needs_note(%{state: :active} = workflow) do
    workflow =
      Ash.load!(workflow, [:live_needs], lazy?: true, authorize?: false, tenant: workflow.site_id)

    case workflow |> Needs.of_workflow(nil) |> Needs.missing(workflow.site_id) do
      missing when missing == %{} ->
        nil

      missing ->
        gettext(
          "It will wait: {$what}. It starts by itself when that is back, or ends after {$hours} h. A sandbox run does not wait.",
          what: Needs.short(missing),
          hours: Waiting.limits(workflow).hours
        )
    end
  end

  def needs_note(_workflow), do: nil

  @doc "The note under the \"Run now\" form: what the workflow's level lets a run do alone."
  @spec run_note(1..4) :: String.t()
  def run_note(1), do: gettext("Level 1: it asks before every action.")
  def run_note(4), do: gettext("Level 4: it runs alone and reports after.")

  def run_note(level),
    do:
      gettext("Level {$level}: it asks before outside actions it is unsure about.", level: level)

  @doc """
  The toast after a run of `name` started, with the way to follow it; a run over the workflow's
  parallel runs, or over the site's runs at once, says it waits its turn and for which.
  """
  @spec started(Phoenix.LiveView.Socket.t(), map(), String.t()) :: Phoenix.LiveView.Socket.t()
  def started(socket, run, name) do
    text =
      cond do
        run.sandbox ->
          gettext("A sandbox run of \"{$name}\" started.", name: name)

        run.state == :held and run.held_for == :needs ->
          gettext("A run of \"{$name}\" waits: {$what}. It starts by itself when that is back.",
            name: name,
            what: run.needs |> Needs.missing(run.site_id) |> Needs.short()
          )

        run.state == :held and run.held_for == :site ->
          gettext(
            "A run of \"{$name}\" waits its turn: the site runs at most {$count} at once (Settings, Limits). It starts by itself.",
            name: name,
            count: MishkaAutomation.Settings.Defaults.at_once(run.site_id)
          )

        run.state == :held ->
          gettext(
            "A run of \"{$name}\" waits its turn: as many runs as it may have at once are going. It starts by itself.",
            name: name
          )

        true ->
          gettext("A run of \"{$name}\" started.", name: name)
      end

    Toast.push(socket, :ok, text,
      href: MishkaAutomationWeb.Routes.run_path(run.id),
      link_label: gettext("Follow it")
    )
  end

  defp toast(socket, tone, text, opts \\ []), do: Toast.push(socket, tone, text, opts)

  defp actor(socket), do: socket.assigns.current_user
end
