# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ErrorTest do
  @moduledoc """
  The one error shape of the door (#201): an action's own failure keeps the code `AshLua.Error`
  gives each Ash error and the field it is about, and the door's own input refused by
  guarded_struct keeps the rule it broke and the key, each with one sentence.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Hub.Error
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Hub.Tool.Options

  doctest MishkaAutomation.Hub.Error

  test "a log line names the kinds of errors and their fields, never a value" do
    {:error, refused} = Options.builder(%{"limit" => 999_999, "sort" => "secret-word"})
    ash = Ash.Error.Changes.InvalidAttribute.exception(field: :name, value: "secret-word")
    held = Ash.Error.to_error_class([ash])

    assert Raised.kinds(held) == "Ash.Error.Changes.InvalidAttribute name"
    assert Raised.kinds([held, :other]) =~ "; an unexpected error"
    assert Raised.kinds(refused) =~ "limit"
    refute Raised.kinds(refused) =~ "999"
    refute Raised.kinds(refused) =~ "secret-word"
  end

  describe "an action's own failure" do
    test "a missing field is required, with the field and one sentence" do
      assert %{
               "class" => "invalid",
               "errors" => [
                 %{"code" => "required", "fields" => ["title"], "message" => "Title is required."}
               ]
             } = Error.failed("title: is required")
    end

    test "a whole sentence stands alone, with its field beside it" do
      assert %{"errors" => [%{"fields" => ["from_site"], "message" => "The theme was not read."}]} =
               Error.failed("from_site: The theme was not read.")
    end

    test "each line is one error, and the class says the worst of them" do
      assert %{
               "class" => "not_found",
               "errors" => [
                 %{"code" => "invalid_attribute", "fields" => ["site_id"]},
                 %{
                   "code" => "not_found",
                   "fields" => ["id"],
                   "message" => "No record of this id" <> _
                 }
               ]
             } = Error.failed("site_id: must be a UUID\nid: could not be found")

      assert %{"class" => "forbidden", "errors" => [%{"code" => "forbidden", "fields" => []}]} =
               Error.failed("forbidden")

      assert "forbidden" |> Error.failed() |> Error.sentence_of() ==
               "The person this runs as may not do this. Sent again it is refused again: tell a person what you need."

      assert %{"class" => "invalid", "errors" => [%{"code" => "no_such_input"}]} =
               Error.failed("no such input: color")
    end

    test "a record not found is said as a record, and an id that is no id is invalid input naming it" do
      assert %{"class" => "not_found", "errors" => [%{"code" => "not_found", "message" => said}]} =
               Error.failed("could not be found")

      assert said =~ "No record of this id is here" and not (said =~ "tool of this name")

      assert %{
               "class" => "invalid",
               "errors" => [
                 %{"code" => "invalid_input", "fields" => ["id"], "message" => message}
               ]
             } = Error.failed(~s(Invalid value for identity argument id: "not-a-uuid"))

      assert message =~ "id is not an id of this tool's records"
    end

    test "a failure of the code says only the id the log names" do
      assert %{"class" => "unknown", "errors" => [%{"code" => "unknown", "message" => message}]} =
               Error.failed("unexpected error occurred (error id: 0c1)")

      assert message =~ "0c1"
    end

    test "a table an action handed on is answered as it came" do
      table = %{"class" => "invalid", "errors" => [%{"code" => "required", "fields" => ["a"]}]}
      assert Error.of({:failed, table}) == table
    end
  end

  describe "the door's own input" do
    test "an unknown key and a missing one keep their keys under where they were sent" do
      errors = [
        %{field: "color", action: :authorized_fields},
        %{field: :name, action: :required_fields}
      ]

      assert %{
               "class" => "invalid",
               "errors" => [
                 %{"code" => "unknown_key", "fields" => ["input.color"]},
                 %{
                   "code" => "required",
                   "fields" => ["input.name"],
                   "message" => "input.name is missing."
                 }
               ]
             } = Error.input(nil, errors, "input")
    end

    test "a value out of its bound says the bound" do
      assert {:error, errors} = Options.builder(%{"limit" => 999_999})

      assert %{
               "errors" => [
                 %{"code" => "out_of_range", "fields" => ["limit"], "message" => message}
               ]
             } = Error.input(Options, errors)

      assert message =~ "limit must be a whole number"
    end
  end
end
