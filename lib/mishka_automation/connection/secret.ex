# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Connection.Secret do
  @moduledoc """
  Whether what a person pasted as a secret came whole: a token copied over two lines, or with a
  space in it, is refused at its field and not at the first call. A password and a header's value
  may hold spaces, so only a token (`token?` of its `MishkaAutomation.ConnectionKind`) and a model
  provider's key are read as one word. No secret holds a line break.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc """
  What is wrong in `secret`, trimmed, or nil. `noun` is `:key` where the field asks for a key,
  `one_word?` whether it is one word.

      iex> broken("ghp example", :secret, true)
      "This has a space or a line break in it. Paste it once more, whole."
      iex> broken("correct horse battery", :secret, false)
      nil
      iex> broken("two\\nlines", :secret, false)
      "This has a line break in it. Paste it once more, whole."
  """
  @spec broken(String.t(), :key | :secret, boolean()) :: String.t() | nil
  def broken(secret, noun, one_word?) do
    cond do
      one_word? and secret =~ ~r/[\s\p{Z}\p{C}]/u ->
        spaced(noun)

      secret =~ ~r/[\p{Cc}\x{2028}\x{2029}]/u ->
        gettext("This has a line break in it. Paste it once more, whole.")

      true ->
        nil
    end
  end

  defp spaced(:key),
    do: gettext("This key has a space or a line break in it. Paste it once more, whole.")

  defp spaced(_secret),
    do: gettext("This has a space or a line break in it. Paste it once more, whole.")
end
