# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.Answer do
  @moduledoc """
  The create of a form-only resource whose answer a page acts on (a bulk window's form, the
  Settings page's site): the checked attributes, kept nowhere. The page hears them as
  `{:form_saved, :create, answer}` and does the work itself.
  """
  use Ash.Resource.ManualCreate

  @impl true
  def create(changeset, _opts, _context), do: Ash.Changeset.apply_attributes(changeset)
end
