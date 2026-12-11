# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PickersTest do
  @moduledoc """
  The people pickers that offer the person on the page and the masters
  (`MishkaAutomationWeb.Pickers.people/2`, `MishkaAutomation.Builder.AskSetup.people/2`) read
  `MishkaCmsCore.Accounts.User`'s `:picker_read`, which no tenant narrows: `:read` with the form's
  site as its tenant leaves out every master (they belong to no site), so a master picked in a
  form of one site showed as a raw id.
  """
  use ExUnit.Case, async: true

  alias MishkaGervaz.Resource.Info.Form

  @offer_masters [
    &MishkaAutomationWeb.Pickers.people/2,
    &MishkaAutomation.Builder.AskSetup.people/2
  ]

  test "every picker that offers masters reads past the tenant" do
    pickers =
      for resource <- Ash.Domain.Info.resources(MishkaAutomation),
          field <- Form.fields(resource),
          Map.get(field, :load) in @offer_masters,
          do: {resource, field.name, field.load_action}

    assert Enum.any?(pickers, &match?({MishkaAutomation.Alert, :people, _action}, &1))
    assert Enum.reject(pickers, &match?({_resource, _name, :picker_read}, &1)) == []
  end
end
