# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Parser.Pdf do
  @moduledoc """
  The core parser `pdf`: a PDF's text through `pdftotext` (Poppler), when the server has it, a
  paragraph between blank lines and a page break as a break between paragraphs. A server without
  it answers "PDF reading is not set up on this server." with what to install (Poppler: `brew
  install poppler`, or `apt install poppler-utils`), and the file stays where it is; Settings,
  Knowledge shows PDF reading as off (`ready/0`). A PDF
  the tool cannot read (no text in it, a broken file, one that takes too long) answers its own
  sentence.

  The file is written to a temporary file of the calling process and read by `pdftotext -enc
  UTF-8 <file> -` through a port, with no shell. Its OS process is killed (`kill -KILL`) when it
  runs past `:timeout` milliseconds, or when its text passes `:max_bytes` (20 MB, the largest
  file a memory takes, `MishkaAutomation.Knowledge.Source.File.max_bytes/0`): reading stops at
  that chunk, and the parse answers once the OS has ended the tool, so none outlives it.

      config :mishka_automation, MishkaAutomation.Knowledge.Parser.Pdf,
        command: "pdftotext",
        timeout: 30_000,
        max_bytes: 20_000_000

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

  @max_bytes 20_000_000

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

  @doc """
  Whether this server can read a PDF: `pdftotext` (or the `command` set, or `options`'
  `command`) is found on the `PATH` now, else the sentence that says what to install.
  """
  @impl true
  @spec ready(map()) :: :ok | {:error, String.t()}
  def ready(options \\ %{}) do
    with {:ok, _path} <- command(options), do: :ok
  end

  defp command(options) do
    case options |> setting(:command, "pdftotext") |> System.find_executable() do
      nil ->
        {:error,
         gettext(
           "PDF reading is not set up on this server. Install Poppler, which gives pdftotext (brew install poppler, or apt install poppler-utils), then try again."
         )}

      path ->
        {:ok, path}
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp read(command, binary, options) do
    path = Plug.Upload.random_file!("mishka_pdf")
    File.write!(path, binary)

    port =
      Port.open({:spawn_executable, command}, [
        :binary,
        :exit_status,
        :use_stdio,
        args: ["-enc", "UTF-8", "-q", path, "-"]
      ])

    deadline = System.monotonic_time(:millisecond) + setting(options, :timeout, 30_000)
    result = collect(port, deadline, setting(options, :max_bytes, @max_bytes), [], 0)

    File.rm(path)
    result
  end

  # The tool's output, chunk by chunk, until it ends, its time is up or its text passes the
  # bytes a PDF may keep; the last two kill its OS process and wait for it to end, so no tool
  # outlives its parse.
  defp collect(port, deadline, max_bytes, chunks, size) do
    receive do
      {^port, {:data, chunk}} when size + byte_size(chunk) > max_bytes ->
        killed(port, gettext("The PDF's text is too long to keep."))

      {^port, {:data, chunk}} ->
        collect(port, deadline, max_bytes, [chunks, chunk], size + byte_size(chunk))

      {^port, {:exit_status, 0}} ->
        chunks |> IO.iodata_to_binary() |> text()

      {^port, {:exit_status, _status}} ->
        {:error, gettext("The PDF could not be read.")}
    after
      max(deadline - System.monotonic_time(:millisecond), 0) ->
        killed(port, gettext("The PDF took too long to read."))
    end
  end

  defp killed(port, sentence) do
    with {:os_pid, os_pid} <- Port.info(port, :os_pid) do
      System.cmd("kill", ["-KILL", Integer.to_string(os_pid)])
      ended(port)
    end

    {:error, sentence}
  end

  # The port tells its tool's end once the OS has reaped it; what it wrote meanwhile is dropped.
  defp ended(port) do
    receive do
      {^port, {:data, _chunk}} -> ended(port)
      {^port, {:exit_status, _status}} -> :ok
    end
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
