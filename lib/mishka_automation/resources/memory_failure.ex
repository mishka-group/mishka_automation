# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MemoryFailure do
  @moduledoc """
  "Last failures" on a memory workflow's "How it runs" panel (#142, ADR 0017): the failures this
  node kept of the workflow (`MishkaAutomation.Memory.Stats.failures/1`, the newest first, at most
  its `keep_failures`), each with when, the step, how it ended, why and the run's key (the caller's
  event id). It keeps nothing: its read (`Ash.DataLayer.Simple`) reads the ring in ETS, in the
  LiveView's own process (gervaz's `read_in_process`).

  The read takes the workflow's id (the table's hidden `workflow` filter) and reads the workflow
  as the actor first, so a person who may not see it reads nothing. A failure's input is kept
  only when the workflow says so (`keep_failure_input`), and is shown only to a person who may
  control the workflow's memory runs (its publisher or owner, or a master), since it is the
  caller's data. A node's ring is its own and is lost when it stops.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    primary_read_warning?: false

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Memory.Stats
  alias MishkaAutomationWeb.Workflow.MemoryPanel

  mishka_gervaz do
    table do
      identity do
        name :memory_failures
        route "/admin/dashboard/automation/workflows"
        stream_name :memory_failures
      end

      source do
        read_in_process true

        actions do
          read :read
          get :read
          destroy :read
        end
      end

      columns do
        column :at do
          static true
          requires [:id, :at, :outcome]
          label fn -> dgettext("mishka_gervaz", "When") end
          render &MemoryPanel.when_cell/1
        end

        column :step do
          static true
          requires [:step]
          label fn -> dgettext("mishka_gervaz", "Step") end
          render &MemoryPanel.step_cell/1
        end

        column :error do
          static true
          requires [:error, :key, :input]
          label fn -> dgettext("mishka_gervaz", "Why") end
          render &MemoryPanel.why_cell/1
        end
      end

      filters do
        filter :workflow, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :workflow_id, value)
          end
        end
      end

      pagination do
        type :load_more
        page_size 10
        max_page_size 50
      end

      url_sync do
        mode :read_only
        params [:filters]
        prefix "mf"
      end

      empty_state message:
                    dgettext_noop("mishka_gervaz", "No memory run of it failed on this server."),
                  icon: "check"

      error_state message: dgettext_noop("mishka_gervaz", "The failures could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "The failures this node kept of a memory workflow the actor may see."
      primary? true
      argument :workflow_id, :uuid

      pagination offset?: true,
                 required?: false,
                 countable: false,
                 default_limit: 10,
                 max_page_size: 50

      prepare fn query, context ->
        rows = __MODULE__.rows(Ash.Query.get_argument(query, :workflow_id), context.actor)
        Ash.DataLayer.Simple.set_data(query, rows)
      end
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    attribute :id, :string do
      primary_key? true
      allow_nil? false
      public? true
    end

    attribute :at, :utc_datetime_usec, public?: true
    attribute :outcome, :atom, public?: true
    attribute :step, :string, public?: true
    attribute :error, :string, public?: true
    attribute :key, :string, public?: true
    attribute :input, :map, public?: true
  end

  @doc """
  The failures of the workflow `workflow_id` this node kept, the newest first, for `actor`: none
  when the actor may not read the workflow, and each input only for one who may control it.
  """
  @spec rows(String.t() | nil, map() | nil) :: [struct()]
  def rows(nil, _actor), do: []
  def rows(_workflow_id, nil), do: []

  def rows(workflow_id, actor) do
    case Ash.get(MishkaAutomation.Workflow, workflow_id, action: :read_any, actor: actor) do
      {:ok, workflow} -> failures(workflow, actor)
      {:error, _none} -> []
    end
  end

  defp failures(workflow, actor) do
    inputs? = may_control?(workflow, actor)

    workflow.id
    |> Stats.failures()
    |> Enum.with_index()
    |> Enum.map(fn {failure, index} ->
      struct(__MODULE__,
        id: "#{workflow.id}-#{index}",
        at: failure.at,
        outcome: failure.outcome,
        step: failure.step && to_string(failure.step),
        error: error(failure.error),
        key: failure.key && to_string(failure.key),
        input: if(inputs?, do: failure.input)
      )
    end)
  end

  defp may_control?(workflow, actor),
    do:
      Ash.can?(
        {workflow, MishkaAutomation.Scope.action(actor, :control_memory)},
        actor,
        tenant: if(actor.site_id, do: workflow.site_id)
      )

  defp error(nil), do: nil
  defp error(%{message: message}) when is_binary(message), do: message
  defp error(%{"message" => message}) when is_binary(message), do: message
  defp error(message) when is_binary(message), do: message
  defp error(other), do: inspect(other, limit: 5)
end
