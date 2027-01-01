# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.KnowledgeNoteAdmin do
  @moduledoc """
  The Knowledge pages' half of `MishkaAutomation.KnowledgeNote` (#233, #234): the Notes cards of
  Knowledge and the "Add a note" form.

  ## The read

  `:board` reads the notes of the person's own site they may read (the resource's policies, so
  another site's or another person's own never shows), the last changed first. Its arguments are
  the page's filters: `memory_id` (a memory card), `scope` (a ring), `kind` (`"art"` is an
  article or a web page, then `"chat"`, `"file"`, `"les"`), `by` (who added it) and `run` (the
  notes that run read, a run's "What it read"). The page asks
  for eight, then four more at each "Show 4 more" (its `per`, at most 48). `:master_board` is the
  same over every site, for a master on All sites.

  ## The forms

  "Add a note" runs `:add` in two tabs, What (the kind, the text, the title, the tags split with
  commas, when it goes old by itself) and Where (the memory, and for a project's memory how far
  it reaches and the workflow). A link and a file come with capture (stage 8, #237), so their
  segments are off. "Edit the note" is its own form (`MishkaAutomation.Knowledge.Page.EditForm`).

  ## Live

  Every change of a note publishes `automation:knowledge_note:<site_id>:changed`, which the cards
  follow: a new note slides in, a changed one is drawn again, an archived one leaves.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Knowledge.{NoteForm, NoteScope}
  alias MishkaAutomation.Resources.Preparations.KnowledgeNoteBoard
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    read :board do
      description "The notes of the person's own site they may read, the last changed first, a page at a time, kept to a memory, a scope, a kind, the person who added them or a run that read them when those are named."
      argument :memory_id, :uuid
      argument :scope, :atom, constraints: [one_of: NoteScope.scopes()]
      argument :kind, :string, constraints: [max_length: 10]
      argument :by, :uuid
      argument :run, :uuid

      prepare KnowledgeNoteBoard

      pagination offset?: true,
                 countable: true,
                 default_limit: 8,
                 max_page_size: 48,
                 required?: false
    end

    read :master_board do
      description "The same over every site, a page at a time: a master on All sites."
      multitenancy :bypass_all
      argument :memory_id, :uuid
      argument :scope, :atom, constraints: [one_of: NoteScope.scopes()]
      argument :kind, :string, constraints: [max_length: 10]
      argument :by, :uuid
      argument :run, :uuid
      validate {TenantContext, require_master: true}
      prepare KnowledgeNoteBoard

      pagination offset?: true,
                 countable: true,
                 default_limit: 8,
                 max_page_size: 48,
                 required?: false
    end

    read :master_with_archived do
      description "One note of any site a master may read, an archived one too."
      get? true
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
    end
  end

  mishka_gervaz do
    form do
      identity do
        name :knowledge_note
      end

      source do
        actions do
          create {:master_add, :add}
          read {:master_with_archived, :with_archived}
        end

        access :update, false
      end

      groups do
        group :what do
          fields [:site_id, :kind, :link, :again, :media_id, :text, :title, :tag_line, :old_after]

          ui do
            columns 2
          end
        end

        group :where do
          fields [:memory_id, :reach, :workflow_id]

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
            label fn -> dgettext("mishka_gervaz", "What") end
          end
        end

        step :where do
          groups [:where]

          ui do
            label fn -> dgettext("mishka_gervaz", "Where") end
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

        field :kind, :segmented do
          default "article"
          options &NoteForm.kind_options/0
          marks_dirty false

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What do you have?") end
          end
        end

        field :link, :text do
          virtual true
          required true
          max_length 2000
          visible &NoteForm.link?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Link") end
            placeholder fn -> dgettext("mishka_gervaz", "https://") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It is fetched once when you save. A page that changes later does not change the note."
              )
            end
          end
        end

        field :again, :toggle do
          virtual true
          visible &NoteForm.link?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Keep another copy") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "When the memory keeps this link already, save it again as a new note."
              )
            end
          end
        end

        field :media_id, :relation do
          virtual true
          required true
          resource MishkaCmsCore.Runtime.Media
          display_field :name
          search_field :name
          mode :search
          load &MishkaAutomation.Knowledge.Page.CaptureForm.files/2
          visible &NoteForm.file?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "File") end

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "Choose a file from the media library (PDF, text, Markdown, CSV)"
              )
            end
          end
        end

        field :text, :textarea do
          virtual true
          required true
          max_length 20_000
          visible &NoteForm.written?/1

          ui do
            span 2
            rows 5
            label fn -> dgettext("mishka_gervaz", "Text") end
            placeholder fn -> dgettext("mishka_gervaz", "Paste the text to keep.") end
          end
        end

        field :title, :text do
          required true
          max_length 90

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Title") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Multi-site: one install, many domains")
            end

            description fn ->
              dgettext("mishka_gervaz", "Shown in search results and in the run record.")
            end
          end
        end

        field :tag_line, :text do
          virtual true
          max_length 300

          ui do
            label fn -> dgettext("mishka_gervaz", "Tags") end
            placeholder "cms, tenancy"

            description fn ->
              dgettext("mishka_gervaz", "Split with commas. The capture steps add more.")
            end
          end
        end

        field :old_after, :select do
          virtual true
          default "never"
          options &NoteForm.old_after_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "It goes old by itself") end

            description fn ->
              dgettext("mishka_gervaz", "For facts that age, like prices.")
            end
          end
        end

        field :memory_id, :choice_cards do
          required true
          options &NoteForm.add_options/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Memory") end
          end
        end

        field :reach, :select do
          virtual true
          default "project"
          options &NoteForm.reach_options/0
          visible &NoteForm.project_memory?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "How far it reaches") end
          end
        end

        field :workflow_id, :select do
          options &NoteForm.workflow_options/1
          visible &NoteForm.one_workflow?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Workflow") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a workflow") end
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
        name :knowledge_notes
        route "/admin/dashboard/automation/knowledge"
        stream_name :knowledge_notes
      end

      source do
        actions do
          read {:master_board, :board}
          get {:master_with_archived, :with_archived}
        end

        preload do
          master [:site]
        end

        archive do
          enabled false
        end
      end

      columns do
        column :title do
          static true

          requires [
            :id,
            :site_id,
            :title,
            :kind,
            :state,
            :scope,
            :source,
            :summary,
            :tags,
            :memory_id,
            :step_id,
            :runs_read,
            :finds,
            :inserted_at,
            :updated_at,
            :memory,
            :project,
            :workflow
          ]

          label fn -> dgettext("mishka_gervaz", "Note") end
        end
      end

      filters do
        filter :mem, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :memory_id, value)
          end
        end

        filter :scope, :text do
          visible false
          apply fn query, value, _assigns -> NoteForm.scoped(query, value) end
        end

        filter :kind, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :kind, value) end
        end

        filter :by, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :by, value) end
        end

        filter :run, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :run, value) end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:knowledge_note"
        events ["changed"]
        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 8
        max_page_size 48
      end

      url_sync do
        enabled true
        mode :read_only
        prefix "kn"
        params [:filters, :page_size]
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No note here"), icon: "book"

      error_state message: dgettext_noop("mishka_gervaz", "The notes could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.KnowledgeNoteCards
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
