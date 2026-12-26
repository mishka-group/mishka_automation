# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Page.MemoryLimitsForm do
  @moduledoc """
  "Its memory limits" on a workflow's "How it runs" panel (#163, ADR 0017): what a start past a
  limit does (`on_full`), how many failures each server keeps and whether with their input, and
  one run in how many is written down as a run row. They are its draft's `limits.memory`
  (`MishkaAutomation.Workflow.Definition.Limits.Memory`), so they hold from its next publish.

  It keeps nothing of its own: `:save` puts them through the workflow's `:control_memory`
  (`:master_control_memory` for a master, `MishkaAutomation.Scope`), as the person, which keeps
  the press as a `MishkaAutomation.MemoryAction` row. The answer carries the limits it had
  `before`, so the page's toast can offer Undo.

  The panel opens it with `defaults`: `workflow_id` and the draft's four limits
  (`defaults/1`). The limits sit in one two-column group, as the workflow's other Settings forms
  do (`MishkaAutomation.Workflow.Page.SettingsForm`): the two numbers side by side, the choice
  and the toggle across both, and one column on a phone.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Definition.Limits.Memory, as: MemoryLimits
  alias MishkaAutomation.Workflow.Readable

  @limits [:on_full, :keep_failures, :keep_failure_input, :sample_every]

  mishka_gervaz do
    form do
      identity do
        name :memory_limits
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :limits do
          fields [:on_full, :keep_failures, :sample_every, :keep_failure_input]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :workflow_id, :hidden

        field :on_full, :select do
          options &MishkaAutomation.Workflow.Page.MemoryLimitsForm.full_options/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "When it is full") end
          end
        end

        field :keep_failures, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Failures each server keeps") end
            description fn -> dgettext("mishka_gervaz", "From 1 to 200, the newest kept.") end
          end
        end

        field :sample_every, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Write down one run in") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "That run is kept as a run row you can open on the Runs page. 1 keeps every run."
              )
            end
          end
        end

        field :keep_failure_input, :toggle do
          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "A kept failure keeps the run's input") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "The input may hold personal data; it stays in the server's memory only. These limits hold from its next publish."
              )
            end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:workflow_id | @limits]
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true

    attribute :on_full, :atom do
      public? true
      allow_nil? false
      default :reject
      constraints one_of: [:reject, :spill]
    end

    attribute :keep_failures, :integer do
      public? true
      allow_nil? false
      default 50
      constraints min: 1, max: 200
    end

    attribute :keep_failure_input, :boolean do
      public? true
      allow_nil? false
      default false
    end

    attribute :sample_every, :integer do
      public? true
      allow_nil? false
      default 1000
      constraints min: 1, max: 1_000_000
    end

    attribute :before, :map, public?: true
  end

  @doc "What a start past a limit may do."
  @spec full_options() :: [{String.t(), String.t()}]
  def full_options do
    [
      {dgettext("mishka_gervaz", "Refuse it with 429"), "reject"},
      {dgettext("mishka_gervaz", "Run it durable"), "spill"}
    ]
  end

  @doc """
  The four limits of `draft` (its `limits.memory`), each missing one its default, as the form's
  defaults and what Undo puts back.
  """
  @spec defaults(map() | nil) :: map()
  def defaults(draft) do
    stored = get_in(draft || %{}, ["limits", "memory"]) || %{}
    given = Map.new(@limits, &{&1, Map.get(stored, Atom.to_string(&1))})
    {:ok, built} = given |> Map.reject(&is_nil(elem(&1, 1))) |> MemoryLimits.builder()
    Map.take(Map.from_struct(built), @limits)
  end

  @doc """
  Whether a save changed the workflow's limits: the limits it kept differ from `before`, what they
  were. A save that changes nothing writes no `MishkaAutomation.MemoryAction` row, so the page
  says so and offers no Undo.
  """
  @spec changed?(struct()) :: boolean()
  def changed?(%{before: before} = saved), do: Map.take(saved, @limits) != before

  defmodule Save do
    @moduledoc "Puts the limits in the workflow's draft through its `:control_memory`, as the person."
    use Ash.Resource.ManualCreate

    alias MishkaAutomation.Workflow.Page.MemoryLimitsForm

    @limits [:on_full, :keep_failures, :keep_failure_input, :sample_every]

    @impl true
    def create(changeset, _opts, context) do
      id = Ash.Changeset.get_attribute(changeset, :workflow_id)

      limits =
        @limits
        |> Map.new(&{&1, Ash.Changeset.get_attribute(changeset, &1)})
        |> Map.update!(:on_full, &to_string/1)

      with {:ok, workflow} <-
             Ash.get(MishkaAutomation.Workflow, id, action: :read_any, actor: context.actor),
           {:ok, saved} <-
             MishkaAutomation.Scope.update(
               workflow,
               :control_memory,
               %{limits: limits},
               context.actor
             ) do
        {:ok,
         struct(
           changeset.resource,
           Map.merge(MemoryLimitsForm.defaults(Readable.of(saved)), %{
             id: Ash.UUID.generate(),
             workflow_id: id,
             before: MemoryLimitsForm.defaults(Readable.of(workflow))
           })
         )}
      end
    end
  end
end
