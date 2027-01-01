# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Page.CaptureForm do
  @moduledoc """
  Capture on the Knowledge page (#237, design board Knowledge): what the person has, a link, a
  pasted text, a file of the site's media library or a chat message, and the one box for it,
  saved through `MishkaAutomation.Knowledge.Capture.start/4`. The answer is the capture,
  `capture`, whose five steps the page then follows.

  A master on All sites picks the site it is kept on first (`site_id`); the capture, its note and a file
  uploaded with it are that site's.

  A source's own check answers on the box it checks ("A link starts with https:// and names a
  site.", "Choose a file first.", "There is nothing to save yet.").
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Knowledge.Page.CaptureForm
  alias MishkaAutomation.Knowledge.Source
  alias MishkaAutomationWeb.{FormState, Pickers}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Media

  @sources ~w(link text file chat_message)
  @media ~w(admin:dashboard:runtime:media admin:api:runtime:media)

  # `:mime` knows no `.m4a` and no `.ogg`, so those two go in as `audio/*`; the library checks the file.
  @uploads ~w(.pdf .md .markdown .txt .csv .html .htm .mp4 .webm .mp3 .wav audio/*)

  mishka_gervaz do
    form do
      identity do
        name :knowledge_capture
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      events do
        submit MishkaAutomation.Knowledge.Page.CaptureSubmit
      end

      groups do
        group :capture do
          fields [:site_id, :source, :url, :text, :message, :media_id, :upload]
        end
      end

      uploads do
        upload :upload do
          field :upload
          accept @uploads
          max_entries 1
          max_file_size 20_000_000
          auto_upload true
          style :file_input

          ui do
            label fn -> dgettext("mishka_gervaz", "Or upload a new file") end
          end
        end
      end

      fields do
        field :site_id, :relation do
          resource MishkaCmsCore.Runtime.Site
          restricted true
          show_on :create
          display_field :name
          search_field :name
          mode :search
          marks_dirty false

          ui do
            label &SiteField.label/0
          end
        end

        field :source, :segmented do
          default "link"
          options &CaptureForm.source_options/0
          marks_dirty false

          ui do
            label fn -> dgettext("mishka_gervaz", "What do you have?") end
            label_class "sr-only"
            extra %{look: :pills}
          end
        end

        field :url, :text do
          max_length 2000
          visible &CaptureForm.link?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "A link to keep") end
            label_class "sr-only"

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "https://ash-hq.org/blog/your-app-already-has-an-mcp-server"
              )
            end
          end
        end

        field :text, :textarea do
          max_length 200_000
          visible &CaptureForm.text?/1

          ui do
            rows 3
            label fn -> dgettext("mishka_gervaz", "Text to keep") end
            label_class "sr-only"

            placeholder fn ->
              dgettext("mishka_gervaz", "Paste the text to keep. A paragraph or a whole page.")
            end
          end
        end

        field :message, :textarea do
          max_length 200_000
          visible &CaptureForm.chat?/1

          ui do
            rows 3
            label fn -> dgettext("mishka_gervaz", "A chat message to keep") end
            label_class "sr-only"

            placeholder fn ->
              dgettext("mishka_gervaz", "Paste the message, or forward it to a bot of your team.")
            end
          end
        end

        field :media_id, :relation do
          resource Media
          display_field :name
          search_field :name
          mode :search
          load &CaptureForm.files/2
          visible &CaptureForm.file?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "A file to keep") end
            label_class "sr-only"

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "Choose a file from the media library (PDF, text, Markdown, CSV, a recording)"
              )
            end
          end
        end

        field :upload, :upload do
          visible &CaptureForm.upload?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Or upload a new file") end

            description &CaptureForm.upload_text/0
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:site_id, :source, :url, :text, :message, :media_id]
      argument :upload, {:array, :map}
      manual MishkaAutomation.Knowledge.Page.CaptureForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true

    attribute :source, :string,
      allow_nil?: false,
      public?: true,
      default: "link",
      constraints: [match: ~r/\A(link|text|file|chat_message)\z/]

    attribute :url, :string, public?: true, constraints: [max_length: 2000]
    attribute :text, :string, public?: true, constraints: [max_length: 200_000, trim?: false]
    attribute :message, :string, public?: true, constraints: [max_length: 200_000, trim?: false]
    attribute :media_id, :uuid, public?: true

    attribute :capture, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.KnowledgeCapture]

    attribute :kept, :map, public?: true
  end

  @doc "The four segments of Capture: Link, Pasted text, File and Chat message."
  @spec source_options() :: [keyword()]
  def source_options,
    do: [
      [label: gettext("Link"), value: "link"],
      [label: gettext("Pasted text"), value: "text"],
      [label: gettext("File"), value: "file"],
      [label: gettext("Chat message"), value: "chat_message"]
    ]

  @doc "What a new file may be: the ends of its name, or `audio/*` for the recordings `:mime` does not know."
  @spec uploads() :: [String.t()]
  def uploads, do: @uploads

  @doc "What the upload says a new file may be."
  @spec upload_text() :: String.t()
  def upload_text do
    dgettext(
      "mishka_gervaz",
      "It is added to the media library of the site, then kept. PDF, text, Markdown, CSV, a web page or a recording (mp3, m4a, wav, ogg, mp4 or webm), up to 20 MB."
    )
  end

  @doc "The capture sources the segments name, in their order."
  @spec sources() :: [String.t()]
  def sources, do: @sources

  @doc "Whether the form `state` asks for a link."
  @spec link?(map()) :: boolean()
  def link?(state), do: picked(state) == "link"

  @doc "Whether the form `state` asks for a pasted text."
  @spec text?(map()) :: boolean()
  def text?(state), do: picked(state) == "text"

  @doc "Whether the form `state` asks for a chat message."
  @spec chat?(map()) :: boolean()
  def chat?(state), do: picked(state) == "chat_message"

  @doc "Whether the form `state` asks for a file of the media library."
  @spec file?(map()) :: boolean()
  def file?(state), do: picked(state) == "file"

  @doc """
  Whether the form `state` offers to upload a new file: it asks for a file, and the person may
  add files to the media library (`admin:dashboard:runtime:media`, the library's own upload
  rule), so nobody is shown an upload the library would refuse.
  """
  @spec upload?(map()) :: boolean()
  def upload?(state), do: file?(state) and uploads?(Map.get(state, :current_user))

  @doc "Whether `user` may add files to the media library, so Capture offers them an upload."
  @spec uploads?(map() | nil) :: boolean()
  def uploads?(user) when is_map(user),
    do: AccessPermissions.match?(user, %{}, permissions: @media)

  def uploads?(_nobody), do: false

  defp picked(state), do: FormState.value(state, :source, "link")

  @doc """
  Keeps the media picker to the files of the form's site Knowledge reads
  (`MishkaAutomation.Knowledge.Source.File.formats/0`), the newest first.
  """
  @spec files(Ash.Query.t(), map()) :: Ash.Query.t()
  def files(query, state) do
    formats = Source.File.formats()
    site_id = Pickers.site_id(state)

    query
    |> Ash.Query.filter(site_id == ^site_id and format in ^formats)
    |> Ash.Query.sort(inserted_at: :desc)
  end
end

defmodule MishkaAutomation.Knowledge.Page.CaptureForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Knowledge.Page.CaptureForm`: starts the capture of the picked source
  as the person on the page (`MishkaAutomation.Knowledge.Capture.start/4`). A refusal is put on
  the box it is about, and on Site while a master on All sites named none. A link the person already reads a note of starts nothing: the answer's
  `kept` names that note (`id`, `site_id`, `title`, `memory`, `url`), so the page offers Open it and Keep
  another copy. While a capture of the person's runs or asks where it belongs, a Save starts
  nothing and is refused on the box ("Pick where it belongs first.", "It is being captured. One
  moment."), whatever sent it, so the one waiting can still be placed. Two reads before the
  capture: the one under way, and a link's note.

  A file uploaded on the form (`upload`, as gervaz hands it over: a staged copy and its name) is
  added to the site's media library first, through the library's own `upload` action and its
  checks (its kinds and sizes), the staged path checked as the library checks a form's upload
  (`MishkaCmsCore.Runtime.Media.staged_upload/2`); the capture then reads that file. A file whose
  name and size say already that it cannot be kept (a recording on a site with no model for voice
  notes, a PDF on a server that reads none) is refused before the library stores it
  (`MishkaAutomation.Knowledge.Source.File.takes/3`), and so is one that cannot be read or holds no
  text (`MishkaAutomation.Knowledge.Source.File.readable/3`): the file is read once here and once by
  its capture. An upload wins over a file picked from the library. Where the library holds a file of
  the same name and another kind, it goes in under a free one (`refunds-md.md` beside `refunds.csv`).
  """

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Knowledge.{Capture, Source}
  alias MishkaAutomation.Scope
  alias MishkaCmsCore.Runtime.Media

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    case changeset |> Changeset.get_attribute(:site_id) |> FormSite.of(actor) do
      {:ok, site_id} when is_binary(site_id) -> saved(changeset, Scope.on_site(actor, site_id))
      _none -> {:error, InvalidAttribute.exception(field: :site_id, message: no_site(actor))}
    end
  end

  defp no_site(%{site_id: nil}), do: gettext("Pick the site to keep it on.")
  defp no_site(_site_person), do: gettext("It can only be kept on your own site.")

  defp saved(changeset, actor) do
    source = Changeset.get_attribute(changeset, :source)
    input = input(changeset, source)

    with :ok <- free(actor),
         nil <- kept(source, input, actor) do
      started(changeset, source, input, actor)
    else
      {:error, sentence} ->
        {:error, InvalidAttribute.exception(field: field(source), message: sentence)}

      note ->
        {:ok, struct(changeset.resource, %{id: Ash.UUID.generate(), source: source, kept: note})}
    end
  end

  # One capture of the person's on the page at a time: while one runs or asks where it belongs, a
  # Save by any means (the button, Enter in the box) starts nothing, so the one waiting is never
  # left behind (`MishkaAutomation.Knowledge.Capture.current/2`).
  defp free(%{site_id: site_id} = actor) do
    case Capture.current(actor, site_id) do
      nil -> :ok
      %{state: :asking} -> {:error, gettext("Pick where it belongs first.")}
      _running -> {:error, gettext("It is being captured. One moment.")}
    end
  end

  # A link the person reads a note of already is not captured again at once: the page says so,
  # with Open it and Keep another copy (`MishkaAutomation.Knowledge.Capture.kept_link/4`).
  defp kept("link", %{url: url}, %{site_id: site_id} = actor) when is_binary(url) do
    case Capture.kept_link(url, actor, site_id, :any) do
      nil -> nil
      note -> Map.merge(note, %{url: String.trim(url), site_id: site_id})
    end
  end

  defp kept(_source, _input, _actor), do: nil

  # A file uploaded on the form becomes a file of the site's media library first, through the
  # library's own `upload` action and its checks, and the capture reads that file.
  defp started(changeset, "file", %{upload: [%{path: path} = file | _rest]}, actor) do
    site_id = actor.site_id

    with {:ok, staged} <- staged(path, site_id),
         :ok <- taken(staged, file[:client_name], site_id),
         {:ok, media} <- uploaded(staged, file[:client_name], actor, site_id) do
      started(changeset, "file", %{media_id: media.id}, actor)
    else
      {:error, sentence} ->
        {:error, InvalidAttribute.exception(field: :upload, message: sentence)}
    end
  end

  defp started(changeset, source, input, actor) do
    case Capture.start(source, Map.delete(input, :upload), actor, site_id: actor.site_id) do
      {:ok, capture} ->
        {:ok,
         struct(changeset.resource, %{id: Ash.UUID.generate(), source: source, capture: capture})}

      {:error, sentence} ->
        {:error, InvalidAttribute.exception(field: field(source), message: sentence)}
    end
  end

  defp input(changeset, "link"), do: %{url: Changeset.get_attribute(changeset, :url)}

  defp input(changeset, "file"),
    do: %{
      media_id: Changeset.get_attribute(changeset, :media_id),
      upload: Changeset.get_argument(changeset, :upload)
    }

  defp input(changeset, "chat_message"),
    do: %{text: Changeset.get_attribute(changeset, :message)}

  defp input(changeset, _text), do: %{text: Changeset.get_attribute(changeset, :text)}

  defp staged(path, site_id) when is_binary(path) and is_binary(site_id) do
    case Media.staged_upload(path, site_id) do
      {:ok, staged} -> {:ok, staged}
      :error -> {:error, gettext("The file could not be added to the media library.")}
    end
  end

  defp staged(_path, _site_id),
    do: {:error, gettext("The file could not be added to the media library.")}

  # What its name, its size and its text say already is said before the library stores the file.
  # sobelow_skip ["Traversal.FileModule"]
  defp taken(path, name, site_id) do
    name = name || Path.basename(path)

    with {:ok, %{size: size}} <- File.stat(path),
         :ok <- Source.File.takes(name, size, site_id),
         {:ok, bytes} <- File.read(path) do
      Source.File.readable(name, bytes, site_id)
    else
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      {:error, _gone} -> {:error, gettext("The file could not be added to the media library.")}
    end
  end

  defp uploaded(path, name, actor, site_id) do
    name = free_name(name || Path.basename(path), actor, site_id)

    Media
    |> Ash.ActionInput.for_action(
      :upload,
      %{file: Ash.Type.File.from_path(path), original_filename: name},
      actor: actor,
      tenant: site_id
    )
    |> Ash.run_action()
    |> case do
      {:ok, media} -> {:ok, media}
      {:error, error} -> {:error, refusal(error, name)}
    end
  end

  # The library's names leave the ending out, so `refunds.csv` there takes the name of `refunds.md`: a
  # file of another kind goes in as `refunds-md.md`. One of the same kind keeps its name and is refused.
  defp free_name(name, actor, site_id) do
    ending = Path.extname(name)
    kind = ending |> String.trim_leading(".") |> String.downcase()

    Media
    |> Ash.Query.filter(name == ^Media.upload_name(name))
    |> Ash.Query.select([:id, :format])
    |> Ash.read_one(actor: actor, tenant: site_id)
    |> case do
      {:ok, %{format: format}} when format != kind -> "#{Path.rootname(name)}-#{kind}#{ending}"
      _free_or_the_same -> name
    end
  end

  # Why the library would not take the file, in the words its upload refused it with; a name the
  # site's library holds already (its names are one a site) says so, and where to find it.
  defp refusal(%Ash.Error.Invalid{errors: [%{field: :file} = error | _rest]}, _name),
    do: Capture.sentence(error)

  defp refusal(%Ash.Error.Invalid{errors: errors}, name) do
    case Enum.any?(errors, &match?(%{field: :name}, &1)) do
      true ->
        gettext(
          "A file named \"{$name}\" is in the media library already. Pick it above, or rename the file.",
          name: Path.rootname(name)
        )

      false ->
        refusal(nil, name)
    end
  end

  defp refusal(_error, _name), do: gettext("The file could not be added to the media library.")

  defp field("link"), do: :url
  defp field("file"), do: :media_id
  defp field("chat_message"), do: :message
  defp field(_text), do: :text
end
