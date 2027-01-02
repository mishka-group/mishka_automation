# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PersonNamesTest do
  @moduledoc """
  The people a picker reads are named by their name: two of one name on a site are told apart by a
  number, a master also reads where another of the name is, and no address is drawn. Read through
  the loaders every form and table filter uses, with one read more for the names of a page.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Alert
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.{PersonFilterSearch, PersonSearch}
  alias MishkaAutomationWeb.Workflow.Parts
  alias MishkaGervaz.Resource.Info.{Form, Table}

  setup do
    site = create_site!()
    other = create_site!(name: "Harbour")
    admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id)

    twins =
      for {address, day} <- [{"lena.fischer@one.test", 1}, {"lena_fischer@two.test", 2}] do
        user = create_user!(site_id: site.id, email: address)

        Ash.Seed.update!(user, %{
          confirmed_at: DateTime.new!(Date.new!(2026, 1, day), ~T[10:00:00.000000])
        })
      end

    create_user!(site_id: other.id, email: "lena.fischer@harbour.test")
    field = Enum.find(Form.fields(Alert), &(&1.name == :people))

    %{site: site, admin: admin, twins: twins, field: field}
  end

  defp state(user, site) do
    %{
      current_user: user,
      master_user?: is_nil(user.site_id),
      field_values: %{},
      defaults: %{site_id: site.id}
    }
  end

  defp search(ctx, user) do
    {:ok, options, _more?} =
      PersonSearch.search_options(ctx.field, state(user, ctx.site), "lena")

    options
  end

  defp labels(options), do: Enum.map(options, &elem(&1, 0))

  test "two of one name are told apart by a number, and no address is read", ctx do
    [first, second] = ctx.twins
    options = search(ctx, ctx.admin)

    assert Enum.sort(options) ==
             [{"Lena Fischer", first.id}, {"Lena Fischer (2)", second.id}]

    {:ok, picked} =
      PersonSearch.resolve_selected(ctx.field, state(ctx.admin, ctx.site), [second.id])

    assert picked == [{"Lena Fischer (2)", second.id}]

    {:ok, page, _more?} =
      PersonSearch.load_options(ctx.field, state(ctx.admin, ctx.site), [])

    assert "Lena Fischer (2)" in labels(page)
    refute Enum.any?(labels(page), &(&1 =~ "@"))
  end

  test "a master also reads where another of the name is", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])

    assert Enum.sort(labels(search(ctx, master))) ==
             ["Lena Fischer (2) · #{ctx.site.name}", "Lena Fischer · #{ctx.site.name}"]
  end

  test "a table's people filter tells them apart too", ctx do
    filter = Workflow |> Table.filters() |> Enum.find(&(&1.name == :owner)) |> Map.from_struct()

    state = %{current_user: ctx.admin, master_user?: false}
    project = create_project!(%{name: "Names"}, actor: ctx.admin, tenant: ctx.site.id)

    for twin <- ctx.twins do
      Ash.Seed.seed!(
        MishkaAutomation.ProjectMember,
        %{project_id: project.id, user_id: twin.id, role: :editor, site_id: ctx.site.id},
        tenant: ctx.site.id
      )
    end

    {:ok, %{options: options}} = PersonFilterSearch.search_options(filter, state, "lena", [])

    assert Enum.sort(labels(options)) == ["Lena Fischer", "Lena Fischer (2)"]
  end

  test "who may raise a workflow are told apart too", ctx do
    for address <- ["omar.haddad@one.test", "omar_haddad@two.test"] do
      create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: ctx.site.id,
        email: address
      )
    end

    workflow = %{id: Ash.UUID.generate(), site_id: ctx.site.id, project_id: nil, level: 1}
    names = workflow |> Parts.ask_defaults(ctx.admin) |> Map.fetch!(:people) |> labels()
    names = Enum.map(names, &unmarked/1)

    assert Enum.any?(names, &String.starts_with?(&1, "Omar Haddad ·"))
    assert Enum.any?(names, &String.starts_with?(&1, "Omar Haddad (2) ·"))
    refute Enum.any?(names, &(&1 =~ "@"))
  end

  test "the names of a page are counted in one read", ctx do
    ref = make_ref()
    handler = {__MODULE__, ref}

    :telemetry.attach(handler, [:mishka_automation, :repo, :query], &__MODULE__.tell/4, {
      self(),
      ref
    })

    on_exit(fn -> :telemetry.detach(handler) end)

    two = queries(ref, fn -> search(ctx, ctx.admin) end)

    for n <- 1..4, do: create_user!(site_id: ctx.site.id, email: "lena.fischer@more#{n}.test")

    assert two == 2
    assert queries(ref, fn -> search(ctx, ctx.admin) end) == two
    assert length(search(ctx, ctx.admin)) == 6
  end

  @doc false
  def tell(_event, _times, _query, {test, ref}) do
    if self() == test, do: send(test, {:query, ref})
  end

  # What was run before `read` is taken out first.
  defp queries(ref, read) do
    count(ref, 0)
    read.()
    count(ref, 0)
  end

  defp count(ref, seen) do
    receive do
      {:query, ^ref} -> count(ref, seen + 1)
    after
      0 -> seen
    end
  end
end
