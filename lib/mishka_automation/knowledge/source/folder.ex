# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.Folder do
  @moduledoc """
  The source `folder` (#238): the files of one folder of the site's media library (a
  `MishkaCmsCore.Runtime.MediaCategory`, the folder its `MishkaAutomation.KnowledgeSource` row
  names in `folder_id`), read again on the row's schedule. Each file a note can be made of (a
  PDF, a text, Markdown, CSV or a web page, `MishkaAutomation.Knowledge.Source.File.formats/0`; a
  recording is left to a person, since writing one out costs) is one entry, keyed by the file's id; its hash is its size and when it last changed, so a file
  that is replaced is kept again and one that is not is not read at all. Each is captured
  through the source `file` (up to 20 MB, through the core's storage).

  The folder is read as the person who added the source (the media library's own `:read` and
  policies), at most 1000 files, and a run is `complete`: a file that left the folder is gone.
  """
  use MishkaAutomation.Knowledge.Source,
    key: "folder",
    label: "A folder of files",
    summary: "Files in a folder of the media library.",
    mode: :capture,
    kind: :file,
    words: :ours

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Knowledge.Source.File, as: FileSource
  alias MishkaCmsCore.Runtime.{Media, MediaCategory}

  @max_files 1000

  @impl true
  def check_source(%{folder_id: id}) when is_binary(id), do: :ok
  def check_source(_source), do: {:error, gettext("Pick a folder of the media library.")}

  @impl true
  def check(input), do: FileSource.check(input)

  @impl true
  def fetch(input, context), do: FileSource.fetch(input, context)

  @impl true
  def entries(%{folder_id: id}, %{actor: actor, site_id: site_id}) when is_binary(id) do
    with {:ok, _folder} <- folder(id, actor, site_id) do
      formats = FileSource.formats() -- FileSource.recordings()

      files =
        Media
        |> Ash.Query.filter(media_category_id == ^id)
        |> Ash.Query.select([:id, :name, :size, :format, :updated_at])
        |> Ash.Query.sort(name: :asc)
        |> Ash.Query.limit(@max_files)
        |> Ash.read!(actor: actor, tenant: site_id)
        |> Enum.filter(&(String.downcase(to_string(&1.format)) in formats))

      {:ok,
       %{
         entries: Enum.map(files, &entry/1),
         complete: length(files) < @max_files,
         failed: 0,
         refused: 0
       }}
    end
  end

  def entries(_source, _context), do: {:error, gettext("The folder of this source is gone.")}

  defp folder(id, actor, site_id) do
    case Ash.get(MediaCategory, id, actor: actor, tenant: site_id) do
      {:ok, folder} -> {:ok, folder}
      {:error, _gone} -> {:error, gettext("The folder of this source is gone.")}
    end
  end

  defp entry(media) do
    %{
      key: media.id,
      title: String.slice(media.name, 0, 200),
      hash: "#{media.size}:#{DateTime.to_unix(media.updated_at, :microsecond)}",
      source: "file",
      input: %{media_id: media.id}
    }
  end

  @doc "The folders of `site_id` `actor` may read, by name with the folders above it, for the form."
  @spec folders(map() | nil, String.t() | nil) :: [{String.t(), String.t()}]
  def folders(nil, _site_id), do: []
  def folders(_actor, nil), do: []

  def folders(actor, site_id) do
    MediaCategory
    |> Ash.Query.load(:path_label)
    |> Ash.Query.limit(500)
    |> Ash.read!(actor: actor, tenant: site_id)
    |> Enum.map(&{&1.path_label || &1.name, &1.id})
    |> Enum.sort_by(&String.downcase(elem(&1, 0)))
  end
end
