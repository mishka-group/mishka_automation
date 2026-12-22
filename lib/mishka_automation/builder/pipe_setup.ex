# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PipeSetup do
  @moduledoc """
  What a pipe is, in the Pipe tab of the workflow builder: its kind as a segmented switch of the
  kinds it may be where it stands (`MishkaAutomation.PipeKind`, the core's and every extension's
  on `automation:pipe_kinds`), then that kind's own fields, then the name on the pipe:

    * Success path, Failure path: the outcome of the step before it that it follows;
    * Loop: its rounds (the runs of its group, the first counted), whether it keeps every round
      (`keep_rounds`, "Keep every round") and what a run does when they are used up;
    * Loop while an expression (`MishkaAutomation.PipeKind.ScriptLoop`): the loop's, and the
      expression it goes round while (`script`, a code box), read-only for a person without the
      script permission (`script_writer?` in `defaults`), who is not offered the kind either, with
      its language (`language`) a choice only when more than one is offered (`languages` in
      `defaults`, `MishkaAutomation.Builder.Typed.languages?/1`);
    * an extension's kind with `settings/0`: its guarded_struct's fields, handed to its `apply/3`
      as `params["settings"]`;
    * Condition: the "When" line, which is its own form (`MishkaAutomation.Builder.PipeRule`);
    * every line forwards: its colour (`colour`, one of the palette, `MishkaAutomation.PipeColour`)
      or a colour of its own (`custom_colour`, `#rrggbb`), the same change as the line menu's dots.

  Saved as it is typed: each change is one undo step of the editor
  (`MishkaAutomationWeb.Builder.Document.convert/5`), "Made it the failure path" in History. A
  kind that refuses says its sentence under the field. The form is opened with `defaults`
  naming the session (`token`, `actor`, `workflow_id`), the pipe (`subject`), its values (`kind`,
  `on`, `max_visits`, `at_cap`, `script`, `language`, `name`, `tone`) and the choices (`kinds`,
  `languages`, `outcomes` by kind,
  `settings_modules` by kind).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{PipeSetup, Typed}
  alias MishkaAutomation.{PipeColour, PipeKind, Plugins, ScriptLanguages}
  alias MishkaAutomation.PipeKind.ScriptLoop
  alias MishkaAutomationWeb.Builder.Document
  alias MishkaAutomationWeb.FormState
  alias MishkaCmsBuilder.{DocumentSession, Graph}
  alias MishkaGervaz.Form.Types.Field.KeyMap

  mishka_gervaz do
    form do
      identity do
        name :pipe_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :kind, :segmented do
          options &PipeSetup.kinds/1

          ui do
            label fn -> dgettext("mishka_gervaz", "A run takes it") end
          end
        end

        field :colour, :select do
          options &PipeSetup.colours/1
          visible &PipeSetup.colourable?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Colour") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The line's colour, one of the row or a colour of its own. Its kind still says what it means."
              )
            end
          end
        end

        field :custom_colour, :text do
          visible &PipeSetup.colourable?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Colour of its own") end
            placeholder fn -> "#rrggbb" end

            description fn ->
              dgettext("mishka_gervaz", "Any colour, written as #rrggbb.")
            end
          end
        end

        field :on, :select do
          options &PipeSetup.outcomes/1
          visible fn state -> PipeSetup.outcomes(state) != [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "When the step before it ends") end
          end
        end

        field :max_visits, :number do
          visible &PipeSetup.looped?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "At most this many runs") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The runs of the group, the first one counted: 4 means 4 runs, so the run goes back 3 times."
              )
            end
          end
        end

        field :keep_rounds, :toggle do
          visible &PipeSetup.looped?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Keep every round") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A later step reads every round of the steps it runs again at steps.<id>.rounds (round, outcome and output), not only the last. A step in the loop reads round: 1 the first time."
              )
            end
          end
        end

        field :at_cap, :select do
          options fn ->
            [
              {dgettext("mishka_gervaz", "Take the next pipe"), "pipe"},
              {dgettext("mishka_gervaz", "Fail the run"), "fail"}
            ]
          end

          visible &PipeSetup.looped?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "When the rounds are used up") end
          end
        end

        field :language, :select do
          readonly &Typed.lua_read_only?/1
          options &Typed.languages/1

          visible fn state ->
            PipeSetup.chosen(state) == PipeSetup.script_loop() and Typed.languages?(state)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Written in") end
          end
        end

        field :script, :textarea do
          readonly &Typed.lua_read_only?/1
          visible fn state -> PipeSetup.chosen(state) == PipeSetup.script_loop() end

          ui do
            label fn ->
              dgettext("mishka_gervaz", "Go round again while this expression is true")
            end

            rows 3
            extra &Typed.code_box(&1, :loop)

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It reads round (the rounds already gone, 0 the first time) and the run's input, steps, trigger and run.number, and calls nothing. For example: round < 3 and steps.check.output.score < 8. The rounds above still cap it. Writing it needs the script permission."
              )
            end
          end
        end

        field :settings, :key_map do
          live_errors true
          options &PipeSetup.settings_keys/1
          visible fn state -> PipeSetup.settings_keys(state) != [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "Its settings") end
          end
        end

        field :name, :text do
          max_length 28

          ui do
            label fn -> dgettext("mishka_gervaz", "Name on the pipe") end
            extra %{saves: :on_leave}

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Optional, at most 28 characters. It replaces the words on the pipe."
              )
            end
          end
        end
      end

      hooks do
        on_validate &PipeSetup.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [
        :kind,
        :on,
        :max_visits,
        :at_cap,
        :keep_rounds,
        :script,
        :language,
        :settings,
        :name,
        :colour,
        :custom_colour
      ]

      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :kind, :string, public?: true
    attribute :on, :string, public?: true
    attribute :max_visits, :integer, public?: true
    attribute :at_cap, :string, public?: true
    attribute :keep_rounds, :boolean, public?: true

    attribute :script, :string,
      public?: true,
      constraints: [trim?: false, allow_empty?: true]

    attribute :language, :string, public?: true
    attribute :settings, :map, public?: true
    attribute :name, :string, public?: true
    attribute :colour, :string, public?: true
    attribute :custom_colour, :string, public?: true
  end

  @doc """
  The colours the Colour field offers, `{name, tone}`: the palette's
  (`MishkaAutomation.PipeColour.palette/0`), and the pipe's own `"#rrggbb"` colour when it has one.
  """
  @spec colours(map()) :: [{String.t(), String.t()}]
  def colours(state) do
    palette = Enum.map(PipeColour.palette(), fn {tone, name} -> {name, tone} end)
    tone = (state.defaults || %{})[:tone]

    case PipeColour.hex?(tone) do
      true -> palette ++ [{tone, tone}]
      false -> palette
    end
  end

  @doc "Whether the picked kind may take a colour: a loop keeps its amber, a meet its own."
  @spec colourable?(map()) :: boolean()
  def colourable?(state) do
    case Plugins.fetch(:pipe_kinds, chosen(state)) do
      {:ok, kind} -> not (PipeKind.back?(kind) or PipeKind.meets?(kind))
      :error -> false
    end
  end

  @doc "The kind picked in the form right now, else the pipe's."
  @spec chosen(map()) :: String.t()
  def chosen(state), do: FormState.value(state, :kind, (state.defaults || %{})[:kind] || "always")

  @doc "The key of the Lua loop kind (`MishkaAutomation.PipeKind.ScriptLoop`)."
  @spec script_loop() :: String.t()
  def script_loop, do: Plugins.key(ScriptLoop)

  @doc "Whether the picked kind goes back (`MishkaAutomation.PipeKind.back?/1`), so it has rounds."
  @spec looped?(map()) :: boolean()
  def looped?(state) do
    case Plugins.fetch(:pipe_kinds, chosen(state)) do
      {:ok, kind} -> PipeKind.back?(kind)
      :error -> false
    end
  end

  @doc """
  The kinds the switch offers, from `defaults[:kinds]`: a person who may not write Lua
  (`MishkaAutomation.Builder.Typed.lua_read_only?/1`) is not offered the Lua loop, unless the pipe
  already is one, so the form still shows what it holds.
  """
  @spec kinds(map()) :: [map()]
  def kinds(%{defaults: defaults} = state) when is_map(defaults) do
    kinds = defaults[:kinds] || []

    case Typed.lua_read_only?(state) and defaults[:kind] != script_loop() do
      true -> Enum.reject(kinds, &(&1.value == script_loop()))
      false -> kinds
    end
  end

  def kinds(_state), do: []

  @doc "The outcomes the picked kind may follow, `{words, outcome}`; none for a kind without."
  @spec outcomes(map()) :: [{String.t(), String.t()}]
  def outcomes(%{defaults: %{outcomes: outcomes}} = state),
    do: Map.get(outcomes, chosen(state), [])

  def outcomes(_state), do: []

  @doc "The fields of the picked kind's own settings (`settings/0`), none for a kind without."
  @spec settings_keys(map()) :: [keyword()]
  def settings_keys(%{defaults: %{settings_modules: modules}} = state) do
    Typed.setup_keys(%{settings_module: Map.get(modules, chosen(state))})
  end

  def settings_keys(_state), do: []

  @doc """
  Makes the typed kind and fields the pipe's (`subject`) as one undo step, when they change
  anything; otherwise answers the kind's sentence under its field.
  """
  @spec changed(map(), map()) :: map() | {map(), map()}
  def changed(params, %{defaults: %{token: _token, subject: _id} = defaults} = state) do
    values = Map.get(params, "form", params)

    case {Typed.writable(params, state), picked_colour(values, defaults)} do
      {{:ok, graph}, nil} -> kind_changed(params, values, graph, state)
      {{:ok, graph}, tone} -> recoloured(params, tone, graph, defaults)
      {{:error, sentence}, _colour} -> Typed.refused(params, sentence, state)
      {:gone, _colour} -> params
    end
  end

  def changed(params, _state), do: params

  @doc "What this form shows of the pipe `id`, whose mark says whether it changed elsewhere."
  @spec shown(map(), String.t()) :: map()
  def shown(document, id),
    do:
      (Document.pipe_of(document, id) || %{})
      |> Map.take(~w(kind on max_visits at_cap keep_rounds script language label))

  # A colour picked in the row or typed as `#rrggbb` that is not the pipe's: a change of colour
  # alone, one undo step (`MishkaAutomationWeb.Builder.Document.recolour/4`).
  defp picked_colour(values, defaults) do
    custom = String.trim(values["custom_colour"] || "")

    cond do
      custom != "" and String.downcase(custom) != defaults[:tone] ->
        custom

      values["colour"] not in [nil, ""] and values["colour"] != defaults[:tone] ->
        values["colour"]

      true ->
        nil
    end
  end

  defp recoloured(params, tone, graph, %{subject: id} = defaults) do
    case Document.recolour(graph, id, tone) do
      {:ops, ops, words} ->
        made(graph, ops, words, defaults)
        params

      {:error, message} when is_binary(message) ->
        {params, %{custom_colour: [message]}}

      _closed ->
        params
    end
  end

  defp kind_changed(params, values, graph, %{defaults: %{subject: id} = defaults} = state) do
    key = values["kind"] || defaults[:kind] || "always"

    with %{} = pipe <- Document.pipe_of(graph, id),
         extra = %{actor: defaults[:actor], workflow_id: defaults[:workflow_id]},
         {:ops, ops, words} <-
           Document.convert(graph, id, key, kind_params(values, key, pipe, state), extra) do
      {words, field} = said_as(typed_field(values, key, pipe), words, graph, pipe, state)

      graph
      |> made(ops, words, Map.put(defaults, :field, field))
      |> Document.kind_changed(pipe["kind"], key, extra)

      params
    else
      {:error, message} when is_binary(message) -> {params, %{refused(values, key) => [message]}}
      _closed -> params
    end
  end

  # What the form holds for the kind: a kind just picked starts from its own defaults, so the
  # outcome or cap typed for the kind before it is not carried over.
  defp kind_params(values, key, pipe, state) do
    kept =
      case key == pipe["kind"] do
        true ->
          Map.take(values, ["on", "max_visits", "at_cap", "keep_rounds", "script", "language"])

        false ->
          %{}
      end

    kept
    |> Map.put("name", values["name"] || pipe["label"] || "")
    |> with_settings(values["settings"], state)
  end

  defp with_settings(params, %{} = typed, state) do
    case settings_keys(state) do
      [] -> params
      keys -> Map.put(params, "settings", KeyMap.parse_params(typed, %{keys: keys}))
    end
  end

  defp with_settings(params, _typed, _state), do: params

  defp made(graph, ops, words, %{token: token} = defaults) do
    case Enum.all?(ops, &same?(graph, &1)) do
      true ->
        :same

      false ->
        DocumentSession.apply_ops(
          token,
          ops,
          words,
          Typed.opts(graph, defaults, defaults[:field])
        )
    end
  end

  # The one field typed in this change when the kind stays, so typing a name, the rounds or a Lua
  # loop's expression is one History row (`field:` of `MishkaCmsBuilder.DocumentSession.apply_ops/4`);
  # another field, or two at once, is a change of its own (`:own`), and so is a new kind (`nil`),
  # which draws the pipe's forms again.
  defp typed_field(values, key, %{"kind" => key} = pipe) do
    typed =
      Enum.filter(
        [
          {"name", String.trim(values["name"] || "") != (pipe["label"] || "")},
          {"max_visits", typed?(values, pipe, "max_visits")},
          {"script", typed?(values, pipe, "script")},
          {"language",
           Map.has_key?(values, "language") and
             ScriptLanguages.key(values["language"]) != ScriptLanguages.key(pipe["language"])}
        ],
        &elem(&1, 1)
      )

    case typed do
      [{field, true}] -> field
      _none_or_more -> :own
    end
  end

  defp typed_field(_values, _key, _pipe), do: nil

  defp said_as(nil, words, _graph, _pipe, _state), do: {words, nil}
  defp said_as(:own, words, _graph, _pipe, _state), do: {words, Typed.field(nil)}

  defp said_as(field, _words, graph, %{"to" => to}, state) do
    group =
      case Graph.get(graph, to) do
        %{label: label} when is_binary(label) -> label
        _gone -> to
      end

    part =
      MishkaCmsCore.Localized.plain("default", gettext_noop("the pipe to \"{$group}\""),
        group: group
      )

    {Typed.label(state, field, part), Typed.field(field)}
  end

  defp typed?(values, pipe, field),
    do: Map.has_key?(values, field) and filled(values[field]) != filled(pipe[field])

  defp filled(value) when value in [nil, ""], do: nil
  defp filled(value), do: to_string(value)

  defp same?(graph, %{"kind" => "set_edge", "id" => id, "item" => item}) do
    edge = Graph.get(graph, id)

    Enum.all?(item, fn {field, value} ->
      Map.get(edge, String.to_existing_atom(field)) |> to_text() == to_text(value)
    end)
  end

  defp same?(graph, %{"kind" => "set_data", "id" => id, "path" => [field], "value" => value}),
    do: ((Graph.get(graph, id).data || %{})[field] || nil) == value

  defp to_text(nil), do: nil
  defp to_text(value), do: to_string(value)

  # The field a refusal is said under: a name over 28 letters, a loop's rounds, a picked outcome,
  # else the kind itself.
  defp refused(values, key) do
    cond do
      String.length(String.trim(values["name"] || "")) > 28 -> :name
      key in ["loop", script_loop()] -> :max_visits
      values["on"] not in [nil, ""] -> :on
      true -> :kind
    end
  end
end
