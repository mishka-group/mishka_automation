# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.Away do
  @moduledoc """
  Tells an address nobody answers now from one that answered no. A host that is not found, no connection, no answer in time
  and a 5xx are mostly over in minutes, so a source that meets one is read again soon
  (`MishkaAutomation.Knowledge.Sources`, "Nobody answers"); a 404, a 410, a file of another kind or a refused address are not.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Source.Robots

  @doc """
  `answer`, with the `{:error, sentence}` of an address nobody answers as `{:away, sentence}`. The sentences are those of
  `MishkaCmsCore.Runtime.SafeFetch`, which answers nothing else, in the reader's language.

      iex> MishkaAutomation.Knowledge.Source.Away.told({:error, "The address could not be reached."})
      {:away, "The address could not be reached."}
      iex> MishkaAutomation.Knowledge.Source.Away.told({:error, "The feed could not be read."})
      {:error, "The feed could not be read."}
  """
  @spec told(answer) :: answer | {:away, String.t()} when answer: term()
  def told({:error, sentence} = answer) when is_binary(sentence),
    do: if(sentence in sentences(), do: {:away, sentence}, else: answer)

  def told(answer), do: answer

  defp sentences do
    [
      dgettext("errors", "The address's host could not be found."),
      dgettext("errors", "The address could not be reached."),
      dgettext("errors", "The address took too long to answer."),
      Robots.unread()
      | for(
          status <- 500..599,
          do:
            dgettext("errors", "The address answered {$status} instead of the file.",
              status: status
            )
        )
    ]
  end
end
