# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.RunNumber do
  @moduledoc """
  What every page says about a `MishkaAutomation.Run` before it reads anything else (#29, #57):

    * `number`, the run's number in its site, counted from 1 as it starts
      (`MishkaAutomation.Resources.Changes.PutNumber`), unique in the site;
    * `started_by_label`, the name of what started it when it was not a person by hand: the chat
      ("Telegram"), the source ("GitHub", "the help desk"), the bot or the signal;
    * `shown_state`, the state word of the pages: `run` (queued or running), `wait`, `fail`,
      `stopped` (cancelled), and for one that ended well `sandbox` (a sandbox run), `asked` (it
      asked a person) or `ok`;
    * `started_by_text`, who or what started it, as one phrase: "you, by hand", "lena@site.test,
      by hand", "lena@site.test in Telegram", "the schedule", "a CMS event", "GitHub"
      (`MishkaAutomation.Resources.Calculations.StartedByText`).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  identities do
    identity :number_in_site, [:number]
  end

  changes do
    change MishkaAutomation.Resources.Changes.PutNumber, on: [:create]
  end

  attributes do
    attribute :number, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0
      description "The run's number in its site, counted from 1 as it starts."
    end

    attribute :started_by_label, :string do
      public? true
      constraints max_length: 120

      description "The name of what started it, when not a person by hand: a chat, a source, a bot, a signal."
    end
  end

  calculations do
    calculate :shown_state,
              :atom,
              expr(
                cond do
                  state in [:queued, :running] -> :run
                  state == :waiting -> :wait
                  state == :failed -> :fail
                  state == :cancelled -> :stopped
                  sandbox -> :sandbox
                  asked -> :asked
                  true -> :ok
                end
              ) do
      public? true
      constraints one_of: [:run, :wait, :fail, :ok, :asked, :stopped, :sandbox]
      description "The state the pages show (#29): its own, and for one that ended well, how."
    end

    calculate :started_by_text, :string, MishkaAutomation.Resources.Calculations.StartedByText do
      public? true
      description "Who or what started it, as one phrase (#29's Started by)."
    end
  end
end
