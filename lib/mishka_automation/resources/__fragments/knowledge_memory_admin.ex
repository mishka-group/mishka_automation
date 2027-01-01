# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.KnowledgeMemoryAdmin do
  @moduledoc """
  The Knowledge page's half of `MishkaAutomation.KnowledgeMemory` (#233): the Memories cards and
  the "Add a memory" form.

  ## The read

  `:cards` reads the memories of the person's own site they may read (the resource's policies),
  the Site memory first, then the projects', then the made ones, then the person's own, each with
  its count of notes (`notes_count`) and, for a project's, its project and the first people of
  it. A master reads the site picked in the head.

  ## The form

  "Add a memory" runs `:create` in two tabs. What it is: the name (40 characters, a name the site
  has not used), who can read it (the whole site, one project, only me), the project, where the
  notes are kept (`MishkaAutomation.Knowledge.Systems`) and what belongs in it. Who and how long:
  who may add notes (a project's roles, for a project's memory), whether a note from a bot waits
  for a person, and how long a note is kept.

  ## Live

  Every change of a memory publishes `automation:knowledge_memory:<site_id>:changed`, which the
  cards follow. A note kept, moved, archived or brought back changes its memory's count of notes,
  so the cards follow the notes too (`also MishkaAutomation.KnowledgeNote`, `note_memories/1`)
  and read only the cards it touched again, in one read for a burst.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Knowledge.MemoryForm
  alias MishkaAutomation.Resources.Preparations.KnowledgeMemoryCards
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    read :cards do
      description "The memories of the person's own site they may read, the site's first, then the projects', the made ones and the person's own, each with its notes counted."
      prepare KnowledgeMemoryCards
      pagination offset?: true, countable: true, default_limit: 24, required?: false
    end

    read :master_cards do
      description "The same over every site, a page at a time: a master on All sites."
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
      prepare KnowledgeMemoryCards
      pagination offset?: true, countable: true, default_limit: 24, required?: false
    end
  end

  mishka_gervaz do
    form do
      identity do
        name :knowledge_memory
      end

      source do
        actions do
          create {:master_create, :create}
          read {:master_read, :read}
        end

        access :update, false
      end

      groups do
        group :what do
          fields [:site_id, :name, :kind, :project_id, :system, :holds]

          ui do
            columns 2
          end
        end

        group :who do
          fields [:writer_roles, :bot_notes_wait, :keep_days, :model]

          ui do
            columns 2
          end
        end
      end

      layout do
        mode :tabs
        navigation :free

        step :what do
          groups [:what]

          ui do
            label fn -> dgettext("mishka_gervaz", "What it is") end
          end
        end

        step :who do
          groups [:who]

          ui do
            label fn -> dgettext("mishka_gervaz", "Who and how long") end
          end
        end
      end

      fields do
        field :site_id, :relation do
          display_field :name
          search_field :name
          mode :search
          restricted true
          show_on :create

          ui do
            label &SiteField.label/0
          end
        end

        field :name, :text do
          required true
          max_length 40

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "Release notes") end
          end
        end

        field :kind, :choice_cards do
          default "project"
          options &MemoryForm.kind_options/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Who can read it") end
          end
        end

        field :project_id, :select do
          required true
          options &MemoryForm.project_options/1
          visible &MemoryForm.of_project?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Project") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a project") end
          end
        end

        field :system, :select do
          default "built_in"
          options &MemoryForm.system_options/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Where the notes are kept") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A plugin can add another system. It shows here after it is installed."
              )
            end
          end
        end

        field :holds, :textarea do
          max_length 200

          ui do
            span 2
            rows 2
            label fn -> dgettext("mishka_gervaz", "What belongs in it") end

            placeholder fn ->
              dgettext("mishka_gervaz", "What we shipped, when, and what changed for users.")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A bot reads this line to decide whether a new note fits."
              )
            end
          end
        end

        field :writer_roles, :multi_select do
          required true
          default ["publisher"]
          options &MemoryForm.writer_options/0
          visible &MemoryForm.of_project?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Who may add notes") end

            description fn ->
              dgettext("mishka_gervaz", "Reading follows the choice on the first tab.")
            end
          end
        end

        field :bot_notes_wait, :toggle do
          default true

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "A note from a bot waits for a person") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "Off: bots write straight into this memory. On: their notes show under \"Asking to be shared wider\"."
              )
            end
          end
        end

        field :keep_days, :select do
          options &MemoryForm.keep_options/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Keep a note for") end
            placeholder fn -> dgettext("mishka_gervaz", "As long as it is fresh") end
          end
        end

        field :model, :select do
          virtual true
          default "site"
          readonly true
          options &MemoryForm.model_options/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Model for embeddings") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Every memory of the site uses the site's model, set in Settings, Knowledge. A model of its own for one memory is not there yet."
              )
            end
          end
        end
      end

      presentation do
        debounce 300
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end

    table do
      identity do
        name :knowledge_memories
        route "/admin/dashboard/automation/knowledge"
        stream_name :knowledge_memories
      end

      source do
        actions do
          read {:master_cards, :cards}
          get {:master_read, :read}
        end

        preload do
          master [:site]
        end
      end

      columns do
        column :name do
          static true

          requires [
            :id,
            :site_id,
            :name,
            :kind,
            :origin,
            :system,
            :holds,
            :project_id,
            :owner_id,
            :notes_count,
            :pages_count,
            :inserted_at,
            :project,
            :owner
          ]

          label fn -> dgettext("mishka_gervaz", "Memory") end
        end
      end

      filters do
        filter :picked, :text do
          visible false
          apply fn query, _value, _assigns -> query end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:knowledge_memory"
        events ["changed"]
        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end

        also MishkaAutomation.KnowledgeNote do
          events ["changed"]
          rows &MishkaAutomation.Resources.Fragments.KnowledgeMemoryAdmin.note_memories/1
        end
      end

      pagination do
        type :load_more
        page_size 24
        max_page_size 48
      end

      url_sync do
        enabled true
        mode :read_only
        prefix "km"
        params [:filters]
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No memory yet"), icon: "book"

      error_state message: dgettext_noop("mishka_gervaz", "The memories could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.KnowledgeMemoryCards
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @back [:bring_back, :master_bring_back]

  @doc """
  The memories whose count of notes a note's change moves, for the cards to read again: the
  memory of a note kept or archived, both memories of a moved one, the memory of one brought
  back; none for an edit that stays where it is.
  """
  @spec note_memories(Ash.Notifier.Notification.t()) :: [String.t()]
  def note_memories(%{action: %{type: type}, data: %{memory_id: memory_id}})
      when type in [:create, :destroy],
      do: [memory_id]

  def note_memories(%{action: %{name: name}, data: %{memory_id: memory_id}}) when name in @back,
    do: [memory_id]

  def note_memories(%{data: %{memory_id: joined}, changeset: %{data: %{memory_id: left}}})
      when joined != left,
      do: [left, joined]

  def note_memories(_notification), do: []
end
