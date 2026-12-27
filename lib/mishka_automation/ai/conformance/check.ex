# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance.Check do
  @moduledoc """
  One check of the conformance test (`MishkaAutomation.AI.Conformance`, `docs/ai.md`
  "Conformance"): a small call through `MishkaAutomation.AI.Call` and what it must answer. The
  core's are `text`, `stream`, `usage`, `typed_output`, `tool_call`, `thinking`, `prompt_cache`,
  `tool_search`, `refusal` and `session_header`. A provider plugin adds its own on
  `"automation:ai:conformance"` (`MishkaAutomation.Plugins`, kind `:ai_conformance`):

      defmodule MyExtension.AI.LongInput do
        use MishkaAutomation.AI.Conformance.Check,
          key: "my_extension.long_input",
          label: "A long input",
          summary: "It reads a long input and answers.",
          order: 90

        alias MishkaAutomation.AI.Conformance

        @impl true
        def applies?(%{provider: %{kind: kind}}), do: kind == "my_extension.gateway"

        @impl true
        def run(ctx) do
          ctx
          |> Conformance.ask(:text, String.duplicate("A long line. ", 2000) <> "Reply: ok")
          |> Conformance.judged(fn
            %{text: text} when text in [nil, ""] -> {:failed, "It answered nothing."}
            _answer -> {:passed, "It read the long input."}
          end)
        end

        @impl true
        def stand_in(_ctx), do: [{:text, "ok"}]
      end

  What a check declares: `order`, where it runs among the others (lower first; `text` is 10, so a
  check that needs a working key comes after it).

  Its callbacks:

    * `applies?/1` whether the model may be asked it, handed `%{model_id:, abilities:,
      provider:}` (`abilities` as the provider plugin answers them, `provider` the row as a plain
      map with its `kind` and `session_header`); one that does not apply is "not offered", never
      failed;
    * `run/1` the check itself, handed `t:MishkaAutomation.AI.Conformance.ctx/0`; it answers
      `{:passed, sentence}`, `{:passed, sentence, answer}` (the answer is kept for a later check,
      as `usage` reads `text`'s), `{:failed, sentence}`, `{:no_chat, sentence}` (failed, since
      nothing answers a chat at the address), `{:not_run, sentence}` (it needed an
      earlier answer that failed) or `{:stopped, sentence}` (the provider asked to slow down: the
      rest of the test stops);
    * `stand_in/1` (optional) the turns a stand-in provider answers for it, in order
      (`MishkaAutomation.Test.AIStandIn`), so a provider plugin's author runs every check on the
      stand-in with the test kit (`MishkaAutomation.Test.AIProviderCase`).
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  @typedoc "What a check answers."
  @type result ::
          {:passed, String.t()}
          | {:passed, String.t(), struct()}
          | {:failed, String.t()}
          | {:no_chat, String.t()}
          | {:not_run, String.t()}
          | {:stopped, String.t()}

  guardedstruct do
    field :order, integer(),
      default: 100,
      derives: "validate(integer, min_len=0, max_len=10000)",
      doc: "Where it runs among the others: lower first."

    callback :applies?, [model :: map()], boolean(),
      doc: "Whether the model `model` (`model_id`, `abilities`, `provider`) may be asked it."

    callback :run, [ctx :: map()], result(), doc: "Runs the check on the model of `ctx`."

    callback :stand_in, [ctx :: map()], [term()],
      optional: true,
      doc: "The turns a stand-in provider answers for it, in order."
  end
end
