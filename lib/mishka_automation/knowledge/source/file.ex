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
    kind: :file

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Runtime.Media
  alias MishkaCmsCore.Runtime.Media.Storage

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
    with {:ok, media} <- media(id, actor, site_id),
         {:ok, type} <- type(media),
         :ok <- size(media),
         {:ok, bytes} <- bytes(media, site_id) do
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

  defp media(id, actor, site_id) do
    case Ash.get(Media, id, actor: actor, tenant: site_id) do
      {:ok, media} -> {:ok, media}
      {:error, _gone_or_refused} -> missing()
    end
  end

  defp missing, do: {:error, gettext("This file is not in the media library of this site.")}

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

  # sobelow_skip ["Traversal.FileModule"]
  defp bytes(media, site_id) do
    case Storage.find(site_id, media.relative_path) do
      :local ->
        with {:ok, %{active: path}} <- Media.storage_paths(media.relative_path, site_id),
             {:ok, bytes} <- File.read(path),
             do: {:ok, bytes},
             else: (_missing -> unread())

      {:ok, provider, file} ->
        with {:ok, path} <- Storage.download(provider, file),
             {:ok, bytes} <- File.read(path) do
          File.rm(path)
          {:ok, bytes}
        else
          _missing -> unread()
        end

      {:error, _reason} ->
        unread()
    end
  end

  defp unread, do: {:error, gettext("The file could not be read from where the site keeps it.")}
end
