# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.Reason do
  @moduledoc """
  A person's reason, which a form gives back to the page that asked and writes nowhere: what
  `MishkaAutomation.Evals.Page.AnywayForm` and `WrongForm` share.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  actions do
    defaults [:read]

    create :give do
      accept [:reason]
      manual MishkaAutomation.Evals.Page.Reason.Give

      validate string_length(:reason, min: 5, max: 300),
        message: dgettext_noop("mishka_gervaz", "Say why, in 5 to 300 letters.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :reason, :string, public?: true, allow_nil?: false
  end
end

defmodule MishkaAutomation.Evals.Page.Reason.Give do
  @moduledoc "The manual create of `MishkaAutomation.Evals.Page.Reason`: the reason back, nothing written."
  use Ash.Resource.ManualCreate

  @impl true
  def create(changeset, _opts, _context) do
    reason = changeset |> Ash.Changeset.get_attribute(:reason) |> String.trim()
    {:ok, struct(changeset.resource, id: Ash.UUID.generate(), reason: reason)}
  end
end
