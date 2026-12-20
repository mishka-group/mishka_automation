# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.KnowledgeCaptureAdmin do
  @moduledoc """
  The Knowledge page's half of `MishkaAutomation.KnowledgeCapture` (#237): "Captured today", the
  person's own captures of today (UTC), the last first, four at a time, each with its source, its
  title, how far it got ("Embedding 6 of 9", "Asks: share with the site?") and when. A row opens
  its note.

  ## Live

  Every capture's write publishes `automation:knowledge_capture:<site_id>:changed`, which the
  list follows, so a step reached shows at once; the page reads the list again when a note's item
  or the site's space moves, so the embedding counts up.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    table do
      identity do
        name :knowledge_captured_today
        route "/admin/dashboard/automation/knowledge"
        stream_name :knowledge_captured_today
      end

      source do
        actions do
          read {:today, :today}
          get {:read, :read}
        end
      end

      columns do
        column :title do
          static true

          requires [
            :id,
            :site_id,
            :by_id,
            :source,
            :kind,
            :title,
            :state,
            :steps,
            :place,
            :note_id,
            :inserted_at
          ]

          label fn -> dgettext("mishka_gervaz", "Captured today") end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:knowledge_capture"
        events ["changed"]

        visible fn record, user ->
          record.site_id == user.site_id and record.by_id == user.id
        end
      end

      pagination do
        type :load_more
        page_size 4
        max_page_size 40
      end

      empty_state message: dgettext_noop("mishka_gervaz", "Nothing captured today"), icon: "book"

      error_state message: dgettext_noop("mishka_gervaz", "The captures could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.KnowledgeCapturedToday
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
