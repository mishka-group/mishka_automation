# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Proofreader do
  @moduledoc """
  Reads a text of one language for mistakes, for the check "Grammar and spelling"
  (`MishkaAutomation.Evals.Check.Spelling`, #336). The core's is English
  (`MishkaAutomation.Evals.Proofreader.English`); an extension adds its language on
  `"automation:eval:proofreaders"` (`MishkaAutomation.Plugins`, the `:proofreaders` kind):

      defmodule MyExtension.Proofreader.Arabic do
        use MishkaAutomation.Evals.Proofreader,
          key: "my_extension.ar",
          label: "Arabic",
          summary: "Reads Arabic for doubled words and wrong hamzas.",
          language: "ar"

        @impl true
        def read(paragraph), do: MyExtension.Arabic.mistakes(paragraph)
      end

  It gets one paragraph at a time, with no code and no HTML, and answers each mistake: the word or
  words `found`, and what is wrong with them in one sentence (`said`), such as `"teh": write "the"`.
  It says only what it is sure of: a mistake it names can keep a step from going on. When two read
  the same language, the first of the site's order is used.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  alias MishkaAutomation.Plugins

  @typedoc "A mistake: the words, and what is wrong with them."
  @type mistake :: %{found: String.t(), said: String.t()}

  guardedstruct do
    field :language, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=20)",
      doc: "The language it reads, as its short code: `en`."

    callback :read, [paragraph :: String.t()], [mistake()],
      doc: "The mistakes of one paragraph, in the order they stand."
  end

  @doc ~s|The proofreader of `language` (`"en-GB"` is read by the one of `"en"`), or nil.|
  @spec of(String.t()) :: module() | nil
  def of(language) do
    short = language |> String.downcase() |> String.split(["-", "_"]) |> hd()

    Enum.find(Plugins.all(:proofreaders), &(Plugins.values(&1).language == short))
  end
end
