# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.DeliverTargets do
  @moduledoc """
  A new alert (`MishkaAutomation.Alert`) names only targets delivered now
  (`MishkaAutomation.Alert.Deliver.targets/2`): the bell, a decision card, or a target an
  installed plugin adds for the alert's site and its person. Any other, a forged one or one whose
  plugin was removed while the form was open, is refused with a sentence that names it, so the alert
  is never saved with a way that tells nobody, or into a room its person may not see. No query for the
  bell and a card alone.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Alert.Deliver

  @impl true
  def init(opts), do: {:ok, opts}

  @impl true
  def validate(changeset, _opts, %{actor: actor}) do
    site_id = Ash.Changeset.get_attribute(changeset, :site_id) || changeset.tenant

    missing =
      changeset
      |> Ash.Changeset.get_attribute(:deliver)
      |> List.wrap()
      |> Deliver.needs_plugin(site_id, actor)

    case missing do
      [] ->
        :ok

      [_ | _] ->
        {:error,
         field: :deliver,
         message:
           plain(
             "default",
             gettext_noop(
               ".input {$count :number}\n.match $count\none {{Nothing delivers {$targets} now: no installed plugin adds it.}}\n* {{Nothing delivers {$targets} now: no installed plugin adds them.}}"
             ),
             targets: Enum.join(missing, ", "),
             count: length(missing)
           )}
    end
  end
end
