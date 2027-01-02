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
    assert {skill.slug, skill.category, skill.live_version} == {"house-style", "engineering", nil}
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
  test "an unknown category asks: it is added, or the skill goes to one that is there", ctx do
    dir = folder!(ctx)
    args = [dir, "--site", ctx.site.host, "--category", "Marketing"]

    send(self(), {:mix_shell_input, :prompt, "2\n"})
    Import.run(args)
    assert_received {:mix_shell, :prompt, [asked]}
    assert asked =~ ~s(no category "Marketing") and asked =~ ~s(2\) Put it in "Engineering")
    assert asked =~ "a) Add it"
    assert [%{category: "engineering"}] = skills(ctx.site.id)

    send(self(), {:mix_shell_input, :prompt, "a\n"})
    other = create_site!()
    Import.run([dir, "--site", other.id, "--category", "Marketing"])
    assert [%{category: id}] = skills(other.id)

    assert %{name: "Marketing"} =
             other.id |> Skills.Categories.list() |> Skills.Categories.find(id)
  end

  @tag :tmp_dir
  test "with nobody to ask an unknown category is the first one shown, and it says so", ctx do
    send(self(), {:mix_shell_input, :prompt, :eof})
    Import.run([folder!(ctx), "--site", ctx.site.host, "--category", "Marketing"])
    assert_received {:mix_shell, :info, [said]}
    assert said =~ ~s(no category "Marketing" here. The skill is in "Writing")
    assert [%{category: "writing"}] = skills(ctx.site.id)

    other = create_site!()

    assert {:ok, %{note: note}} =
             Import.write_folder(folder!(ctx), other.id, category: "<b>x</b>")

    assert note =~ "Writing"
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
