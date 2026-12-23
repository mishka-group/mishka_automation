# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Door do
  @moduledoc """
  The builder's door for the site's assistant (`MishkaCmsBuilder.Assistant`, its 0.0.6): the page of
  the person who asked opens an ask (`open/3`), and a run changes the draft through it with `run/4`,
  on the node that holds the page. An installed builder without it has no assistant (`there?/0`).
  """

  @doc "Whether the installed mishka_cms_builder has the door (`MishkaCmsBuilder.Assistant.run/4`)."
  @spec there?() :: boolean()
  def there?, do: Code.ensure_loaded?(builder()) and function_exported?(builder(), :run, 4)

  @doc "Opens an ask of the assistant `key` for `person`, whose page is the calling process (`MishkaCmsBuilder.Assistant.ask/3`)."
  @spec open(String.t(), String.t(), map()) :: {:ok, String.t()} | {:error, String.t()}
  def open(token, key, person), do: builder().ask(token, key, person)

  @doc "Ends an ask, called by the page that opened it (`MishkaCmsBuilder.Assistant.done/1`)."
  @spec close(String.t()) :: :ok
  def close(ask), do: builder().done(ask)

  @doc "Runs an action of `MishkaCmsBuilder.AgentKindDocument` for `ask` (`MishkaCmsBuilder.Assistant.run/4`)."
  @spec run(String.t(), atom(), map(), keyword()) :: {:ok, term()} | {:error, term()}
  def run(ask, action, args, opts), do: builder().run(ask, action, args, opts)

  # Named at run time: the released builder this compiles against may not have it.
  defp builder, do: MishkaCmsBuilder.Assistant
end
