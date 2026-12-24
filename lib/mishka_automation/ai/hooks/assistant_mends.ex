# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.AssistantMends do
  @moduledoc """
  Has the assistant of the workflow builder mend its own draft before it tells the person that it is
  done: on `"automation:ai:agent:before_end"` it hands the model what the Audit of the draft still
  refuses to publish (`MishkaAutomation.Resources.Actions.EndAnswer.left/1`), inside the same limits.

  Only for an answer that changed the draft and does not end in a question, and twice at most: what is
  left then needs the person (an address, a connection), and the answer lists it. It reads the message
  and the draft's Audit once each time an answer that changed something ends.
  """
  use MishkaInstaller.Event.Hook,
    event: "automation:ai:agent:before_end",
    initial: %{priority: 50}

  alias MishkaAutomation.AssistantMessage
  alias MishkaAutomation.Resources.Actions.EndAnswer

  @step EndAnswer.step_id()
  @most 2

  @impl true
  def call(%{step_id: @step, more: nil, times: times, run_id: run_id, site_id: site_id} = data)
      when times < @most and is_binary(run_id) and is_binary(site_id) do
    with false <- EndAnswer.ends_asking?(data.text),
         %{changed: [_landed | _more]} = message <- AssistantMessage.of_run(run_id, site_id),
         [_one | _left] = left <- EndAnswer.left(message) do
      {:reply, %{data | more: words(left)}}
    else
      _nothing_to_mend -> {:reply, data}
    end
  end

  def call(data), do: {:reply, data}

  # For the model, which reads the ids it needs to mend a part.
  defp words(left) do
    """
    The person has not read your answer yet: the draft you left cannot be published. Its Audit says:
    #{Enum.map_join(left, "\n", &line/1)}
    Mend each one you can with one more workflows.apply. What only the person can give, such as an address or a connection, leave as it is and say in your answer. Then write your whole answer to the person again, in the language of their message.
    """
  end

  defp line(problem) do
    place =
      for key <- ~w(step group pipe), id = problem[key], do: "#{key} #{id}"

    "- #{problem["message"]}#{if place != [], do: " (#{Enum.join(place, ", ")})"}"
  end
end
