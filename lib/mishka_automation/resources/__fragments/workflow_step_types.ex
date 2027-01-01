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
    * `:holding_step_type`, the workflows of the site that hold a step type, archived ones and tries left
      out, a page at a time with their count: the One step type page's "Used by", and
      `:master_holding_step_type`, every site's for a master on All sites;
    * `:holding_plugin`, the workflows that hold any of a plugin's step types or trigger types
      (or every one, for a plugin whose hooks run on every run), a page at a time with their
      count, each with `plugin_step_count` and `plugin_trigger_count`, how many of its steps and
      starts are the plugin's, and its `project_name` and `site_name` in the same query: the One plugin page's "Used by" (#74), one site or every site;
    * `:read_step_types`, the step types and ways to start a workflow of the site may be built from,
      found by words, for an agent (`MishkaAutomation.Builder.StepSearch`, #323);
    * a new version that holds a step type turned off on its site is refused
      (`MishkaAutomation.Resources.Changes.StepTypesOn`);
    * `connections` and `live_connections`, the connection names its steps name, kept the same
      way, with `:holding_connection`, the workflows that name one: a connection's "Used by"
      (#72), each with when it last used it (`connection_calls`);
    * `tools` and `live_tools`, the Library tools its steps may call (`MishkaAutomation.Tools.Use`
      `tools_of/1`: the one of a "Use a CMS tool" step, the ones an AI agent step gives its model),
      kept the same way, with `:holding_tool`, the workflows that name one: a tool's "Used by", and
      `:master_holding_tool`, every site's;
    * `channels` and `live_channels`, the keys of the channels its Send a message steps send
      through (`cms.send_message`, the step's `channel`), kept the same way, with
      `:holding_channel`, the workflows that name one: a channel in use is not removed
      (`MishkaAutomation.Resources.Validations.ChannelUnused`);
    * `:holding_machine`, the workflows with a step set to run on one machine, for its page
      (`MishkaAutomation.Coding.Machines.Steps`);
    * `:holding_skill`, the workflows whose AI steps name a skill in their `skills` setting, in
      their draft or their live version, read from the definitions themselves: a skill's "Used by"
      and why one is not removed (`MishkaAutomation.Resources.Validations.SkillUnused`), of one
      site, or of every site for a global skill;
    * `:holding_model`, the workflows whose AI steps name a model of the site by its row, read the same
      way: why a model, or its provider, is not removed
      (`MishkaAutomation.Resources.Validations.ModelUnused`).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [AshPostgres.DataLayer]

  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  postgres do
    custom_indexes do
      index [:step_types], using: "GIN", all_tenants?: true
      index [:connections], using: "GIN", all_tenants?: true
      index [:tools], using: "GIN", all_tenants?: true
      index [:channels], using: "GIN", all_tenants?: true
    end
  end

  actions do
    action :read_step_types, :map do
      description "Finds what a workflow may be built from by words, such as \"send email approve\": the step types, ten a page, and on page one the ways to start, each with the fields of its settings (name, whether it is needed, its choices) and what it gives a later step."

      argument :words, :string do
        description "What the steps should do, in English words; every step type without them."
        constraints max_length: 200
      end

      argument :page, :integer, allow_nil?: false, default: 1, constraints: [min: 1, max: 100]

      run fn %{arguments: arguments}, context ->
        # A site user's own site, whatever tenant is named; a master's the one the call names.
        site_id = context.actor.site_id || context.tenant

        {:ok,
         MishkaAutomation.Builder.StepSearch.search(arguments[:words], arguments.page, %{
           site_id: site_id,
           actor: context.actor
         })}
      end
    end

    read :holding_step_type do
      description "The workflows of the site that hold a step type, archived ones and tries left out."
      pagination offset?: true, countable: true, default_limit: 20, required?: false

      argument :key, :string do
        allow_nil? false
        constraints max_length: 120
      end

      filter expr(has(step_types, ^arg(:key)) and listed)

      prepare build(sort: [updated_at: :desc])
    end

    read :master_holding_step_type do
      description "The workflows of every site that hold a step type, archived ones and tries left out: a master on All sites."
      multitenancy :bypass_all
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      validate {TenantContext, require_master: true}

      argument :key, :string do
        allow_nil? false
        constraints max_length: 120
      end

      filter expr(has(step_types, ^arg(:key)) and listed)

      prepare build(sort: [updated_at: :desc])
    end

    read :holding_plugin do
      description "The workflows that hold a plugin's step types (in their draft or their live version) or start by one of its trigger types, every one with `every`, archived ones and template tries left out, newest change first: a plugin's Used by. Without a tenant it reads every site."

      multitenancy :allow_global
      pagination offset?: true, countable: true, default_limit: 20, required?: false

      argument :step_types, {:array, :string} do
        allow_nil? false
        default []
        constraints max_length: 500, items: [max_length: 120]
      end

      argument :trigger_types, {:array, :string} do
        allow_nil? false
        default []
        constraints max_length: 100, items: [max_length: 120]
      end

      argument :every, :boolean do
        allow_nil? false
        default false
        description "Every workflow: the plugin's hooks run on every run."
      end

      filter expr(
               listed and
                 (^arg(:every) or intersects(step_types, ^arg(:step_types)) or
                    (^arg(:trigger_types) != [] and
                       plugin_trigger_count(types: ^arg(:trigger_types)) > 0))
             )

      prepare build(sort: [updated_at: :desc])
    end

    read :holding_connection do
      description "The workflows of the site whose steps name a connection (its name in lower case), archived ones left out."
      pagination offset?: true, countable: true, default_limit: 20, required?: false

      argument :name, :string do
        allow_nil? false
        constraints max_length: 40
      end

      filter expr(has(connections, string_downcase(^arg(:name))))

      prepare build(sort: [updated_at: :desc])
    end

    read :holding_tool do
      description "The workflows of the site whose steps call a tool of the Library, archived ones, tries and bots' left out."
      pagination offset?: true, countable: true, default_limit: 20, required?: false

      argument :name, :string do
        allow_nil? false
        constraints max_length: 200
      end

      filter expr(has(tools, ^arg(:name)) and listed)

      prepare build(sort: [updated_at: :desc])
    end

    read :master_holding_tool do
      description "The workflows of every site whose steps call a tool of the Library, archived ones, tries and bots' left out: a master on All sites."
      multitenancy :bypass_all
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      validate {TenantContext, require_master: true}

      argument :name, :string do
        allow_nil? false
        constraints max_length: 200
      end

      filter expr(has(tools, ^arg(:name)) and listed)

      prepare build(sort: [updated_at: :desc])
    end

    read :holding_channel do
      description "The workflows of the site whose Send a message steps send through a channel (its key), archived ones left out."
      pagination offset?: true, countable: true, default_limit: 20, required?: false

      argument :key, :string do
        allow_nil? false
        constraints max_length: 80
      end

      filter expr(has(channels, ^arg(:key)))

      prepare build(sort: [updated_at: :desc])
    end

    read :holding_skill do
      description "The workflows whose AI steps name a skill (in their draft or their live version), archived ones and tries left out, newest change first. Without a tenant it reads every site."
      multitenancy :allow_global
      pagination offset?: true, countable: true, default_limit: 20, required?: false

      argument :slug, :string do
        allow_nil? false
        constraints max_length: 40
      end

      filter expr(
               listed and
                 (fragment(
                    "? @> jsonb_build_object('steps', jsonb_build_array(jsonb_build_object('settings', jsonb_build_object('skills', jsonb_build_array(?::text)))))",
                    draft,
                    ^arg(:slug)
                  ) or
                    fragment(
                      "? @> jsonb_build_object('steps', jsonb_build_array(jsonb_build_object('settings', jsonb_build_object('skills', jsonb_build_array(?::text)))))",
                      live_version.definition,
                      ^arg(:slug)
                    ))
             )

      prepare build(sort: [updated_at: :desc])
    end

    read :holding_model do
      description "The workflows whose AI steps name one of these models, a step that compares models among them (in their draft or their live version), archived ones and tries left out, newest change first."
      pagination offset?: true, countable: true, default_limit: 20, required?: false

      argument :models, {:array, :string} do
        allow_nil? false
        description "The ids of the site's model rows."
      end

      filter expr(
               listed and
                 (fragment(
                    "EXISTS (SELECT 1 FROM unnest(?::text[]) AS asked(id) WHERE ? @> jsonb_build_object('steps', jsonb_build_array(jsonb_build_object('settings', jsonb_build_object('model_id', asked.id)))) OR ? @> jsonb_build_object('steps', jsonb_build_array(jsonb_build_object('settings', jsonb_build_object('candidates', jsonb_build_array(jsonb_build_object('model_id', asked.id)))))))",
                    ^arg(:models),
                    draft,
                    draft
                  ) or
                    fragment(
                      "EXISTS (SELECT 1 FROM unnest(?::text[]) AS asked(id) WHERE ? @> jsonb_build_object('steps', jsonb_build_array(jsonb_build_object('settings', jsonb_build_object('model_id', asked.id)))) OR ? @> jsonb_build_object('steps', jsonb_build_array(jsonb_build_object('settings', jsonb_build_object('candidates', jsonb_build_array(jsonb_build_object('model_id', asked.id)))))))",
                      ^arg(:models),
                      live_version.definition,
                      live_version.definition
                    ))
             )

      prepare build(sort: [updated_at: :desc])
    end

    read :holding_machine do
      description "The workflows with a step or a group that names the machine (in their draft or their live version), or that the site's server runner does when `server` is true, archived ones and tries left out, newest change first."
      multitenancy :allow_global
      pagination offset?: true, countable: true, default_limit: 20, required?: false

      argument :machine, :uuid, allow_nil?: false
      argument :server, :boolean, default: false

      filter expr(
               listed and
                 (fragment(
                    "? @> jsonb_build_object('steps', jsonb_build_array(jsonb_build_object('settings', jsonb_build_object('machine', ?::text))))",
                    draft,
                    ^arg(:machine)
                  ) or
                    fragment(
                      "? @> jsonb_build_object('steps', jsonb_build_array(jsonb_build_object('settings', jsonb_build_object('machine', ?::text))))",
                      live_version.definition,
                      ^arg(:machine)
                    ) or
                    fragment(
                      "? @> jsonb_build_object('groups', jsonb_build_array(jsonb_build_object('runs_on', ?::text)))",
                      draft,
                      ^arg(:machine)
                    ) or
                    (^arg(:server) and
                       (fragment(
                          "? @> jsonb_build_object('groups', jsonb_build_array(jsonb_build_object('runs_on', ?::text)))",
                          draft,
                          "server"
                        ) or
                          fragment(
                            "? @> jsonb_build_object('steps', jsonb_build_array(jsonb_build_object('settings', jsonb_build_object('work', ?::text))))",
                            draft,
                            "server"
                          ) or
                          fragment(
                            "? @> jsonb_build_object('steps', jsonb_build_array(jsonb_build_object('settings', jsonb_build_object('work', ?::text))))",
                            live_version.definition,
                            "server"
                          ))))
             )

      prepare build(sort: [updated_at: :desc, id: :asc])
    end
  end

  relationships do
    has_many :connection_calls, MishkaAutomation.ConnectionCall do
      public? true
      description "The calls its runs made through a connection."
    end
  end

  calculations do
    calculate :project_name, :string, expr(project.name) do
      public? true
      description "Its project's name, read in the workflow's own query."
    end

    calculate :site_name, :string, expr(site.name) do
      public? true

      description "Its site's name, read in the workflow's own query: a master's rows across sites."
    end

    calculate :plugin_step_count,
              :integer,
              expr(
                fragment(
                  "GREATEST(?, ?)",
                  fragment(
                    "(SELECT count(*)::int FROM jsonb_array_elements(CASE WHEN jsonb_typeof(? -> 'steps') = 'array' THEN ? -> 'steps' ELSE '[]'::jsonb END) AS s(v) WHERE s.v ->> 'type' = ANY(?::text[]))",
                    draft,
                    draft,
                    ^arg(:types)
                  ),
                  fragment(
                    "(SELECT count(*)::int FROM jsonb_array_elements(CASE WHEN jsonb_typeof(? -> 'steps') = 'array' THEN ? -> 'steps' ELSE '[]'::jsonb END) AS s(v) WHERE s.v ->> 'type' = ANY(?::text[]))",
                    live_version.definition,
                    live_version.definition,
                    ^arg(:types)
                  )
                )
              ) do
      public? true

      description "How many of its steps are of `types`: in its draft or its live version, whichever holds more."

      argument :types, {:array, :string} do
        allow_nil? false
        default []
      end
    end

    calculate :plugin_trigger_count,
              :integer,
              expr(
                fragment(
                  "GREATEST(?, ?)",
                  fragment(
                    "(SELECT count(*)::int FROM jsonb_array_elements(CASE WHEN jsonb_typeof(? -> 'triggers') = 'array' THEN ? -> 'triggers' ELSE '[]'::jsonb END) AS t(v) WHERE t.v ->> 'type' = ANY(?::text[]))",
                    draft,
                    draft,
                    ^arg(:types)
                  ),
                  fragment(
                    "(SELECT count(*)::int FROM jsonb_array_elements(CASE WHEN jsonb_typeof(? -> 'triggers') = 'array' THEN ? -> 'triggers' ELSE '[]'::jsonb END) AS t(v) WHERE t.v ->> 'type' = ANY(?::text[]))",
                    live_version.definition,
                    live_version.definition,
                    ^arg(:types)
                  )
                )
              ) do
      public? true

      description "How many of its starts are of `types`: in its draft or its live version, whichever holds more."

      argument :types, {:array, :string} do
        allow_nil? false
        default []
      end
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

    attribute :connections, {:array, :string} do
      allow_nil? false
      public? true
      default []

      description "The connection names the steps of its draft and of its live version name, in lower case."
    end

    attribute :live_connections, {:array, :string} do
      allow_nil? false
      public? true
      default []
      description "The connection names the steps of its live version name, in lower case."
    end

    attribute :tools, {:array, :string} do
      allow_nil? false
      public? true
      default []
      description "The tools the steps of its draft and of its live version may call, each once."
    end

    attribute :live_tools, {:array, :string} do
      allow_nil? false
      public? true
      default []
      description "The tools the steps of its live version may call, each once."
    end

    attribute :channels, {:array, :string} do
      allow_nil? false
      public? true
      default []

      description "The channel keys the Send a message steps of its draft and of its live version send through."
    end

    attribute :live_channels, {:array, :string} do
      allow_nil? false
      public? true
      default []
      description "The channel keys the Send a message steps of its live version send through."
    end
  end
end
