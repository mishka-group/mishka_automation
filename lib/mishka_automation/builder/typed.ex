# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Typed do
  @moduledoc """
  The builder's forms that save as you type (#33: "both are saved as you type"): the Setup and
  Guard of a step, the rules of a group, and the workflow's own time limit for a run. Each is a gervaz form over a resource with no table,
  which is never submitted: its `on_validate` hook (`changed/2`) turns what was typed into ops of
  the builder's graph and makes them in the open editor's session
  (`MishkaCmsBuilder.DocumentSession.apply_ops/4`), as one undo step. The form names the session
  and the item in its `defaults`: `token`, `actor`, `workflow_id`, `subject`.

  ## Telemetry

    * `[:mishka_cms, :automation_builder, :typed]` when a change of such a form was made or
      refused, with the measurement `:ops` and the metadata `:form`, `:workflow_id` and `:outcome`
      (`:made` or `:refused`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  alias MishkaAutomation.Plugins

  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsCoreWeb.Forms.GuardedKeys
  alias MishkaGervaz.Form.Types.Field.KeyMap

  @doc """
  The forms' `on_validate` hook: the ops the typed values ask for, made in the session. Returns the
  params unchanged, so gervaz still checks what was typed. A form opened on a snapshot the
  builder only shows (`defaults`, `looked`, `MishkaAutomationWeb.Builder.Snapshot.looked/1`)
  makes nothing: the draft is not what is on the canvas then. Nor does a form on a page that may
  not change the draft (`locked?/1`): it only watches, looks at a version or runs a preview.
  """
  @spec changed(map(), map()) :: map()
  def changed(params, %{defaults: %{looked: looked}}) when is_binary(looked), do: params

  def changed(params, %{defaults: %{token: token, subject: subject} = defaults} = state) do
    params = with_op(params, state)

    case locked?(token) do
      true -> params
      false -> made(params, token, subject, defaults, state)
    end
  end

  def changed(params, _state), do: params

  @doc """
  Whether the builder page this form is drawn on may not change the draft now
  (`MishkaCmsBuilder.DocumentSession.locked/2`, which the page keeps): its forms then make nothing.
  """
  @spec locked?(String.t()) :: boolean()
  def locked?(token), do: DocumentSession.locked(token) != nil

  defp made(params, token, subject, defaults, state) do
    values = params |> Map.get("form", params) |> with_picks(state)
    ops = ops(state.static.resource, subject, values, defaults)

    if ops != [] do
      outcome =
        DocumentSession.apply_ops(token, ops, label(),
          actor: defaults[:actor],
          params: %{"id" => defaults[:workflow_id]}
        )

      :telemetry.execute([:mishka_cms, :automation_builder, :typed], %{ops: length(ops)}, %{
        form: state.static.resource,
        workflow_id: defaults[:workflow_id],
        outcome: if(match?({:ok, _}, outcome), do: :made, else: :refused)
      })
    end

    params
  end

  @doc "The History's words for a change these forms make, one undo step each."
  @spec label() :: String.t()
  def label, do: gettext("Changed the setup")

  @doc "A short mark of an item's `data`, so a rail can tell later whether it changed."
  @spec mark(map() | nil) :: non_neg_integer()
  def mark(data), do: :erlang.phash2(data || %{})

  @doc """
  How an item's `data` stands against the `mark` its rail's forms opened with: `:same`;
  `:typed`, changed by one of these forms (the session's newest step is theirs, `label/0`), so the
  form keeps what is being typed; or `:moved`, changed from anywhere else (the code drawer, undo,
  redo, a step of the History, a plugin), so the form opens again on the new values.
  """
  @spec edited(map(), non_neg_integer(), map() | nil) :: :same | :typed | :moved
  def edited(session, mark, data) do
    case {mark(data) == mark, Map.get(session, :last_entry)} do
      {true, _entry} -> :same
      {false, %{label: label}} -> if label == label(), do: :typed, else: :moved
      {false, _undone} -> :moved
    end
  end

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

  defp with_picks(%{"answered_by" => _sent} = values, _state), do: values

  defp with_picks(values, %{static: %{resource: MishkaAutomation.Builder.AskSetup}} = state),
    do: Map.put(values, "answered_by", Map.get(state.field_values || %{}, :answered_by, []))

  defp with_picks(values, _state), do: values

  @doc "The ops a form's typed values make, for its resource."
  @spec ops(module(), String.t(), map(), map()) :: [map()]
  def ops(MishkaAutomation.Builder.StepSetup, id, values, %{settings_module: module} = defaults) do
    settings =
      case values["settings"] do
        %{} = typed when is_atom(module) and not is_nil(module) ->
          typed |> KeyMap.parse_params(%{keys: setup_keys(defaults)}) |> listed(module)

        _none ->
          nil
      end

    put(id, Map.get(defaults, :path, ["settings"]), settings)
  end

  def ops(MishkaAutomation.Builder.AskSetup, id, values, %{settings: settings} = defaults) do
    was = texts(settings)

    rest =
      case values["settings"] do
        %{} = typed -> KeyMap.parse_params(typed, %{keys: ask_keys(defaults)})
        _none -> Map.delete(was, "answered_by")
      end

    picked =
      case values do
        %{"answered_by" => ids} ->
          ids |> List.wrap() |> Enum.reject(&(&1 in [nil, ""])) |> Enum.map(&("user:" <> &1))

        _unsent ->
          Enum.filter(List.wrap(was["answered_by"]), &String.starts_with?(&1, "user:"))
      end

    named = Enum.reject(List.wrap(was["answered_by"]), &String.starts_with?(&1, "user:"))

    settings =
      rest
      |> Map.put("answered_by", Enum.uniq(named ++ picked))
      |> with_form(values, was)

    put(id, ["settings"], settings)
  end

  def ops(MishkaAutomation.Builder.ConditionSetup, id, values, _defaults) do
    rules =
      values["rules"]
      |> rows()
      |> Enum.reject(&(blank(&1["path"]) == nil))
      |> Enum.map(&Map.take(&1, ~w(path op value)))

    put(id, ["settings"], %{"match" => blank(values["match"]) || "all", "rules" => rules})
  end

  def ops(MishkaAutomation.Builder.StepGuard, id, values, _defaults) do
    put(id, ["timeout_seconds"], number(values["timeout_seconds"])) ++
      put(id, ["retry", "max_attempts"], number(values["attempts"]))
  end

  def ops(MishkaAutomation.Builder.GroupSetup, id, values, defaults) do
    mode = blank(values["mode"])

    rules =
      for key <- ~w(items on_failure join), value = blank(values[key]), do: {[key], value}

    numbers =
      for key <- ~w(count max_parallel max_items time_limit_seconds),
          value = number(values[key]),
          do: {[key], value}

    retry =
      [
        {["retry", "times"], number(values["retry_times"])},
        {["retry", "then"], blank(values["retry_then"])}
      ]
      |> Enum.reject(fn {_path, value} -> is_nil(value) end)

    put(id, ["mode"], mode) ++
      Enum.flat_map(rules ++ numbers ++ retry, fn {path, value} ->
        put(id, ["rules" | path], value)
      end) ++ nest(id, values, defaults)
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

  def ops(_resource, _id, _values, _defaults), do: []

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
  # gives as the key's placeholder), so its select opens on it rather than on "Choose".
  defp chosen(settings, nil), do: settings

  defp chosen(settings, settings_module) do
    texts = texts(settings)

    for %{type: :select, name: name, placeholder: default, options: options} <-
          Enum.map(GuardedKeys.keys(settings_module), &Map.new/1),
        default in options,
        texts[to_string(name)] in [nil, ""],
        reduce: texts do
      acc -> Map.put(acc, to_string(name), default)
    end
  end

  @doc """
  What a Setup form starts with, from the step's `settings`, whose keys are text in a draft and
  may be atoms in an open editor's document.
  """
  @spec setup_values(module(), map()) :: map()
  def setup_values(MishkaAutomation.Builder.ConditionSetup, settings) do
    settings = texts(settings)
    %{match: settings["match"] || "all", rules: Enum.map(settings["rules"] || [], &texts/1)}
  end

  def setup_values(MishkaAutomation.Builder.AskSetup, settings) do
    settings = texts(settings)
    ids = for "user:" <> id <- List.wrap(settings["answered_by"]), do: id
    fields = settings |> Map.get("form") |> form_fields()

    %{answered_by: ids, form_fields: Enum.map(fields, &form_row/1)}
  end

  def setup_values(_form, _settings), do: %{}

  @doc """
  The keys of the Setup of a step that asks a person (`MishkaAutomation.Builder.AskSetup`): its
  `setup_keys/1` but `answered_by`, which the form's people picker holds, and `form`, which a
  question builds field by field (`form_fields`) and an approval never has.
  """
  @spec ask_keys(map()) :: [keyword()]
  def ask_keys(defaults),
    do: defaults |> setup_keys() |> Enum.reject(&(&1[:name] in [:answered_by, :form]))

  @doc """
  The keys of a Setup form, from its `defaults`: the step type's own (`setup_keys/1` of
  `MishkaAutomation.StepType`, given the defaults' `:site_id` and `:actor`) when it has them, else
  every field of `settings_module`. A step type names its fields' words (`labels/0`); the rest
  keep the words read from the name.
  """
  @spec setup_keys(map()) :: [keyword()]
  def setup_keys(%{step_type: type} = defaults) when is_atom(type) and not is_nil(type) do
    keys =
      case function_exported?(type, :setup_keys, 1) do
        true -> type.setup_keys(Map.take(defaults, [:site_id, :actor]))
        false -> setup_keys(Map.delete(defaults, :step_type))
      end

    labelled(keys, type)
  end

  def setup_keys(%{settings_module: module}) when is_atom(module) and not is_nil(module),
    do: GuardedKeys.keys(module)

  def setup_keys(_defaults), do: []

  defp labelled(keys, type) do
    labels = if function_exported?(type, :labels, 0), do: type.labels(), else: %{}

    Enum.map(keys, fn key ->
      Keyword.update(key, :label, nil, &Map.get(labels, key[:name], &1))
    end)
  end

  # A question's form from the rows of its field builder, each with a name; a step that sends no
  # rows (an approval) keeps the form it had.
  defp with_form(settings, %{"form_fields" => rows}, _was) do
    fields =
      rows
      |> rows()
      |> Enum.map(&form_field/1)
      |> Enum.reject(&is_nil/1)

    Map.put(settings, "form", %{"fields" => fields})
  end

  defp with_form(settings, _values, %{"form" => form}) when not is_nil(form),
    do: Map.put(settings, "form", form)

  defp with_form(settings, _values, _was), do: settings

  defp form_field(%{} = row) do
    case blank(row["name"]) do
      nil ->
        nil

      name ->
        %{
          "name" => String.trim(name),
          "label" => blank(row["label"]) || String.trim(name),
          "type" => blank(row["type"]) || "string",
          "required" => row["required"] in [true, "true", "on"]
        }
    end
  end

  defp form_field(_row), do: nil

  defp form_fields(%{} = form), do: form |> texts() |> Map.get("fields") |> List.wrap()
  defp form_fields(_none), do: []

  defp form_row(%{} = field) do
    field = texts(field)

    %{
      "name" => field["name"],
      "label" => field["label"],
      "type" => field["type"] || "string",
      "required" => field["required"] == true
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

  defp put(_id, _path, nil), do: []

  defp put(id, path, value),
    do: [%{"kind" => "set_data", "id" => id, "path" => path, "value" => value}]

  defp texts(%{} = map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  # Nested rows come as the index-keyed map a form posts, or as a list.
  defp rows(%{} = rows),
    do:
      rows
      |> Enum.sort_by(fn {index, _row} -> String.to_integer(index) end)
      |> Enum.map(&elem(&1, 1))

  defp rows(rows) when is_list(rows), do: rows
  defp rows(_none), do: []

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
  @moduledoc "The create of a typed form, which is never submitted: it keeps nothing."
  use Ash.Resource.ManualCreate

  @impl true
  def create(changeset, _opts, _context),
    do: {:ok, struct(changeset.resource, %{id: Ash.UUID.generate()})}
end

defmodule MishkaAutomation.Builder.StepSetup do
  @moduledoc """
  The Setup of a step (#33, "What it does"): its step type's own settings, one row per field of
  the type's guarded_struct (`MishkaCmsCoreWeb.Forms.GuardedKeys`) or the keys the type names
  itself (`setup_keys/1`), saved as you type (`MishkaAutomation.Builder.Typed`). The form is
  opened with `settings_module`, `step_type` and the step's `settings` in its defaults, and `path` when the settings sit elsewhere in the node's data (the
  trigger's, `["trigger", "settings"]`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed
  alias MishkaCmsCoreWeb.Forms.GuardedKeys

  mishka_gervaz do
    form do
      identity do
        name :step_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :settings, :key_map do
          live_errors true
          options fn state -> Typed.setup_keys(state.defaults) end

          ui do
            label fn -> dgettext("mishka_gervaz", "What it does") end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:settings]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :settings, :map, public?: true
  end
end

defmodule MishkaAutomation.Builder.AskSetup do
  @moduledoc """
  The Setup of a step that asks a person (`MishkaAutomation.StepType.Approval`,
  `MishkaAutomation.StepType.Question`): "Who answers its cards", a gervaz search combobox of
  people, then the rest of its settings as `MishkaAutomation.Builder.StepSetup` draws them, and
  for a question the form a person fills in, built field by field (a name, a label, a type and
  whether it is required; added and removed row by row, as a Choose a path step's rules are),
  saved as you type (`MishkaAutomation.Builder.Typed`).

  The picker searches a page of people at a time by email (`people/2`): the people of the
  workflow's site (`defaults`, `site_id`), the person on the page, and, for a master, the masters.
  Each one picked is written as `user:<id>` in the step's `answered_by`; a `role:` or
  `permission:` the draft names (a template's or one written in code) is kept beside them. While
  the builder looks at a snapshot (`looking?/1`) the form shows its values and offers no change.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Builder.AskSetup
  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomationWeb.Templates.WorkflowParts

  mishka_gervaz do
    form do
      identity do
        name :ask_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :answered_by, :relation do
          resource MishkaCmsCore.Accounts.User
          readonly &AskSetup.looking?/1
          display_field &WorkflowParts.email/1
          search_field :email
          mode :search_multi
          load_action :read
          load &AskSetup.people/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Who answers its cards") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people by email") end
            empty_text fn -> dgettext("mishka_gervaz", "Nobody of this site matches") end

            description fn ->
              dgettext("mishka_gervaz", "Any one of them can answer. The first answer counts.")
            end
          end
        end

        field :settings, :key_map do
          live_errors true
          readonly &AskSetup.looking?/1
          options fn state -> Typed.ask_keys(state.defaults) end

          ui do
            label fn -> dgettext("mishka_gervaz", "What it does") end
          end
        end

        field :form_fields, :nested do
          visible &AskSetup.question?/1
          readonly &AskSetup.looking?/1

          row_label fn _field, index ->
            dgettext("mishka_gervaz", "Field %{n}", n: index + 1)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "The form a person fills in") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add a field") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The answer is the run's output under each field's name: small letters, digits and _."
              )
            end
          end

          nested_field :name, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "Name") end
              placeholder "answer"
            end
          end

          nested_field :label, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "Label") end
            end
          end

          nested_field :type, :select do
            options [
              {dgettext_noop("mishka_gervaz", "Short text"), "string"},
              {dgettext_noop("mishka_gervaz", "Long text"), "text"},
              {dgettext_noop("mishka_gervaz", "Whole number"), "integer"},
              {dgettext_noop("mishka_gervaz", "Number"), "float"},
              {dgettext_noop("mishka_gervaz", "Yes or no"), "boolean"},
              {dgettext_noop("mishka_gervaz", "Date"), "date"},
              {dgettext_noop("mishka_gervaz", "Date and time"), "datetime"}
            ]

            ui do
              label fn -> dgettext("mishka_gervaz", "Type") end
            end
          end

          nested_field :required, :checkbox do
            ui do
              label fn -> dgettext("mishka_gervaz", "Required") end
            end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @doc """
  The people the picker offers, by email: those of the workflow's site (`defaults`, `site_id`)
  and the person on the page; a master also sees the masters. No site offers no one.
  """
  @spec people(Ash.Query.t(), map()) :: Ash.Query.t()
  def people(query, %{defaults: %{site_id: site_id}, current_user: %{id: me} = user})
      when is_binary(site_id) do
    master? = is_nil(Map.get(user, :site_id))

    query
    |> Ash.Query.filter(site_id == ^site_id or id == ^me or (^master? and is_nil(site_id)))
    |> Ash.Query.sort(email: :asc, id: :asc)
  end

  def people(query, _state), do: Ash.Query.filter(query, false)

  @doc "Whether the form is a question's, which builds its form field by field."
  @spec question?(map()) :: boolean()
  def question?(%{defaults: %{step_type: MishkaAutomation.StepType.Question}}), do: true
  def question?(_state), do: false

  @doc "Whether the form shows a snapshot the builder only looks at: then nothing in it changes."
  @spec looking?(map()) :: boolean()
  def looking?(%{defaults: %{looked: looked}}) when is_binary(looked), do: true
  def looking?(_state), do: false

  actions do
    defaults [:read]

    create :keep do
      accept [:answered_by, :settings, :form_fields]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :answered_by, {:array, :string}, public?: true
    attribute :settings, :map, public?: true
    attribute :form_fields, {:array, :map}, public?: true, default: []
  end
end

defmodule MishkaAutomation.Builder.ConditionSetup do
  @moduledoc """
  The Setup of a Choose a path step (`MishkaAutomation.StepType.Condition`): whether all its
  rules must hold or any one, and its rules, one row each (a value of the run, how it is compared,
  and what with), added and removed row by row and saved as you type
  (`MishkaAutomation.Builder.Typed`). A row whose operator takes no value, "is empty" or "is not
  empty", draws no Compared with.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed

  mishka_gervaz do
    form do
      identity do
        name :condition_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :match, :select do
          options fn ->
            [
              {dgettext("mishka_gervaz", "Every rule holds"), "all"},
              {dgettext("mishka_gervaz", "Any one rule holds"), "any"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Goes the true way when") end
          end
        end

        field :rules, :nested do
          row_label fn _rule, index ->
            dgettext("mishka_gervaz", "Rule %{n}", n: index + 1)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Rules") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add a rule") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end
          end

          nested_field :path, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "When this value") end
              placeholder "steps.fetch.output.status"
            end
          end

          nested_field :op, :select do
            options MishkaAutomation.StepType.Condition.operators()

            ui do
              label fn -> dgettext("mishka_gervaz", "Is") end
            end
          end

          nested_field :value, :text do
            visible fn row -> MishkaAutomation.StepType.Condition.valued?(row["op"]) end

            ui do
              label fn -> dgettext("mishka_gervaz", "Compared with") end
            end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:match, :rules]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :match, :string, public?: true
    attribute :rules, {:array, :map}, public?: true, default: []
  end
end

defmodule MishkaAutomation.Builder.StepGuard do
  @moduledoc """
  The Guard of a step (#33): how long one attempt may run and how often it is tried, saved as you
  type (`MishkaAutomation.Builder.Typed`), within `MishkaAutomation.Workflow.Step`'s bounds.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed

  mishka_gervaz do
    form do
      identity do
        name :step_guard
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      groups do
        group :guard do
          fields [:timeout_seconds, :attempts]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :timeout_seconds, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Timeout") end
            description fn -> dgettext("mishka_gervaz", "Seconds one attempt may run.") end
          end
        end

        field :attempts, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Tries") end

            description fn ->
              dgettext("mishka_gervaz", "The first one and its retries, with backoff.")
            end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:timeout_seconds, :attempts]
      manual Typed.Kept

      validate compare(:timeout_seconds,
                 greater_than_or_equal_to: 1,
                 less_than_or_equal_to: 86_400
               ),
               message: dgettext_noop("mishka_gervaz", "From 1 second to one day.")

      validate compare(:attempts, greater_than_or_equal_to: 1, less_than_or_equal_to: 10),
        message: dgettext_noop("mishka_gervaz", "From 1 to 10.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :timeout_seconds, :integer, public?: true
    attribute :attempts, :integer, public?: true
  end
end

defmodule MishkaAutomation.Builder.RunLimit do
  @moduledoc """
  The workflow's own time limit for a run (`limits.max_run_seconds`), set where its trigger is
  set up and saved as you type (`MishkaAutomation.Builder.Typed`). Empty takes the site's
  Automation setting (`MishkaAutomation.Settings.Defaults.run_limit/2`); `0` is no limit.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed

  mishka_gervaz do
    form do
      identity do
        name :run_limit
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :max_run_seconds, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Time limit for a run (seconds)") end

            description fn state ->
              dgettext(
                "mishka_gervaz",
                "Empty takes the site's: %{site}. 0 is no limit. At most 30 days (2592000).",
                site: state.defaults[:site_limit]
              )
            end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:max_run_seconds]
      manual Typed.Kept

      validate compare(:max_run_seconds,
                 greater_than_or_equal_to: 0,
                 less_than_or_equal_to: 2_592_000
               ),
               message: dgettext_noop("mishka_gervaz", "From 0 (no limit) to 30 days.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :max_run_seconds, :integer, public?: true
  end
end
