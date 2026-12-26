# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.BotHoldReason do
  @moduledoc "Lifting another person's hold on a team of bots needs a reason (`MishkaAutomation.BotHold`)."

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset

  @impl true
  def validate(%{data: %{by_id: by_id}} = changeset, _opts, %{actor: actor}) do
    own? = is_map(actor) and actor.id == by_id

    case own? or is_binary(Changeset.get_attribute(changeset, :lift_note)) do
      true -> :ok
      false -> {:error, field: :lift_note, message: gettext("Say why you lift another's hold.")}
    end
  end
end
