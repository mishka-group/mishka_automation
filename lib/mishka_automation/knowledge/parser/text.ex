# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Parser.Text do
  @moduledoc """
  The core parser `text`: plain text, one paragraph for every run of lines between blank lines.
  It is also the parser of a media type no parser names.
  """
  use MishkaAutomation.Knowledge.Parser,
    key: "text",
    label: "Plain text",
    summary: "Reads plain text, a paragraph between blank lines.",
    media_types: ["text/plain"]

  @impl true
  def parse(binary, _options) when is_binary(binary) do
    case String.valid?(binary) do
      true -> {:ok, %{title: nil, language: nil, blocks: paragraphs(binary)}}
      false -> {:error, "The text is not UTF-8, so it cannot be read."}
    end
  end

  @doc "The paragraphs of `text`: its runs of lines between blank lines, each squished to one line."
  @spec paragraphs(String.t()) :: [map()]
  def paragraphs(text) do
    text
    |> String.split(~r/\R\s*\R/u, trim: true)
    |> Enum.map(&%{type: :paragraph, text: &1 |> String.split() |> Enum.join(" ")})
  end
end
