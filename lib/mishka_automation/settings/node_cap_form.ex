# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.NodeCapForm do
  @moduledoc """
  "Memory runs at once on each server" in Settings, Memory runs (#142, ADR 0017): the cap a master
  keeps for every server (`MishkaAutomation.Memory.NodeCap`), empty for the app's ceiling. Only
  a master may save it (`MishkaAutomation.control_node_cap/2`, which keeps the change as a
  `MishkaAutomation.MemoryAction` row, a line of the activity log); anyone else is refused and
  nothing is kept. The answer carries the cap it had `before`, so the page's toast can
  offer Undo.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :memory_node_cap
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :node_at_once, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Memory runs at once on each server") end
            placeholder fn -> dgettext("mishka_gervaz", "The app's ceiling") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Every server holds at most this many memory runs in flight, of every site together; a start past it is refused with 429, or runs durable when its workflow says so. Empty takes the app's ceiling, which it never passes."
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
      accept [:node_at_once]
      manual MishkaAutomation.Settings.NodeCapForm.Save
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :node_at_once, :integer,
      public?: true,
      constraints: [min: 1, max: 1_000_000]

    attribute :before, :integer, public?: true
  end
end

defmodule MishkaAutomation.Settings.NodeCapForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Settings.NodeCapForm` for every server, as a master, through
  `MishkaAutomation.control_node_cap/2`, which keeps the change's line; a cap above the ceiling is
  refused. Anyone else is refused and nothing is saved.
  """
  use Ash.Resource.ManualCreate

  alias MishkaAutomation.Memory.NodeCap

  @impl true
  def create(changeset, _opts, %{actor: %{site_id: nil} = actor}) do
    cap = Ash.Changeset.get_attribute(changeset, :node_at_once)
    before = MishkaCmsCore.Settings.get(NodeCap.key(), nil)

    with :ok <- under(cap),
         {:ok, _line} <- MishkaAutomation.control_node_cap(cap, actor: actor) do
      {:ok,
       struct(changeset.resource, %{id: Ash.UUID.generate(), node_at_once: cap, before: before})}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp under(nil), do: :ok

  defp under(cap) do
    case cap <= NodeCap.ceiling() do
      true ->
        :ok

      false ->
        {:error,
         Ash.Error.Changes.InvalidAttribute.exception(
           field: :node_at_once,
           message: "must be at most %{max}, the app's ceiling",
           vars: [max: NodeCap.ceiling()]
         )}
    end
  end
end
