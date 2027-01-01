# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.AltTextTest do
  @moduledoc "The check \"Every image has alt text\" (#337), in each shape a text comes in."
  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Evals.Check.AltText,
    options: %{path: "output.text"},
    pass: %{"output" => %{"text" => ~s(<img src="/a.webp" alt="A blue mug">)}},
    fail: %{"output" => %{"text" => ~s(<img src="/a.webp">)}},
    skipped: %{"output" => %{"text" => "<p>No image.</p>"}},
    no_result: %{"output" => %{}}

  alias MishkaAutomation.Evals.Check.AltText

  defp said(output), do: AltText.grade(%{data: %{"output" => output}}, %{path: "output"}, %{})
  defp where(verdict), do: Enum.map(verdict.evidence["problems"], &unmark(&1["where"]))
  defp unmark(text), do: String.replace(text, ["\u2068", "\u2069"], "")

  test "it names the field and the place of each image that says nothing" do
    verdict =
      said(%{
        "intro" => "![A mug](/a.webp) and ![](/b.webp)",
        "text" => ~s(<img src="/c.webp" alt=" "><img src="/d.webp" alt="A cup">)
      })

    assert %{status: :fail, measure: 2} = verdict
    assert where(verdict) == ["intro, image 2", "text, image 1"]
  end

  test "an image is one however its tag is written" do
    for tag <- ["<IMG src='/a.webp'>", "<Img src='/a.webp' alt=''>", "<image src='/a.webp'>"] do
      assert match?(%{status: :fail, measure: 1}, said(tag)), tag
    end
  end

  test "a picture written in code is no picture, and one with a title or a reference is" do
    text = """
    `![](/shown-as-code.webp)`

        ![](/in-a-block.webp)

    ![A (blue) mug](</a b.webp> "Mug") and ![][b]

    [b]: /b.webp
    """

    assert %{status: :fail, measure: 1} = verdict = said(text)
    assert where(verdict) == ["image 2"]
  end

  test "a decoration needs none, and an editor's document is read as a text is" do
    assert %{status: :pass} = said(~s(<img src="/line.svg" role="presentation">))

    document = %{
      "type" => "doc",
      "content" => [
        %{"type" => "paragraph", "content" => [%{"type" => "text", "text" => "Hi"}]},
        %{"type" => "image", "attrs" => %{"src" => "/a.webp", "alt" => nil}}
      ]
    }

    assert %{status: :fail, measure: 1} = said(%{"body" => document})
    assert %{status: :fail, measure: 1} = said(%{"body" => JSON.encode!(document)})
  end

  test "what it finds in records of the CMS names the record" do
    bare = ~s(<img src="/a.webp">)

    assert %{evidence: %{"problems" => [%{"record" => "two"}]}} =
             said(%{
               "records" => [
                 %{"id" => "one", "content" => "Fine."},
                 %{"id" => "two", "content" => bare}
               ]
             })
  end
end
