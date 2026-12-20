# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeCaptureRun do
  @moduledoc """
  The job of `MishkaAutomation.KnowledgeCapture :run`: runs its steps
  (`MishkaAutomation.Knowledge.Capture.run/2`) as the person the trigger loaded, outside a
  transaction, each step written and told by itself, then answers the capture as it ended. The
  action's own write changes nothing.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Knowledge.Capture

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      {:ok, ended} = Capture.run(changeset.data, context.actor)
      %{changeset | data: ended}
    end)
  end
end
