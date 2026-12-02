# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowStepTypes do
  @moduledoc """
  What a `MishkaAutomation.Workflow` has to do with its step types (#63):

    * `step_types`, the keys its draft and its live version hold, and `live_step_types`, its live
      version's alone, kept by `MishkaAutomation.Resources.Changes.PutStepTypes` on every create
      and update that changes the draft or the live version; a GIN index finds every workflow
      that holds a type in one read;
    * `:holding_step_type`, the workflows of the site that hold a step type, archived ones left
      out, a page at a time with their count: the One step type page's "Used by";
    * a new version that holds a step type turned off on its site is refused
      (`MishkaAutomation.Resources.Changes.StepTypesOn`).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [AshPostgres.DataLayer]

  postgres do
    custom_indexes do
      index [:step_types], using: "GIN", all_tenants?: true
    end
  end

  actions do
    read :holding_step_type do
      description "The workflows of the site that hold a step type, archived ones left out."
      pagination offset?: true, countable: true, default_limit: 20, required?: false

      argument :key, :string do
        allow_nil? false
        constraints max_length: 120
      end

      filter expr(
               fragment("? @> ARRAY[?]::text[]", step_types, ^arg(:key)) and state != :archived
             )

      prepare build(sort: [updated_at: :desc])
    end
  end

  changes do
    change MishkaAutomation.Resources.Changes.PutStepTypes, on: [:create, :update]
    change MishkaAutomation.Resources.Changes.StepTypesOn, on: [:update]
  end

  attributes do
    attribute :step_types, {:array, :string} do
      allow_nil? false
      public? true
      default []
      description "The step type keys its draft and its live version hold."
    end

    attribute :live_step_types, {:array, :string} do
      allow_nil? false
      public? true
      default []
      description "The step type keys its live version holds."
    end
  end
end
