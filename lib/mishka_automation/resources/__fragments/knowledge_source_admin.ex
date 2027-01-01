# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.KnowledgeSourceAdmin do
  @moduledoc """
  The Knowledge page's half of `MishkaAutomation.KnowledgeSource` (#238, design board Knowledge):
  "Sources that capture by themselves" and the "Add a source" form.

  ## The form

  "Add a source" runs `:add` (`:master_add` for a master on All sites), and the drawer's Edit runs
  `:edit` on the same form. What is it (a site to crawl, a feed, a folder of files, a chat room, and a plugin's
  own: `MishkaAutomation.Knowledge.SourceForm.kind_options/0`), its address (a crawl and a feed),
  when it is read, how far a crawl follows links, its folder, its room with what is kept and from whom, the memory its notes go to, at most
  how many notes a day, and whether it holds back what looks private.

  ## The list

  `:list` reads the site's sources that are not removed, each with its memory's name, drawn by
  `MishkaAutomationWeb.Templates.KnowledgeSourceRows`: its name, when it is read and what it last
  kept, and its switch.

  ## Live

  Every change of a source publishes `automation:knowledge_source:<site_id>:changed`, which the
  rows follow: a source added slides in, a run's answer shows at once, a removed one leaves (its
  `archived_at` is set, which a gervaz table takes as leaving the active rows) and comes back on
  Undo.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Knowledge.SourceForm

  mishka_gervaz do
    form do
      identity do
        name :knowledge_source
      end

      source do
        actions do
          create {:master_add, :add}
          update {:edit, :edit}
          read {:read, :read}
        end
      end

      groups do
        group :what do
          fields [
            :site_id,
            :kind,
            :address,
            :room_id,
            :keeps,
            :whose,
            :every,
            :depth,
            :folder_id,
            :memory_id,
            :cap,
            :hold_private
          ]

          ui do
            columns 2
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

        field :kind, :choice_cards do
          default "feed"
          options &SourceForm.kind_options/0
          show_on :create
          marks_dirty false

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What is it?") end
          end
        end

        field :address, :text do
          required true
          max_length 2000
          visible &SourceForm.addressed?/1
          show_on :create

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Address") end
            placeholder fn -> dgettext("mishka_gervaz", "https://docs.example.com") end
          end
        end

        field :room_id, :select do
          required true
          mode :search
          page_size 15
          options &SourceForm.room_options/1
          visible &SourceForm.room?/1
          show_on :create

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Room") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the rooms by name") end

            empty_text fn ->
              dgettext("mishka_gervaz", "No team and no bot lives in a room of a chat yet.")
            end

            no_match_text fn -> dgettext("mishka_gervaz", "No room has this name.") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only rooms where a team or a bot lives. The bot first tells the room what is kept. Nothing written before that is."
              )
            end
          end
        end

        field :keeps, :select do
          default "marked"
          options &SourceForm.keeps_options/0
          visible &SourceForm.room?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "What is kept") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Changed later, the room is told again. Which messages the bot hears is set where the chat is connected."
              )
            end
          end
        end

        field :whose, :select do
          default "linked"
          options &SourceForm.whose_options/0
          visible &SourceForm.room?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "From whom") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "In a room anybody can join, what a stranger writes would be found as your own notes."
              )
            end
          end
        end

        field :every, :select do
          default "night"
          options &SourceForm.every_options/0
          visible &SourceForm.timed?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Read it") end
          end
        end

        field :depth, :select do
          default "near"
          options &SourceForm.depth_options/0
          visible &SourceForm.crawl?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Follow links") end
          end
        end

        field :folder_id, :select do
          required true
          options &SourceForm.folder_options/1
          visible &SourceForm.folder?/1
          show_on :create

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Folder") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a folder of the media library") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "PDF, text, Markdown and spreadsheets. At most 20 MB a file."
              )
            end
          end
        end

        field :memory_id, :select do
          required true
          options &SourceForm.memory_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Put the notes in") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a memory") end
          end
        end

        field :cap, :number do
          required true
          default 40

          ui do
            label fn -> dgettext("mishka_gervaz", "At most, notes a day") end
            placeholder fn -> dgettext("mishka_gervaz", "40") end

            description fn ->
              dgettext("mishka_gervaz", "More than this waits for the next day.")
            end
          end
        end

        field :hold_private, :toggle do
          default true

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Hold back what looks private") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "A note with a name, a phone number or a key waits for a person instead of being saved."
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

    table do
      identity do
        name :knowledge_sources
        route "/admin/dashboard/automation/knowledge"
        stream_name :knowledge_sources
      end

      source do
        actions do
          read {:list, :list}
          get {:read, :read}
        end
      end

      columns do
        column :name do
          static true

          requires [
            :id,
            :site_id,
            :kind,
            :name,
            :every,
            :on,
            :state,
            :last_run,
            :last_run_at,
            :memory_id,
            :archived_at,
            :inserted_at,
            :memory_name
          ]

          label fn -> dgettext("mishka_gervaz", "Source") end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:knowledge_source"
        events ["changed"]
        visible fn record, user -> record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 8
        max_page_size 50
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No source captures by itself yet"),
                  icon: "link"

      error_state message: dgettext_noop("mishka_gervaz", "The sources could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.KnowledgeSourceRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
