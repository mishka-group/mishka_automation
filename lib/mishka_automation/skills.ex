# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Skills do
  @moduledoc """
  Skills (#262): a folder with a `SKILL.md`, the reusable instructions an AI step sends with every
  call. Its rows
  are `MishkaAutomation.Skill` (one a site, or a global one every site reads), its versions
  `MishkaAutomation.SkillVersion`, their files `MishkaAutomation.SkillFile` and each use
  `MishkaAutomation.SkillUse`.

  ## A folder

  One shape for every way a skill comes in (`MishkaAutomation.Skills.Folder`): a form's files, a
  folder imported with `mix mishka_automation.skill.import`, and a plugin's skill. Its `SKILL.md`
  starts with front matter, read the way Jido 3 reads it (`Jido.AI.Skill`, which reads only a
  folder on disk, so its rules are kept here for rows too):

      ---
      name: house-style
      description: A step writes or edits a post for the blog.
      ---
      Write short sentences. Read examples/good-post.md before a long post.

    * `name` is the folder's name: small letters, digits and `-`, starting with a letter, at most
      40 characters; one name a site, its global skills and the plugins' included;
    * `description` says when it applies, at most 1024 characters;
    * the front matter holds at most 4 KB, its lists and maps nested at most 16 deep, checked
      before it is parsed, so no front matter keeps the YAML parser busy;
    * the body is its instructions, and the whole `SKILL.md` at most 500 lines;
    * at most 20 files and 200 KB in all, each file UTF-8 text; a path is relative and stays
      inside the folder (`Path.safe_relative/1`), with no hidden part;
    * no file holds `<<<skill` or `skill>>>`, the fence a skill's text is sent in (`fenced/1`).

  Each file has a kind from its path (`kind_of/1`: Instructions, Example, Reference or Script) and
  a size in tokens (one for every four bytes, `MishkaAutomation.Spend.Gate.tokens/1`). Only
  `SKILL.md` is always sent; another file is read only when `SKILL.md` names its path and the
  model asks for it. A script is never run here: it is text the model may read.

  ## Plugin skills

  An extension ships skills on `"automation:skills"` (`MishkaAutomation.Events.skills/0`): its
  plugin appends to `skills` a folder's path on disk, a module whose `skill/0` answers the
  folder's attributes, or those attributes as a map. They show as global, read-only skills, after
  the site's and the global rows, and a row may not take their name.

      defmodule MyExtension.AutomationSkills do
        use MishkaInstaller.Event.Hook, event: "automation:skills", initial: %{priority: 50}

        @impl true
        def call(%{skills: skills} = data),
          do: {:reply, %{data | skills: skills ++ [Application.app_dir(:my_extension, "priv/skills/refunds")]}}
      end

  ## Reads

  They are the system's (`authorize?: false`): the actions they read (`SkillFile :live`,
  `Skill :library` and `:taken`, `SkillUse :counts`) refuse every person, and each filters by the
  site it is given.

    * `live/3`: the version of each named skill an AI step reads, in one query (and the plugins'
      event for a name no row has): the one that was live when its run started, so a version made
      live meanwhile is the next run's, and nothing of a skill that is turned off, whichever run
      asks;
    * `of_run/4`: what a step of a run asks for, `live/3` or, in a trial, `tried/3`;
    * `kept/2`: the versions a coding task was made with (`MishkaAutomation.CodingTask`'s `skills`),
      live or not, in one query;
    * `library/2`: the Library's cards, a page at a time, with the steps that used each and the
      share of their runs that loaded it: one query for the counts, one for the rows (one more a
      plugin skill) and those of the categories (`MishkaAutomation.Skills.Categories.list/2`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.{Bot, Events, Markdown, Skill, SkillFile, SkillUse}
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Resources.Preparations.SkillLibrary
  alias MishkaAutomation.Skills.{Categories, Folder}
  alias MishkaAutomation.Spend.Gate

  @most_files 20
  @most_bytes 200_000
  @most_lines 500
  @most_front 4_096
  @most_depth 16
  @fence_open "<<<skill"
  @fence_close "skill>>>"
  @scripts ~w(.sh .bash .py .rb .js .mjs .ts .exs .ex .lua .pl .ps1)

  @typedoc "A skill as a step reads it: the text and the files of one version, its `version_id` nil for a plugin's."
  @type live :: %{
          required(:slug) => String.t(),
          required(:title) => String.t(),
          required(:description) => String.t(),
          required(:instructions) => String.t(),
          required(:skill_id) => String.t() | nil,
          optional(:version_id) => String.t() | nil,
          required(:version) => pos_integer(),
          required(:off?) => boolean(),
          required(:files) => [
            %{path: String.t(), kind: atom(), text: String.t(), tokens: non_neg_integer()}
          ]
        }

  @doc "The limits of one folder: files, bytes in all and lines of `SKILL.md`."
  @spec limits() :: %{files: pos_integer(), bytes: pos_integer(), lines: pos_integer()}
  def limits, do: %{files: @most_files, bytes: @most_bytes, lines: @most_lines}

  @doc """
  The front matter and body of a `SKILL.md` text, checked as Jido 3 checks it
  (`MishkaAutomation.Skills.Front`): `{:ok, %{name:, description:, instructions:}}`, or
  `{:error, sentence}`.

      iex> MishkaAutomation.Skills.parse("---\\nname: tone\\ndescription: Any reply.\\n---\\nBe kind.")
      {:ok, %{name: "tone", description: "Any reply.", instructions: "Be kind."}}
  """
  @spec parse(String.t()) ::
          {:ok, %{name: String.t(), description: String.t(), instructions: String.t()}}
          | {:error, String.t()}
  def parse(text) when is_binary(text) do
    with true <- String.valid?(text) || {:error, gettext("SKILL.md is not UTF-8 text.")},
         {:ok, front, body} <- split(text),
         {:ok, yaml} <- settings(front),
         {:ok, front} <- front(yaml) do
      {:ok, %{name: front.name, description: front.description, instructions: body}}
    end
  end

  @doc "The settings that the YAML of a front matter names, read only while it is small: 4 KB, and 16 lists and maps inside each other."
  @spec settings(String.t()) :: {:ok, map()} | {:error, String.t()}
  def settings(front) do
    with :ok <- small_front(front), do: yaml(front)
  end

  defp split(text) do
    case {Markdown.front(text), text} do
      {{:ok, front, body}, _text} ->
        {:ok, front, String.trim(body)}

      {:none, "---" <> <<line_end, _rest::binary>>} when line_end in ~c"\r\n" ->
        {:error, gettext("The front matter of SKILL.md has no closing line \"---\".")}

      {:none, _no_front} ->
        {:error,
         gettext(
           "SKILL.md starts with its front matter: a line ---, its name and description, a line ---."
         )}
    end
  end

  defp small_front(front) when byte_size(front) > @most_front,
    do:
      {:error,
       gettext("The front matter of SKILL.md holds at most {$most} KB.",
         most: div(@most_front, 1024)
       )}

  defp small_front(front) do
    case depth(front, 0, 0) <= @most_depth do
      true ->
        :ok

      false ->
        {:error,
         gettext("The front matter of SKILL.md nests its lists and maps at most {$most} deep.",
           most: @most_depth
         )}
    end
  end

  defp depth(<<bracket, rest::binary>>, now, most) when bracket in [?[, ?{],
    do: depth(rest, now + 1, max(now + 1, most))

  defp depth(<<bracket, rest::binary>>, now, most) when bracket in [?], ?}],
    do: depth(rest, max(now - 1, 0), most)

  defp depth(<<_byte, rest::binary>>, now, most), do: depth(rest, now, most)
  defp depth(<<>>, _now, most), do: most

  defp yaml(front) do
    case YamlElixir.read_from_string(front) do
      {:ok, %{} = yaml} -> {:ok, yaml}
      _not_a_map -> {:error, gettext("The front matter of SKILL.md is not YAML with a name.")}
    end
  end

  defp front(yaml) do
    yaml
    |> Map.take(["name", "description"])
    |> Map.filter(fn {_key, value} -> is_binary(value) end)
    |> MishkaAutomation.Skills.Front.builder()
    |> case do
      {:ok, front} -> {:ok, front}
      {:error, errors} -> {:error, errors |> List.wrap() |> front_said()}
    end
  end

  defp front_said(errors) do
    case Enum.any?(errors, &match?(%{field: :name}, &1)) do
      true ->
        gettext(
          "The name in SKILL.md is the folder's name: small letters, digits and \"-\", starting with a letter, at most 40 characters."
        )

      false ->
        gettext("SKILL.md needs a line \"description:\" at the top, at most 1024 characters.")
    end
  end

  @doc """
  A whole folder checked (`MishkaAutomation.Skills.Folder`): `{:ok, folder}` with its `slug`,
  `summary` and `instructions` from `SKILL.md` and each file's kind and tokens, or
  `{:error, sentences}`.
  """
  @spec folder(map()) :: {:ok, Folder.t()} | {:error, [String.t()]}
  def folder(attrs) when is_map(attrs) do
    case Folder.builder(attrs) do
      {:ok, folder} ->
        {:ok, %{folder | files: Enum.map(folder.files, &sized/1)}}

      {:error, errors} ->
        {:error, errors |> List.wrap() |> first_faults() |> Enum.map(&said/1) |> Enum.uniq()}
    end
  end

  # With a file refused the folder is checked without its files, so what it would lack is not said.
  defp first_faults(errors) do
    case Enum.reject(errors, &match?(%{action: :folder}, &1)) do
      [] -> errors
      own -> own
    end
  end

  defp said(%{message: message}) when is_binary(message), do: message
  defp said(%{errors: errors}), do: errors |> List.wrap() |> Enum.map_join(" ", &said/1)
  defp said(_error), do: gettext("A file of the skill is not right.")

  @doc false
  @spec checked(map()) :: {:ok, map()} | {:error, map()}
  def checked(attrs) do
    files = Map.get(attrs, :files) || []

    with :ok <- one_skill_md(files),
         :ok <- most_files(files),
         :ok <- most_bytes(files),
         :ok <- unique_paths(files),
         :ok <- text_files(files),
         :ok <- unfenced(files),
         %{text: skill_md} = skill_md(files),
         :ok <- most_lines(skill_md),
         {:ok, parsed} <- skill_md |> parse() |> refused() do
      {:ok,
       attrs
       |> Map.merge(%{
         slug: parsed.name,
         summary: parsed.description,
         instructions: parsed.instructions,
         title: Map.get(attrs, :title) || parsed.name
       })}
    end
  end

  defp refused({:error, sentence}), do: {:error, error(sentence)}
  defp refused(ok), do: ok

  defp one_skill_md(files) do
    case Enum.count(files, &(&1.path == "SKILL.md")) do
      1 -> :ok
      _none -> {:error, error(gettext("A skill holds one SKILL.md at the top of its folder."))}
    end
  end

  defp most_files(files) when length(files) <= @most_files, do: :ok
  defp most_files(_files), do: {:error, error(too_many())}

  defp most_bytes(files) do
    case Enum.sum_by(files, &byte_size(&1.text)) do
      bytes when bytes <= @most_bytes -> :ok
      _too_big -> {:error, error(too_big())}
    end
  end

  defp too_many, do: gettext("A skill holds at most {$most} files.", most: @most_files)

  defp too_big,
    do: gettext("A skill's files hold at most {$most} KB in all.", most: div(@most_bytes, 1000))

  defp text_files(files) do
    case Enum.find(files, &(&1.path != "SKILL.md" and not String.valid?(&1.text))) do
      nil ->
        :ok

      file ->
        {:error,
         error(
           gettext("The file {$path} is not UTF-8 text: a skill's files are text.",
             path: file.path
           )
         )}
    end
  end

  defp unfenced(files) do
    case Enum.find(files, &String.contains?(&1.text, [@fence_open, @fence_close])) do
      nil ->
        :ok

      file ->
        {:error,
         error(
           gettext(
             "The file {$path} holds {$open} or {$close}, the marks a skill's text is sent between.",
             path: file.path,
             open: @fence_open,
             close: @fence_close
           )
         )}
    end
  end

  defp unique_paths(files) do
    case files |> Enum.map(& &1.path) |> then(&(length(&1) == length(Enum.uniq(&1)))) do
      true -> :ok
      false -> {:error, error(gettext("Two files of the skill have one path."))}
    end
  end

  defp most_lines(text) do
    case text |> String.trim_trailing("\n") |> String.split("\n") |> length() do
      lines when lines <= @most_lines ->
        :ok

      _too_long ->
        {:error, error(gettext("SKILL.md holds at most {$most} lines.", most: @most_lines))}
    end
  end

  defp skill_md(files), do: Enum.find(files, &(&1.path == "SKILL.md"))

  defp sized(file), do: %{file | kind: file.kind || kind_of(file.path), tokens: tokens(file.text)}

  defp error(message), do: %{field: :files, action: :folder, message: message}

  @doc """
  Whether `path` is a file's path inside a skill's folder: relative, inside the folder once
  normalized (`Path.safe_relative/1`), of letters, digits, `.`, `_`, `-` and `/`, with no hidden
  part. A guarded_struct `validator:` of the folder's files.
  """
  @spec path(atom(), term()) :: {:ok, atom(), String.t()} | {:error, atom(), String.t()}
  def path(field, path) when is_binary(path) do
    with true <- path =~ ~r/^[A-Za-z0-9._\/-]{1,200}$/,
         {:ok, ^path} <- Path.safe_relative(path),
         false <- path |> Path.split() |> Enum.any?(&String.starts_with?(&1, ".")) do
      {:ok, field, path}
    else
      _escapes ->
        {:error, field,
         gettext(
           "The path {$path} leaves the skill's folder or is not a plain relative path.",
           path: path
         )}
    end
  end

  def path(field, _path), do: {:error, field, gettext("A file of a skill needs its path.")}

  @doc """
  `SKILL.md` holds the instructions, a file under
  `examples/` or named an example is an example, a file under `scripts/` or with a script's
  extension is a script, and the rest is reference.

      iex> MishkaAutomation.Skills.kind_of("examples/good-post.md")
      :example
      iex> MishkaAutomation.Skills.kind_of("scripts/check.sh")
      :script
  """
  @spec kind_of(String.t()) :: :instructions | :example | :reference | :script
  def kind_of("SKILL.md"), do: :instructions

  def kind_of(path) do
    cond do
      String.starts_with?(path, "examples/") or path =~ ~r/(^|\/)examples?[._-]/i -> :example
      String.starts_with?(path, "scripts/") or Path.extname(path) in @scripts -> :script
      true -> :reference
    end
  end

  @doc """
  What `folder` adds to each call of a step that names it, in tokens: its `SKILL.md`, which goes
  with every call. Its other files are sent only when the model asks for one.
  """
  @spec call_tokens(%{:files => [map()], optional(atom()) => term()}) :: non_neg_integer()
  def call_tokens(%{files: files}),
    do: Enum.find_value(files, 0, &(&1.path == "SKILL.md" and &1.tokens))

  @doc "The size of a skill's text in tokens: one for every four bytes, rounded up."
  @spec tokens(String.t()) :: non_neg_integer()
  def tokens(text), do: Gate.tokens(byte_size(text))

  @doc """
  Whether a skill's `instructions` name `path`, so the model may read that file and the prompt
  lists it. A path is named only whole, as a path token: a markdown link's target, or the path
  with no letter, digit, `.`, `_`, `-` or `/` right before it (`./` may lead it) and none after
  it (a sentence's last `.` may follow). A file `SKILL.md` does not name never loads.

      iex> MishkaAutomation.Skills.named?("Read `data.md` first.", "data.md")
      true
      iex> MishkaAutomation.Skills.named?("Read data.md first.", "a.md")
      false
  """
  @spec named?(String.t(), String.t()) :: boolean()
  def named?(_instructions, "SKILL.md"), do: false

  def named?(instructions, path),
    do:
      Regex.match?(
        ~r/(?<![\p{L}\p{N}._\/-])(?:\.\/)?#{Regex.escape(path)}(?![\p{L}\p{N}_\/-]|\.[\p{L}\p{N}])/u,
        instructions
      )

  @doc """
  `text` between a line `<<<skill` and a line `skill>>>`, the fence a skill's text is sent in
  (`MishkaAutomation.AI.Prompt.with_skills/2`, a file the model reads). The marks are fixed, so
  the same skill sends the same bytes every run, and `folder/1` refuses a file that holds either,
  so a skill cannot close its own fence and write a heading the model reads as another skill's.

      iex> MishkaAutomation.Skills.fenced("Be kind.")
      "<<<skill\\nBe kind.\\nskill>>>"
  """
  @spec fenced(String.t()) :: String.t()
  def fenced(text), do: @fence_open <> "\n" <> text <> "\n" <> @fence_close

  @doc """
  The files of a folder on disk at `dir`, as a folder's attributes (`folder/1`): every file under
  it but the hidden ones, its path relative to `dir`. The folder's own name must be its
  `SKILL.md`'s name, as Jido 3 asks.

  A link under `dir`, to a file or a folder, is refused by name (`File.lstat/1`), so nothing
  outside the folder is read; so is anything that is not a plain file or folder. The files are
  counted and their sizes read from the disk before any is read, so a folder past 20 files or
  200 KB reads none.
  """
  @spec read_folder(Path.t()) :: {:ok, map()} | {:error, [String.t()]}
  # A folder the developer names (a plugin, the import task); `walked/3` refuses every link.
  # sobelow_skip ["Traversal.FileModule"]
  def read_folder(dir) do
    with {:ok, found} <- walked(dir, "", []),
         :ok <- on_disk(found) do
      found
      |> Enum.sort()
      |> Enum.map(fn {path, _size} -> {path, File.read!(Path.join(dir, path))} end)
      |> files_of(Path.basename(dir))
    end
  end

  defp walked(dir, at, found) do
    case dir |> Path.join(at) |> File.ls() do
      {:ok, names} ->
        names
        |> Enum.reject(&String.starts_with?(&1, "."))
        |> Enum.sort()
        |> Enum.reduce_while({:ok, found}, &entry(dir, Path.join(at, &1), &2))

      {:error, reason} ->
        {:error, [unread(at, reason)]}
    end
  end

  defp entry(dir, path, {:ok, found}) do
    case File.lstat(Path.join(dir, path)) do
      {:ok, %File.Stat{type: :directory}} ->
        dir |> walked(path, found) |> went_on()

      {:ok, %File.Stat{type: :regular, size: size}} when length(found) < @most_files ->
        {:cont, {:ok, [{path, size} | found]}}

      {:ok, %File.Stat{type: :regular}} ->
        {:halt, {:error, [too_many()]}}

      {:ok, %File.Stat{type: :symlink}} ->
        {:halt,
         {:error,
          [
            gettext("{$path} is a link: a skill's folder holds its own files, not links.",
              path: path
            )
          ]}}

      {:ok, _other} ->
        {:halt, {:error, [gettext("{$path} is not a plain file or folder.", path: path)]}}

      {:error, reason} ->
        {:halt, {:error, [unread(path, reason)]}}
    end
  end

  defp went_on({:ok, _found} = walked), do: {:cont, walked}
  defp went_on(error), do: {:halt, error}

  defp unread(path, reason),
    do:
      gettext("{$path} of the skill's folder cannot be read: {$reason}.",
        path: if(path == "", do: ".", else: path),
        reason: :file.format_error(reason)
      )

  defp on_disk(found) do
    case Enum.sum_by(found, &elem(&1, 1)) do
      bytes when bytes <= @most_bytes -> :ok
      _too_big -> {:error, [too_big()]}
    end
  end

  @doc """
  The attributes of a folder named `name` from its `{path, text}` pairs; the name must be its
  `SKILL.md`'s.
  """
  @spec files_of([{String.t(), String.t()}], String.t()) :: {:ok, map()} | {:error, [String.t()]}
  def files_of(pairs, name) do
    attrs = %{files: Enum.map(pairs, fn {path, text} -> %{path: path, text: text} end)}

    with {:ok, folder} <- folder(attrs),
         true <- folder.slug == name || {:error, [named_after(name, folder.slug)]} do
      {:ok, attrs}
    end
  end

  defp named_after(folder, name),
    do:
      gettext("The folder {$folder} holds the skill {$name}: a folder takes its skill's name.",
        folder: folder,
        name: name
      )

  @doc """
  The skills the plugins of `"automation:skills"` ship, each checked as a folder and marked
  `source: :plugin`; one that does not fit is left out with a warning in the log.
  """
  @spec plugins() :: [Folder.t()]
  def plugins do
    Events.skills()
    |> MishkaInstaller.Event.Hook.call(%{skills: []})
    |> case do
      %{skills: skills} when is_list(skills) -> skills
      _other -> []
    end
    |> Enum.flat_map(&plugin/1)
  end

  defp plugin(entry) do
    with {:ok, attrs} <- plugin_attrs(entry),
         {:ok, folder} <- folder(attrs) do
      [%{folder | source: :plugin}]
    else
      {:error, sentences} ->
        Logger.warning("A plugin skill was left out: #{Enum.join(List.wrap(sentences), " ")}")
        []
    end
  end

  defp plugin_attrs(dir) when is_binary(dir), do: read_folder(dir)

  defp plugin_attrs(module) when is_atom(module) do
    case Code.ensure_loaded?(module) and function_exported?(module, :skill, 0) do
      true -> {:ok, module.skill()}
      false -> {:error, [gettext("A plugin skill module answers skill/0.")]}
    end
  end

  defp plugin_attrs(%{} = attrs), do: {:ok, attrs}

  defp plugin_attrs(_entry),
    do: {:error, [gettext("A plugin skill is a folder, a module or a map.")]}

  @doc "The name of the skill a plugin of `\"automation:skills\"` adds as `entry`, nil for one that does not fit."
  @spec name_of(term()) :: String.t() | nil
  def name_of(entry) do
    with {:ok, attrs} <- plugin_attrs(entry),
         {:ok, folder} <- folder(attrs) do
      folder.slug
    else
      {:error, _sentences} -> nil
    end
  end

  @doc """
  The version of each skill of `slugs` a step of `site_id` reads, sorted by name so two runs
  send them in one order: the site's and the global rows in one query, then a plugin's skill for
  a name no row has. `at` is when the step's run started (`started_at/1`): the version live then is
  read, and the live one when there was none, or without `at`. A skill that is turned off is
  listed with `off?: true` and no text. `{:error, sentence}` names the first one that is missing
  or not live.
  """
  @spec live(String.t(), [String.t()], DateTime.t() | nil) ::
          {:ok, [live()]} | {:error, String.t()}
  def live(site_id, slugs, at \\ nil)
  def live(_site_id, [], _at), do: {:ok, []}

  def live(site_id, slugs, at) do
    rows =
      SkillFile
      |> Ash.Query.for_read(:live, %{site_id: site_id, slugs: slugs, at: at})
      |> Ash.read!(authorize?: false)
      |> Enum.group_by(& &1.slug)
      |> Map.new(fn {slug, files} -> {slug, files |> of_start() |> from_rows()} end)

    found = rows |> Map.merge(from_plugins(slugs -- Map.keys(rows))) |> Map.take(slugs)

    case Enum.reject(slugs, &Map.has_key?(found, &1)) do
      [] ->
        {:ok, found |> Map.values() |> Enum.sort_by(& &1.slug)}

      [missing | _rest] ->
        {:error, no_version(missing)}
    end
  end

  @doc """
  The skills `names` of a step of the run `run_id` on `site_id`, each at the version that was live
  when that run started (`live/3`); a trial's step may name one at a version of it (`tried/3`).
  """
  @spec of_run(String.t(), [String.t()], String.t() | nil, boolean()) ::
          {:ok, [live()]} | {:error, String.t()}
  def of_run(site_id, names, run_id, trial? \\ false)

  def of_run(site_id, names, run_id, true), do: tried(site_id, names, started_at(run_id))
  def of_run(site_id, names, run_id, _no_trial), do: live(site_id, names, started_at(run_id))

  @doc """
  The skills a coding task of `site_id` was made with, in their order, each as `{row, skill}`: a `row`
  (`slug`, `version`, `version_id`) names a version, which is read whether it is live or not, so a task
  goes on with the text it started with. A plugin's skill has no version id and is read from its code. The
  skill is nil when its version is gone. Nothing of a skill that is turned off. One query, none for
  `[]`.
  """
  @spec kept(String.t(), [map()]) :: [{map(), live() | nil}]
  def kept(_site_id, []), do: []

  def kept(site_id, rows) do
    {plugins, versions} = Enum.split_with(rows, &is_nil(&1.version_id))
    shipped = plugins |> Enum.map(& &1.slug) |> from_plugins()
    ids = Enum.map(versions, & &1.version_id)

    read =
      SkillFile
      |> Ash.Query.for_read(:of_versions, %{site_id: site_id, version_ids: ids})
      |> Ash.read!(authorize?: false)
      |> Enum.group_by(& &1.version_id)

    for row <- rows do
      case {row.version_id, read[row.version_id]} do
        {nil, _none} -> {row, shipped[row.slug]}
        {_id, nil} -> {row, nil}
        {_id, files} -> {row, from_rows(files)}
      end
    end
  end

  @doc "The other files of a skill its `SKILL.md` names: the only ones an agent may read."
  @spec named(live()) :: [map()]
  def named(skill), do: Enum.filter(skill.files, &named?(skill.instructions, &1.path))

  @doc """
  The file `path` of the skill named `name` among `skills`, when its `SKILL.md` names it (`named/1`);
  nil for any other.
  """
  @spec file([live()], String.t(), String.t()) :: map() | nil
  def file(skills, name, path) do
    with %{} = skill <- Enum.find(skills, &(&1.slug == name)),
         do: skill |> named() |> Enum.find(&(&1.path == path))
  end

  @doc """
  What an agent is told that asked for a file no `SKILL.md` names.

      iex> MishkaAutomation.Skills.no_file("house-style", "keys.md")
      "The skill house-style has no file keys.md that its instructions name: it cannot be read."
  """
  @spec no_file(String.t(), String.t()) :: String.t()
  def no_file(name, path),
    do: "The skill #{name} has no file #{path} that its instructions name: it cannot be read."

  @doc """
  The skills `names` as a trial reads them: `live/3`, and each one named at a version (`pinned/2`) at
  that version, live or not. Two queries at most.
  """
  @spec tried(String.t(), [String.t()], DateTime.t() | nil) ::
          {:ok, [live()]} | {:error, String.t()}
  def tried(site_id, names, at \\ nil) do
    {pins, slugs} = Enum.split_with(names, &pin?/1)

    with {:ok, at_version} <- at_versions(site_id, pins),
         {:ok, live} <- live(site_id, slugs, at),
         do: {:ok, Enum.sort_by(at_version ++ live, & &1.slug)}
  end

  @doc """
  The name of the skill `slug` at its version `number`, whether that one is live or not: what a trial of
  a skill's draft names in a copy of a step (`MishkaAutomation.AI.Evals.Tried`), which only `tried/3`
  reads. The name alone without a number.

      iex> MishkaAutomation.Skills.pinned("blog-post", 3)
      "blog-post@3"
      iex> MishkaAutomation.Skills.pinned("blog-post", nil)
      "blog-post"
  """
  @spec pinned(String.t(), pos_integer() | nil) :: String.t()
  def pinned(slug, nil), do: slug
  def pinned(slug, number), do: "#{slug}@#{number}"

  @doc "Whether `name` names a skill at one version of it (`pinned/2`): only a trial's step does."
  @spec pin?(String.t()) :: boolean()
  def pin?(name), do: name =~ ~r/\A[a-z0-9-]+@[0-9]{1,9}\z/

  defp at_versions(_site_id, []), do: {:ok, []}

  defp at_versions(site_id, pins) do
    pins = Map.new(pins, fn pin -> pin |> String.split("@") |> List.to_tuple() end)

    rows =
      SkillFile
      |> Ash.Query.for_read(:at_versions, %{site_id: site_id, slugs: Map.keys(pins)})
      |> Ash.read!(authorize?: false)
      |> Enum.filter(&(to_string(&1.version_number) == pins[&1.slug]))
      |> Enum.group_by(& &1.slug)

    case Map.keys(pins) -- Map.keys(rows) do
      [] -> {:ok, for({_slug, files} <- rows, do: from_rows(files))}
      [missing | _rest] -> {:error, no_version(missing)}
    end
  end

  @doc "What a step that names the skill `name` says when its site has none of it that is live."
  @spec no_version(String.t()) :: String.t()
  def no_version(name),
    do: gettext("The skill {$name} is not on this site, or has no live version.", name: name)

  @doc """
  When the run `run_id` started, for `live/3`: its id is a UUIDv7, which holds the moment, so no
  query is made. Nil for another id, or none.

      iex> MishkaAutomation.Skills.started_at("018ecb40-c457-73e6-a400-000398daddd9")
      ~U[2024-04-11 03:43:23.223999Z]
      iex> MishkaAutomation.Skills.started_at(nil)
      nil
  """
  @spec started_at(String.t() | nil) :: DateTime.t() | nil
  def started_at(run_id) when is_binary(run_id) do
    case Ash.UUIDv7.decode(run_id) do
      <<ms::big-unsigned-48, 7::4, _random::76>> ->
        DateTime.from_unix!(ms * 1000 + 999, :microsecond)

      _another_id ->
        nil
    end
  end

  def started_at(_no_run), do: nil

  # A version replaced since the run started comes with the live one: it is the run's.
  defp of_start(files) do
    case Enum.reject(files, &(&1.version_state == :live)) do
      [] -> files
      earlier -> earlier
    end
  end

  defp from_rows([%{off?: true} = file | _rest]),
    do: %{
      slug: file.slug,
      title: file.title,
      description: "",
      instructions: "",
      skill_id: file.skill_id,
      version_id: file.version_id,
      version: file.version_number,
      off?: true,
      files: []
    }

  defp from_rows([file | _rest] = files) do
    {:ok, parsed} = files |> Enum.find(&(&1.path == "SKILL.md")) |> Map.fetch!(:text) |> parse()

    %{
      slug: file.slug,
      title: file.title,
      description: parsed.description,
      instructions: parsed.instructions,
      skill_id: file.skill_id,
      version_id: file.version_id,
      version: file.version_number,
      off?: false,
      files:
        files
        |> Enum.map(&Map.take(&1, [:path, :kind, :text, :tokens]))
        |> Enum.sort_by(& &1.path)
    }
  end

  defp from_plugins([]), do: %{}

  defp from_plugins(slugs) do
    for %{slug: slug} = folder <- plugins(), slug in slugs, into: %{} do
      {slug,
       %{
         slug: slug,
         title: folder.title,
         description: folder.summary,
         instructions: folder.instructions,
         skill_id: nil,
         version_id: nil,
         version: 1,
         off?: false,
         files:
           folder.files
           |> Enum.map(&Map.take(&1, [:path, :kind, :text, :tokens]))
           |> Enum.sort_by(& &1.path)
       }}
    end
  end

  @doc """
  Whether the name `slug` is free for a new skill on `site_id` (nil: a global one): no plugin
  skill has it, and no row of that site, no global row and, for a global one, no row of any site.
  """
  @spec free?(String.t(), String.t() | nil) :: boolean()
  def free?(slug, site_id) do
    not Enum.any?(plugins(), &(&1.slug == slug)) and
      not (Skill
           |> Ash.Query.for_read(:taken, %{slug: slug, site_id: site_id})
           |> Ash.exists?(authorize?: false))
  end

  @doc "How many skills `library/2` lists for `site_id`: one query."
  @spec count(String.t() | nil) :: non_neg_integer()
  def count(site_id) do
    slugs = Enum.map(plugins(), & &1.slug)
    own = [field: :slug, uniq?: true, query: [filter: [slug: [in: slugs]]]]
    counts = asked(site_id, [{:all, :count, []}, {:taken, :count, own}])
    counts.all + length(slugs) - counts.taken
  end

  @doc """
  The Library's skill cards of `site_id` (nil: every site's, for a master on All sites): the
  site's and the global rows by name, then the plugins' skills. Two queries, those of the categories
  (`MishkaAutomation.Skills.Categories.list/2`), and one more a plugin skill shown. `opts`:

    * `:q`, words the name, the title, the description, the category or the site's name holds;
    * `:category`, the value of one of the site's categories; any other finds them all;
    * `:page` (1 at first) of `:per` cards (all of them when not given).

  It answers the page's `cards`, how many the words and the category find (`found`), the words
  alone (`hits`), how many there are (`all`) and the site's `categories` in their order, each with
  how many it has (`count`).

  A card is `%{id:, site_id:, site:, title:, cat:, files:, tokens:, call_tokens:, when:, pct:,
  where:, steps:, bots:, tone:, off?:, draft?:, source:}`. `tokens` is the size of all its files,
  `call_tokens` what every call of a step that names it holds of them (`call_tokens/1`), `steps`
  how many steps used it, `bots` how many bots of the site (of every site for a master on none) have it, `pct` the share of their runs that loaded it
  (nil before the first).
  """
  @spec library(String.t() | nil, keyword()) :: %{
          cards: [map()],
          found: non_neg_integer(),
          hits: non_neg_integer(),
          all: non_neg_integer(),
          categories: [map()]
        }
  def library(site_id, opts \\ []) do
    folders = plugins()
    list = Categories.list(site_id, folders)
    category = opts[:category]
    category = if Enum.any?(list, &(&1.value == category)), do: category
    find = %{q: opts[:q], category: category, named: Categories.holding(list, opts[:q])}

    counted =
      folders
      |> Enum.map(&%{&1 | category: Categories.value(list, &1.category)})
      |> counted(site_id, list, find)

    named = Enum.filter(counted.folders, &folder_hit?(&1, find))
    shipped = Enum.filter(named, &(is_nil(category) or &1.category == category))

    {skip, take} = window(opts[:page] || 1, opts[:per])
    rows = rows(site_id, find, {skip, take})
    shown = shipped |> Enum.drop(max(skip - counted.found, 0)) |> from_shelf(take, length(rows))

    cards = Enum.map(rows, &card/1) ++ Enum.map(shown, &plugin_card(&1, site_id))

    %{
      cards: with_bots(cards, site_id),
      found: counted.found + length(shipped),
      hits: counted.hits + length(named),
      all: counted.all,
      categories: counted.categories
    }
  end

  # One query for the bots of all the cards. A skill of a site is had by bots of that site.
  defp with_bots([], _site_id), do: []

  defp with_bots(cards, site_id) do
    slugs = Enum.map(cards, & &1.id)

    bots =
      Bot
      |> Ash.Query.for_read(:engine_read)
      |> Ash.Query.filter(is_nil(archived_at) and fragment("? && ?::text[]", skills, ^slugs))
      |> Ash.Query.select([:id, :site_id, :skills])
      |> Ash.read!(tenant: site_id, authorize?: false)

    Enum.map(cards, fn %{id: slug, site_id: of} = card ->
      %{card | bots: Enum.count(bots, &(slug in &1.skills and of in [nil, &1.site_id]))}
    end)
  end

  defp window(_page, nil), do: {0, nil}
  defp window(page, per), do: {(page - 1) * per, per}

  defp from_shelf(folders, nil, _rows), do: folders
  defp from_shelf(folders, take, rows), do: Enum.take(folders, take - rows)

  defp rows(site_id, find, {skip, take}) do
    Skill
    |> Ash.Query.for_read(:library, Map.put(find, :site_id, site_id))
    |> Ash.Query.offset(skip)
    |> Ash.Query.limit(take)
    |> Ash.read!(authorize?: false)
  end

  # What the shelf counts, in one query: a plugin's skill whose name a row holds is not shown, so
  # the rows of the plugins' names are asked with the counts (`folders` are the ones left).
  defp counted(folders, site_id, list, %{q: q, named: named} = find) do
    slugs = Enum.map(folders, & &1.slug)
    every = Ash.Query.new(Skill)

    counts =
      asked(site_id, [
        {:all, :count, []},
        {:hits, :count, query: SkillLibrary.holding(every, q, nil, named)},
        {:found, :count, query: SkillLibrary.holding(every, q, find.category, named)},
        taken(slugs)
        | for(
            %{value: cat} <- list,
            do: {{:all, cat}, :count, query: [filter: [category: cat]]}
          )
      ])

    left = Enum.reject(folders, &(&1.slug in (counts.taken || [])))

    %{
      folders: left,
      hits: counts.hits,
      found: counts.found,
      all: counts.all + length(left),
      categories:
        Enum.map(list, fn %{value: cat} = entry ->
          Map.put(entry, :count, counts[{:all, cat}] + Enum.count(left, &(&1.category == cat)))
        end)
    }
  end

  # The slugs of the plugins' skills a row of the site has taken.
  defp taken(slugs),
    do: {:taken, :list, field: :slug, uniq?: true, query: [filter: [slug: [in: slugs]]]}

  defp asked(site_id, aggregates) do
    Skill
    |> Ash.Query.for_read(:library, %{site_id: site_id})
    |> Ash.Query.unset([:load, :aggregates, :sort])
    |> Ash.aggregate!(aggregates, authorize?: false)
  end

  defp folder_hit?(_folder, %{q: nil}), do: true

  defp folder_hit?(folder, %{q: q, named: named}) do
    words = String.downcase(q)

    folder.category in named or
      Enum.any?(
        [folder.slug, folder.title, folder.summary],
        &String.contains?(String.downcase(&1), words)
      )
  end

  defp card(skill) do
    %{
      id: skill.slug,
      site_id: skill.site_id,
      site: skill.site_name,
      title: skill.title,
      cat: skill.category,
      files: skill.files_count,
      tokens: skill.tokens || 0,
      call_tokens: skill.call_tokens || 0,
      when: skill.summary,
      pct: pct(skill.aggregates.loaded_runs, skill.aggregates.used_runs),
      where: gettext("the runs that reached it"),
      steps: skill.aggregates.used_steps,
      bots: 0,
      tone: tone(skill.slug),
      off?: not is_nil(skill.off_at),
      draft?: is_nil(skill.live_version),
      source: if(is_nil(skill.site_id), do: :global, else: :site)
    }
  end

  defp plugin_card(folder, site_id) do
    counts = counts(folder.slug, site_id)

    %{
      id: folder.slug,
      site_id: nil,
      site: nil,
      title: folder.title,
      cat: folder.category,
      files: length(folder.files),
      tokens: Enum.sum_by(folder.files, & &1.tokens),
      call_tokens: call_tokens(folder),
      when: folder.summary,
      pct: pct(counts.loaded, counts.runs),
      where: gettext("the runs that reached it"),
      steps: counts.steps,
      bots: 0,
      tone: tone(folder.slug),
      off?: false,
      draft?: false,
      source: :plugin
    }
  end

  @doc """
  How often the skill `slug` was used on `site_id` (nil: every site): the `steps` that named it, the
  `runs` that reached it and those that `loaded` it. One query; zeros with a warning in the log
  when it fails.
  """
  @spec counts(String.t(), String.t() | nil) :: %{
          steps: non_neg_integer(),
          runs: non_neg_integer(),
          loaded: non_neg_integer()
        }
  def counts(slug, site_id) do
    SkillUse
    |> Ash.Query.for_read(:counts, %{site_id: site_id, slug: slug})
    |> Ash.aggregate(
      [
        {:steps, :count, field: :step_key, uniq?: true},
        {:runs, :count, field: :run_id, uniq?: true},
        {:loaded, :count, field: :run_id, uniq?: true, query: [filter: [state: :loaded]]}
      ],
      authorize?: false
    )
    |> case do
      {:ok, counts} ->
        counts

      {:error, error} ->
        Logger.warning(
          "The use counts of the skill #{slug} were not read: #{Raised.kinds(error)}"
        )

        %{steps: 0, runs: 0, loaded: 0}
    end
  end

  defp pct(_loaded, runs) when runs in [nil, 0], do: nil
  defp pct(loaded, runs), do: round(loaded * 100 / runs)

  defp tone(slug), do: Enum.at([:a, :l, :g, :b, :n, :r], :erlang.phash2(slug, 6))
end

defmodule MishkaAutomation.Skills.Front do
  @moduledoc """
  The front matter of a `SKILL.md` (`MishkaAutomation.Skills.parse/1`), checked as Jido 3's
  `Jido.AI.Skill` checks it, with the Library's shorter name: `name` (the folder's name: small
  letters, digits and `-`, starting with a letter, at most 40 characters) and `description` (when
  it applies, at most 1024 characters). Other keys of the front matter are left out.
  """
  use GuardedStruct

  guardedstruct do
    field :name, String.t(),
      enforce: true,
      derives:
        "sanitize(trim) validate(string, not_empty, max_len=40, regex=^[a-z][a-z0-9]*(-[a-z0-9]+)*$)"

    field :description, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=1024)"
  end
end

defmodule MishkaAutomation.Skills.Folder do
  @moduledoc """
  One skill's folder as it comes in (`MishkaAutomation.Skills.folder/1`): its `title` (its name
  unless given), `category` (a name, `writing` unless given; `MishkaAutomation.Skills.Categories` finds the
  one it means) and `files`, each a `path`,
  its `text` and, if given, its `kind`. Checking it fills `slug`, `summary` and `instructions`
  from `SKILL.md` and each file's `kind` and `tokens`, and refuses a folder without one
  `SKILL.md`, with more than 20 files or 200 KB, two files on one path, a path that leaves the
  folder, a file that is not UTF-8 text or holds a fence mark, or front matter that does not fit (`MishkaAutomation.Skills.checked/1`). `source` is
  `:plugin` for a plugin's skill.
  """
  use GuardedStruct

  guardedstruct authorized_fields: true, main_validator: {MishkaAutomation.Skills, :checked} do
    field :title, String.t(),
      derives: "sanitize(trim, squish) validate(optional=[string, not_empty, max_len=50])"

    field :category, String.t(),
      default: "writing",
      derives: "sanitize(trim, squish) validate(string, not_empty)"

    field :slug, String.t()
    field :summary, String.t()
    field :instructions, String.t()
    field :source, atom(), default: :row

    sub_field :files, list(struct()), structs: true, authorized_fields: true do
      field :path, String.t(),
        enforce: true,
        validator: {MishkaAutomation.Skills, :path}

      field :text, String.t(), enforce: true, derives: "validate(string, max_len=200000)"

      field :kind, atom(),
        derives: "validate(optional=[enum=Atom[instructions::example::reference::script]])"

      field :tokens, integer()
    end
  end
end
