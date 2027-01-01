# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.LevelRequestTable do
  @moduledoc """
  The Requests tab of the Trust page (#168) of `MishkaAutomation.Wait` as a gervaz table: the open
  requests to go up one level (level cards), each with its workflow, its move, what we measured,
  the person checks it still needs and who asked when. Pressing a row opens its panel
  (`row do event "trust_open" end`, `MishkaAutomationWeb.Trust.Decide`).

  ## The read

  `:request_rows` reads one site's open level cards, `:master_request_rows` every site's (a master
  on All sites), a page at a time (20, then 20 more at each Load more), optionally of one workflow
  (`workflow_id`, the workflow's Trust tab). `MishkaAutomation.Resources.Preparations.RequestRows`
  selects only what a row draws (never a run's input) and loads each card's workflow with its
  `evidence`, so a page of rows is three queries whatever the site holds: the cards, then their
  workflows with what the gate measures, one grouped read each, for the rows of the page only, and
  the people who asked (`asked_by_text`), by their ids.

  `move` keeps the requests from one level (1, 2 or 3) and `find` those whose workflow's name has
  every word. `status` keeps one group of `MishkaAutomation.Trust.Checklist.group/1`: `:ready`,
  `:checks` or `:runs`, which the database tells from the evidence of each (`standing`), or
  `:closing`, the requests that close by themselves within
  `MishkaAutomation.Trust.Checklist.closing_days/0` days.

  The template (`MishkaAutomationWeb.Templates.TrustRequestRows`) draws the three filters as the
  Trust page's filter bar: `status` (`status/3`) and `move` (`move/3`) as chips with their counts,
  `find` as a search box. The page owns the address (`?status=`, `?move=`, `?find=`), which the
  table only reads (`url_sync` read-only, prefix `rq`), so a reload or Back keeps what it shows.

  Each chip says how many rows picking it shows: `status_counts/2` and `move_counts/2` are the
  filters' `counts`, read by gervaz after each load and each burst of changes, each under the
  other filters but not its own (`filter_counts`). One workflow's Trust tab (a fixed `workflow`)
  counts nothing.

  The ready ones come first (`ready_rank`): a card whose needed checks are all on record
  (`MishkaAutomation.Trust.Checklist.by_level/1` of the reader's site, the All sites rule for a
  master on All sites), then the oldest. What the runs measured is not part of the order (it
  would read every card's runs); the row's status says it.

  It is the first of the Wait's fragments, so its bypass for `:request_rows` is read before
  `MishkaAutomation.Resources.Fragments.RunRecordPolicies`, whose project check goes through a run
  a level card does not have, as `:level_requests`'s is.

  ## Live

  A level card publishes `automation:wait:level:changed` and `automation:wait:level:<site_id>:changed`
  when it opens, is answered, taken back or put on record (`level_card?/1` keeps every other wait
  off these topics), and the table follows them: a new request slides in, an answered one leaves.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource],
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaAutomation.Trust.Checklist
  alias MishkaAutomationWeb.Trust.Cells
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]

  actions do
    read :request_rows do
      description "One site's open requests to go up, the ready ones first, a page at a time: the Trust page's Requests."
      argument :workflow_id, :uuid
      argument :status, :atom, constraints: [one_of: [:ready, :checks, :runs, :closing]]
      argument :move, :integer, constraints: [min: 1, max: 3]
      argument :find, :string, constraints: [max_length: 120]
      filter expr(purpose == :level and state == :open)
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      prepare MishkaAutomation.Resources.Preparations.RequestRows
    end

    read :master_request_rows do
      description "Every site's open requests to go up, the ready ones first, a page at a time: a master on All sites."
      multitenancy :bypass
      argument :workflow_id, :uuid
      argument :status, :atom, constraints: [one_of: [:ready, :checks, :runs, :closing]]
      argument :move, :integer, constraints: [min: 1, max: 3]
      argument :find, :string, constraints: [max_length: 120]
      validate {TenantContext, require_master: true}
      filter expr(purpose == :level and state == :open)
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      prepare MishkaAutomation.Resources.Preparations.RequestRows
    end
  end

  policies do
    bypass action(:request_rows) do
      forbid_unless {AccessPermissions, permissions: @areas}
      authorize_if {ProjectRole, role: :viewer, through: [:workflow]}
    end
  end

  calculations do
    calculate :asked_by_text, :string, MishkaAutomation.Resources.Calculations.AskedByText do
      description "Who asked for it, as the reader may read them: their name, or \"A master\"."
    end

    calculate :ready_rank,
              :integer,
              expr(
                fragment(
                  "CASE WHEN jsonb_exists_all(COALESCE(? -> 'evidence', '{}'::jsonb), CASE COALESCE((? ->> 'to')::int, 0) WHEN 2 THEN ?::text[] WHEN 3 THEN ?::text[] ELSE ?::text[] END) THEN 0 ELSE 1 END",
                  decision,
                  decision,
                  ^arg(:two),
                  ^arg(:three),
                  ^arg(:four)
                )
              ) do
      argument :two, {:array, :string}, allow_nil?: false
      argument :three, {:array, :string}, allow_nil?: false
      argument :four, {:array, :string}, allow_nil?: false

      description "0 when every check its move needs is on record, else 1: the Requests table's order."
    end

    calculate :standing, :string, MishkaAutomation.Resources.Calculations.RequestStanding do
      argument :rules, :map, allow_nil?: false

      description "Where the request stands now, `ready`, `checks` or `runs`, under its site's rule (`MishkaAutomation.Trust.Checklist.rules/1`)."
    end
  end

  pub_sub do
    publish_all :create, ["level", [nil, :site_id], "changed"], filter: &__MODULE__.level_card?/1

    publish_all :update, ["level", [nil, :site_id], "changed"], filter: &__MODULE__.level_card?/1
  end

  mishka_gervaz do
    table do
      identity do
        name :trust_requests
        route "/admin/dashboard/automation/trust"
        stream_name :trust_requests
      end

      source do
        actions do
          read {:master_request_rows, :request_rows}
          get {:master_request_rows, :request_rows}
        end

        preload do
          master [:site]
        end
      end

      columns do
        column :workflow do
          static true
          requires [:id, :site_id, :decision, :workflow, :inserted_at]
          label fn -> dgettext("mishka_gervaz", "Workflow") end
          render &Cells.request_workflow/1

          ui do
            width "minmax(200px,2fr)"
          end
        end

        column :site do
          source {:site, :name}
          label fn -> dgettext("mishka_gervaz", "Site") end

          ui do
            type :site
          end
        end

        column :move do
          static true
          requires [:id, :site_id, :decision, :workflow]
          label fn -> dgettext("mishka_gervaz", "Move") end
          render &Cells.request_move/1
        end

        column :runs do
          static true
          requires [:id, :site_id, :decision, :workflow]
          label fn -> dgettext("mishka_gervaz", "Runs") end
          render &Cells.request_runs/1
        end

        column :in_a_row do
          static true
          requires [:id, :site_id, :decision, :workflow]
          label fn -> dgettext("mishka_gervaz", "In a row") end
          render &Cells.request_in_a_row/1
        end

        column :checks do
          static true
          requires [:id, :site_id, :decision, :workflow]
          label fn -> dgettext("mishka_gervaz", "Your checks") end
          render &Cells.request_checks/1
        end

        column :status do
          static true
          requires [:id, :site_id, :decision, :workflow]
          label fn -> dgettext("mishka_gervaz", "Status") end
          render &Cells.request_status/1

          ui do
            width "minmax(150px,1.2fr)"
          end
        end

        column :asked do
          static true
          requires [:id, :site_id, :decision, :until, :inserted_at]
          label fn -> dgettext("mishka_gervaz", "Asked by") end
          render &Cells.request_asked/1

          ui do
            width "minmax(140px,1.2fr)"
          end
        end
      end

      filters do
        filter :find, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :find, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
            placeholder fn -> dgettext("mishka_gervaz", "Search a workflow…") end
          end
        end

        filter :status, :text do
          apply &__MODULE__.status/3
          counts &__MODULE__.status_counts/2
        end

        filter :move, :text do
          apply &__MODULE__.move/3
          counts &__MODULE__.move_counts/2
        end

        filter :workflow, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :workflow_id, value)
          end
        end
      end

      row do
        event "trust_open"
        payload fn record -> %{id: record.id} end
      end

      hooks do
        on_realtime &__MODULE__.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:wait:level"
        events ["changed"]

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
        prefix "rq"
      end

      empty_state message: dgettext_noop("mishka_gervaz", "Nobody asks to go up"),
                  filtered_message: dgettext_noop("mishka_gervaz", "No request matches"),
                  icon: "check"

      error_state message: dgettext_noop("mishka_gervaz", "The requests could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.TrustRequestRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @statuses ~w(ready checks runs closing)
  @moves ~w(1 2 3)

  @doc """
  The Requests' hidden `status` filter, from the page's address (`?status=ready`): keeps one
  group (`ready`, `checks`, `runs`) or the requests that close soon (`closing`). Any other word
  keeps every request.
  """
  @spec status(Ash.Query.t(), String.t(), map()) :: Ash.Query.t()
  def status(query, value, _assigns) when value in @statuses,
    do: Ash.Query.set_argument(query, :status, String.to_existing_atom(value))

  def status(query, _value, _assigns), do: query

  @doc """
  The Requests' hidden `move` filter, from the page's address (`?move=2`): keeps the requests from
  that level. Any other value keeps every request.
  """
  @spec move(Ash.Query.t(), String.t(), map()) :: Ash.Query.t()
  def move(query, value, _assigns) when value in @moves,
    do: Ash.Query.set_argument(query, :move, String.to_integer(value))

  def move(query, _value, _assigns), do: query

  @doc """
  The counts of the `status` filter, read from `query` (the table's read without `status`):
  `%{"" => all, "ready" => …, "checks" => …, "runs" => …, "closing" => …}`, the groups from the
  workflows' evidence now (`standing`). One aggregate read whatever the site holds, and for a
  master on All sites one more, the sites with an open request, each measured by its own rule. A
  read that fails counts nothing.
  """
  @spec status_counts(Ash.Query.t(), map()) :: %{String.t() => non_neg_integer()}
  def status_counts(_query, %{filter_values: %{workflow: workflow}}) when is_binary(workflow),
    do: %{}

  def status_counts(query, %{current_user: user}) do
    soon = DateTime.add(DateTime.utc_now(), Checklist.closing_days(), :day)

    rules = Checklist.rules(query.tenant)

    groups =
      for group <- [:ready, :checks],
          do:
            {group, :count,
             query: Ash.Query.filter(query.resource, standing(rules: ^rules) == ^to_string(group))}

    closing =
      {:closing, :count,
       query: Ash.Query.filter(query.resource, not is_nil(until) and until <= ^soon)}

    query
    |> Ash.Query.unset([:sort, :load, :select])
    |> Ash.aggregate([{:all, :count}, closing | groups], actor: user)
    |> case do
      {:ok, %{all: all, ready: ready, checks: checks, closing: closing}} ->
        %{
          "" => all,
          "ready" => ready,
          "checks" => checks,
          "runs" => all - ready - checks,
          "closing" => closing
        }

      {:error, _error} ->
        %{}
    end
  end

  @doc """
  The counts of the `move` filter, read from `query` (the table's read without `move`):
  `%{"" => all, "1" => …, "2" => …, "3" => …}`, by the level each request moves from. One
  aggregate read (and the read of the evidence while a `status` group is kept). A read that
  fails counts nothing.
  """
  @spec move_counts(Ash.Query.t(), map()) :: %{String.t() => non_neg_integer()}
  def move_counts(_query, %{filter_values: %{workflow: workflow}}) when is_binary(workflow),
    do: %{}

  def move_counts(query, %{current_user: user}) do
    moves =
      for from <- 1..3 do
        {from, :count,
         query:
           Ash.Query.filter(
             query.resource,
             fragment("(? ->> 'from')::int", decision) == ^from
           )}
      end

    query
    |> Ash.Query.unset([:sort, :load, :select])
    |> Ash.aggregate([{:all, :count} | moves], actor: user)
    |> case do
      {:ok, counts} ->
        Map.new([{"", counts[:all] || 0} | Enum.map(1..3, &{to_string(&1), counts[&1] || 0})])

      {:error, _error} ->
        %{}
    end
  end

  @doc "Whether a wait's notification is a level card's: only those reach the Requests table's topics."
  @spec level_card?(Ash.Notifier.Notification.t()) :: boolean()
  def level_card?(%{data: %{purpose: :level}}), do: true
  def level_card?(_notification), do: false

  @doc """
  The Requests table's `on_realtime` hook: a card the table follows is handed on, and a new one
  past the first page waits for "Go to the top" (`MishkaAutomationWeb.Live.on_realtime/2`).
  """
  @spec on_realtime(Ash.Notifier.Notification.t(), Phoenix.LiveView.Socket.t()) ::
          {:halt | :cont, Phoenix.LiveView.Socket.t()}
  def on_realtime(%{data: %{purpose: :level}} = notification, socket),
    do: MishkaAutomationWeb.Live.on_realtime(notification, socket)

  def on_realtime(_notification, socket), do: {:halt, socket}
end
