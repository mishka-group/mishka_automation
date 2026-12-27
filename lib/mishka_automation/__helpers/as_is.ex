# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.AsIs do
  @moduledoc """
  A text of data (a default, a person's help text, what a tool of another server says) given to a form
  as a label or a placeholder. mishka_gervaz translates those, and the catalog of a site reads its
  messages as MF2, in which a brace opens a variable: `{}` is no message at all, and `{{a}}` is drawn
  as `a`.

      placeholder: AsIs.message(field["help"])
  """

  alias MishkaGervaz.Messages

  @doc "`text` as the message that is drawn as `text`; anything but a text stays what it is."
  @spec message(term()) :: term()
  def message(text) when is_binary(text), do: if(mf2?(), do: escaped(text), else: text)
  def message(other), do: other

  @doc "The keys of a `:key_map` field, each placeholder drawn as it is (`message/1`)."
  @spec placeholders([keyword()]) :: [keyword()]
  def placeholders(keys), do: Enum.map(keys, &placeholder/1)

  defp placeholder(key) do
    case Keyword.fetch(key, :placeholder) do
      {:ok, text} -> Keyword.put(key, :placeholder, message(text))
      :error -> key
    end
  end

  # gervaz reads its own catalog where the site names none, and that one knows no escape.
  defp mf2?,
    do: Messages.gettext_backend().__gettext__(:interpolation).message_format() == "icu-format"

  # A dot at the start of a message opens a declaration (`.input`), so such a text is quoted whole.
  defp escaped(text) do
    escaped = String.replace(text, ["\\", "{", "}"], &("\\" <> &1))
    if text =~ ~r/^\s*\./, do: "{{" <> escaped <> "}}", else: escaped
  end
end
