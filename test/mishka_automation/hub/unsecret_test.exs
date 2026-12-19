# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.UnsecretTest do
  @moduledoc """
  No answer of the hub holds a sensitive field, at any depth (#225 stage 2): a record loses its
  resource's sensitive attributes, and a related record its own resource's, in a list, a page or
  one record.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Hub.{Call, Limits}
  alias MishkaAutomation.Test.HubLedger.{Book, Entry}

  @entry %{"id" => "e1", "title" => "Kept", "secret" => "s3cret"}

  test "a record loses its sensitive fields, and so does each related record" do
    book = %{"id" => "b1", "name" => "Ledger", "entries" => [@entry, @entry]}

    assert Call.unsecret(book, Book) == %{
             "id" => "b1",
             "name" => "Ledger",
             "entries" => [%{"id" => "e1", "title" => "Kept"}, %{"id" => "e1", "title" => "Kept"}]
           }
  end

  test "a related record two steps down loses its own resource's sensitive fields" do
    entry = Map.put(@entry, "book", %{"id" => "b1", "entries" => [@entry]})

    assert %{"book" => %{"entries" => [nested]}} = Call.unsecret([entry], Entry) |> hd()
    refute Map.has_key?(nested, "secret")
    assert nested["title"] == "Kept"
  end

  test "a page and a list are walked, a value that is no record stays" do
    page = %{"results" => [@entry], "has_more" => false}

    assert Call.unsecret(page, Entry) == %{
             "results" => [%{"id" => "e1", "title" => "Kept"}],
             "has_more" => false
           }

    assert Call.unsecret([@entry], Entry) == [%{"id" => "e1", "title" => "Kept"}]
    assert Call.unsecret("success", Entry) == "success"
    assert Call.unsecret(%{"entries" => nil}, Book) == %{"entries" => nil}
  end

  test "a user's password never comes through a record that holds the user" do
    {secret, _nested} = Limits.secrets(MishkaCmsCore.Accounts.User)
    assert "hashed_password" in secret

    permission = %{
      "id" => "p1",
      "users" => [%{"id" => "u1", "email" => "a@example.com", "hashed_password" => "$2b$"}]
    }

    assert %{"users" => [%{"id" => "u1", "email" => "a@example.com"} = user]} =
             Call.unsecret(permission, MishkaCmsCore.Accounts.Permission)

    refute Map.has_key?(user, "hashed_password")
  end

  test "anything that is not a resource has nothing to leave out" do
    assert Limits.secrets(nil) == {[], %{}}
    assert Limits.secrets(String) == {[], %{}}
  end
end
