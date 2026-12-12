# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.DeliverTargets do
  @moduledoc """
  A new alert (`MishkaAutomation.Alert`) names only targets delivered now
  (`MishkaAutomation.Alert.Deliver.targets/0`): the bell, a decision card, or a target an
  installed plugin adds. Any other, a forged one or one whose plugin was removed while the form
  was open, is refused with a sentence that names it, so the alert is never saved with a way that
  tells nobody. No query: the targets are read from the installer's registry.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Alert.Deliver

  @impl true
  def init(opts), do: {:ok, opts}

  @impl true
  def validate(changeset, _opts, _context) do
    missing =
      changeset
      |> Ash.Changeset.get_attribute(:deliver)
      |> List.wrap()
      |> Deliver.needs_plugin()

    case missing do
      [] ->
        :ok

      [_ | _] ->
        {:error,
         field: :deliver,
         message:
           ngettext(
             "Nothing delivers %{targets} now: no installed plugin adds it.",
             "Nothing delivers %{targets} now: no installed plugin adds them.",
             length(missing),
             targets: Enum.join(missing, ", ")
           )}
    end
  end
end
