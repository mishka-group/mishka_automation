# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule Mix.Tasks.MishkaAutomation.Skill.ImportTest do
  @moduledoc """
  `mix mishka_automation.skill.import` (#262): a folder kept in a repository becomes a site's
  skill with its files, their kinds and token sizes; a second import is a new version; `--live`
  makes it live; `--global` writes one every site reads; a folder that does not fit writes
  nothing and says why.
  """
  # Mix.shell is the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Skill, Skills}
  alias Mix.Tasks.MishkaAutomation.Skill.Import

  @skill_md """
  ---
  name: house-style
  description: A step writes or edits a post for the blog.
  ---
  Write short sentences. Read examples/good-post.md before a long post.
  """

  setup :automation_site

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  defp folder!(ctx, skill_md \\ @skill_md, name \\ "house-style") do
    dir = Path.join(ctx.tmp_dir, name)
    File.mkdir_p!(Path.join(dir, "examples"))
    File.mkdir_p!(Path.join(dir, "scripts"))
    File.write!(Path.join(dir, "SKILL.md"), skill_md)
    File.write!(Path.join(dir, "examples/good-post.md"), "A good post is short.")
    File.write!(Path.join(dir, "scripts/check.sh"), "echo check")
    dir
  end

  defp skills(site_id) do
    Skill
    |> Ash.read!(tenant: site_id, authorize?: false, load: [versions: :files])
    |> Enum.filter(&(&1.site_id == site_id))
  end

  @tag :tmp_dir
  test "a folder becomes a draft skill of the site, its files with kinds and token sizes", ctx do
    Import.run([folder!(ctx), "--site", ctx.site.host, "--category", "engineering"])

    assert_received {:mix_shell, :info, [said]}
    assert said =~ "Skill house-style, version 1 for its site, is a draft"
    assert said =~ "examples/good-post.md: example, 6 tokens"
    assert said =~ "scripts/check.sh: script, 3 tokens"

    assert [skill] = skills(ctx.site.id)
    assert {skill.slug, skill.category, skill.live_version} == {"house-style", :engineering, nil}
    assert [%{number: 1, state: :draft, files: files}] = skill.versions

    assert Map.new(files, &{&1.path, {&1.kind, &1.tokens, &1.loads}}) == %{
             "SKILL.md" => {:instructions, Skills.tokens(@skill_md), :always},
             "examples/good-post.md" => {:example, 6, :when_asked},
             "scripts/check.sh" => {:script, 3, :when_asked}
           }
  end

  @tag :tmp_dir
  test "a second import is a new version, and --live makes it live", ctx do
    dir = folder!(ctx)
    Import.run([dir, "--site", ctx.site.host, "--live"])
    File.write!(Path.join(dir, "SKILL.md"), String.replace(@skill_md, "short", "very short"))
    Import.run([dir, "--site", ctx.site.id, "--live"])

    assert_received {:mix_shell, :info, [first]}
    assert first =~ "version 1 for its site, is live"
    assert_received {:mix_shell, :info, [second]}
    assert second =~ "version 2 for its site, is live"

    assert [%{live_version: 2}] = skills(ctx.site.id)
    assert {:ok, [%{version: 2, instructions: words}]} = Skills.live(ctx.site.id, ["house-style"])
    assert words =~ "very short sentences"
  end

  @tag :tmp_dir
  test "--global writes a skill every site reads", ctx do
    Import.run([folder!(ctx), "--global", "--live"])

    assert_received {:mix_shell, :info, [said]}
    assert said =~ "for every site, is live"
    assert {:ok, [%{slug: "house-style"}]} = Skills.live(create_site!().id, ["house-style"])
  end

  @tag :tmp_dir
  test "a folder that does not fit writes nothing and says why", ctx do
    assert {:error, [said]} = Import.write_folder(folder!(ctx, "no front matter"), ctx.site.id)
    assert unmarked(said) =~ "front matter"

    assert {:error, [said]} =
             Import.write_folder(folder!(ctx, @skill_md, "another-name"), ctx.site.id)

    assert unmarked(said) =~ "a folder takes its skill's name"

    linked = folder!(ctx, @skill_md, "house-style")

    File.ln_s!(
      Path.join(ctx.tmp_dir, "another-name/SKILL.md"),
      Path.join(linked, "examples/l.md")
    )

    assert {:error, [said]} = Import.write_folder(linked, ctx.site.id)
    assert unmarked(said) =~ "examples/l.md is a link"
    File.rm!(Path.join(linked, "examples/l.md"))

    deep = "---\nname: house-style\ndescription: x\nx: " <> String.duplicate("[", 50_000)
    assert {:error, [said]} = Import.write_folder(folder!(ctx, deep <> "\n---\n"), ctx.site.id)
    assert unmarked(said) =~ "at most 4 KB"

    assert_raise Mix.Error, ~r/no-such-site.test/, fn ->
      Import.run([folder!(ctx), "--site", "no-such-site.test"])
    end

    assert_raise Mix.Error, ~r/one of --site/, fn -> Import.run([folder!(ctx)]) end
    assert skills(ctx.site.id) == []
  end
end
