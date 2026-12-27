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
    * `gathered`, how many events it holds when its trigger gathers them
      (`MishkaAutomation.Triggers.Gather`), else empty;
    * `shown_state`, the state word of the pages: `held` (it waits for a free slot of its
      workflow's `max_parallel_runs`), `needs` (it waits, before its start or at a step, for
      something it cannot run without, such as a tool that is off, #348), `run` (queued or running, or waiting with no
      open wait of its own, as a group's join while its branches move), `wait` (an open decision
      card: it waits for a person), `budget` (its model call waits for room in a budget, #287),
      `timer` (an open timer: a delay or a retry's pause, it waits for its own time), `fail`, `stopped` (cancelled), `skipped` (a trigger's start kept while
      its workflow skips its runs, ADR 0020), and for one that ended well `warned` (the run's own
      `warned`, which the engine writes as it ends: its last step wrote a line at `warn` or `error`,
      or it or a branch of one of its groups ended on an outcome nothing follows,
      `MishkaAutomation.Engine.EndedOn`), `sandbox` (a
      sandbox run), `asked` (it asked a person) or `ok`. Which wait is open comes from
      `exists` aggregates, `waits_for_person`, `waits_for_need`, `waits_for_budget` and `waits_for_time`, read in the same query as the
      run and without the waits' own read policies: they tell a reader of the run only which kind
      it waits on, so the Runs page's run area alone reads the same state as the workflow area;
    * `ended_on`, the outcome it ended on when that did not go well or left steps after it not run
      (`MishkaAutomation.Engine.Walk`), such as an agent's `capped`, else nil;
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
      public? true
      default 0
      constraints min: 0

      description "The run's number in its site, counted from 1 as it starts; none for a trial of an eval suite, which is no run of the site."
    end

    attribute :started_by_label, :string do
      public? true
      constraints max_length: 120

      description "The name of what started it, when not a person by hand: a chat, a source, a bot, a signal."
    end

    attribute :gathered, :integer do
      public? true
      constraints min: 1

      description "How many events it holds under `input.items`, when its trigger gathered them (#344)."
    end
  end

  aggregates do
    exists :waits_for_person, :waits do
      public? true
      filter expr(kind == :decision and state == :open)
      multitenancy :bypass
      authorize? false
      description "Whether a decision card of the run is open: it waits for a person."
    end

    exists :waits_for_budget, :waits do
      public? true
      filter expr(purpose == :budget and state == :open)
      multitenancy :bypass
      authorize? false

      description "Whether a model call of the run waits for room in a budget, or under a provider's cap."
    end

    exists :waits_for_time, :waits do
      public? true
      filter expr(kind == :timer and state == :open)
      multitenancy :bypass
      authorize? false
      description "Whether a timer of the run is open: a delay or a retry's pause."
    end
  end

  calculations do
    calculate :ended_on, :string, expr(data["ended_on"]) do
      public? true
      description "The outcome it ended on that did not go well or left steps after it not run."
    end

    calculate :shown_state,
              :atom,
              expr(
                cond do
                  state == :held and held_for == :needs -> :needs
                  state == :held or waits_turn -> :held
                  state in [:queued, :running] -> :run
                  state == :waiting and waits_for_person -> :wait
                  state == :waiting and waits_for_need -> :needs
                  state == :waiting and waits_for_budget -> :budget
                  state == :waiting and waits_for_time -> :timer
                  state == :waiting -> :run
                  state == :failed -> :fail
                  state == :cancelled -> :stopped
                  state == :skipped -> :skipped
                  warned -> :warned
                  sandbox -> :sandbox
                  asked -> :asked
                  true -> :ok
                end
              ) do
      public? true

      constraints one_of: [
                    :held,
                    :needs,
                    :run,
                    :wait,
                    :budget,
                    :timer,
                    :fail,
                    :ok,
                    :asked,
                    :warned,
                    :stopped,
                    :skipped,
                    :sandbox
                  ]

      description "The state the pages show (#29): its own, and for one that ended well, how."
    end

    calculate :started_by_text, :string, MishkaAutomation.Resources.Calculations.StartedByText do
      public? true
      description "Who or what started it, as one phrase (#29's Started by)."
    end
  end
end
