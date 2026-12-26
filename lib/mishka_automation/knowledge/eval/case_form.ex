# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Eval.CaseForm do
  @moduledoc """
  "Add a case" and "Edit the case" on the page of Knowledge's eval suite (#242, design board
  Suite): its name, its question, the memory it asks (every memory the suite's reader reads when
  none is picked), the notes that must come back (searched among the notes the person may read,
  a page at a time), within how many places, and whether it is held back. Saved through
  `MishkaAutomation.EvalCase :add` or `:edit` (`:master_add`, `:master_edit` for a master), as
  the person on the page, so the case's own rules and policies decide.

  It is the `case_form` of `MishkaAutomation.Knowledge.Eval.Subject`: a suite's page opens it with the
  suite's `suite_id` and `site_id` and with `defaults/2` of the case it edits; the answer is the
  case, its `kept`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Eval.CaseForm
  alias MishkaAutomation.Meanwhile
  alias MishkaAutomationWeb.Pickers

  mishka_gervaz do
    form do
      identity do
        name :knowledge_eval_case
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :case do
          fields [:opened, :name, :question, :memory_id, :note_ids, :within, :held]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :opened, :hidden

        field :name, :text do
          required true
          max_length 120

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "Refund window") end
          end
        end

        field :question, :textarea do
          required true
          max_length 1000

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Question") end
            placeholder fn -> dgettext("mishka_gervaz", "How many days does a refund take?") end
          end
        end

        field :memory_id, :select do
          options &CaseForm.memory_options/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Ask in") end
            placeholder fn -> dgettext("mishka_gervaz", "Every memory it reads") end
          end
        end

        field :note_ids, :relation do
          required true
          mode :search_multi
          options &CaseForm.note_options/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "The note that must come back") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the notes by title") end
            empty_text fn -> dgettext("mishka_gervaz", "No note you may read matches") end

            description fn ->
              dgettext("mishka_gervaz", "It passes when any of them is found in time.")
            end
          end
        end

        field :within, :select do
          default "3"
          options &CaseForm.within_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Found within") end
          end
        end

        field :held, :toggle do
          default false

          ui do
            label fn -> dgettext("mishka_gervaz", "Hold it back") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "It still runs and counts, and is never shown to a lesson."
              )
            end
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [
        :opened,
        :suite_id,
        :site_id,
        :case_id,
        :name,
        :question,
        :memory_id,
        :note_ids,
        :within,
        :held
      ]

      manual CaseForm.Save
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What the record was when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :suite_id, :uuid, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true
    attribute :case_id, :uuid, public?: true

    attribute :name, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 120]

    attribute :question, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 1000]

    attribute :memory_id, :uuid, public?: true

    attribute :note_ids, {:array, :uuid},
      allow_nil?: false,
      public?: true,
      default: [],
      constraints: [min_length: 1, max_length: 10]

    attribute :within, :integer, public?: true, default: 3, constraints: [min: 1, max: 10]
    attribute :held, :boolean, public?: true, default: false

    attribute :kept, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.EvalCase]
  end

  @doc "What the form starts with for the case it edits, or for a new one."
  @spec defaults(MishkaAutomation.EvalCase.t() | nil, map()) :: map()
  def defaults(nil, _context), do: %{within: "3", held: false}

  def defaults(kase, _context) do
    kept = kept(kase)

    Map.merge(kept, %{
      case_id: kase.id,
      opened: Meanwhile.opened(kept),
      within: to_string(kept.within)
    })
  end

  @doc "What `kase` has for each field the form saves."
  @spec kept(MishkaAutomation.EvalCase.t()) :: map()
  def kept(kase) do
    options = found_within(kase.expect)

    %{
      name: kase.name,
      question: kase.input["question"],
      memory_id: kase.input["memory_id"],
      note_ids: for(%{"note_id" => id} <- options["any_of"] || [], do: id),
      within: options["within"] || 3,
      held: kase.held
    }
  end

  # The options of the check a question's form edits, `MishkaAutomation.Knowledge.Eval.FoundWithin`.
  defp found_within(expect) do
    Enum.find_value(expect, %{}, fn expected ->
      expected["check"] == "knowledge.found_within" && expected["options"]
    end)
  end

  @doc "The line under the window's title."
  @spec says() :: String.t()
  def says, do: dgettext("mishka_gervaz", "A question, and the note that must come back for it.")

  @doc "The memories of the form's site the person may read, by name. One read."
  @spec memory_options(map()) :: [{String.t(), String.t()}]
  def memory_options(state) do
    case Pickers.site_id(state) do
      nil ->
        []

      site_id ->
        MishkaAutomation.KnowledgeMemory
        |> Ash.Query.select([:id, :name, :project_id])
        |> Ash.Query.load(project: [:slug])
        |> Ash.Query.sort(name: :asc)
        |> Ash.read!(actor: Map.get(state, :current_user), tenant: site_id)
        |> Enum.map(&{Pickers.memory_name(&1), &1.id})
    end
  end

  @doc """
  The notes of the form's site the person may read, newest first, by title: searched and paged
  in memory by the picker. One read of their titles. A note the case already names that the
  person may not read is kept, named "A note you can't read", so it shows as one and stays in the
  case when it is saved.
  """
  @spec note_options(map()) :: [{String.t(), String.t()}]
  def note_options(state) do
    case Pickers.site_id(state) do
      nil ->
        []

      site_id ->
        readable =
          MishkaAutomation.KnowledgeNote
          |> Ash.Query.for_read(:list, %{}, actor: Map.get(state, :current_user), tenant: site_id)
          |> Ash.Query.select([:id, :title])
          |> Ash.Query.limit(1000)
          |> Ash.read!()
          |> Enum.map(&{&1.title, &1.id})

        readable ++ unreadable(picked(state), readable)
    end
  end

  defp picked(state) do
    [Map.get(state, :field_values), Map.get(state, :defaults)]
    |> Enum.find_value([], &(is_map(&1) && Map.get(&1, :note_ids)))
    |> List.wrap()
  end

  defp unreadable(picked, readable) do
    known = MapSet.new(readable, &elem(&1, 1))

    for id <- picked,
        is_binary(id) and id != "",
        not MapSet.member?(known, id),
        do: {dgettext("mishka_gervaz", "A note you can't read"), id}
  end

  @doc "How many places a case's note must come within."
  @spec within_options() :: [{String.t(), String.t()}]
  def within_options,
    do: [
      {dgettext("mishka_gervaz", "The first result"), "1"},
      {dgettext("mishka_gervaz", "The first three results"), "3"},
      {dgettext("mishka_gervaz", "The first five results"), "5"},
      {dgettext("mishka_gervaz", "The first ten results"), "10"}
    ]
end

defmodule MishkaAutomation.Knowledge.Eval.CaseForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Knowledge.Eval.CaseForm`: a new case through
  `MishkaAutomation.EvalCase :add` (`:master_add` for a master), or the case of `case_id` through
  `:edit` (`:master_edit`), as the person on the page. What a case expects beside its notes is kept
  as it is: a title or a slug its notes may also be found by, and its other checks.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.{EvalCase, Meanwhile}
  alias MishkaAutomation.Knowledge.Eval.{CaseForm, FoundWithin}

  @check "knowledge.found_within"

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    values =
      Map.new(
        ~w(opened suite_id site_id case_id name question memory_id note_ids within held)a,
        &{&1, Changeset.get_attribute(changeset, &1)}
      )

    with {:ok, kept} <- save(values, actor) do
      {:ok, struct(changeset.resource, Map.merge(values, %{id: Ash.UUID.generate(), kept: kept}))}
    end
  end

  defp save(%{case_id: nil} = values, actor) do
    master? = is_nil(actor.site_id)

    input =
      values
      |> input(%{input: %{}, expect: []})
      |> Map.put(:suite_id, values.suite_id)
      |> then(&if(master?, do: Map.put(&1, :site_id, values.site_id), else: &1))

    EvalCase
    |> Changeset.for_create((master? && :master_add) || :add, input,
      actor: actor,
      tenant: if(master?, do: nil, else: actor.site_id)
    )
    |> Ash.create()
  end

  defp save(%{case_id: id} = values, actor) do
    master? = is_nil(actor.site_id)
    tenant = (master? && values.site_id) || actor.site_id

    with {:ok, kase} <- Ash.get(EvalCase, id, actor: actor, tenant: tenant),
         {:ok, mine} <- Meanwhile.mine(values.opened, values, CaseForm.kept(kase)) do
      kase
      |> Ash.Resource.put_metadata(:tenant, if(master?, do: nil, else: tenant))
      |> Changeset.for_update((master? && :master_edit) || :edit, input(mine, kase),
        actor: actor,
        tenant: if(master?, do: nil, else: tenant)
      )
      |> Ash.update()
    end
  end

  defp input(values, kase) do
    {found, others} = Enum.split_with(kase.expect, &(&1["check"] == @check))

    kept =
      for %{"options" => %{"any_of" => named}} <- found,
          wanted <- named,
          not is_map_key(wanted, "note_id"),
          do: wanted

    notes = Enum.map(values.note_ids || [], &%{"note_id" => &1})
    must? = Enum.any?(found, & &1["must"])

    %{
      name: values.name,
      input:
        Map.merge(kase.input, %{"question" => values.question, "memory_id" => values.memory_id}),
      expect: [
        (notes ++ kept) |> FoundWithin.expect(values.within || 3) |> Map.put("must", must?)
        | others
      ],
      held: values.held || false
    }
  end
end
