# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MediaFile do
  @moduledoc """
  A file of a site's media library (`MishkaCmsCore.Runtime.Media`) as Automation reads one, for
  Knowledge's source `file` and for the picture an AI step looks at (`MishkaAutomation.AI.Picture`).

  The row is read as the person asked for (the library's own `:read` and policies, on the site), so
  a file they may not see is "not in the media library of this site". Its bytes come from where the
  site keeps them: the site's own folder (`MishkaCmsCore.Runtime.Media.storage_paths/2`), or the
  provider of the row (`MishkaCmsCore.Runtime.Media.Storage.find/2` and `download/2`). Nothing is
  written to the library, and nothing is ever got from an address.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Runtime.Media
  alias MishkaCmsCore.Runtime.Media.{Derivatives, Provider, Storage}

  @doc "The file `id` of `site_id` as `actor` may read it, or the sentence that says it is not there."
  @spec get(String.t(), map() | nil, String.t()) :: {:ok, Media.t()} | {:error, String.t()}
  def get(id, actor, site_id) do
    case Ash.get(Media, id, actor: actor, tenant: site_id) do
      {:ok, media} ->
        {:ok, media}

      {:error, _gone_or_refused} ->
        {:error, gettext("This file is not in the media library of this site.")}
    end
  end

  @doc "The bytes of the file `media` of `site_id`."
  @spec bytes(map(), String.t()) :: {:ok, binary()} | {:error, String.t()}
  # sobelow_skip ["Traversal.FileModule"]
  def bytes(media, site_id) do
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

  @doc """
  The bytes of the smaller copy `name` the CMS keeps of the picture `media`
  (`MishkaCmsCore.Runtime.Media.Derivatives`), made now when it is not there yet. `:none` for a
  picture it keeps no such copy of, such as one that moves.
  """
  @spec smaller(map(), String.t(), atom()) :: {:ok, binary()} | :none | {:error, String.t()}
  def smaller(media, site_id, name) do
    with {:ok, spec} <- Derivatives.spec(name),
         {:ok, _made} <- Derivatives.make(site_id, media.relative_path),
         {:ok, bytes} <- copy(media, site_id, "#{name}.#{spec[:format] || :webp}") do
      {:ok, bytes}
    else
      {:error, _down} -> unread()
      _no_such_copy -> :none
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp copy(media, site_id, name) do
    case Storage.find(site_id, media.relative_path) do
      :local ->
        with {:ok, dir} <- Derivatives.dir(site_id, media.relative_path),
             {:error, _missing} <- File.read(Path.join(dir, name)),
             do: :none

      {:ok, provider, file} ->
        case Provider.stream(provider, site_id, Storage.key(file, name), []) do
          {:ok, chunks} -> {:ok, Enum.join(chunks)}
          _missing -> :none
        end

      {:error, _reason} = error ->
        error
    end
  end

  defp unread, do: {:error, gettext("The file could not be read from where the site keeps it.")}
end
