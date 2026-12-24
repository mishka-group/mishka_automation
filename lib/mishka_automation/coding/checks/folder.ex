# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Folder do
  @moduledoc """
  The option of a check that runs in a folder of the repository, such as `assets` of a Phoenix project.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  guardedstruct authorized_fields: true do
    field :folder, String.t(),
      default: ".",
      derives: "sanitize(trim) validate(string, not_empty, max_len=200)",
      validator: {__MODULE__, :folder},
      doc: "From the top of the repository, which is the start value."
  end

  @doc false
  def folder(field, value) do
    case is_nil(value) or inside?(value) do
      true -> {:ok, field, value}
      false -> {:error, field, gettext("A folder of the repository, like assets or apps/web.")}
    end
  end

  @doc """
  Whether `folder` is a plain path inside the repository.

      iex> Enum.map([".", "assets", "apps/web-2"], &MishkaAutomation.Coding.Checks.Folder.inside?/1)
      [true, true, true]
      iex> Enum.map(["../other", "/etc", "a;ls", "-rf", "a//b"], &MishkaAutomation.Coding.Checks.Folder.inside?/1)
      [false, false, false, false, false]
  """
  @spec inside?(term()) :: boolean()
  def inside?("."), do: true

  def inside?(folder) when is_binary(folder) do
    folder
    |> String.split("/")
    |> Enum.all?(&(&1 =~ ~r/\A[A-Za-z0-9_@][A-Za-z0-9_@.-]*\z/))
  end

  def inside?(_other), do: false
end
