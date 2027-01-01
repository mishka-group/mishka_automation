# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.KnowledgeCaptureAdmin do
  @moduledoc """
  The Knowledge page's half of `MishkaAutomation.KnowledgeCapture` (#237): "Captured today", the
  person's own captures of today, the last first, four at a time, each with its source, its
  title, how far it got ("Embedding 6 of 9", "Asks: share with the site?") and when. A row opens
  its note.

  ## Live

  Every capture's write publishes `automation:knowledge_capture:<site_id>:changed`, which the
  list follows, so a step reached shows at once; the page reads the list again when a note's item
  or the site's space moves, so the embedding counts up. A capture placed for the whole site waits
  on its share request, so the rows follow those requests too (`share_captures/1`): asked,
  approved, kept narrow or taken back, its pill says so with no reload.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  mishka_gervaz do
    table do
      identity do
        name :knowledge_captured_today
        route "/admin/dashboard/automation/knowledge"
        stream_name :knowledge_captured_today
      end

      source do
        actions do
          read {:master_today, :today}
          get {:master_read, :read}
        end

        preload do
          master [:site]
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
          (is_nil(user.site_id) or record.site_id == user.site_id) and record.by_id == user.id
        end

        also MishkaAutomation.KnowledgeShareRequest do
          events ["changed"]
          rows &MishkaAutomation.Resources.Fragments.KnowledgeCaptureAdmin.share_captures/1
        end

        also MishkaAutomation.KnowledgeNote do
          events ["changed"]
          rows &MishkaAutomation.Resources.Fragments.KnowledgeCaptureAdmin.note_captures/1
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

  @doc """
  The captures whose pill a share request's change moves, for "Captured today" to read again: the
  captures of the request's note, in one read of their ids.
  """
  @spec share_captures(Ash.Notifier.Notification.t()) :: [String.t()]
  def share_captures(%{data: %{note_id: note_id, site_id: site_id}}) when is_binary(note_id),
    do: captures_of(note_id, site_id)

  def share_captures(_notification), do: []

  @life [:archive, :master_archive, :bring_back, :master_bring_back]

  @doc "The captures of a note that was archived or brought back, as `share_captures/1`; no read for another change."
  @spec note_captures(Ash.Notifier.Notification.t()) :: [String.t()]
  def note_captures(%{action: %{name: name}, data: %{id: note_id, site_id: site_id}})
      when name in @life,
      do: captures_of(note_id, site_id)

  def note_captures(_notification), do: []

  defp captures_of(note_id, site_id) do
    MishkaAutomation.KnowledgeCapture
    |> Ash.Query.filter(note_id == ^note_id)
    |> Ash.Query.select([:id])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.map(& &1.id)
  end
end
