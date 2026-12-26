# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MasterNamed do
  @moduledoc """
  Refuses a record that names a master (an account of no site) when who writes it is none: a site's people never
  give a master something to answer for, and a master may take it themselves or give it to another. The master who
  looks at one site is one too (`MishkaCmsCore.Accounts.AdminSite.master?/1`), which `shared?: :master` of
  `MishkaCmsCore.Runtime.Resources.Validations.SameSiteReference` does not know, so it stands beside that one with
  `shared?: true`:

      validate {SameSiteReference, field: :owner_id, resource: User, label: "person", shared?: true,
                read_action: :related},
               before_action?: true

      validate {MasterNamed, field: :owner_id}, before_action?: true

  A master is refused with the sentence of an account of another site, so nobody learns whose id it is. The system, a
  call with no actor made with `authorize?: false`, may name one, and one already named stays. One read, only
  when the field changes and who writes is no master.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaCmsCore.Accounts.{AdminSite, User}

  @impl true
  def init(opts) do
    case is_atom(opts[:field]) and not is_nil(opts[:field]) do
      true -> {:ok, opts}
      false -> {:error, "MasterNamed needs :field"}
    end
  end

  @impl true
  def validate(changeset, opts, context) do
    field = opts[:field]

    with true <- Changeset.changing_attribute?(changeset, field),
         false <- may?(context),
         id when is_binary(id) <- Changeset.get_attribute(changeset, field),
         {:ok, %{site_id: nil}} <- Ash.get(User, id, action: :related, authorize?: false) do
      {:error,
       field: field,
       message:
         dgettext("errors", "That %{label} is not one this site can use.",
           label: dgettext("errors", "person")
         )}
    else
      _nobody_or_theirs -> :ok
    end
  end

  defp may?(%{actor: nil, authorize?: false}), do: true
  defp may?(%{actor: actor}), do: AdminSite.master?(actor)
end
