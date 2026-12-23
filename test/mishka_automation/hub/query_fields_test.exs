# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.QueryFieldsTest do
  @moduledoc """
  A read is asked only about what its answer may hold (`MishkaAutomation.Hub.QueryFields`): a
  filter, a sort or an aggregate that names a sensitive field, at any depth, is refused by name
  before anything runs, and a filter through a relationship finds only what the caller may read.
  Checked on every resource of the catalogue, and on the test extension's own tools.
  """
  # The test's tools are plugins on a global event, and the built catalogue is the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.{Catalog, QueryFields, Tool}
  alias MishkaAutomation.Test.Hooks.HubLedgerActions
  alias MishkaAutomation.Test.HubLedger.{Book, Entry}
  alias MishkaCmsCore.Agent.Actions

  @moduletag :capture_log
  @entries "hub_ledger:entry:read"
  @books "hub_ledger:book:read"

  setup do
    :ok = plug_in(Actions.event(), HubLedgerActions)
    people = people!(["admin:dashboard:automation:*"])
    book = Ash.Seed.seed!(Book, %{name: "Ledger"})

    for {site, title} <- [{people.site, "Ours"}, {people.other, "Theirs"}],
        do:
          Ash.Seed.seed!(Entry, %{
            site_id: site.id,
            book_id: book.id,
            title: title,
            secret: "never-" <> title
          })

    Map.put(people, :book, book)
  end

  defp hub(user, site), do: caller(user, site.id, group: "dev", read_only: true)

  test "a sensitive field is refused in every form a call can name it", ctx do
    eq = %{"eq" => "never-Ours"}

    for {tool, option, asked} <- [
          {@entries, "filter", %{"secret" => eq}},
          {@entries, "filter", [%{"field" => "secret", "operator" => "eq", "value" => "x"}]},
          {@entries, "filter", %{"or" => [%{"title" => eq}, %{"not" => %{"secret" => eq}}]}},
          {@entries, "filter", %{"parent" => %{"secret" => eq}}},
          {@entries, "sort", [%{"field" => "secret", "direction" => "asc"}]},
          {@entries, "sort", [%{"field" => "title,-secret"}]},
          {@entries, "sort", [%{"field" => "parent.secret"}]},
          {@entries, "result_type", %{"aggregate" => "min", "field" => "secret"}},
          {@books, "filter", %{"entries" => %{"secret" => eq}}},
          {@books, "filter", %{"entries" => %{"book" => %{"entries" => %{"secret" => eq}}}}}
        ] do
      answer = ctx.master |> hub(ctx.site) |> call_tool(tool, %{option => asked})
      said = "#{option} #{inspect(asked)}"

      assert {:refused, {:invalid, sentence, %{"errors" => [error]}}} = answer, said
      assert %{"code" => "unknown_field", "fields" => [^option]} = error, said
      assert sentence =~ "secret", said
      refute sentence =~ "never-", said
    end
  end

  test "a filter through a relationship finds by what the caller may read on the site", ctx do
    found = fn title ->
      filter = %{"id" => %{"eq" => ctx.book.id}, "entries" => %{"title" => %{"eq" => title}}}

      ctx.master
      |> hub(ctx.site)
      |> call_tool(@books, %{"filter" => filter})
      |> assert_allowed()
      |> record_ids()
    end

    assert found.("Ours") == [ctx.book.id]
    assert found.("Theirs") == []
  end

  test "a relationship only a master reads is no site user's to filter by" do
    theirs = %{"filter" => %{"master_entries" => %{"title" => %{"eq" => "Theirs"}}}}

    assert QueryFields.hidden(Book, theirs, :tenant) == {"filter", "master_entries"}
    assert QueryFields.hidden(Book, theirs, :twin) == nil
  end

  test "no tool of the catalogue offers a sensitive field, or takes one" do
    tools = for %{server_id: nil, get_by: []} = tool <- Catalog.tools(), do: tool

    sensitive =
      for %{resource: resource} = tool <- Enum.uniq_by(tools, & &1.resource),
          %{sensitive?: true, name: name} <- Info.public_fields(resource),
          do: {tool, Atom.to_string(name)}

    assert sensitive != []

    for {%{resource: resource} = tool, name} <- sensitive do
      said = "#{inspect(resource)}.#{name}"

      for asked <- [
            %{"filter" => %{name => %{"is_nil" => false}}},
            %{"sort" => [%{"field" => name}]},
            %{"result_type" => %{"aggregate" => "min", "field" => name}}
          ],
          do: assert({_option, ^name} = QueryFields.hidden(resource, asked, :tenant), said)

      properties = tool |> Tool.schema() |> Map.get("properties", %{})

      for option <- ~w(filter sort result_type fields), held = properties[option] do
        refute Regex.match?(~r/\b#{name}\b/, JSON.encode!(held)), "#{said} in #{option}"
      end
    end
  end
end
