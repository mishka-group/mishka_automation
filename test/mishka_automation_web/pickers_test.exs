# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PickersTest do
  @moduledoc """
  The people pickers that offer the person on the page and the masters
  (`MishkaAutomationWeb.Pickers.people/2`, `MishkaAutomation.Builder.AskSetup.people/2`) read
  `MishkaCmsCore.Accounts.User`'s `:picker_read`, which no tenant narrows: `:read` with the form's
  site as its tenant leaves out every master (they belong to no site), so a master picked in a
  form of one site showed as a raw id. Each says a person by `MishkaAutomationWeb.Pickers.person_label/2`.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Pickers
  alias MishkaGervaz.Resource.Info.Form

  @offer_masters [
    &Pickers.people/2,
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

  describe "person_label/2" do
    @masters [
      %{id: "a", site_id: nil, email: "master@one.test", first_name: "Master", last_name: nil},
      %{id: "b", site_id: nil, email: "master@two.test", first_name: "Master", last_name: nil}
    ]

    test "tells two masters of one name apart for a master" do
      labels =
        Enum.map(@masters, &Pickers.person_label(&1, %{current_user: %{id: "c", site_id: nil}}))

      assert labels == Enum.uniq(labels)
      assert Enum.map(labels, &(&1 =~ "@")) == [true, true]
    end

    test "keeps a master's name and address from a site's own people" do
      admin = %{current_user: %{id: "d", site_id: "site"}}

      assert Enum.map(@masters, &Pickers.person_label(&1, admin)) == ["A master", "A master"]
    end
  end

  test "no picker of people says only a name" do
    says =
      for resource <- Ash.Domain.Info.resources(MishkaAutomation),
          %{resource: MishkaCmsCore.Accounts.User} = field <- Form.fields(resource),
          is_function(Map.get(field, :display_field)),
          do: {resource, field.name, field.display_field}

    assert Enum.any?(says, &match?({MishkaAutomation.Builder.AskSetup, :answered_by, _says}, &1))

    assert Enum.reject(says, fn {_resource, _name, says} ->
             says == (&Pickers.person_label/2)
           end) == []
  end
end
