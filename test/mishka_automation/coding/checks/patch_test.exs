# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.PatchTest do
  @moduledoc """
  What an agent hands in is read as git writes it (#24): commits made by git itself are counted file by
  file, and anything git would apply that a person is not shown is refused.
  """

  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Checks.{Diff, Patch}
  alias MishkaAutomation.Test.HandedIn

  doctest Patch, import: true

  @moduletag :tmp_dir

  defp files(patch), do: Map.new(Patch.files(patch), &{&1["path"], {&1["added"], &1["removed"]}})

  test "the commits of git are read, file by file", %{tmp_dir: dir} do
    bytes =
      dir
      |> HandedIn.repository!(%{"lib/shop.ex" => "one\ntwo\nthree\n", "old.txt" => "gone\n"})
      |> HandedIn.commit!("test: the feed hides drafts\n\nIt failed for a guest.", %{
        "test/shop_test.exs" => "--- not a header\n+++ nor this\n@@ or this @@\n"
      })
      |> HandedIn.commit!("fix: the feed hides drafts", %{
        "lib/shop.ex" => "one\nTWO\nthree\n",
        "lib/a name with spaces.ex" => "a\n",
        "lib/ünïcode.ex" => "b",
        "old.txt" => nil,
        "logo.png" => <<0, 1, 2, 255, 254, 0, 9>>
      })
      |> HandedIn.patch!()

    assert {:ok, patch} = Patch.read(bytes)
    assert patch.subjects == ["test: the feed hides drafts", "fix: the feed hides drafts"]

    assert files(patch) == %{
             "test/shop_test.exs" => {3, 0},
             "lib/shop.ex" => {1, 1},
             "lib/a name with spaces.ex" => {1, 0},
             "lib/ünïcode.ex" => {1, 0},
             "old.txt" => {0, 1},
             "logo.png" => {0, 0}
           }

    assert [%{"path" => "logo.png"}] = Enum.filter(Patch.files(patch), & &1["binary"])
  end

  test "a file that was moved, one that may be run and lines two commits share", %{tmp_dir: dir} do
    long = Enum.map_join(1..30, "\n", &"line #{&1}")

    dir
    |> HandedIn.repository!(%{"a.txt" => long, "run.sh" => "echo\n"})
    |> HandedIn.commit!("one", %{"a.txt" => long <> "\nmore\n"})
    |> HandedIn.git!(~w(mv a.txt b.txt))

    File.chmod!(Path.join(dir, "run.sh"), 0o755)
    HandedIn.commit!(dir, "two", %{"b.txt" => long <> "\nmore\nand more\n"})

    assert {:ok, patch} = dir |> HandedIn.patch!() |> Patch.read()
    assert %{"b.txt" => {1, 0}, "run.sh" => {0, 0}, "a.txt" => {2, 1}} = files(patch)
  end

  describe "what git would apply unseen is refused:" do
    setup %{tmp_dir: dir} do
      bytes =
        dir
        |> HandedIn.repository!()
        |> HandedIn.commit!("fix: words", %{"README.md" => "Our shop\n"})
        |> HandedIn.patch!()

      %{bytes: bytes}
    end

    test "a change in the words of a commit", %{tmp_dir: dir} do
      hidden = """
      fix: words

      diff --git a/lib/b.ex b/lib/b.ex
      --- a/lib/b.ex
      +++ b/lib/b.ex
      @@ -1 +1 @@
      -a
      +b
      """

      bytes = dir |> HandedIn.commit!(hidden, %{"c.txt" => "c\n"}) |> HandedIn.patch!()
      assert {:error, "Between the changes" <> _why} = Patch.read(bytes)
    end

    test "a change after the signature of a mail", %{bytes: bytes} do
      assert {:error, "Between the changes" <> _why} =
               Patch.read(bytes <> "\n--- a/lib/b.ex\n+++ b/lib/b.ex\n@@ -1 +1 @@\n-a\n+b\n")
    end

    test "a mail in another encoding", %{bytes: bytes} do
      for header <- ["Content-Transfer-Encoding: base64", "Content-Type: multipart/mixed; b=x"] do
        wrapped = String.replace(bytes, "\nSubject:", "\n#{header}\nSubject:", global: false)
        assert {:error, "This is not what the command writes" <> _why} = Patch.read(wrapped)
      end
    end

    test "a path that leads out of the repository", %{bytes: bytes} do
      for path <- ["../../etc/hosts", "/etc/hosts", ".git/hooks/pre-commit", "a/../../b"] do
        bent =
          String.replace(bytes, ["a/README.md", "b/README.md"], &(binary_part(&1, 0, 2) <> path))

        assert {:error, "A file has a path that leads out" <> _why} = Patch.read(bent)
      end
    end

    test "a hunk that holds more than it says", %{bytes: bytes} do
      more = String.replace(bytes, "+Our shop\n", "+Our shop\n+and one more\n")
      assert {:error, _why} = Patch.read(more)
    end
  end

  test "too much and too many are refused with their sentence", %{tmp_dir: dir} do
    assert {:error, "The change is over" <> _why} =
             Patch.read(String.duplicate("a", Patch.most_bytes() + 1))

    HandedIn.repository!(dir)
    for n <- 1..51, do: HandedIn.commit!(dir, "commit #{n}", %{"n.txt" => "#{n}\n"})

    assert {:error, "There are more than" <> _why} =
             dir |> HandedIn.patch!() |> Patch.read()

    assert {:error, "This is not what" <> _why} = Patch.read("hello\n")
  end

  test "a page shows one file, commit by commit, and says how much it left out", %{tmp_dir: dir} do
    bytes =
      dir
      |> HandedIn.repository!()
      |> HandedIn.commit!("test: words", %{"README.md" => "Our shop\n"})
      |> HandedIn.commit!("fix: words", %{"README.md" => Enum.map_join(1..500, "\n", &"w#{&1}")})
      |> HandedIn.patch!()

    assert %{lines: lines, more: more, whole: ^bytes} = Diff.of(bytes, "README.md")
    assert [%{kind: :commit, mark: "1/2", text: "test: words"} | _rest] = lines
    assert %{kind: :added, mark: "+", text: "Our shop"} in lines
    assert %{kind: :removed, mark: "-", text: "Shop"} in lines
    assert length(lines) == 400 and more > 100
    assert %{lines: []} = Diff.of(bytes, "none.ex")
  end
end
