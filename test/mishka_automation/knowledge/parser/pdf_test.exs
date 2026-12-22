# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Parser.PdfTest do
  @moduledoc """
  The core parser `pdf` (#237): a PDF's text through `pdftotext`, and a sentence when the server
  has none or the file cannot be read. The tool is a stand-in script of the suite
  (`test/support/fixtures/knowledge/`, also the suite's configured command), named in the parse's
  options, so the test runs where Poppler is not installed; one test reads a real PDF where it is.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Knowledge.Parser

  @fixtures Path.expand("../../../support/fixtures/knowledge", __DIR__)

  defp stand_in(name), do: %{command: Path.join(@fixtures, name)}

  test "is the parser of a PDF's media type" do
    assert Parser.for_media_type("application/pdf") == Parser.Pdf
  end

  test "reads the tool's text as paragraphs, a page break between two" do
    assert {:ok, %{blocks: blocks}} =
             Parser.parse(
               Parser.Pdf,
               "Prices\n\nBasic is 9 dollars.\fPro is 29.",
               stand_in("pdftotext")
             )

    assert Enum.map(blocks, & &1.text) == ["Prices", "Basic is 9 dollars.", "Pro is 29."]
  end

  test "says so when the server cannot read a PDF, and what to install" do
    assert {:error, sentence} =
             Parser.parse(Parser.Pdf, "%PDF-1.7", %{command: "no-such-pdftotext-here"})

    assert sentence =~ "PDF reading is not set up on this server."
    assert sentence =~ "pdftotext"
    assert sentence =~ "poppler-utils"
  end

  test "says whether the server can read a PDF, for Settings" do
    assert Parser.Pdf.ready() == :ok

    assert {:error, "PDF reading is not set up on this server." <> _how} =
             Parser.Pdf.ready(%{command: "no-such-pdftotext-here"})

    refute Parser.Pdf in Enum.map(Parser.unready(), & &1.module)
  end

  test "says so when the tool cannot read the file, or finds no text in it" do
    assert {:error, "The PDF could not be read."} =
             Parser.parse(Parser.Pdf, "%PDF-1.7", stand_in("pdftotext_broken"))

    assert {:error, "The PDF has no text to read." <> _rest} =
             Parser.parse(Parser.Pdf, "  \n\f ", stand_in("pdftotext"))
  end

  @tag :tmp_dir
  test "kills a tool that takes too long, and the process is gone when it answers", %{
    tmp_dir: dir
  } do
    pid_file = Path.join(dir, "slow.pid")

    assert {:error, "The PDF took too long to read."} =
             Parser.parse(
               Parser.Pdf,
               pid_file,
               Map.put(stand_in("pdftotext_slow"), :timeout, 1_000)
             )

    refute alive?(pid_file)
  end

  @tag :tmp_dir
  test "stops reading past the text it may keep, and kills the tool", %{tmp_dir: dir} do
    pid_file = Path.join(dir, "huge.pid")

    assert {:error, "The PDF's text is too long to keep."} =
             Parser.parse(
               Parser.Pdf,
               pid_file,
               Map.put(stand_in("pdftotext_huge"), :max_bytes, 100_000)
             )

    refute alive?(pid_file)
  end

  test "keeps a text of up to the bytes it may keep" do
    assert {:ok, %{blocks: [%{text: "Pro is 29."}]}} =
             Parser.parse(
               Parser.Pdf,
               "Pro is 29.",
               Map.put(stand_in("pdftotext"), :max_bytes, 10)
             )
  end

  # The stand-in wrote its process id before it waited; `kill -0` says whether it still runs.
  defp alive?(pid_file) do
    pid = pid_file |> File.read!() |> String.trim()
    {_out, status} = System.cmd("kill", ["-0", pid], stderr_to_stdout: true)
    status == 0
  end

  test "reads a real PDF where Poppler is installed" do
    if poppler = System.find_executable("pdftotext") do
      pdf = minimal_pdf("Refunds take 14 days.")

      assert {:ok, %{blocks: [%{text: text}]}} =
               Parser.parse(Parser.Pdf, pdf, %{command: poppler})

      assert text =~ "Refunds take 14 days."
    end
  end

  # A one-page PDF with one line of text, its cross-reference table offsets counted.
  defp minimal_pdf(line) do
    stream = "BT /F1 12 Tf 72 720 Td (#{line}) Tj ET"

    objects = [
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
      "<< /Length #{byte_size(stream)} >>\nstream\n#{stream}\nendstream",
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
    ]

    {body, offsets} =
      objects
      |> Stream.with_index(1)
      |> Enum.reduce({"%PDF-1.4\n", []}, fn {object, n}, {body, offsets} ->
        {body <> "#{n} 0 obj\n#{object}\nendobj\n", [byte_size(body) | offsets]}
      end)

    xref =
      offsets
      |> Enum.reverse()
      |> Enum.map_join(fn offset -> String.pad_leading("#{offset}", 10, "0") <> " 00000 n \n" end)

    body <>
      "xref\n0 6\n0000000000 65535 f \n" <>
      xref <> "trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n#{byte_size(body)}\n%%EOF\n"
  end
end
