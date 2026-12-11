# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Page.MemoryCapForm do
  @moduledoc """
  "At most at once in memory" on a workflow's "How it runs" panel (#142, ADR 0017): the most of its
  memory runs in flight at once on a node, empty for the site's limit, which holds it too. It keeps
  nothing of its own: `:save` changes the workflow's `memory_at_once` through its
  `:control_memory` (`:master_control_memory` for a master, `MishkaAutomation.Scope`), as the person,
  which keeps the press as a `MishkaAutomation.MemoryAction` row. The answer carries the cap it had
  `before`, so the page's toast can offer Undo.

  The panel opens it with `defaults`: `workflow_id` and `memory_at_once` (the cap now, nil for the
  site's).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :memory_cap
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :workflow_id, :hidden

        field :memory_at_once, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "At most at once in memory") end
            placeholder fn -> dgettext("mishka_gervaz", "The site's limit") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "On each server. Empty takes the site's limit, which holds it too. A start past it is refused with 429, or runs durable when it says to."
              )
            end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:workflow_id, :memory_at_once]
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true

    attribute :memory_at_once, :integer,
      public?: true,
      constraints: [min: 1, max: 100_000]

    attribute :before, :integer, public?: true
  end

  defmodule Save do
    @moduledoc "Changes the workflow's `memory_at_once` through its `:control_memory`, as the person."
    use Ash.Resource.ManualCreate

    @impl true
    def create(changeset, _opts, context) do
      id = Ash.Changeset.get_attribute(changeset, :workflow_id)
      cap = Ash.Changeset.get_attribute(changeset, :memory_at_once)

      with {:ok, workflow} <-
             Ash.get(MishkaAutomation.Workflow, id, action: :read_any, actor: context.actor),
           {:ok, saved} <-
             MishkaAutomation.Scope.update(
               workflow,
               :control_memory,
               %{memory_at_once: cap},
               context.actor
             ) do
        {:ok,
         struct(changeset.resource, %{
           id: Ash.UUID.generate(),
           workflow_id: id,
           memory_at_once: saved.memory_at_once,
           before: workflow.memory_at_once
         })}
      end
    end
  end
end
