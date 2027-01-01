# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.File do
  @moduledoc """
  The capturing source `file`: a file of the site's media library (`MishkaCmsCore.Runtime.Media`),
  up to 20 MB: a PDF, a text, Markdown, CSV, a web page or a recording. Its input is
  `%{media_id: id}`. A recording (`recordings/0`; an mp4 or a webm is read for its sound) is written
  out by the site's model for voice notes (`MishkaAutomation.Knowledge.VoiceModel`), so only a
  capture a person starts takes one.

  The file's row is read as the person (the media library's own `:read` and policies, on the
  site), so a file they may not see is "not in the media library of this site"; its bytes come
  through the core's storage, wherever the site keeps them: the site's own folder
  (`MishkaCmsCore.Runtime.Media.storage_paths/2`) or the provider of the row
  (`MishkaCmsCore.Runtime.Media.Storage.find/2` and `download/2`). Nothing is written to the
  media library.
  """
  use MishkaAutomation.Knowledge.Source,
    key: "file",
    label: "File",
    summary:
      "Keeps a file of the media library: a PDF, a text, Markdown, a spreadsheet or a recording.",
    mode: :capture,
    kind: :file,
    words: :ours

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.{Capture, Parser}
  alias MishkaAutomation.MediaFile

  @max_bytes 20_000_000
  @types %{
    "pdf" => "application/pdf",
    "md" => "text/markdown",
    "markdown" => "text/markdown",
    "txt" => "text/plain",
    "text" => "text/plain",
    "csv" => "text/csv",
    "html" => "text/html",
    "htm" => "text/html"
  }
  @recordings %{
    "mp3" => "audio/mpeg",
    "m4a" => "audio/mp4",
    "mp4" => "audio/mp4",
    "wav" => "audio/wav",
    "webm" => "audio/webm",
    "ogg" => "audio/ogg"
  }

  @doc "The most a file may be: 20 MB."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc """
  Whether a new file named `name`, of `size` bytes, can be kept for `site_id` now, or the sentence
  its capture would end with. Asked before the file is stored, so a refused one leaves nothing in
  the media library.
  """
  @spec takes(String.t(), non_neg_integer(), String.t()) :: :ok | {:error, String.t()}
  def takes(name, size, site_id) do
    with {:ok, type} <- named(name),
         :ok <- size(%{size: size}),
         do: Parser.takes(type, size, site_id)
  end

  @doc """
  Whether the `bytes` of a new file named `name` can be read, or the sentence its capture would end
  with (`MishkaAutomation.Knowledge.Capture.readable/3`). Asked after `takes/3`, before the file is
  stored.
  """
  @spec readable(String.t(), binary(), String.t()) :: :ok | {:error, String.t()}
  def readable(name, bytes, site_id) do
    with {:ok, type} <- named(name), do: Capture.readable(type, bytes, site_id)
  end

  defp named(name), do: type(%{format: name |> Path.extname() |> String.trim_leading(".")})

  @doc "The formats (a media row's `format`) a file may have to be read."
  @spec formats() :: [String.t()]
  def formats, do: Map.keys(@types) ++ recordings()

  @doc "The formats of `formats/0` that are recordings."
  @spec recordings() :: [String.t()]
  def recordings, do: Map.keys(@recordings)

  @impl true
  def check(%{media_id: id}) when is_binary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, _id} -> :ok
      :error -> chosen()
    end
  end

  def check(_input), do: chosen()

  defp chosen, do: {:error, gettext("Choose a file first.")}

  @impl true
  def fetch(%{media_id: id}, %{actor: actor, site_id: site_id}) do
    with {:ok, media} <- MediaFile.get(id, actor, site_id),
         {:ok, type} <- type(media),
         :ok <- size(media),
         {:ok, bytes} <- MediaFile.bytes(media, site_id) do
      {:ok,
       %{
         title: media.name |> Path.rootname() |> String.slice(0, 90),
         text: bytes,
         media_type: type,
         source: String.slice(media.name, 0, 300),
         tags: [String.downcase(to_string(media.format))]
       }}
    end
  end

  defp type(%{format: format}) do
    case @types |> Map.merge(@recordings) |> Map.fetch(String.downcase(to_string(format))) do
      {:ok, type} ->
        {:ok, type}

      :error ->
        {:error,
         gettext("A file can be a PDF, a text, Markdown, CSV, a web page or a recording.")}
    end
  end

  defp size(%{size: size}) when size <= @max_bytes, do: :ok
  defp size(_media), do: {:error, gettext("A file can be at most 20 MB.")}
end
