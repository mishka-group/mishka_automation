# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Typed do
  @moduledoc """
  The builder's forms that save as you type (#33: "both are saved as you type"): the Setup, Guard
  and Sandbox of a step, the rules of a group, the workflow's own time limit for a run and its
  inputs (`MishkaAutomation.Builder.WorkflowInputs`). Each is a gervaz form over a resource with no table,
  which is never submitted: its `on_validate` hook (`changed/2`) turns what was typed into ops of
  the builder's graph and makes them in the open editor's session
  (`MishkaCmsBuilder.DocumentSession.apply_ops/4`), as one undo step. The form names the session
  and the item in its `defaults`: `token`, `actor`, `workflow_id`, `part_id`.

  A group's rules its mode does not use leave the draft with the mode: an in-order group keeps no
  list, join, count, parallel cap, item cap or time limit, and a together group no list or item
  cap, so a value the form hides never holds a publish back (the app's ceilings are checked in
  every mode).

  A step type's own Setup form (`c:MishkaAutomation.StepType.setup_form/0`), an extension's too,
  answers for itself: `MishkaAutomation.Builder.SetupForm`.

  ## Telemetry

    * `[:mishka_cms, :automation_builder, :typed]` when a change of such a form was made or
      refused, with the measurement `:ops` and the metadata `:form`, `:workflow_id` and `:outcome`
      (`:made` or `:refused`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias GuardedStruct.Derive.ValidationDerive
  alias MishkaAutomation.Helpers.AsIs
  alias MishkaAutomation.{Plugins, Shapes}
  alias MishkaAutomation.StepType.Page.Fields

  @typed "typed:"

  @unused_rules %{
    "in_order" =>
      ~w(items times join count join_options max_parallel max_items time_limit_seconds),
    "together" => ~w(items times max_items)
  }

  alias MishkaAutomation.Builder.{
    AskSetup,
    PipeRule,
    PipeSetup,
    Rows,
    SetupForm,
    SetupNeed,
    StepChecks,
    WorkflowInputs,
    WorkflowKnowledge
  }

  alias MishkaAutomation.StepType.Http
  alias MishkaAutomation.Workflow.TypedKeys
  alias MishkaAutomationWeb.FormState
  alias MishkaCmsBuilder.{DocumentSession, Graph}
  alias MishkaCmsBuilderWeb.Live.KindHost
  alias MishkaCmsCoreWeb.Forms.GuardedKeys
  alias MishkaGervaz.Form.Types.Field.KeyMap

  @doc """
  The forms' `on_validate` hook: the ops the typed values ask for, made in the session. Returns the
  params unchanged, so gervaz still checks what was typed. A form opened on a snapshot the
  builder only shows (`defaults`, `looked`, `MishkaAutomationWeb.Builder.Snapshot.looked/1`)
  makes nothing: the draft is not what is on the canvas then. A form that may not write
  (`writable/2`) makes nothing either, says why and opens again on what is saved. A change the
  session refuses (the kind's `check/3`, such as Lua typed by a person without the script
  permission) is said as an error toast on the builder page, in the refusal's sentence. A number
  over or under its limit is said under its own field, and so is a key typed into the headers of a
  web call: it is left out of what is saved (`MishkaAutomation.Workflow.TypedKeys`), the rest is
  kept, and the field goes on showing what was typed.
  """
  @spec changed(map(), map()) :: map() | {map(), map()}
  def changed(params, %{defaults: %{looked: looked}}) when is_binary(looked), do: params

  def changed(params, %{defaults: %{token: _token, part_id: _part_id}} = state) do
    params = with_op(params, state)

    case writable(params, state) do
      {:ok, document} -> made(params, document, state)
      :gone -> params
      {:error, sentence} -> refused(params, sentence, state)
    end
  end

  def changed(params, _state), do: params

  @doc """
  Whether what was typed in the form `state` may be written: `{:ok, document}`, the draft it is
  written on; `:gone` for a session closed; or the sentence to say instead. It may not when:

    * the page only watches, looks at a version or runs a preview
      (`MishkaCmsBuilder.DocumentSession.locked/2`);
    * the part was changed since the form was opened, in another page, by another person or by an
      agent: a form that comes back after a dropped connection sends what it held before it. The
      form says what it holds in the hidden `_base` of
      `MishkaAutomationWeb.Builder.Parts.base/1`; a form that sends none is not weighed.
  """
  @spec writable(map(), map()) :: {:ok, map()} | :gone | {:error, String.t()}
  def writable(params, %{defaults: %{token: token} = defaults} = state) do
    with nil <- DocumentSession.locked(token),
         {:ok, %{document: document} = session} <- DocumentSession.fetch(token) do
      case stale?(params["_base"], session, shown_part(state, document), defaults) do
        true -> {:error, stale()}
        false -> {:ok, document}
      end
    else
      :error -> :gone
      sentence -> {:error, sentence}
    end
  end

  # What a form holds is what is saved, or what it typed itself a moment ago: the browser may send
  # the next letter before it hears that the last one was kept.
  defp stale?(base, session, data, defaults) when is_binary(base) do
    own = to_string(defaults[:opened])

    case {String.split(base, ":", parts: 2), to_string(mark(data))} do
      {[_opened, mark], mark} -> false
      {[^own, _mark], _now} -> not typed?(Map.get(session, :last_entry))
      _older -> true
    end
  end

  defp stale?(_unsent, _session, _data, _defaults), do: false

  defp stale do
    gettext(
      "This part was changed in another place after you opened it. Your last change was not saved, and the form now shows what is saved."
    )
  end

  @doc """
  The value of a form's hidden `_base`: which opening of the form it is (`opened`, `opening/0`) and
  the `mark/1` of what it shows.
  """
  @spec base(map(), non_neg_integer()) :: String.t()
  def base(defaults, mark), do: "#{defaults[:opened]}:#{mark}"

  @doc "A new name for one opening of a form, which its rail puts in the `defaults` as `opened`."
  @spec opening() :: String.t()
  def opening, do: Ash.UUID.generate()

  @doc """
  Says `sentence` on the builder page and asks the form's rail (`reopens` in `defaults`, the
  component's module and id) to open the form again on what is saved. Hands `params` back.
  """
  @spec refused(map(), String.t(), map()) :: map()
  def refused(params, sentence, %{defaults: defaults}) do
    KindHost.flash(:error, sentence)

    with {module, id} <- defaults[:reopens],
         do: Phoenix.LiveView.send_update(module, id: id, reopen: true)

    params
  end

  @doc """
  The options `MishkaCmsBuilder.DocumentSession.apply_ops/4` makes a typed change with, over the
  `document` it was worked out on: a draft that changed in between refuses it.
  """
  @spec opts(map(), map(), String.t() | nil) :: keyword()
  def opts(document, defaults, field) do
    [
      actor: defaults[:actor],
      params: %{"id" => defaults[:workflow_id]},
      field: field,
      check: fn _next, before -> if before == document, do: :ok, else: {:error, stale()} end
    ]
  end

  # The part of the draft a form shows, whose `mark/1` its rail keeps.
  defp shown_part(%{static: %{resource: WorkflowInputs}}, document),
    do: WorkflowInputs.of(document)

  defp shown_part(%{static: %{resource: WorkflowKnowledge}}, document),
    do: WorkflowKnowledge.of(document)

  defp shown_part(%{static: %{resource: PipeSetup}, defaults: %{part_id: id}}, document),
    do: PipeSetup.shown(document, id)

  defp shown_part(%{static: %{resource: PipeRule}, defaults: %{part_id: id}}, document),
    do: PipeRule.shown(document, id)

  defp shown_part(%{defaults: %{part_id: id}}, document) do
    case Graph.get(document, id) do
      %{data: data} -> data
      nil -> nil
    end
  end

  defp made(params, document, %{defaults: %{token: token, part_id: part_id} = defaults} = state) do
    values = params |> Map.get("form", params) |> with_picks(state)
    held = get_in(Shapes.to_data(shown_part(state, document) || %{}), ["settings", "headers"])

    ops =
      state.static.resource
      |> ops(part_id, values, defaults)
      |> Enum.map(&without_key(&1, held, defaults))
      |> needed(document)

    if ops != [] do
      {label, field} = said_as(params, ops, document, state)
      outcome = DocumentSession.apply_ops(token, ops, label, opts(document, defaults, field))

      :telemetry.execute([:mishka_cms, :automation_builder, :typed], %{ops: length(ops)}, %{
        form: state.static.resource,
        workflow_id: defaults[:workflow_id],
        outcome: if(match?({:ok, _}, outcome), do: :made, else: :refused)
      })

      said(outcome)
    end

    with_limits(params, values, put_in(state.defaults[:held_headers], held))
  end

  defp without_key(%{"value" => %{"headers" => headers} = settings} = op, held, %{
         settings_module: Http.Settings
       }) do
    case TypedKeys.left_out(headers, held) do
      {^headers, nil} -> op
      {none, _name} when none in [nil, %{}] -> %{op | "value" => Map.delete(settings, "headers")}
      {kept, _name} -> %{op | "value" => %{settings | "headers" => kept}}
    end
  end

  defp without_key(op, _held, _defaults), do: op

  # Without the ops that take out what the part does not hold: a nested path would leave an empty map
  # behind. One the same change writes first is taken out all the same.
  defp needed(ops, document) do
    written = for %{"path" => path, "value" => value} <- ops, value != nil, do: path

    Enum.reject(ops, fn
      %{"id" => id, "path" => path, "value" => nil} ->
        path not in written and is_nil(held_at(document, id, path))

      _writes ->
        false
    end)
  end

  defp held_at(document, id, path) do
    case Graph.get(document, id) do
      %{data: data} -> data |> Shapes.to_data() |> at(path)
      nil -> nil
    end
  end

  # A limit the typed settings break is said under its own field while it is typed. What is still
  # missing is the Audit's to say, so a form half filled in stays quiet.
  defp with_limits(params, %{"settings" => %{} = typed}, %{
         static: %{resource: MishkaAutomation.Builder.StepSetup},
         defaults: %{settings_module: module} = defaults
       })
       when is_atom(module) and not is_nil(module) do
    settings = typed_settings(typed, module, defaults)

    broken =
      case module.builder(settings) do
        {:error, errors} when is_list(errors) -> Enum.filter(errors, &limit?/1)
        _sound -> []
      end

    refused =
      for %{field: key, message: said} <-
            Fields.refused(module, broken) ++ keyed(settings, defaults),
          do: {key, said}

    case Keyword.merge(refused, out_of_range(settings, Map.put(defaults, :typed, typed))) do
      [] -> params
      said -> {params, %{settings: said}}
    end
  end

  # A word where a check needs a number is said over the checks, by the check's place in the list.
  defp with_limits(params, values, %{static: %{resource: StepChecks}}) do
    case values["checks"] |> Rows.rows() |> StepChecks.wrong() do
      [] -> params
      sentences -> {params, %{checks: sentences}}
    end
  end

  defp with_limits(params, _values, _state), do: params

  defp keyed(%{"headers" => headers}, %{settings_module: Http.Settings} = defaults) do
    case TypedKeys.left_out(headers, defaults[:held_headers]) do
      {_kept, nil} -> []
      {_kept, name} -> [%{field: :headers, message: Http.secret_header(name)}]
    end
  end

  defp keyed(_settings, _defaults), do: []

  # A number out of the bounds its key is drawn with, the site's own among them, which the settings'
  # struct does not know.
  defp out_of_range(settings, defaults) do
    typed = texts(settings || %{})

    for key <- setup_keys(defaults),
        {min, max} when is_number(min) and is_number(max) <- [{key[:min], key[:max]}],
        value = number(typed[to_string(key[:name])]),
        is_number(value) and (value < min or value > max),
        do: {key[:name], gettext("must be from {$min} to {$max}", min: min, max: max)}
  end

  defp limit?(%{action: action}), do: action in [:min_len, :max_len, :integer, :float, :number]
  defp limit?(_error), do: false

  defp said({:error, sentence}) when is_binary(sentence), do: KindHost.flash(:error, sentence)
  defp said(_made), do: :ok

  # A change's words in the History and the field it is typed in, so what is typed in one field
  # within two seconds is one step and another field starts its own. The inputs and the knowledge
  # of a workflow are written as a whole, under their own words; a row added or taken out names no
  # field, so it is a step of its own.
  defp said_as(params, _ops, _document, %{static: %{resource: WorkflowInputs}}),
    do: {inputs_label(), whole("inputs", params)}

  defp said_as(params, _ops, _document, %{static: %{resource: WorkflowKnowledge}}),
    do: {knowledge_label(), whole("knowledge", params)}

  defp said_as(params, ops, document, %{defaults: %{part_id: id}} = state) do
    part =
      case Graph.get(document, id) do
        %{label: label} when is_binary(label) and label != "" -> label
        _unnamed -> id
      end

    case typed_in(params["_target"]) || changed_setting(ops, shown_part(state, document)) do
      [key | _row] = path -> {label(state, key, part), @typed <> Enum.join(path, ".")}
      nil -> {plain("default", gettext_noop("Setup of {$part}"), part: part), field(nil)}
    end
  end

  defp whole(part, params) do
    case typed_in(params["_target"]) do
      nil -> field(nil)
      path -> field(Enum.join([part | path], "."))
    end
  end

  defp typed_in(["form", "settings", key | rest]), do: [key | rest]
  defp typed_in(["form", "settings"]), do: nil
  defp typed_in(["form", "_" <> _unnamed | _rest]), do: nil
  defp typed_in(["form", key | rest]), do: [key | rest]
  defp typed_in(_none), do: nil

  # The one setting the ops change, when the browser names no field.
  defp changed_setting(ops, data) do
    data = Shapes.to_data(data || %{})

    case ops |> Enum.flat_map(&changed_keys(&1, data)) |> Enum.uniq() do
      [key] -> [key]
      _none_or_more -> nil
    end
  end

  defp changed_keys(%{"path" => ["settings"], "value" => %{} = settings}, data) do
    was = data["settings"] || %{}
    now = settings |> texts() |> Shapes.to_data()

    for key <- Enum.uniq(Map.keys(was) ++ Map.keys(now)),
        filled(was[key]) != filled(now[key]),
        do: key
  end

  defp changed_keys(%{"path" => path, "value" => value}, data) do
    case filled(at(data, path)) == filled(Shapes.to_data(value)) do
      true -> []
      false -> [List.last(path)]
    end
  end

  defp changed_keys(_other, _data), do: []

  defp at(value, []), do: value
  defp at(%{} = map, [key | rest]), do: at(map[key], rest)
  defp at(_none, _path), do: nil

  defp filled(value) when value in [nil, "", [], %{}, false], do: nil
  defp filled(value), do: value

  @doc """
  The History's words for a change of the field `key` of the form `state`, made on `part`: "Prompt
  of Write the draft".
  """
  @spec label(map(), String.t(), String.t()) :: String.t()
  def label(state, key, part),
    do:
      plain("default", gettext_noop("{$setting} of {$part}"),
        setting: field_words(state, key),
        part: part
      )

  defp field_words(%{static: %{fields: fields}, defaults: defaults}, key) do
    form_field = Enum.find(fields, &(to_string(&1.name) == key))
    words = form_field && Map.get(form_field, :resolved_label)

    case words || setting_label(defaults, key) do
      words when is_binary(words) and words != "" -> words
      _none -> Phoenix.Naming.humanize(key)
    end
  end

  defp setting_label(defaults, key) do
    Enum.find_value(setup_keys(defaults), fn setting ->
      to_string(setting[:name]) == key and setting[:label]
    end)
  end

  @doc """
  The field a typed change names in the History (`field:` of
  `MishkaCmsBuilder.DocumentSession.apply_ops/4`), by which `edited/3` knows the change was typed;
  `nil` for one that is a step of its own.
  """
  @spec field(String.t() | nil) :: String.t()
  def field(nil), do: @typed <> "#{System.unique_integer([:positive])}"
  def field(key), do: @typed <> key

  @doc """
  Whether a form is drawn for a person who may not write Lua: its rail said so in `defaults`
  (`script_writer?`, read once when the part was chosen,
  `MishkaAutomation.Resources.Validations.ScriptWriter.writer?/2`). A script's code and a group's
  Lua expression are then read-only, and Done when offers no Lua expression.
  """
  @spec lua_read_only?(map()) :: boolean()
  def lua_read_only?(%{defaults: %{script_writer?: false}}), do: true
  def lua_read_only?(_state), do: false

  @doc """
  The script languages a form offers for an expression (`languages` in `defaults`,
  `MishkaAutomation.ScriptLanguages.offered/3`), `{label, key}`: Lua alone when it was given none.
  """
  @spec languages(map()) :: [{String.t(), String.t()}]
  def languages(%{defaults: %{languages: [_ | _] = languages}}), do: languages
  def languages(_state), do: [{"Lua", MishkaAutomation.ScriptLanguages.default()}]

  @doc """
  The options of a code box whose language is the form's "Written in" (`:language`), read each
  time the form is drawn (gervaz's `extra fn state -> map end`): `%{code: editor, completions:
  place}`, the editor of the language the form holds now (`MishkaAutomation.ScriptLanguages.editor/1`),
  Lua's while none is chosen. A change of "Written in" draws the box again in that language with
  what was typed, with no reload (the core's code box redraws on a new `data-language`).
  """
  @spec code_box(map(), :expression | :loop) :: %{code: String.t(), completions: atom()}
  def code_box(state, place) do
    language = MishkaAutomationWeb.FormState.value(state, :language, "")
    %{code: MishkaAutomation.ScriptLanguages.editor(language), completions: place}
  end

  @doc """
  Whether a form shows its language choice: only when more than one language is offered, so a
  site with Lua alone sees no choice.
  """
  @spec languages?(map()) :: boolean()
  def languages?(state), do: match?([_, _ | _], languages(state))

  @doc "The History's words for a change of the workflow's inputs."
  @spec inputs_label() :: String.t()
  def inputs_label, do: gettext("Inputs of the workflow")

  @doc "The History's words for a change of the memories the workflow reads and writes."
  @spec knowledge_label() :: String.t()
  def knowledge_label, do: gettext("Knowledge of the workflow")

  @doc "A short mark of an item's `data`, so a rail can tell later whether it changed."
  @spec mark(map() | nil) :: non_neg_integer()
  def mark(data), do: :erlang.phash2(data || %{})

  @doc """
  How an item's `data` stands against the `mark` its rail's forms opened with: `:same`;
  `:typed`, changed by one of these forms on this page (the session's newest step says so), so the
  form keeps what is being typed; or `:moved`, changed from anywhere else (the code drawer, undo,
  redo, a step of the History, a plugin), so the form opens again on the new values.

  Two pages of one person share a session, so its newest step may be typed in the other page. A
  page that may not change the draft (`MishkaCmsBuilder.DocumentSession.locked/2`) typed nothing:
  every change there is `:moved`, and a watching page shows what the page that edits saved.
  """
  @spec edited(map(), non_neg_integer(), map() | nil) :: :same | :typed | :moved
  def edited(session, mark, data) do
    cond do
      mark(data) == mark -> :same
      DocumentSession.locked(session.token) != nil -> :moved
      typed?(Map.get(session, :last_entry)) -> :typed
      true -> :moved
    end
  end

  # The inputs and the knowledge are written with one op of the whole graph, whose step names no
  # field in the History: their words say it.
  defp typed?(%{field: @typed <> _key}), do: true
  defp typed?(%{label: label}), do: label in [inputs_label(), knowledge_label()]
  defp typed?(_undone), do: false

  # A rule row of Choose a path just added holds no operator yet; it starts on "is equal to", so
  # its select shows a real operator and the rule saves with one.
  defp with_op(
         %{"form" => %{"rules" => rules} = form} = params,
         %{static: %{resource: MishkaAutomation.Builder.ConditionSetup}}
       ),
       do: %{params | "form" => %{form | "rules" => opped_rows(rules)}}

  defp with_op(params, _state), do: params

  defp opped_rows(rows) when is_list(rows), do: Enum.map(rows, &opped/1)

  defp opped_rows(%{} = rows),
    do: Map.new(rows, fn {at, rule} -> {at, opped(rule)} end)

  defp opped_rows(rows), do: rows

  defp opped(%{} = rule) do
    case blank(rule["op"]) do
      nil -> Map.put(rule, "op", "eq")
      _op -> rule
    end
  end

  defp opped(rule), do: rule

  defp with_picks(values, %{static: %{resource: MishkaAutomation.Builder.AskSetup}} = state),
    do: picked(values, state, :answered_by)

  defp with_picks(values, %{static: %{resource: MishkaAutomation.Builder.NotifySetup}} = state),
    do: picked(values, state, :to)

  defp with_picks(
         values,
         %{static: %{resource: MishkaAutomation.Builder.KnowledgeSetup}} = state
       ),
       do: picked(values, state, :memory_ids)

  defp with_picks(
         values,
         %{static: %{resource: MishkaAutomation.Builder.WorkflowKnowledge}} = state
       ),
       do: values |> picked(state, :reads) |> picked(state, :writes)

  # The change to "Answer with my outcome" brings up the Outcome field, so the browser has not sent
  # it yet: the outcome the field comes up with is the one kept.
  defp with_picks(values, %{static: %{resource: MishkaAutomation.Builder.StepSandbox}} = state),
    do: Map.put_new_lazy(values, "outcome", fn -> FormState.value(state, :outcome, nil) end)

  defp with_picks(values, %{static: %{resource: form}} = state),
    do: form |> SetupForm.ask(:picks, [], []) |> Enum.reduce(values, &picked(&2, state, &1))

  # The people picked in a form's people picker, which its params do not send.
  defp picked(values, state, field) do
    case Map.has_key?(values, Atom.to_string(field)) do
      true ->
        values

      false ->
        Map.put(values, Atom.to_string(field), Map.get(state.field_values || %{}, field, []))
    end
  end

  # The settings of a form with a people picker: what its other keys typed, with the people under
  # `key`. Each one picked is `user:<id>`; a `role:` or `permission:` the step named is kept.
  defp with_people(values, key, keys, defaults) do
    was = texts(defaults.settings)

    rest =
      case values["settings"] do
        %{} = typed -> read(typed, keys, defaults)
        _none -> Map.delete(was, key)
      end

    picked =
      case values do
        %{^key => ids} ->
          ids |> List.wrap() |> Enum.reject(&(&1 in [nil, ""])) |> Enum.map(&("user:" <> &1))

        _unsent ->
          Enum.filter(List.wrap(was[key]), &String.starts_with?(&1, "user:"))
      end

    named = Enum.reject(List.wrap(was[key]), &String.starts_with?(&1, "user:"))
    Map.put(rest, key, Enum.uniq(named ++ picked))
  end

  @doc "The ops a form's typed values make, for its resource."
  @spec ops(module(), String.t(), map(), map()) :: [map()]
  def ops(MishkaAutomation.Builder.StepSetup, id, values, %{settings_module: module} = defaults) do
    settings =
      case values["settings"] do
        %{} = typed when is_atom(module) and not is_nil(module) ->
          typed_settings(typed, module, defaults)

        _none ->
          nil
      end

    put(id, Map.get(defaults, :path, ["settings"]), settings)
  end

  def ops(MishkaAutomation.Builder.AskSetup, id, values, %{settings: settings} = defaults) do
    was = texts(settings)

    settings =
      values
      |> with_people("answered_by", ask_keys(defaults), defaults)
      |> with_evidence(values, was)
      |> with_form(values, was)

    put(id, ["settings"], settings)
  end

  def ops(MishkaAutomation.Builder.NotifySetup, id, values, %{settings: _settings} = defaults) do
    put(id, ["settings"], with_people(values, "to", people_keys(defaults, :to), defaults))
  end

  def ops(MishkaAutomation.Builder.KnowledgeSetup, id, values, %{settings: settings} = defaults) do
    was = texts(settings)

    rest =
      case values["settings"] do
        %{} = typed -> read(typed, people_keys(defaults, :memory_ids), defaults)
        _none -> Map.delete(was, "memory_ids")
      end

    picked =
      case values do
        %{"memory_ids" => ids} ->
          ids |> List.wrap() |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq()

        _unsent ->
          List.wrap(was["memory_ids"])
      end

    put(id, ["settings"], Map.put(rest, "memory_ids", picked))
  end

  def ops(MishkaAutomation.Builder.ConditionSetup, id, values, defaults) do
    was = texts(defaults[:settings] || %{})
    held = was["rules"] |> List.wrap() |> Enum.map(&texts/1)

    rules =
      values["rules"]
      |> Rows.rows()
      |> Enum.with_index()
      |> Enum.reject(fn {rule, _at} -> blank(rule["path"]) == nil end)
      |> Enum.map(fn {rule, at} -> rule |> Map.take(~w(path op value)) |> as_held(held, at) end)

    settings =
      was
      |> Map.put("match", blank(values["match"]) || "all")
      |> with_rules(rules, held)

    put(id, ["settings"], settings)
  end

  def ops(MishkaAutomation.Builder.ScriptSetup, id, values, defaults) do
    was = texts(defaults[:settings] || %{})

    code =
      case values do
        %{"code" => code} when is_binary(code) -> code
        _unsent -> was["code"]
      end

    settings =
      %{
        "code" => code,
        "time_limit_ms" => number(values["time_limit_ms"]),
        "memory_mb" => number(values["memory_mb"])
      }
      |> Map.reject(fn {_key, value} -> value in [nil, ""] end)

    put(id, ["settings"], settings)
  end

  def ops(MishkaAutomation.Builder.StepGuard, id, values, _defaults) do
    typed(id, ["timeout_seconds"], values["timeout_seconds"], &number/1) ++
      typed(id, ["retry", "max_attempts"], values["attempts"], &number/1) ++
      fallback(id, values) ++ review(id, values) ++ ends_on(id, values)
  end

  def ops(StepChecks, id, values, defaults) do
    had = defaults[:had] || []
    own = values["checks"] |> Rows.rows() |> StepChecks.kept(had)
    packs = StepChecks.kept_packs(values["packs"], had, defaults[:offered] || [])

    put(id, ["checks"], packs ++ own)
  end

  def ops(MishkaAutomation.Builder.StepSandbox, id, values, _defaults) do
    case {blank(values["mode"]), json_map(values["output"])} do
      {"answer", {:ok, output}} ->
        sandbox = %{"mode" => "answer", "outcome" => blank(values["outcome"]), "output" => output}
        [%{"kind" => "set_data", "id" => id, "path" => ["sandbox"], "value" => sandbox}]

      {"answer", :error} ->
        []

      {"run", _output} ->
        [
          %{
            "kind" => "set_data",
            "id" => id,
            "path" => ["sandbox"],
            "value" => %{"mode" => "run"}
          }
        ]

      _record ->
        [%{"kind" => "set_data", "id" => id, "path" => ["sandbox"], "value" => nil}]
    end
  end

  def ops(MishkaAutomation.Builder.GroupSetup, id, values, defaults) do
    mode = blank(values["mode"])
    unused = Map.get(@unused_rules, mode, [])

    rules =
      Enum.flat_map(~w(items on_failure join) -- unused, fn key ->
        typed(id, ["rules", key], values[key], &blank/1)
      end)

    numbers =
      Enum.flat_map(~w(times count max_parallel max_items time_limit_seconds) -- unused, fn key ->
        typed(id, ["rules", key], values[key], &number/1)
      end)

    dropped =
      for key <- unused,
          do: %{"kind" => "set_data", "id" => id, "path" => ["rules", key], "value" => nil}

    expression =
      case {"join" in unused, blank(values["join"])} do
        {false, "script"} ->
          typed(id, ["rules", "join_options", "expression"], values["join_expression"], &blank/1)

        _none ->
          []
      end

    language = join_language(id, values, unused)

    retry =
      typed(id, ["rules", "retry", "times"], values["retry_times"], &number/1) ++
        typed(id, ["rules", "retry", "then"], values["retry_then"], &blank/1)

    put(id, ["mode"], mode) ++
      rules ++
      numbers ++
      expression ++
      retry ++
      language ++
      dropped ++
      list_or_count(mode, id, values, defaults) ++
      nest(id, values, defaults) ++
      group_note(id, values) ++
      group_level(id, values, defaults) ++
      group_budget(id, values) ++ group_runs_on(id, values)
  end

  def ops(MishkaAutomation.Builder.RunLimit, id, values, _defaults) do
    case values["max_run_seconds"] do
      blank when blank in [nil, ""] ->
        [%{"kind" => "set_data", "id" => id, "path" => ["max_run_seconds"], "value" => nil}]

      typed ->
        case number(typed) do
          n when is_integer(n) and n >= 0 and n <= 2_592_000 -> put(id, ["max_run_seconds"], n)
          _out_of_bounds -> []
        end
    end
  end

  def ops(MishkaAutomation.Builder.WorkflowInputs, _id, %{"fields" => rows}, %{token: token}) do
    case DocumentSession.fetch(token) do
      {:ok, %{document: document}} ->
        inputs = WorkflowInputs.from_rows(rows, WorkflowInputs.of(document))
        WorkflowInputs.op(document, inputs)

      :error ->
        []
    end
  end

  def ops(MishkaAutomation.Builder.WorkflowKnowledge, _id, values, %{token: token}) do
    case DocumentSession.fetch(token) do
      {:ok, %{document: document}} ->
        was = WorkflowKnowledge.of(document)
        WorkflowKnowledge.op(document, WorkflowKnowledge.from_values(values, was))

      :error ->
        []
    end
  end

  def ops(form, id, values, defaults),
    do: SetupForm.ask(form, :ops, [id, values, defaults], [])

  defp typed_settings(typed, module, defaults),
    do: typed |> read(setup_keys(Map.put(defaults, :typed, typed)), defaults) |> listed(module)

  # What a key map's `typed` keys hold, with the settings of the type the form draws no key for (a
  # group end's lane) as they are. gervaz leaves a switch turned off out, which for one that is on
  # unless it says otherwise would turn it on again, so that one is written.
  defp read(typed, keys, defaults) do
    off =
      for %{type: type, name: name, placeholder: "true"} <- Enum.map(keys, &Map.new/1),
          type in [:toggle, :checkbox],
          typed[to_string(name)] in [false, "false"],
          into: %{},
          do: {to_string(name), false}

    defaults
    |> undrawn(keys)
    |> Map.merge(KeyMap.parse_params(typed, %{keys: keys}))
    |> Map.merge(off)
  end

  defp undrawn(%{settings: %{} = settings, settings_module: module}, keys)
       when is_atom(module) and not is_nil(module) do
    drawn = MapSet.new(keys, &to_string(&1[:name]))
    held = for %{name: name} <- GuardedStruct.Info.describe(module).fields, do: to_string(name)

    settings |> texts() |> Map.take(held) |> Map.reject(fn {key, _} -> key in drawn end)
  end

  defp undrawn(_defaults, _keys), do: %{}

  # A rule's value is drawn as a text: one left as it was drawn is the value it was, a number, a
  # yes or no or a list, found by the rule's path or, when that is what changed, by its place.
  defp as_held(%{"value" => typed} = rule, held, at) do
    same? = &(rule_text(&1["value"]) == typed)
    by_path = Enum.find(held, &(&1["path"] == rule["path"] and same?.(&1)))

    case by_path || Enum.find([Enum.at(held, at) || %{}], same?) do
      %{"value" => value} -> Map.put(rule, "value", value)
      _typed_anew -> rule
    end
  end

  defp as_held(rule, _held, _at), do: rule

  defp rule_text(nil), do: nil
  defp rule_text(list) when is_list(list), do: Enum.map_join(list, ", ", &rule_text/1)
  defp rule_text(map) when is_map(map), do: JSON.encode!(map)
  defp rule_text(value), do: to_string(value)

  # An expression stands in place of the rules, so it stays until the form is given its first rule.
  defp with_rules(%{"script" => _script} = was, [], []), do: was

  defp with_rules(was, rules, []),
    do: was |> Map.drop(~w(script language)) |> Map.put("rules", rules)

  defp with_rules(was, rules, _held), do: Map.put(was, "rules", rules)

  # A for-each group goes through a list or runs a count: the one just typed clears the other.
  defp list_or_count("for_each", id, values, defaults) do
    items = blank(values["items"])
    times = number(values["times"])

    cond do
      times != nil and times != Map.get(defaults, :times) -> clear(id, "items")
      items != nil and items != Map.get(defaults, :items) -> clear(id, "times")
      true -> []
    end
  end

  defp list_or_count(_mode, _id, _values, _defaults), do: []

  defp clear(id, key),
    do: [%{"kind" => "set_data", "id" => id, "path" => ["rules", key], "value" => nil}]

  # A list field of the settings is drawn as one line (a `:json` key, `GuardedKeys`), so what is
  # typed there is the list it means: `[200, 201]` as it is, a lone `200` or `"200, 201"` as their
  # items, each a number when the field holds numbers (`validate(list, each=[integer])`).
  defp listed(settings, module) do
    for %{name: name, kind: :field} = meta <- GuardedStruct.Info.describe(module).fields,
        ops = validate_ops(meta),
        :list in ops,
        key = to_string(name),
        Map.has_key?(settings, key),
        reduce: settings do
      acc -> Map.update!(acc, key, &as_list(&1, numbers?(ops)))
    end
  end

  defp validate_ops(%{__derive_ops__: %{validate: validate}}) when is_list(validate),
    do: Enum.flat_map(validate, &unwrapped/1)

  defp validate_ops(_meta), do: []

  defp unwrapped(%{optional: inner}) when is_list(inner), do: inner
  defp unwrapped(op), do: [op]

  defp numbers?(ops), do: Enum.any?(ops, &each_integer?/1)

  defp each_integer?(%{each: inner}) when is_list(inner), do: :integer in inner
  defp each_integer?(_op), do: false

  defp as_list(items, numbers?) when is_list(items), do: Enum.map(items, &item(&1, numbers?))

  defp as_list(text, numbers?) when is_binary(text) do
    text
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.map(&item(&1, numbers?))
  end

  defp as_list(value, _numbers?), do: [value]

  defp item(text, true) when is_binary(text) do
    case text |> String.trim() |> Integer.parse() do
      {number, ""} -> number
      _not_a_number -> text
    end
  end

  defp item(value, _numbers?), do: value

  @doc """
  The form resource of a step type's Setup: its own (`setup_form/0` of `MishkaAutomation.StepType`)
  or `MishkaAutomation.Builder.StepSetup`.
  """
  @spec setup_form(module() | nil) :: module()
  def setup_form(type) when is_atom(type) and not is_nil(type) do
    case function_exported?(type, :setup_form, 0) do
      true -> type.setup_form()
      false -> MishkaAutomation.Builder.StepSetup
    end
  end

  def setup_form(_type), do: MishkaAutomation.Builder.StepSetup

  @doc """
  The `defaults` a step's Setup form opens with, for the step type `key` and the step's
  `settings`: its form resource (`setup_form/1`), its type, its settings module and the settings,
  with what `setup_values/2` reads from them. `:error` for a key no plugin registers. The builder's
  Step tab and One run's Config tab open the same form with them.
  """
  @spec setup_defaults(String.t(), map()) :: {:ok, map()} | :error
  def setup_defaults(key, settings) do
    with {:ok, module} <- MishkaAutomation.Plugins.fetch(:step_types, key) do
      form = setup_form(module)
      settings_module = Plugins.values(module).settings
      settings = chosen(settings, settings_module)

      defaults =
        Map.merge(setup_values(form, settings), %{
          step_type: module,
          form: form,
          settings_module: settings_module,
          settings: settings
        })

      {:ok, defaults}
    end
  end

  # A choice left out of the settings is its default (a guarded `default`, which `GuardedKeys`
  # gives as the key's placeholder), so its select opens on it rather than on "Choose"; an option
  # may be a value or `{label, value}`.
  @doc """
  `settings` with each choice it leaves empty, and each switch that is on unless turned off, set to
  its settings module's default (`settings_module`'s keys, read by
  `MishkaCmsCoreWeb.Forms.GuardedKeys`), so a Setup form never shows "Choose", or a switch off, for
  a value the step or trigger already runs with.
  """
  @spec chosen(map(), module() | nil) :: map()
  def chosen(settings, nil), do: settings

  def chosen(settings, settings_module) do
    texts = texts(settings)

    for %{name: name} = key <- Enum.map(GuardedKeys.keys(settings_module), &Map.new/1),
        default = left_out(key),
        texts[to_string(name)] in [nil, ""],
        reduce: texts do
      acc -> Map.put(acc, to_string(name), default)
    end
  end

  # What a choice or a switch left out of the settings is, when its type gives it a value.
  defp left_out(%{type: :select, placeholder: default, options: options}) when is_list(options),
    do: Enum.find(options, &(option_value(&1) == default)) && default

  defp left_out(%{type: :toggle, placeholder: "true"}), do: true
  defp left_out(_key), do: nil

  defp option_value({_label, value}), do: value
  defp option_value(value), do: value

  @doc """
  What a Setup form starts with, from the step's `settings`, whose keys are text in a draft and
  may be atoms in an open editor's document.
  """
  @spec setup_values(module(), map()) :: map()
  def setup_values(MishkaAutomation.Builder.ConditionSetup, settings) do
    settings = texts(settings)

    rules =
      for rule <- settings["rules"] || [],
          do: rule |> texts() |> Map.update("value", nil, &rule_text/1)

    %{match: settings["match"] || "all", rules: rules}
  end

  def setup_values(MishkaAutomation.Builder.AskSetup, settings) do
    settings = texts(settings)
    ids = for "user:" <> id <- List.wrap(settings["answered_by"]), do: id
    fields = settings |> Map.get("form") |> form_fields()

    evidence = for row <- List.wrap(settings["evidence"]), do: row |> texts() |> evidence_row()

    %{answered_by: ids, evidence: evidence, form_fields: Enum.map(fields, &form_row/1)}
  end

  def setup_values(MishkaAutomation.Builder.NotifySetup, settings) do
    settings = texts(settings)
    %{to: for("user:" <> id <- List.wrap(settings["to"]), do: id)}
  end

  def setup_values(MishkaAutomation.Builder.KnowledgeSetup, settings),
    do: %{memory_ids: List.wrap(texts(settings)["memory_ids"])}

  def setup_values(MishkaAutomation.Builder.ScriptSetup, settings) do
    settings = texts(settings || %{})

    %{
      code: settings["code"],
      time_limit_ms: settings["time_limit_ms"],
      memory_mb: settings["memory_mb"]
    }
  end

  def setup_values(form, settings),
    do: SetupForm.ask(form, :values, [texts(settings || %{})], %{})

  @doc """
  The keys of the Setup of a step that asks a person (`MishkaAutomation.Builder.AskSetup`): its
  `setup_keys/1` but `answered_by`, which the form's people picker holds, `evidence`, which it
  builds row by row, and `form`, which a question builds field by field (`form_fields`) and an
  approval never has.
  """
  @spec ask_keys(map()) :: [keyword()]
  def ask_keys(defaults),
    do: defaults |> people_keys(:answered_by) |> Enum.reject(&(&1[:name] in [:form, :evidence]))

  @doc """
  The keys of a Setup with a people picker (`MishkaAutomation.Builder.AskSetup`,
  `MishkaAutomation.Builder.NotifySetup`): its `setup_keys/1` but `field`, which the picker holds.
  """
  @spec people_keys(map(), atom()) :: [keyword()]
  def people_keys(defaults, field),
    do: defaults |> setup_keys() |> Enum.reject(&(&1[:name] == field))

  @doc """
  The keys of a Setup form, from its `defaults`: the step type's own (`setup_keys/1` of
  `MishkaAutomation.StepType`, given the defaults' `:site_id` and `:actor`, `:memories` the person
  may read for a Knowledge step (`:writable` the ones they may keep notes in), `:held`, the settings
  the step has now by name, and `:asks` for a template that asks only some of its questions) when it has them, else
  the keys `settings_module` gives itself (its own `setup_keys/1`, given the defaults, as a
  trigger's `MishkaAutomation.Workflow.Trigger.Event` does), else every field of
  `settings_module`. A step type names its fields' words (`labels/0`); the rest
  keep the words read from the name. A choice the settings hold that the site does not offer the
  person (a connection of another workflow, a channel that is gone) stays in its list and says so,
  so a change of another key never takes it out.
  """
  @spec setup_keys(map()) :: [keyword()]
  def setup_keys(defaults), do: defaults |> type_keys() |> AsIs.placeholders()

  defp type_keys(%{step_type: type} = defaults) when is_atom(type) and not is_nil(type) do
    keys =
      case function_exported?(type, :setup_keys, 1) do
        true ->
          defaults
          |> Map.take([:site_id, :actor, :asks, :memories, :writable])
          |> Map.put(:held, texts(Map.get(defaults, :settings) || %{}))
          |> type.setup_keys()

        false ->
          type_keys(Map.delete(defaults, :step_type))
      end

    keys |> Enum.map(&listed_choices/1) |> labelled(type) |> with_held(defaults)
  end

  defp type_keys(%{settings_module: module} = defaults)
       when is_atom(module) and not is_nil(module) do
    case Code.ensure_loaded?(module) and function_exported?(module, :setup_keys, 1) do
      true -> defaults |> module.setup_keys() |> with_held(defaults)
      false -> module |> GuardedKeys.keys() |> Enum.map(&listed_choices/1) |> with_held(defaults)
    end
  end

  defp type_keys(_defaults), do: []

  @doc """
  The keys the Setup form of `state` draws now: `setup_keys/1` with what the form holds as the
  defaults' `typed`, so a field that hangs on another (the sentence of "Refuse it, with this
  sentence") comes as soon as that one is picked.
  """
  @spec asked_keys(map()) :: [keyword()]
  def asked_keys(%{defaults: defaults} = state) do
    case state do
      %{form: %Phoenix.HTML.Form{} = form} ->
        defaults
        |> Map.put(:typed, Phoenix.HTML.Form.input_value(form, :settings))
        |> setup_keys()

      _no_form ->
        setup_keys(defaults)
    end
  end

  @doc """
  Whether a Setup form's `state` has a line under its fields: what the site lacks for one of them
  (`MishkaAutomation.Builder.SetupNeed`), else the step type's own note (`setup_note/0`), with the
  people of the workflow it asks while it names nobody (`MishkaAutomation.Builder.AskSetup.left_empty/1`).
  """
  @spec setup_note?(map()) :: boolean()
  def setup_note?(%{defaults: %{step_type: type}} = state)
      when is_atom(type) and not is_nil(type),
      do: is_binary(SetupNeed.said(state)) or function_exported?(type, :setup_note, 0)

  def setup_note?(_state), do: false

  @doc "The line of `setup_note?/1`."
  @spec setup_note(map()) :: String.t()
  def setup_note(%{defaults: %{step_type: type}} = state),
    do:
      SetupNeed.said(state) ||
        [type.setup_note(), AskSetup.left_empty(state)]
        |> Enum.reject(&is_nil/1)
        |> Enum.join(" ")

  # guarded_struct keeps the choices of an optional field as the text they were written in.
  defp listed_choices(key) do
    case key[:options] do
      "String" <> choices -> Keyword.put(key, :options, ValidationDerive.convert_enum(choices))
      _listed -> key
    end
  end

  defp with_held(keys, %{settings: %{} = settings}) do
    settings = texts(settings)
    Enum.map(keys, &with_choice(&1, settings[to_string(&1[:name])]))
  end

  defp with_held(keys, _defaults), do: keys

  defp with_choice(key, value) when is_binary(value) and value != "" do
    options = List.wrap(key[:options])

    case key[:type] == :select and value not in Enum.map(options, &option_value/1) do
      true -> Keyword.put(key, :options, options ++ [{not_offered(value), value}])
      false -> key
    end
  end

  defp with_choice(key, _value), do: key

  defp not_offered(value), do: gettext("{$value} (not one you may choose here)", value: value)

  defp labelled(keys, type) do
    labels = if function_exported?(type, :labels, 0), do: type.labels(), else: %{}

    Enum.map(keys, fn key ->
      Keyword.update(key, :label, nil, &Map.get(labels, key[:name], &1))
    end)
  end

  # A card's evidence from its rows, each with a name; one with no name yet is not kept.
  defp with_evidence(settings, %{"evidence" => rows}, _was) do
    case for %{"label" => label} = row <- Rows.rows(rows),
             blank(label),
             do: evidence_row(row) do
      [] -> Map.delete(settings, "evidence")
      evidence -> Map.put(settings, "evidence", evidence)
    end
  end

  defp with_evidence(settings, _values, %{"evidence" => [_one | _more] = evidence}),
    do: Map.put(settings, "evidence", evidence)

  defp with_evidence(settings, _values, _was), do: Map.delete(settings, "evidence")

  defp evidence_row(row), do: Map.take(row, ["label", "value"])

  # A question's form from the rows of its field builder, each with a name, what a field holds
  # beyond the rows' columns kept as for the workflow's inputs; a step that sends no rows (an
  # approval) keeps the form it had.
  defp with_form(settings, %{"form_fields" => rows}, was) do
    form = WorkflowInputs.from_rows(rows, Shapes.to_data(was["form"]))
    Map.put(settings, "form", form || %{"fields" => []})
  end

  defp with_form(settings, _values, %{"form" => form}) when not is_nil(form),
    do: Map.put(settings, "form", form)

  defp with_form(settings, _values, _was), do: settings

  defp form_fields(%{} = form), do: form |> texts() |> Map.get("fields") |> List.wrap()
  defp form_fields(_none), do: []

  defp form_row(%{} = field) do
    field = texts(field)

    %{
      "name" => field["name"],
      "label" => field["label"],
      "type" => field["type"] || "string",
      "required" => field["required"] == true,
      "choices" => WorkflowInputs.choice_lines(field),
      "fields" => WorkflowInputs.item_rows(field)
    }
  end

  # A group goes inside the group chosen, or back on the canvas when none is.
  defp nest(id, %{"parent" => typed}, defaults) do
    case {blank(typed), defaults[:parent]} do
      {same, same} -> []
      {parent, _was} -> [%{"kind" => "nest", "id" => id, "container" => parent}]
    end
  end

  defp nest(_id, _values, _defaults), do: []

  # A group's free note, kept in its data as the draft's group `note`, at most 200 characters.
  defp group_note(id, %{"note" => typed}) when is_binary(typed) do
    note = typed |> String.trim() |> String.slice(0, 200) |> blank()
    [%{"kind" => "set_data", "id" => id, "path" => ["note"], "value" => note}]
  end

  defp group_note(_id, _values), do: []

  # A group's own level: empty is the workflow's; one above the workflow's (`workflow_level` in the
  # form's defaults) is refused, since a group can be stricter than its workflow, never looser.
  defp group_level(id, %{"level" => typed}, defaults) do
    case {number(typed), defaults[:workflow_level]} do
      {nil, _top} ->
        [%{"kind" => "set_data", "id" => id, "path" => ["level"], "value" => nil}]

      {level, top} when is_integer(top) and level > top ->
        KindHost.flash(
          :error,
          gettext("A group's level is the workflow's ({$level}) or lower.", level: top)
        )

        []

      {level, _top} when level in 1..4 ->
        [%{"kind" => "set_data", "id" => id, "path" => ["level"], "value" => level}]

      _out_of_range ->
        []
    end
  end

  defp group_level(_id, _values, _defaults), do: []

  # A group's own budget, in US dollars a run: empty is none, and 0 is one that lets nothing that
  # costs run, so an amount less than a cent is refused and not kept as 0.
  defp group_budget(id, %{"budget" => typed}) do
    case amount(typed) do
      {:ok, amount} ->
        [%{"kind" => "set_data", "id" => id, "path" => ["budget"], "value" => amount}]

      :error ->
        KindHost.flash(
          :error,
          gettext("The budget for a group is 0, or from 0.01 to 1,000,000 US dollars.")
        )

        []
    end
  end

  defp group_budget(_id, _values), do: []

  defp group_runs_on(id, %{"runs_on" => who} = values) do
    value = MishkaAutomation.Builder.GroupSetup.runs_on(who, values["machine"])
    [%{"kind" => "set_data", "id" => id, "path" => ["runs_on"], "value" => value}]
  end

  defp group_runs_on(id, %{"machine" => "" <> _id} = values),
    do: group_runs_on(id, Map.put(values, "runs_on", "machine"))

  defp group_runs_on(_id, _values), do: []

  defp amount(blank) when blank in [nil, ""], do: {:ok, nil}
  defp amount(amount) when is_number(amount) and amount == 0, do: {:ok, 0}

  defp amount(amount) when is_number(amount) and amount >= 0.01 and amount <= 1_000_000,
    do: {:ok, amount}

  defp amount(text) when is_binary(text) do
    case text |> String.trim() |> Float.parse() do
      {amount, ""} -> amount(amount)
      _not_a_number -> :error
    end
  end

  defp amount(_out_of_range), do: :error

  # A step's "If it still fails": its fallback's key, or none (its group decides), as the form
  # holds it, the way the Sandbox's mode is written.
  # "By the level" is kept as none, so a step left at the level carries no review.
  defp review(id, %{"review" => typed}) do
    value =
      case blank(typed) do
        "level" -> nil
        other -> other
      end

    [%{"kind" => "set_data", "id" => id, "path" => ["review"], "value" => value}]
  end

  defp review(_id, _values), do: []

  # The empty text a form sends for a list with nothing picked is none.
  defp ends_on(id, %{"ends_on" => picked}),
    do: put(id, ["ends_on"], picked |> List.wrap() |> Enum.reject(&(&1 in [nil, ""])))

  defp ends_on(_id, _values), do: []

  defp fallback(id, %{"fallback" => typed}),
    do: [%{"kind" => "set_data", "id" => id, "path" => ["fallback"], "value" => blank(typed)}]

  defp fallback(_id, _values), do: []

  # A Done when expression's language, when the form shows its choice: Lua is kept as none, so
  # going back to Lua clears it.
  defp join_language(id, %{"language" => language} = values, unused) do
    case {"join" in unused, blank(values["join"])} do
      {false, "script"} ->
        key = MishkaAutomation.ScriptLanguages.key(language)
        kept = if key == MishkaAutomation.ScriptLanguages.default(), do: nil, else: key

        [
          %{
            "kind" => "set_data",
            "id" => id,
            "path" => ["rules", "join_options", "language"],
            "value" => kept
          }
        ]

      _other ->
        []
    end
  end

  defp join_language(_id, _values, _unused), do: []

  # What was typed in one field: emptied, it is taken out of the draft; what `cast` cannot read, or a
  # field that was not sent, changes nothing.
  defp typed(id, path, "", _cast),
    do: [%{"kind" => "set_data", "id" => id, "path" => path, "value" => nil}]

  defp typed(id, path, value, cast), do: put(id, path, cast.(value))

  defp put(_id, _path, nil), do: []

  defp put(id, path, value),
    do: [%{"kind" => "set_data", "id" => id, "path" => path, "value" => value}]

  defp texts(%{} = map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  defp json_map(%{} = map), do: {:ok, map}
  defp json_map(blank) when blank in [nil, ""], do: {:ok, %{}}

  defp json_map(text) when is_binary(text) do
    case JSON.decode(text) do
      {:ok, %{} = map} -> {:ok, map}
      _not_a_map -> :error
    end
  end

  defp json_map(_value), do: :error

  defp number(value) when is_integer(value), do: value

  defp number(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {n, ""} -> n
      _not_a_number -> nil
    end
  end

  defp number(_value), do: nil

  defp blank(value) when value in [nil, ""], do: nil
  defp blank(value) when is_binary(value), do: value
  defp blank(_value), do: nil
end

defmodule MishkaAutomation.Builder.Typed.Kept do
  @moduledoc """
  The create of a form that keeps nothing: a typed form, which is never submitted, or a check
  such as "Try its form". It answers what was checked, the changeset's attributes as a record no
  table holds.
  """
  use Ash.Resource.ManualCreate

  @impl true
  def create(changeset, _opts, _context), do: Ash.Changeset.apply_attributes(changeset)
end
