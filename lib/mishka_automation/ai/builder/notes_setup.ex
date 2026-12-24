# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Builder.NotesSetup do
  @moduledoc """
  What an AI step takes from Knowledge before it asks and leaves in it after, under the Skills chip
  of the Builder (#314): "Read approved lessons" and "Add notes", which the step pipeline's
  "Add notes and lessons" does (`MishkaAutomation.Hooks.AddNotesAndLessons`), and "Write memory"
  (`MishkaAutomation.Hooks.WriteMemory`). The lessons are on, since a person approved each and picked
  how far it reaches; the others are off until a person turns them on, and what each one needs shows
  only while it is on.

  It is saved as it is changed and writes the step's `notes` and `keep`
  (`MishkaAutomation.AI.StepType.PromptFields`) and nothing else. The memories it offers are the
  ones the person may read (`memories` in the defaults, `MishkaAutomation.Builder.KnowledgeSetup`).
  """
  use Ash.Resource, domain: MishkaAutomation.AI.Builder, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  @behaviour MishkaAutomation.Builder.SetupForm

  alias MishkaAutomation.AI.Builder.NotesSetup
  alias MishkaAutomation.Builder.{AskSetup, KnowledgeSetup, SetupForm, Typed}
  alias MishkaAutomationWeb.FormState

  @most 10

  mishka_gervaz do
    form do
      identity do
        name :ai_notes_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :lessons_on, :toggle do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Read approved lessons") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Before it asks, it reads what people said of earlier answers, once somebody approved it as a lesson."
              )
            end
          end
        end

        field :notes_on, :toggle do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Add notes") end

            description fn ->
              dgettext("mishka_gervaz", "Before it asks, it reads the notes that fit.")
            end
          end
        end

        field :about, :text do
          readonly &AskSetup.looking?/1
          visible &NotesSetup.reads?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "What it looks for") end
            placeholder fn -> dgettext("mishka_gervaz", "The start of its prompt") end
          end
        end

        field :memory_ids, :relation do
          readonly &AskSetup.looking?/1
          visible &NotesSetup.reads?/1
          mode :search_multi
          options &KnowledgeSetup.memories/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Memories it reads") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the memories by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No memory you may read matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "None picked reads every memory the workflow reads. A run still reads only what its person may."
              )
            end
          end
        end

        field :limit, :number do
          live_errors true
          min 1
          max @most
          readonly &AskSetup.looking?/1
          visible &NotesSetup.reads?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Most notes") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "1 to 10. Each one adds about 300 tokens to every call of this step."
              )
            end
          end
        end

        field :keep_on, :toggle do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Write memory") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "After it answers, its answer is kept as a note. Where its memory asks for a person, the note waits for one."
              )
            end
          end
        end

        field :keep_scope, :select do
          readonly &AskSetup.looking?/1
          visible &NotesSetup.keeps?/1

          options [
            {dgettext_noop("mishka_gervaz", "The later steps of this run"), "run"},
            {dgettext_noop("mishka_gervaz", "Every run of this workflow"), "workflow"}
          ]

          ui do
            label fn -> dgettext("mishka_gervaz", "Who may find it") end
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
      accept [:lessons_on, :notes_on, :about, :memory_ids, :limit, :keep_on, :keep_scope]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :lessons_on, :boolean, public?: true, default: true
    attribute :notes_on, :boolean, public?: true, default: false
    attribute :about, :string, public?: true, constraints: [max_length: 500]
    attribute :memory_ids, {:array, :string}, public?: true, default: []
    attribute :limit, :integer, public?: true, constraints: [min: 1, max: 10]
    attribute :keep_on, :boolean, public?: true, default: false
    attribute :keep_scope, :string, public?: true
  end

  @doc "Whether the form's \"Add notes\" is on, so what it looks for shows."
  @spec reads?(map()) :: boolean()
  def reads?(state), do: on?(state, :notes_on)

  @doc "Whether the form's \"Write memory\" is on, so who may find the note shows."
  @spec keeps?(map()) :: boolean()
  def keeps?(state), do: on?(state, :keep_on)

  defp on?(state, field),
    do: FormState.value(state, field, to_string(state.defaults[field] == true)) == "true"

  @impl SetupForm
  @doc "The step's switches and what each needs, an unset one as the step takes it."
  def values(settings) do
    notes = part(settings["notes"])
    keep = part(settings["keep"])

    %{
      lessons_on: notes["lessons"] != false,
      notes_on: notes["on"] == true,
      about: notes["about"],
      memory_ids: List.wrap(notes["memory_ids"]),
      limit: notes["limit"] || 5,
      keep_on: keep["on"] == true,
      keep_scope: keep["scope"] || "run"
    }
  end

  defp part(%{} = part), do: part
  defp part(_unset), do: %{}

  @impl SetupForm
  def picks, do: [:memory_ids]

  @impl SetupForm
  @doc """
  One op for each value the form shows. A switch that is off writes itself alone, so what was set
  under it is there when it is turned on again.
  """
  def ops(id, values, _defaults) do
    notes = if on?(values["notes_on"]), do: ~w(about memory_ids limit), else: []
    keep = if on?(values["keep_on"]), do: ~w(keep_scope), else: []

    for key <- ["lessons_on", "notes_on" | notes] ++ ["keep_on" | keep],
        {:ok, value} <- [values |> Map.fetch(key) |> typed(key)] do
      %{"kind" => "set_data", "id" => id, "path" => ["settings" | path(key)], "value" => value}
    end
  end

  defp path("lessons_on"), do: ["notes", "lessons"]
  defp path("notes_on"), do: ["notes", "on"]
  defp path("keep_on"), do: ["keep", "on"]
  defp path("keep_scope"), do: ["keep", "scope"]
  defp path(key), do: ["notes", key]

  defp typed(:error, _key), do: :unsent

  defp typed({:ok, value}, key) when key in ["lessons_on", "notes_on", "keep_on"],
    do: {:ok, on?(value)}

  defp typed({:ok, ids}, "memory_ids"),
    do: {:ok, ids |> List.wrap() |> Enum.filter(&(is_binary(&1) and &1 != "")) |> Enum.uniq()}

  # A number its field refuses is said under it and not saved.
  defp typed({:ok, value}, "limit") do
    case Integer.parse(to_string(value)) do
      {limit, ""} when limit in 1..@most -> {:ok, limit}
      _refused -> :unsaved
    end
  end

  defp typed({:ok, value}, _text) do
    case String.trim(to_string(value)) do
      "" -> {:ok, nil}
      text -> {:ok, text}
    end
  end

  defp on?(value), do: value in [true, "true", "on"]
end
