# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Parser.Pdf do
  @moduledoc """
  The core parser `pdf`: a PDF's text through `pdftotext` (Poppler), when the server has it, a
  paragraph between blank lines and a page break as a break between paragraphs. A server without
  it answers "PDF reading is not set up on this server." and the file stays where it is; a PDF
  the tool cannot read (no text in it, a broken file, one that takes too long) answers its own
  sentence.

  The file is written to a temporary file of the calling process, read by `pdftotext -enc UTF-8
  <file> -` with no shell, and the tool is stopped after `:timeout` milliseconds.

      config :mishka_automation, MishkaAutomation.Knowledge.Parser.Pdf,
        command: "pdftotext",
        timeout: 30_000

  `command` is a name found on the `PATH`, or a full path; the options a parse is handed
  (`MishkaAutomation.Knowledge.Parser.parse/3`) win over these.
  """
  use MishkaAutomation.Knowledge.Parser,
    key: "pdf",
    label: "PDF",
    summary: "Reads a PDF's text through pdftotext, when the server has it.",
    media_types: ["application/pdf"]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Parser.Text

  @impl true
  def parse(binary, options) when is_binary(binary) do
    with {:ok, command} <- command(options),
         {:ok, text} <- read(command, binary, options) do
      {:ok,
       %{
         title: nil,
         language: nil,
         blocks: text |> String.replace("\f", "\n\n") |> Text.paragraphs()
       }}
    end
  end

  @doc "Whether this server can read a PDF: `pdftotext` (or the `command` set) is found."
  @spec available?() :: boolean()
  def available?, do: match?({:ok, _path}, command(%{}))

  defp command(options) do
    case options |> setting(:command, "pdftotext") |> System.find_executable() do
      nil -> {:error, gettext("PDF reading is not set up on this server.")}
      path -> {:ok, path}
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp read(command, binary, options) do
    path = Plug.Upload.random_file!("mishka_pdf")
    File.write!(path, binary)

    task =
      Task.async(fn ->
        System.cmd(command, ["-enc", "UTF-8", "-q", path, "-"], stderr_to_stdout: false)
      end)

    result =
      case Task.yield(task, setting(options, :timeout, 30_000)) ||
             Task.shutdown(task, :brutal_kill) do
        {:ok, {text, 0}} -> text(text)
        {:ok, {_output, _status}} -> {:error, gettext("The PDF could not be read.")}
        _late -> {:error, gettext("The PDF took too long to read.")}
      end

    File.rm(path)
    result
  end

  defp text(text) do
    case String.valid?(text) and String.trim(text) != "" do
      true ->
        {:ok, text}

      false ->
        {:error, gettext("The PDF has no text to read. It may hold only pictures of pages.")}
    end
  end

  # A parse's own `options` first (a test names its command), then the app env.
  defp setting(options, key, default),
    do:
      Map.get_lazy(options, key, fn ->
        :mishka_automation |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)
      end)
end
