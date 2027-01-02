# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.TidyTest do
  @moduledoc """
  "Clean what is here" (#432, `MishkaAutomation.Knowledge.Tidy`): what it would change is said first, then the captured notes of a
  memory get a cleaned version, as whoever asked, and undoing puts the one before back.
  """
  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.Knowledge.Tidy

  setup :automation_site

  setup ctx do
    memory = memory!(ctx.site, name: "Old pages")

    pages =
      for name <- ~w(mug cup plate bowl) do
        note!(memory,
          actor: ctx.admin,
          title: name,
          kind: :web_page,
          source: "docs.example.com/" <> name,
          text:
            "# #{name}\n\nSkip to content\n\nAsk us at any hour\n\nThe #{name} is fired twice."
        )
      end

    typed = note!(memory, actor: ctx.admin, title: "Typed", text: "Skip to content\n\nMine.")
    index!(ctx.site)
    %{memory: memory, pages: pages, typed: typed}
  end

  defp ask!(memory, action, actor) do
    memory
    |> Ash.reload!(tenant: memory.site_id, authorize?: false)
    |> Ash.Changeset.for_update(action, %{}, actor: actor, tenant: memory.site_id)
    |> Ash.update!()

    tidy_memories!()

    Ash.reload!(memory, tenant: memory.site_id, authorize?: false)
  end

  defp now(note) do
    note
    |> Ash.reload!(tenant: note.site_id, authorize?: false, load: [:current_version])
    |> Map.fetch!(:current_version)
  end

  test "the preview says what would change and writes nothing", ctx do
    assert %{notes: 4, changed: 4, whys: whys, examples: [%{title: _title, text: _text} | _more]} =
             Tidy.preview(ctx.memory.id, ctx.site.id, ctx.admin)

    assert Enum.sort(Map.values(whys)) == [4, 4]
    assert Enum.all?(ctx.pages, &(now(&1).number == 1))
  end

  test "the captured notes lose what says nothing, a typed one stays, and undoing puts each back",
       ctx do
    memory = ask!(ctx.memory, :clean, ctx.admin)
    assert %{tidy: nil, tidied: %{"changed" => 4, "refused" => 0, "at" => _at}} = memory

    for %{title: title} = note <- ctx.pages do
      assert %{number: 2, text: text, left_out: left_out} = now(note)
      assert text == "# #{title}\n\nThe #{title} is fired twice."
      assert [%{"text" => "Skip to content", "at" => 1}, %{"by" => "every_page"}] = left_out
    end

    assert now(ctx.typed).number == 1
    index!(ctx.site)
    refute_found(search(ctx.admin, "ask us at any hour"), hd(ctx.pages))

    [edited | others] = ctx.pages

    edited
    |> Ash.reload!(tenant: ctx.site.id, authorize?: false)
    |> Ash.Changeset.for_update(:edit, %{text: "My own words."},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
    |> Ash.update!()

    assert %{tidy: nil, tidied: %{"undone" => 3}} = ask!(memory, :undo_clean, ctx.admin)
    assert now(edited).text == "My own words."

    for %{title: title} = note <- others do
      assert %{number: 3, left_out: nil, text: text} = now(note)
      assert text =~ "Skip to content\n\nAsk us at any hour\n\nThe #{title}"
    end
  end

  test "a second cleaning finds nothing, and keeps what a person brought back", ctx do
    memory = ask!(ctx.memory, :clean, ctx.admin)
    [note | _more] = ctx.pages
    version = now(note)

    {:ok, text, left_out} =
      MishkaAutomation.Knowledge.LeftOut.back(version.text, version.left_out, 0)

    note
    |> Ash.reload!(tenant: ctx.site.id, authorize?: false)
    |> Ash.Changeset.for_update(:edit, %{text: text},
      actor: ctx.admin,
      tenant: ctx.site.id,
      context: %{left_out: left_out}
    )
    |> Ash.update!()

    assert %{changed: 0} = Tidy.preview(memory.id, ctx.site.id, ctx.admin)
    assert %{tidied: %{"changed" => 0}} = ask!(memory, :clean, ctx.admin)
    assert now(note).text =~ "Skip to content"
  end

  test "only who may change the site's memories may ask for it, and not while one runs", ctx do
    reader = reader(ctx.site)
    opts = [actor: reader, tenant: ctx.site.id]

    assert {:error, %Ash.Error.Forbidden{}} =
             ctx.memory |> Ash.Changeset.for_update(:clean, %{}, opts) |> Ash.update()

    opts = [actor: ctx.admin, tenant: ctx.site.id]
    asked = ctx.memory |> Ash.Changeset.for_update(:clean, %{}, opts) |> Ash.update!()

    assert {:error, %Ash.Error.Invalid{}} =
             asked |> Ash.Changeset.for_update(:clean, %{}, opts) |> Ash.update()
  end
end
