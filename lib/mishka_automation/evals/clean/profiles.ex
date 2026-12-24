# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Clean.Profiles do
  @moduledoc """
  Writes `[profile]` where a person's page on a social site or a chat stood in a text an eval example is
  made of (#331), and `@[profile]` where a name with an @ did.
  """

  use MishkaAutomation.Evals.Cleaner,
    key: "eval.profiles",
    label: "Profile addresses",
    summary: "Writes [profile] where the address of a person's page stood."

  @impl true
  def clean(text, _context) do
    cleaned =
      text
      |> String.replace(page(), "[profile]")
      |> String.replace(name(), "@[profile]")

    {:ok, cleaned}
  end

  defp page,
    do:
      ~r/(?:https?:\/\/)?(?:www\.)?(?:linkedin\.com\/in|x\.com|twitter\.com|facebook\.com|instagram\.com|threads\.net|tiktok\.com|t\.me|wa\.me|bsky\.app\/profile)\/@?[\w.%-]+\/?/iu

  defp name, do: ~r/(?<![\w@.\/])@[A-Za-z_][\w.]{2,}\w/u
end
