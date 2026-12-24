# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.HandIn do
  @moduledoc """
  What an agent hands in with a coding task, in the one shape every way of working uses: its final
  words, the values the task asked for, and the files of a task that has no repository.
  `builder/1` is the only way in, since all of it comes from outside.

  | Field | What it is |
  |---|---|
  | `answer` | the agent's final words |
  | `output` | the values the task's `output_shape` names, checked against it (`check/2`) |
  | `files` | each a `name`, a plain path such as `out/report.md`, and its `text` |

  An agent's program that reads the answer of a step later, and a person on the page, read the same
  three.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{CodingTask, Schema, Skills}

  @most 200_000

  guardedstruct authorized_fields: true do
    field :answer, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=100000)"

    field :output, map(), default: %{}, derives: "validate(map)"

    sub_field :files, list(struct()),
      structs: true,
      default: [],
      authorized_fields: true,
      derives: "validate(list, max_len=20)" do
      field :name, String.t(),
        enforce: true,
        validator: {MishkaAutomation.Coding.HandIn, :name}

      field :text, String.t(),
        enforce: true,
        derives: "validate(string, max_len=200000)"
    end
  end

  @doc "A `validator:` of a file's name: a plain path inside a folder, with no hidden part."
  @spec name(atom(), term()) :: {:ok, atom(), String.t()} | {:error, atom(), String.t()}
  def name(field, name) do
    with {:error, field, _of_a_skill} <- Skills.path(field, name) do
      {:error, field,
       gettext(
         "Name a file with a plain path such as out/report.md, with no part that is hidden."
       )}
    end
  end

  @doc """
  What `given` hands in for `task`, or every sentence of what is wrong with it. The files of a task with
  a repository belong on its branch, so they are refused here.
  """
  @spec check(CodingTask.t(), map()) :: {:ok, t()} | {:error, [String.t()]}
  def check(task, given) do
    with {:ok, work} <- builder(given),
         :ok <- files(task, work.files),
         {:ok, output} <- output(task.output_shape, work.output),
         :ok <- small(output) do
      {:ok, %{work | output: output}}
    else
      {:error, errors} -> {:error, errors |> List.wrap() |> Enum.flat_map(&said/1)}
    end
  end

  defp files(%{repository: name}, [_ | _]) when is_binary(name),
    do: {:error, gettext("Commit your files on the branch: this task has a repository.")}

  defp files(_task, files) do
    case length(Enum.uniq_by(files, & &1.name)) == length(files) do
      true -> :ok
      false -> {:error, gettext("Two of your files have one name.")}
    end
  end

  defp output(nil, output), do: {:ok, output}

  defp output(shape, output),
    do: with({:ok, shape} <- Schema.builder(shape), do: Schema.cast(shape, output))

  defp small(output) do
    case output |> JSON.encode!() |> byte_size() do
      size when size <= @most -> :ok
      _more -> {:error, gettext("Your output is too large. Hand a file in instead.")}
    end
  end

  defp said(sentence) when is_binary(sentence), do: [sentence]
  defp said(%{errors: [_ | _] = errors}), do: Enum.flat_map(errors, &said/1)
  defp said(%{field: field, message: message}), do: ["#{field}: #{message}"]
  defp said(%{message: message}), do: [message]
end
