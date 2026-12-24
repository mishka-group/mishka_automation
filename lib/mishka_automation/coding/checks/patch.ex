# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Patch do
  @moduledoc """
  Reads what an agent handed in: the text `git format-patch --stdout` writes, one mail a commit.
  The site only reads it, for the files, the counted lines and the diff a person sees; the commits are
  made by `git am`, in the box of the check place.

  It takes exactly the form git writes and refuses the rest, so nothing is applied there that a
  person was not shown here: a mail in another encoding, a second kind of diff in the message, or a
  line between two files that git would read as a change.

  A path is text. One that is absolute, climbs (`..`), names git's own folder or holds a control
  character is refused, and none is ever joined to a folder.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Checks.Patch.{Hunk, Path}

  @most_bytes 2_000_000
  @most_commits 50
  @most_files 500

  @typedoc "One file of one commit, `lines` as git wrote them."
  @type change :: %{
          commit: pos_integer(),
          path: String.t(),
          added: non_neg_integer(),
          removed: non_neg_integer(),
          binary?: boolean(),
          lines: [String.t()]
        }

  @type t :: %{subjects: [String.t()], changes: [change()]}

  @doc "How many bytes a patch may have."
  @spec most_bytes() :: pos_integer()
  def most_bytes, do: @most_bytes

  @doc "The command that writes it, from the commit `base` to where the agent is now."
  @spec command(String.t()) :: String.t()
  def command(base) do
    "git format-patch --stdout --binary --no-attach --no-thread --no-base --no-notes --no-ext-diff " <>
      "--src-prefix=a/ --dst-prefix=b/ #{base}..HEAD"
  end

  @doc """
  The commits and changes in `bytes`, or the sentence that says what is wrong with it.

      iex> MishkaAutomation.Coding.Checks.Patch.read("")
      {:error, "Nothing was handed in. Commit your work on the branch first."}
  """
  @spec read(binary()) :: {:ok, t()} | {:error, String.t()}
  def read(bytes) when byte_size(bytes) > @most_bytes, do: {:error, sentence(:large)}

  def read(bytes) do
    bytes
    |> :binary.split("\n", [:global])
    |> mails([])
    |> case do
      {:ok, []} -> {:error, sentence(:empty)}
      {:ok, mails} -> {:ok, gathered(mails)}
      {:error, reason} -> {:error, sentence(reason)}
    end
  end

  defp gathered(mails) do
    %{
      subjects: Enum.map(mails, & &1.subject),
      changes:
        for({mail, commit} <- Enum.with_index(mails, 1), change <- mail.changes) do
          Map.put(change, :commit, commit)
        end
    }
  end

  @doc "The files of a patch, the lines of all commits counted together, in the order they were changed first."
  @spec files(t()) :: [map()]
  def files(%{changes: changes}) do
    by_path = Enum.group_by(changes, & &1.path)

    for path <- changes |> Enum.map(& &1.path) |> Enum.uniq() do
      of_path = Map.fetch!(by_path, path)

      %{
        "path" => path,
        "added" => sum(of_path, :added),
        "removed" => sum(of_path, :removed),
        "binary" => Enum.any?(of_path, & &1.binary?)
      }
    end
  end

  defp sum(changes, key), do: Enum.sum_by(changes, &Map.fetch!(&1, key))

  ## The mails

  defp mails([], read), do: {:ok, Enum.reverse(read)}
  defp mails(["" | rest], read), do: mails(rest, read)
  defp mails(_lines, read) when length(read) == @most_commits, do: {:error, :commits}

  defp mails([line | rest], read) do
    with :ok <- mail_start(line),
         {:ok, subject, rest} <- head(rest, nil),
         {:ok, rest} <- message(rest),
         {:ok, changes, rest} <- changes(rest, []) do
      mails(rest, [%{subject: subject, changes: changes} | read])
    end
  end

  defp mail_start(line) do
    case Regex.match?(~r/\AFrom [0-9a-f]{40}(?:[0-9a-f]{24})? Mon Sep 17 00:00:00 2001\z/, line) do
      true -> :ok
      false -> {:error, :form}
    end
  end

  @plain ~w(from date subject to cc message-id in-reply-to references mime-version x-mailer)

  defp head(["" | _rest], nil), do: {:error, :form}
  defp head(["" | rest], subject), do: {:ok, shown(subject), rest}

  defp head([<<first, _more::binary>> = line | rest], subject) when first in [?\s, ?\t],
    do: head(rest, subject && subject <> " " <> String.trim(line))

  defp head([line | rest], subject) do
    with [name, value] <- :binary.split(line, ":"),
         name = String.downcase(name),
         :ok <- header(name, value |> String.trim() |> String.downcase()) do
      head(rest, if(name == "subject", do: String.trim(value), else: subject))
    else
      _other -> {:error, :form}
    end
  end

  defp head([], _subject), do: {:error, :form}

  # A mail in another encoding would hold a change that is not to be seen here.
  defp header(name, _value) when name in @plain, do: :ok
  defp header("content-type", "text/plain; charset=utf-8"), do: :ok
  defp header("content-transfer-encoding", value) when value in ["8bit", "7bit"], do: :ok
  defp header(_name, _value), do: :error

  defp shown(subject) do
    subject
    |> String.replace_invalid()
    |> String.replace(~r/\A\[PATCH[^\]]*\]\s*/, "")
    |> String.replace(~r/[[:cntrl:]]/u, " ")
    |> String.slice(0, 200)
  end

  # The words of a commit end at the line "---"; after it stand git's own counts, each indented.
  defp message(["---" | rest]), do: counts(rest)
  defp message([line | rest]), do: if(change?(line), do: {:error, :hidden}, else: message(rest))
  defp message([]), do: {:error, :form}

  defp counts(["diff --git " <> _names | _rest] = lines), do: {:ok, lines}
  defp counts(["" | rest]), do: counts(rest)
  defp counts([" " <> _count | rest]), do: counts(rest)
  defp counts(_other), do: {:error, :form}

  # What git reads as the start of a change, or of the next mail, wherever it stands.
  defp change?(line) do
    String.starts_with?(line, ["diff -", "Index: ", "--- ", "+++ ", "@@ ", "GIT binary patch"]) or
      Regex.match?(~r/\A---\s*\z/, line) or Regex.match?(~r/\AFrom .*\d:\d\d/, line)
  end

  ## The changes of one mail

  defp changes(_lines, read) when length(read) > @most_files, do: {:error, :files}

  defp changes(["diff --git " <> names | rest], read) do
    with {:ok, change, rest} <- change(names, rest), do: changes(rest, [change | read])
  end

  defp changes(["-- " | rest], read), do: signature(rest, Enum.reverse(read))
  defp changes(["" | rest], read), do: changes(rest, read)
  defp changes(["From " <> _more | _rest] = lines, read), do: {:ok, Enum.reverse(read), lines}
  defp changes([], read), do: {:ok, Enum.reverse(read), []}
  defp changes(_other, _read), do: {:error, :hidden}

  defp signature([line | rest] = lines, changes) do
    cond do
      mail_start(line) == :ok -> {:ok, changes, lines}
      change?(line) -> {:error, :hidden}
      true -> signature(rest, changes)
    end
  end

  defp signature([], changes), do: {:ok, changes, []}

  @extended [
    "old mode ",
    "new mode ",
    "deleted file mode ",
    "new file mode ",
    "copy from ",
    "similarity index ",
    "dissimilarity index ",
    "rename from ",
    "index "
  ]

  defp change(names, lines) do
    with {:ok, path, head, rest} <- extended(lines, Path.both(names), []),
         {:ok, path, body, rest} <- body(rest, path),
         {:ok, path} <- Path.safe(path) do
      {:ok, Map.merge(body, %{path: path, lines: head ++ body.lines}), rest}
    end
  end

  defp extended(["rename to " <> name = line | rest], _path, read),
    do: extended(rest, Path.one(name), [line | read])

  defp extended(["copy to " <> name = line | rest], _path, read),
    do: extended(rest, Path.one(name), [line | read])

  defp extended([line | rest] = lines, path, read) do
    case String.starts_with?(line, @extended) do
      true -> extended(rest, path, [line | read])
      false -> {:ok, path, Enum.reverse(read), lines}
    end
  end

  defp extended([], path, read), do: {:ok, path, Enum.reverse(read), []}

  defp body(["--- " <> old, "+++ " <> new, "@@ " <> _hunk = first | rest], _path) do
    with {:ok, body, rest} <- Hunk.all([first | rest]) do
      {:ok, Path.changed(old, new), Map.put(body, :binary?, false), rest}
    end
  end

  defp body(["GIT binary patch" | rest], path) do
    with {:ok, rest} <- Hunk.binary(rest) do
      {:ok, path, %{added: 0, removed: 0, binary?: true, lines: []}, rest}
    end
  end

  defp body(lines, path),
    do: {:ok, path, %{added: 0, removed: 0, binary?: false, lines: []}, lines}

  ## What is said of a wrong one

  defp sentence(:empty),
    do: gettext("Nothing was handed in. Commit your work on the branch first.")

  defp sentence(:large),
    do:
      gettext("The change is over {$most} MB. Hand in only what the task needs.",
        most: div(@most_bytes, 1_000_000)
      )

  defp sentence(:commits),
    do: gettext("There are more than {$most} commits. Put them together.", most: @most_commits)

  defp sentence(:files),
    do:
      gettext("One commit changes more than {$most} files. Hand in only what the task needs.",
        most: @most_files
      )

  defp sentence(:path),
    do:
      gettext(
        "A file has a path that leads out of the repository or into git's own folder. Take it out."
      )

  defp sentence(:hidden),
    do:
      gettext(
        "Between the changes stands something git would read as another change. Write the commit messages in plain words and hand in again."
      )

  defp sentence(:form),
    do: gettext("This is not what the command writes. Run exactly the command you were given.")
end
