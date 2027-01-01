# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PickersTest do
  @moduledoc """
  The people pickers that offer the person on the page and the masters
  (`MishkaAutomationWeb.Pickers.people/2` and `card_people/2`,
  `MishkaAutomation.Builder.AskSetup.people/2`) read
  `MishkaCmsCore.Accounts.User`'s `:picker_read`, which no tenant narrows: `:read` with the form's
  site as its tenant leaves out every master (they belong to no site), so a master picked in a
  form of one site showed as a raw id. Each picker of people says a person by their name, tells two
  of one name apart and finds them by the words of their name or address.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Pickers
  alias MishkaGervaz.Resource.Info.{Form, Table}

  @offer_masters [
    &Pickers.people/2,
    &Pickers.card_people/2,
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

    test "says a name, and what tells two of one name apart, never the address" do
      master = %{current_user: %{id: "c", site_id: nil}}
      [first, second] = @masters

      second =
        Map.put(second, :calculations, %{namesakes_before: 1, namesake_elsewhere: true})

      assert Enum.map([first, second], &Pickers.person_label(&1, master)) ==
               ["Master", "Master (2) · master"]
    end

    test "keeps a master's name and address from a site's own people" do
      admin = %{current_user: %{id: "d", site_id: "site"}}

      assert Enum.map(@masters, &Pickers.person_label(&1, admin)) == ["A master", "A master"]
    end
  end

  test "every picker of people searches by name and address, in a form and in a table" do
    pickers =
      for resource <- Ash.Domain.Info.resources(MishkaAutomation),
          {info, search, fields} <- [
            {Form, MishkaAutomationWeb.PersonSearch, Form.fields(resource)},
            {Table, MishkaAutomationWeb.PersonFilterSearch, Table.filters(resource)}
          ],
          %{resource: MishkaCmsCore.Accounts.User, mode: mode} = field <- fields,
          mode in [:search, :search_multi],
          do: {resource, field.name, info.data_loader(resource)[:relation] == search}

    assert Enum.any?(pickers, &match?({MishkaAutomation.Builder.NotifySetup, :to, _search}, &1))
    assert Enum.any?(pickers, &match?({MishkaAutomation.Workflow, :owner, _search}, &1))
    assert Enum.reject(pickers, &match?({_resource, _name, true}, &1)) == []
  end

  test "every picker of people says the name, numbered for a second one, never the address" do
    says =
      for resource <- Ash.Domain.Info.resources(MishkaAutomation),
          %{resource: MishkaCmsCore.Accounts.User} = field <- Form.fields(resource),
          is_function(Map.get(field, :display_field)),
          do: {resource, field.name, field.display_field}

    assert Enum.any?(says, &match?({MishkaAutomation.Builder.AskSetup, :answered_by, _says}, &1))

    people =
      for {address, before} <- [{"ada@one.test", 0}, {"ada@two.test", 1}],
          do: %{
            id: address,
            site_id: "site",
            email: address,
            name: "Ada Okafor",
            calculations: %{namesakes_before: before, opens_decisions: true}
          }

    otherwise =
      for {resource, name, says} <- says,
          viewer <- [%{id: "m", site_id: nil}, %{id: "a", site_id: "site"}],
          labels = Enum.map(people, &says.(&1, %{current_user: viewer})),
          labels != ["Ada Okafor", "Ada Okafor (2)"],
          do: {resource, name, labels}

    assert otherwise == []
  end
end
