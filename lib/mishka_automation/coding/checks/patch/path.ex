# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Patch.Path do
  @moduledoc """
  The paths in a patch, as text: read as git writes them, with its quotes, and refused when one
  leads anywhere but into the repository.
  """

  @most 500

  @doc """
  The path of a `diff --git` line, whose two names are the same when git says no other.

      iex> MishkaAutomation.Coding.Checks.Patch.Path.both("a/lib/a b.ex b/lib/a b.ex")
      "lib/a b.ex"
  """
  @spec both(String.t()) :: String.t() | nil
  def both(<<?", _more::binary>> = names) do
    case Regex.run(~r/\A"(?:[^"\\]|\\.)*"/, names) do
      [first] -> first |> one() |> cut("a/")
      nil -> nil
    end
  end

  def both(names) do
    size = div(byte_size(names) - 1, 2) - 2

    case names do
      <<"a/", path::binary-size(^size), " b/", path::binary>> -> path
      _two_names -> nil
    end
  end

  @doc "The name a line gives: git ends one that holds a space with a tab, and quotes one with special letters as C does."
  @spec one(String.t()) :: String.t() | nil
  def one(<<?", quoted::binary>>), do: unquoted(quoted, "")
  def one(name), do: String.trim_trailing(name, "\t")

  @doc """
  The path of the lines `---` and `+++`: the new name, or the old one of a file that was removed.

      iex> MishkaAutomation.Coding.Checks.Patch.Path.changed("a/lib/a.ex", "/dev/null")
      "lib/a.ex"
  """
  @spec changed(String.t(), String.t()) :: String.t() | nil
  def changed(old, "/dev/null"), do: old |> one() |> cut("a/")
  def changed(_old, new), do: new |> one() |> cut("b/")

  defp cut(name, prefix) when is_binary(name) do
    if String.starts_with?(name, prefix), do: String.replace_prefix(name, prefix, "")
  end

  defp cut(nil, _prefix), do: nil

  @letters %{?a => ?\a, ?b => ?\b, ?t => ?\t, ?n => ?\n, ?v => ?\v, ?f => ?\f, ?r => ?\r}

  defp unquoted(<<?", _rest::binary>>, read), do: read

  defp unquoted(<<?\\, a, b, c, rest::binary>>, read)
       when a in ?0..?3 and b in ?0..?7 and c in ?0..?7,
       do: unquoted(rest, read <> <<(a - ?0) * 64 + (b - ?0) * 8 + (c - ?0)>>)

  defp unquoted(<<?\\, letter, rest::binary>>, read),
    do: unquoted(rest, read <> <<Map.get(@letters, letter, letter)>>)

  defp unquoted(<<letter, rest::binary>>, read), do: unquoted(rest, read <> <<letter>>)
  defp unquoted(<<>>, _read), do: nil

  @doc """
  The path when it stays inside the repository.

      iex> alias MishkaAutomation.Coding.Checks.Patch.Path
      iex> {Path.safe("lib/a.ex"), Path.safe("../a.ex"), Path.safe("/etc/a"), Path.safe("a/.git/hooks/x")}
      {{:ok, "lib/a.ex"}, {:error, :path}, {:error, :path}, {:error, :path}}
  """
  @spec safe(String.t() | nil) :: {:ok, String.t()} | {:error, :path}
  def safe(path) when is_binary(path) and byte_size(path) in 1..@most do
    with true <- String.valid?(path),
         false <- Regex.match?(~r/[[:cntrl:]\\]/u, path),
         false <- path |> String.downcase() |> String.split("/") |> Enum.any?(&outside?/1) do
      {:ok, path}
    else
      _unsafe -> {:error, :path}
    end
  end

  def safe(_none), do: {:error, :path}

  defp outside?(part), do: part in ["", ".", "..", ".git"]
end
