# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Step.SessionSetup do
  @moduledoc """
  The Setup of a Coding agent step (`MishkaAutomation.Coding.Step.Session`): the agent, the task, the
  values it works with, the fields of its answer, the fix rounds and the hours it waits. Saved as it is
  typed (`MishkaAutomation.Builder.Typed`).

  Its repository can't be picked yet, and says so.
  """
  # TODO: let a person pick a repository once a step can work on one (#40)
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  @behaviour MishkaAutomation.Builder.SetupForm

  import MishkaAutomation.Builder.RowsMove, only: [movable_rows: 0]

  alias MishkaAutomation.Builder.{AskSetup, Rows, SetupForm, Typed}
  alias MishkaAutomation.Coding.Step.SessionSetup
  alias MishkaAutomation.{Plugins, Shapes}

  @numbers ~w(rounds hours)

  mishka_gervaz do
    form do
      identity do
        name :coding_session_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :agent, :select do
          readonly &AskSetup.looking?/1
          options &SessionSetup.agents/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Agent") end
            placeholder fn -> dgettext("mishka_gervaz", "Any agent") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It runs on a machine paired on the page Coding agents. The step waits until one takes the task."
              )
            end
          end
        end

        field :repository, :select do
          readonly true
          options []

          ui do
            label fn -> dgettext("mishka_gervaz", "Repository") end
            placeholder fn -> dgettext("mishka_gervaz", "No repository") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A step can't work on a repository yet. It hands in words, values and files."
              )
            end
          end
        end

        field :task, :textarea do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Task") end
            rows 5
            placeholder fn -> dgettext("mishka_gervaz", "Say what you want back.") end
          end
        end

        field :input, :nested do
          live_errors true
          readonly &AskSetup.looking?/1

          movable_rows()

          row_label fn _field, index -> dgettext("mishka_gervaz", "Value {$n}", n: index + 1) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Values it works with") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add a value") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The agent gets each by its name. A value like {$path} stays a list or a table.",
                path: "{{steps.read.output}}"
              )
            end
          end

          nested_field :name, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "Name") end
              placeholder "rows"
            end
          end

          nested_field :value, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "Value") end
              placeholder "{{input.rows}}"
            end
          end
        end

        field :fields, :nested do
          live_errors true
          readonly &AskSetup.looking?/1

          movable_rows()

          row_label fn _field, index -> dgettext("mishka_gervaz", "Field {$n}", n: index + 1) end

          ui do
            label fn -> dgettext("mishka_gervaz", "The fields of its answer") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add a field") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "An answer that does not fit goes back to the agent. None: only its words and files."
              )
            end
          end

          nested_field :name, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "Name") end
              placeholder "summary"
            end
          end

          nested_field :kind, :select do
            options [
              {dgettext_noop("mishka_gervaz", "Text"), "text"},
              {dgettext_noop("mishka_gervaz", "Number"), "number"},
              {dgettext_noop("mishka_gervaz", "Whole number"), "whole_number"},
              {dgettext_noop("mishka_gervaz", "Yes or no"), "yes_no"},
              {dgettext_noop("mishka_gervaz", "Date"), "date"}
            ]

            ui do
              label fn -> dgettext("mishka_gervaz", "Kind") end
            end
          end

          nested_field :help, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "What the agent reads about it") end
            end
          end

          nested_field :needed, :checkbox do
            default true

            ui do
              label fn -> dgettext("mishka_gervaz", "Needed") end
            end
          end
        end

        field :rounds, :number do
          live_errors true
          readonly &AskSetup.looking?/1
          min 0
          max 5

          ui do
            label fn -> dgettext("mishka_gervaz", "Fix rounds") end
            placeholder fn -> dgettext("mishka_gervaz", "As the site says") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "How often it may try again after an answer that does not fit."
              )
            end
          end
        end

        field :hours, :number do
          live_errors true
          readonly &AskSetup.looking?/1
          min 1
          max 72

          ui do
            label fn -> dgettext("mishka_gervaz", "Waits for a machine, in hours") end
            placeholder fn -> dgettext("mishka_gervaz", "As the site says") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Then it takes the path \"late\", or the run stops and says so when nothing follows it."
              )
            end
          end
        end

        field :trusted, :toggle do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Any machine may have a stranger's words") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Off, a run started from outside, such as by a web address or a form, waits for a machine with a strict sandbox."
              )
            end
          end
        end
      end

      hooks do
        on_validate &SessionSetup.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept :*
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :agent, :string, public?: true
    attribute :repository, :string, public?: true
    attribute :task, :string, public?: true, constraints: [max_length: 50_000]
    attribute :input, {:array, :map}, public?: true, default: []
    attribute :fields, {:array, :map}, public?: true, default: []
    attribute :rounds, :integer, public?: true, constraints: [min: 0, max: 5]
    attribute :hours, :integer, public?: true, constraints: [min: 1, max: 72]
    attribute :trusted, :boolean, public?: true, default: false
  end

  @doc "The coding agents a step may name, with the saved one when its plugin is gone."
  @spec agents(map()) :: [{String.t(), String.t()}]
  def agents(state) do
    offered = for info <- Plugins.infos(:coding_agents), do: {info.label, info.key}

    case get_in(state, [Access.key(:defaults, %{}), Access.key(:agent)]) do
      key when is_binary(key) and key != "" ->
        gone = dgettext("mishka_gervaz", "{$name} (no longer installed)", name: key)
        Enum.uniq_by(offered ++ [{gone, key}], &elem(&1, 1))

      _any ->
        offered
    end
  end

  @impl SetupForm
  def values(settings) do
    settings = Shapes.to_data(settings)

    %{
      agent: settings["agent"],
      task: settings["task"],
      input: List.wrap(settings["input"]),
      fields: settings["fields"] |> List.wrap() |> Enum.map(&kinded/1),
      rounds: settings["rounds"],
      hours: settings["hours"],
      trusted: settings["trusted"] == true
    }
  end

  @doc "The form's `on_validate`: a field just added starts as a needed text, then what is typed is saved."
  @spec changed(map(), map()) :: map()
  def changed(%{"form" => %{"fields" => %{} = rows} = form} = params, state) do
    started = Map.new(rows, fn {at, row} -> {at, kinded(row)} end)
    Typed.changed(%{params | "form" => %{form | "fields" => started}}, state)
  end

  def changed(params, state), do: Typed.changed(params, state)

  defp kinded(%{"kind" => kind} = row) when kind not in [nil, ""], do: needed(row)
  defp kinded(%{} = row), do: row |> Map.put("kind", "text") |> needed()
  defp kinded(row), do: row

  defp needed(row), do: Map.put(row, "needed", Rows.needed?(row))

  @impl SetupForm
  @doc "One op a setting the browser sent, so what it did not send stays."
  def ops(step_id, values, _defaults) do
    for {key, value} <- Enum.sort(values),
        {:ok, kept} <- [setting(key, value)],
        do: SetupForm.put(step_id, key, kept)
  end

  defp setting(key, value) when key in ["agent", "task"], do: {:ok, text(value)}
  defp setting("trusted", value), do: {:ok, value in [true, "true", "on"]}
  defp setting("input", rows), do: {:ok, Rows.kept(rows, &value_row/1)}
  defp setting("fields", rows), do: {:ok, Rows.kept(rows, &Rows.field/1)}

  # What is not a number yet is left as it was saved; the field says so.
  defp setting(key, value) when key in @numbers do
    case value |> to_string() |> String.trim() |> Integer.parse() do
      {number, ""} -> {:ok, number}
      :error when value in [nil, ""] -> {:ok, nil}
      _not_a_number -> :error
    end
  end

  defp setting(_shown_only, _value), do: :error

  defp value_row(row) do
    case {row["name"] |> to_string() |> String.trim(), to_string(row["value"])} do
      {"", ""} -> nil
      {name, value} -> %{"name" => name, "value" => value}
    end
  end

  defp text(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      _written -> value
    end
  end

  defp text(_none), do: nil

  @impl SetupForm
  def value_keys, do: ["task"]
end
