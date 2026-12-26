# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.SecondModel do
  @moduledoc """
  What a site does when the second model of a job did not pass Safety (ADR 0091), set under "Which model
  does which job" on its Models page:

    * `"leave_out"` (the default): the publish goes on with a warning;
    * `"stop"`: a workflow with a step on that job is not published until the second model is replaced.

  Either way that model answers nothing, in no run (`MishkaAutomation.AI.Models.for_job/3`). Kept as one of
  Automation's settings (`MishkaAutomation.Settings.Store`), read from memory.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.Store

  @key "automation.models.second_unsafe"
  @choices ~w(leave_out stop)

  @doc "The settings key it is kept under."
  @spec key() :: String.t()
  def key, do: @key

  @doc "The choices of the page, `{label, value}`."
  @spec choices() :: [{String.t(), String.t()}]
  def choices,
    do: [
      {gettext("Leave it out and tell me"), "leave_out"},
      {gettext("Stop publishing until it is replaced"), "stop"}
    ]

  @doc "What `site_id` chose: its own, else All sites', else to leave it out."
  @spec of(String.t() | nil) :: String.t()
  def of(site_id) do
    case Store.map(@key, site_id)["then"] do
      choice when choice in @choices -> choice
      _unset -> "leave_out"
    end
  end

  @doc "Whether `site_id` publishes nothing on a job whose second model did not pass Safety."
  @spec stops?(String.t() | nil) :: boolean()
  def stops?(site_id), do: of(site_id) == "stop"

  @doc "Keeps `choice` for `site_id` as `actor`, who must hold Automation's settings area; writes nothing for what is kept already."
  @spec put(map(), String.t() | nil, String.t() | nil) :: {:ok, term()} | {:error, term()}
  def put(actor, site_id, choice) when choice in @choices do
    case of(site_id) do
      ^choice -> {:ok, choice}
      _other -> Store.put(actor, site_id, @key, %{"then" => choice})
    end
  end

  def put(_actor, _site_id, nil), do: {:ok, nil}
end
