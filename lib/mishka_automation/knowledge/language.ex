# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Language do
  @moduledoc """
  A text's language as Knowledge keeps it: the script a text is written in, and the Postgres text
  search configuration its pieces are cut into words with (`search_config/1`), so "refunds" finds
  "refund" in English and an Arabic word is stemmed as Arabic. A language Postgres has no
  configuration for is searched with `simple`: every word as it is, never dropped.
  """

  @configs %{
    "ar" => "arabic",
    "ca" => "catalan",
    "da" => "danish",
    "de" => "german",
    "el" => "greek",
    "en" => "english",
    "es" => "spanish",
    "eu" => "basque",
    "fi" => "finnish",
    "fr" => "french",
    "ga" => "irish",
    "hi" => "hindi",
    "hu" => "hungarian",
    "hy" => "armenian",
    "id" => "indonesian",
    "it" => "italian",
    "lt" => "lithuanian",
    "ne" => "nepali",
    "nl" => "dutch",
    "no" => "norwegian",
    "nb" => "norwegian",
    "pt" => "portuguese",
    "ro" => "romanian",
    "ru" => "russian",
    "sr" => "serbian",
    "sv" => "swedish",
    "ta" => "tamil",
    "tr" => "turkish",
    "yi" => "yiddish"
  }

  @scripts [
    {~r/\p{Arabic}/u, "ar"},
    {~r/\p{Hebrew}/u, "he"},
    {~r/\p{Cyrillic}/u, "ru"},
    {~r/\p{Greek}/u, "el"},
    {~r/\p{Devanagari}/u, "hi"},
    {~r/\p{Armenian}/u, "hy"},
    {~r/\p{Tamil}/u, "ta"},
    {~r/[\p{Hiragana}\p{Katakana}]/u, "ja"},
    {~r/\p{Hangul}/u, "ko"},
    {~r/\p{Han}/u, "zh"},
    {~r/\p{Thai}/u, "th"}
  ]

  @doc """
  Every text search configuration `search_config/1` answers, `simple` last: a closed list of
  Postgres's own, so a query may name one as a literal.
  """
  @spec configs() :: [String.t()]
  def configs, do: (@configs |> Map.values() |> Enum.uniq() |> Enum.sort()) ++ ["simple"]

  @doc """
  The Postgres text search configuration of `language` (its first part, `"en-GB"` is `"en"`);
  `"simple"` for one Postgres does not stem.

      iex> MishkaAutomation.Knowledge.Language.search_config("en-GB")
      "english"
      iex> MishkaAutomation.Knowledge.Language.search_config("he")
      "simple"
      iex> MishkaAutomation.Knowledge.Language.search_config(nil)
      "simple"
  """
  @spec search_config(String.t() | nil) :: String.t()
  def search_config(nil), do: "simple"

  def search_config(language),
    do:
      Map.get(
        @configs,
        language |> String.downcase() |> String.split(["-", "_"]) |> hd(),
        "simple"
      )

  @doc """
  The language `text`'s script says, when most of its letters are not Latin: Arabic letters are
  `"ar"`, Hebrew `"he"`, Cyrillic `"ru"`. `nil` for Latin text, whose language the script does not
  tell. Read from the first 2,000 characters.

      iex> MishkaAutomation.Knowledge.Language.of_script("سياسة الاسترداد")
      "ar"
      iex> MishkaAutomation.Knowledge.Language.of_script("Refund policy")
      nil
  """
  @spec of_script(String.t()) :: String.t() | nil
  def of_script(text) do
    sample = String.slice(text, 0, 2_000)
    latin = count(~r/\p{Latin}/u, sample)

    @scripts
    |> Enum.map(fn {pattern, language} -> {count(pattern, sample), language} end)
    |> Enum.max_by(&elem(&1, 0))
    |> case do
      {letters, language} when letters > latin -> language
      _latin -> nil
    end
  end

  defp count(pattern, text), do: pattern |> Regex.scan(text) |> length()
end
