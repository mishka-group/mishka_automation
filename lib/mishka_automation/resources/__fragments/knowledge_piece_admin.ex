# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.KnowledgePieceAdmin do
  @moduledoc """
  The note page's half of `MishkaAutomation.KnowledgePiece` (#234, #236, design board Note): "Its
  pieces" on the Text tab, the pieces of one note in their order, each with its place, its first
  words, its size in tokens and whether it is embedded in the site's live space (`embedded`).

  The rows are what the person may read of the pieces of the site picked (the resource's own
  policies), kept to one note by the hidden `note` filter, which the page fixes. They are read a
  page at a time on a stream.

  ## Live

  A piece writes no broadcast of its own: its item is cut again (`automation:knowledge_item`) or
  a batch of its space is embedded (`automation:knowledge_space`). The note page follows both
  and reads the rows again (`gervaz_refresh`), so a piece turns from "embedding" to "done" while
  the page is open.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.System.Postgres

  mishka_gervaz do
    table do
      identity do
        name :knowledge_note_pieces
        route "/admin/dashboard/automation/knowledge"
        stream_name :knowledge_note_pieces
      end

      source do
        actions do
          read {:read, :read}
          get {:read, :read}
        end

        preload do
          always [:embedded]
        end
      end

      columns do
        column :place do
          static true
          requires [:id, :site_id, :item_id, :place, :text, :tokens]
          label fn -> dgettext("mishka_gervaz", "Piece") end
        end
      end

      filters do
        filter :note, :text do
          visible false

          apply fn query, value, _assigns ->
            query
            |> Postgres.of_note(value)
            |> Ash.Query.sort(place: :asc)
          end
        end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 100
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No pieces yet"), icon: "grid"

      error_state message: dgettext_noop("mishka_gervaz", "The pieces could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.KnowledgeNotePieces
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
