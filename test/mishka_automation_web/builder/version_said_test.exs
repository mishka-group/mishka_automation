# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.VersionSaidTest do
  @moduledoc """
  What the builder says a draft changed since the live version (#332): a workflow made in code, opened
  and saved by the builder, gets places and defaults of its own, and none of those is a change.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.Resources.Calculations.VersionChanges
  alias MishkaAutomation.Test.{BlogDesk, UrlToDraft}
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Builder.Document

  setup do
    BlogDesk.install!()
    site = create_site_in!(["en"])

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: site.id
      )

    create_project!(actor: admin, tenant: site.id)
    site |> UrlToDraft.models!(admin) |> Map.merge(%{site: site, admin: admin})
  end

  # The draft as the builder writes it once `edit` changed it.
  defp saved(workflow, ctx, edit) do
    {:ok, opened} = Document.load(%{id: workflow.id, actor: ctx.admin})

    draft =
      opened.document |> MishkaCmsBuilder.Graph.dump() |> Document.to_draft() |> edit.()

    workflow
    |> reread(ctx)
    |> Ash.Changeset.for_update(:save_draft, %{draft: draft}, opts(ctx))
    |> Ash.update!()
    |> reread(ctx)
  end

  defp reread(workflow, ctx),
    do: Ash.get!(Workflow, workflow.id, [load: [:live_version]] ++ opts(ctx))

  defp prompt(draft, id, prompt) do
    Map.update!(draft, "steps", fn steps ->
      Enum.map(steps, fn
        %{"id" => ^id} = step -> put_in(step, ["settings", "prompt"], prompt)
        step -> step
      end)
    end)
  end

  test "opened and saved with nothing changed, it says nothing", ctx do
    workflow = UrlToDraft.made!(ctx)
    now = saved(workflow, ctx, & &1)
    assert Publishing.changes(now) == []
  end

  test "one prompt changed is one step changed", ctx do
    workflow = UrlToDraft.made!(ctx)

    assert [%{kind: :steps_changed, names: [_one]}] =
             workflow
             |> saved(ctx, &prompt(&1, "write", "Write it short"))
             |> Publishing.changes()
  end

  test "a step added and another removed say no more than that", ctx do
    workflow = UrlToDraft.made!(ctx)

    noted = %{
      "id" => "noted",
      "group" => "compose",
      "type" => "log",
      "name" => "Note it",
      "settings" => %{"message" => "Written"}
    }

    changes =
      workflow
      |> saved(ctx, fn draft ->
        Map.update!(draft, "steps", fn steps ->
          [noted | Enum.reject(steps, &(&1["name"] == "Take its main points"))]
        end)
      end)
      |> Publishing.changes()

    assert [
             %{kind: :steps_added, names: ["Note it"]},
             %{kind: :steps_removed, names: [_one]} | more
           ] = changes

    assert more == []
  end

  test "two steps that change places are the ones that changed" do
    step = &%{"id" => &1, "group" => "main", "name" => &1}
    before = %{"steps" => Enum.map(~w(a b c d), step)}
    now = %{"steps" => Enum.map(~w(a c b d), step)}

    assert VersionChanges.named(before, before) == []
    assert [%{kind: :steps_changed, names: ~w(c b d)}] = VersionChanges.named(before, now)
  end
end
