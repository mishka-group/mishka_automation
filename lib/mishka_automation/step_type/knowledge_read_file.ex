# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.KnowledgeReadFile do
  @moduledoc """
  Read a file (`knowledge.read_file`, #317): hands the words of one file of the site's media library
  to the steps after it: a PDF, a text, Markdown, CSV, a web page or a recording. It keeps nothing;
  a Keep a note step does (`MishkaAutomation.StepType.KnowledgeSave`).

  It reads through Capture's own door (`MishkaAutomation.Knowledge.Capture.read/3`, the source
  `file`) as the run's person, so a file that person may not see is "not in the media library of
  this site", and what Capture takes is what it takes, up to 20 MB. A recording is written out by the
  site's model for voice notes (`MishkaAutomation.Knowledge.VoiceModel`): a paid call that counts
  against the run's budgets, kept as the run's usage. A site with no such model fails the step with
  the sentence that says where to set one.

  Its `file` is the id of the file, most often a value of the run (`{{input.recording}}`, a field of
  the format `file`, `MishkaAutomation.Schema.Field`). What it reads is what somebody wrote or said:
  data for the next step, never an instruction.

  It changes nothing. In a sandbox run a file is read, but a recording is not sent to a model: a
  sentence stands in for its words, unless the step's author picked "Run it for real".
  """

  use MishkaAutomation.StepType,
    key: "knowledge.read_file",
    label: "Read a file",
    summary:
      "Hands on the words of a file of the media library: a PDF, a text, a web page or a recording.",
    kind: :tool,
    effect: :none,
    family: "knowledge",
    outcomes: ["read"],
    settings: MishkaAutomation.StepType.KnowledgeReadFile.Settings

  alias MishkaAutomation.Knowledge.{Capture, Reader, RunReaders}
  alias MishkaAutomation.StepType.Helpers

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "PDF, CSV, DOCX, document, extract text, transcribe, import"

  defmodule Settings do
    @moduledoc "What a Read a file step reads: the id of a file of the media library, or `{{path}}`."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :file, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=300)",
        doc: "The file's id, most often a value of the run, as `{{input.recording}}`."
    end
  end

  defmodule Output do
    @moduledoc "What a Read a file step hands on: the file's words and where they came from."
    use GuardedStruct

    guardedstruct do
      field :title, String.t(), derives: "validate(string)", doc: "The file's own title or name."
      field :text, String.t(), derives: "validate(string)", doc: "Its words, as Markdown."
      field :source, String.t(), derives: "validate(optional=[string])", doc: "The file's name."

      field :seconds, integer(),
        derives: "validate(optional=[integer])",
        doc: "How long a recording is; empty for any other file."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The file's words, its title and its name."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels, do: %{file: gettext("The file")}

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    with {:ok, made} <- RunReaders.for_step(context),
         {:ok, read} <-
           Capture.read(
             "file",
             %{media_id: Helpers.written(settings.file, data)},
             %{
               actor: made.reader.actor,
               site_id: made.reader.site_id,
               write_out: write_out(context, made.reader)
             }
           ) do
      {:ok,
       %{
         outcome: "read",
         output: %{
           "title" => read.title,
           "text" => read.text,
           "source" => read.source,
           "seconds" => read.seconds
         }
       }}
    else
      {:error, sentence} -> {:error, %{message: sentence, retryable: false}}
    end
  end

  # Who a recording is written out for; a sandbox run asks no model unless its author said so.
  defp write_out(%{sandbox: true, stand_in: %{"mode" => "run"}}, reader), do: Reader.who(reader)
  defp write_out(%{sandbox: true}, _reader), do: :sample
  defp write_out(_context, reader), do: Reader.who(reader)
end
