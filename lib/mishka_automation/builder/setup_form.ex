# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.SetupForm do
  @moduledoc """
  What a step type's own Setup form (`c:MishkaAutomation.StepType.setup_form/0`) tells the Builder
  so it saves as you type like the core's own (`MishkaAutomation.Builder.Typed`).

  The form is a gervaz form over a resource with no table, whose `on_validate` hook is
  `MishkaAutomation.Builder.Typed.changed/2` and whose create is
  `MishkaAutomation.Builder.Typed.Kept`. Beside its form the resource answers:

    * `values/1`: what the form opens with, read from the step's settings (text keys);
    * `ops/3`: the ops of the graph a change makes, for the step's id, the typed values and the
      form's `defaults`. `put/3` writes one setting, so a form that holds only some of a step's
      settings leaves the others alone;
    * `picks/0`: the fields whose value the browser does not send (a `:search_multi` relation, a
      field type that puts its value), read from the form's state;
    * `value_keys/0`: the settings a `{{path}}` of an earlier step may go in, each drawn as the
      field of its name.

  Each is optional; a form without `ops/3` saves nothing.

  The Builder's own names in the `defaults` (`builder_names/0`) stand beside the form's values, so
  no field takes one of them.

      defmodule MyExtension.InvoiceSetup do
        use Ash.Resource, domain: MyExtension, extensions: [MishkaGervaz.Resource]
        @behaviour MishkaAutomation.Builder.SetupForm

        alias MishkaAutomation.Builder.SetupForm

        @impl SetupForm
        def values(settings), do: %{customer: settings["customer"]}

        @impl SetupForm
        def ops(step_id, values, _defaults),
          do: [SetupForm.put(step_id, "customer", values["customer"])]
      end
  """

  @doc "What the form opens with, from the step's `settings` (text keys)."
  @callback values(settings :: map()) :: map()

  @doc "The graph's ops of one change of the form."
  @callback ops(step_id :: String.t(), values :: map(), defaults :: map()) :: [map()]

  @doc "The fields read from the form's state, as the browser does not send them."
  @callback picks() :: [atom()]

  @doc "The settings that take a `{{path}}`, each a field of the form by the same name."
  @callback value_keys() :: [String.t()]

  @optional_callbacks values: 1, ops: 3, picks: 0, value_keys: 0

  @doc "The names the Builder keeps for itself in a form's `defaults`."
  @spec builder_names() :: [atom()]
  def builder_names,
    do:
      ~w(token actor script_writer? looked site_id workflow_id part_id opened reopens round starts
      step_type form settings_module group_runs_on workflow_people)a

  @doc "The op that writes the setting `key` of the step `id`; nil takes it out."
  @spec put(String.t(), String.t(), term()) :: map()
  def put(id, key, value),
    do: %{"kind" => "set_data", "id" => id, "path" => ["settings", key], "value" => value}

  @doc "The whole number typed in a box: nil for an empty one, `:error` for what is no number yet."
  @spec number(term()) :: {:ok, integer() | nil} | :error
  def number(value) do
    case value |> to_string() |> String.trim() |> Integer.parse() do
      {number, ""} -> {:ok, number}
      :error when value in [nil, ""] -> {:ok, nil}
      _not_a_number -> :error
    end
  end

  @doc "Asks `form` for `fun` with `args`, or `default` when it does not answer it."
  @spec ask(module() | nil, atom(), list(), term()) :: term()
  def ask(nil, _fun, _args, default), do: default

  def ask(form, fun, args, default) do
    case Code.ensure_loaded?(form) and function_exported?(form, fun, length(args)) do
      true -> apply(form, fun, args)
      false -> default
    end
  end
end
