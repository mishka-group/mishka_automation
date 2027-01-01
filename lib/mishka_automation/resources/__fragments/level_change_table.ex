# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.LevelChangeTable do
  @moduledoc """
  The History tab of the Trust page (#168) of `MishkaAutomation.LevelChange` as a gervaz table:
  every raise, drop, refusal, answer taken back, request closed, request expired and rule changed (a
  workflow's or the site's own), the newest first, each with its workflow, its move, why and by whom, and when in the site's time zone. One
  workflow's Trust tab draws the same table kept to it (the hidden `workflow` filter, fixed by the
  mount's `fixed_filters`, so no "Clear filters" drops it) in its view `:one_workflow`, without the
  Site column.

  ## The read

  `:history` reads one site's entries, `:master_history` every site's (a master on All sites), a
  page at a time, never the level a workflow was made at. `of_kind` keeps one kind (`raised`,
  `dropped`, `refused`, `undone`, `closed`, `expired`; a kind the ledger does not keep reads
  nothing), `q` finds the words in the workflow's name, the reason or who
  (`MishkaAutomation.Resources.Preparations.LedgerSearch`, which also orders them) and
  `workflow_id` keeps one workflow's, and `alone` with `since` the drops nobody made since then.
  `MishkaAutomation.Resources.Preparations.HistoryRows` loads the workflow's name and who.

  The table draws Search and the kind filter; an address with `?q=`, `?kind=` or the hidden
  `?by_itself=today` (the Overview's "dropped" number, `by_itself/3`) opens it with them
  (`url_sync` only reads it), and each change is told to the page (`on_filter/2`), so the export
  of the history takes the same filters.

  ## Live

  An entry publishes `automation:level_change:created` and
  `automation:level_change:<site_id>:created` once it is written, after the action that changed
  the level commits, and the table follows them: a new entry slides in at the top, or waits for
  "Go to the top" past the first page (`MishkaAutomationWeb.Live.on_realtime/2`).
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource],
    notifiers: [Ash.Notifier.PubSub]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Trust.Cells
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @kinds ~w(raised dropped refused undone closed expired rule)

  # What the first and the last column read, in both views.
  @what [
    :id,
    :site_id,
    :kind,
    :from,
    :level,
    :until,
    :anyway,
    :workflow_id,
    :workflow,
    :workflow_name,
    :evidence
  ]
  @at [:id, :site_id, :inserted_at, :kind, :by_id, :workflow_id, :evidence]

  actions do
    read :history do
      description "One site's level history, the newest first, a page at a time, kept by kind and workflow and found by words: the Trust page's History."
      argument :of_kind, :string, constraints: [max_length: 20]
      argument :q, :string, constraints: [max_length: 120]
      argument :workflow_id, :uuid
      argument :alone, :boolean
      argument :since, :utc_datetime_usec
      filter expr(kind != :created)

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false

      prepare MishkaAutomation.Resources.Preparations.LedgerSearch
      prepare MishkaAutomation.Resources.Preparations.HistoryRows
    end

    read :master_history do
      description "Every site's level history, the newest first, a page at a time: a master on All sites."
      multitenancy :bypass
      argument :of_kind, :string, constraints: [max_length: 20]
      argument :q, :string, constraints: [max_length: 120]
      argument :workflow_id, :uuid
      argument :alone, :boolean
      argument :since, :utc_datetime_usec
      validate {TenantContext, require_master: true}
      filter expr(kind != :created)

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false

      prepare MishkaAutomation.Resources.Preparations.LedgerSearch
      prepare MishkaAutomation.Resources.Preparations.HistoryRows
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:level_change"

    publish_all :create, [[nil, :site_id], "created"]
  end

  mishka_gervaz do
    table do
      identity do
        name :trust_history
        route "/admin/dashboard/automation/trust"
        stream_name :trust_history
      end

      source do
        actions do
          read {:master_history, :history}
          get {:master_history, :history}
        end

        preload do
          master [:site]
        end
      end

      columns do
        column :what do
          static true
          requires @what
          label fn -> dgettext("mishka_gervaz", "What happened") end
          render &Cells.history_what/1

          ui do
            width "minmax(220px,2fr)"
          end
        end

        column :site do
          source {:site, :name}
          label fn -> dgettext("mishka_gervaz", "Site") end

          ui do
            type :site
          end
        end

        column :why do
          static true
          requires [:id, :kind, :from, :level, :reason, :anyway, :by_id, :by_text, :by, :evidence]
          label fn -> dgettext("mishka_gervaz", "Why, and who") end
          render &Cells.history_why/2

          ui do
            width "minmax(220px,2fr)"
          end
        end

        column :inserted_at do
          static true
          requires @at
          label fn -> dgettext("mishka_gervaz", "When") end
          render &Cells.history_when/2

          ui do
            width "130px"
          end
        end
      end

      view :one_workflow do
        columns do
          column :what do
            static true
            requires @what
            label fn -> dgettext("mishka_gervaz", "What happened") end
            render &Cells.history_what/1

            ui do
              width "minmax(220px,2fr)"
            end
          end

          column :why do
            static true

            requires [
              :id,
              :kind,
              :from,
              :level,
              :reason,
              :anyway,
              :by_id,
              :by_text,
              :by,
              :evidence
            ]

            label fn -> dgettext("mishka_gervaz", "Why, and who") end
            render &Cells.history_why/2

            ui do
              width "minmax(220px,2fr)"
            end
          end

          column :inserted_at do
            static true
            requires @at
            label fn -> dgettext("mishka_gervaz", "When") end
            render &Cells.history_when/2

            ui do
              width "130px"
            end
          end
        end
      end

      filters do
        filter :q, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :q, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end

            placeholder fn ->
              dgettext("mishka_gervaz", "A workflow, a reason or a person…")
            end
          end
        end

        filter :kind, :select do
          options &MishkaAutomationWeb.Trust.Cells.kind_options/0
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :of_kind, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "What happened") end
            prompt dgettext_noop("mishka_gervaz", "Everything")
          end
        end

        filter :by_itself, :text do
          visible false
          apply &__MODULE__.by_itself/3
        end

        filter :workflow, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :workflow_id, value)
          end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
        on_filter &__MODULE__.on_filter/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:level_change"
        events ["created"]

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50
      end

      events do
        relation_filter MishkaAutomationWeb.PageFilters
      end

      url_sync do
        mode :read_only
        params [:filters]
        prefix "lc"
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No level changed yet"),
                  filtered_message:
                    dgettext_noop("mishka_gervaz", "Nothing in the history matches"),
                  icon: "clock"

      error_state message: dgettext_noop("mishka_gervaz", "The history could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.TrustHistoryRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @doc "The kinds of entry the History tab keeps to, in its filter's order."
  @spec kinds() :: [String.t()]
  def kinds, do: @kinds

  @doc """
  Keeps History to the drops nobody made since the start of `period` in the reader's site zone
  (`"today"`, `"this_month"`, as `MishkaAutomation.Run.List.since/3` reads them): the hidden
  `by_itself` filter the Overview's "dropped" number opens History with, so the page shows exactly
  what the number counts. Any other word keeps every entry.
  """
  @spec by_itself(Ash.Query.t(), String.t(), map()) :: Ash.Query.t()
  def by_itself(query, period, assigns) when period in ["today", "this_month"] do
    zone = MishkaAutomation.Run.List.zone(assigns.current_user.site_id)
    since = MishkaAutomation.Run.List.since(period, DateTime.utc_now(), zone)
    Ash.Query.set_arguments(query, %{alone: true, since: since})
  end

  def by_itself(query, _period, _assigns), do: query

  @doc """
  Tells the page the History's Search, site and kind as the reader set them,
  `{:trust_history_filter, %{q:, site:, kind:, by_itself:}}`, so Export writes what the table shows.
  """
  @spec on_filter(map(), Phoenix.LiveView.Socket.t()) :: {:cont, Phoenix.LiveView.Socket.t()}
  def on_filter(values, socket) do
    send(self(), {:trust_history_filter, Map.take(values, [:q, :site, :kind, :by_itself])})
    {:cont, socket}
  end
end
