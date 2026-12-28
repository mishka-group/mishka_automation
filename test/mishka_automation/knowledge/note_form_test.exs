# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.NoteFormTest do
  @moduledoc """
  The Add a note form's choices (#233): the memories a person may add to, and the words the form
  turns into a note's tags and end date.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.Knowledge
  alias MishkaAutomation.Knowledge.{MemoryForm, NoteForm}

  doctest NoteForm

  setup :automation_site

  test "an admin may add to the site's and the project's memory; nobody else's notebook", ctx do
    {:ok, _site_memory} = Knowledge.site_memory(ctx.site.id)
    other = reader(ctx.site, permissions: ["admin:dashboard:automation:*"])
    {:ok, _notebook} = Knowledge.notebook(other, ctx.site.id)

    names = ctx.admin |> NoteForm.writable(ctx.site.id) |> Enum.map(&{&1.kind, &1.name})
    assert [{:shared, _site}, {:project, project}] = names
    assert project == ctx.project.name
  end

  test "a person who may only read is offered no memory", ctx do
    viewer = reader(ctx.site)
    assert NoteForm.writable(viewer, ctx.site.id) == []
    assert NoteForm.writable(nil, ctx.site.id) == []
    assert NoteForm.writable(ctx.admin, nil) == []
  end

  test "a new memory's projects tell two of one name apart", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    general = create_project!(%{name: "General"}, opts)
    twin = twin_project!(general, opts)

    offered =
      MemoryForm.project_options(%{current_user: ctx.admin, defaults: %{site_id: ctx.site.id}})

    assert {"General", general.id} in offered
    assert {"General (2)", twin.id} in offered
  end

  test "ends_at gives the day a note goes old by itself", _ctx do
    at = NoteForm.ends_at("30")
    assert DateTime.diff(at, DateTime.utc_now(), :day) in 29..30
    assert NoteForm.ends_at("7") == nil
  end
end
