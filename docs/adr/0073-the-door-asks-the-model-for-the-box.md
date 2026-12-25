<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# 73. The door asks the model for the box

2026-12-25, for #24. It goes on from ADR 0072.

An agent that a runner starts works in a box without a network. It still has to ask its model and the site's
tools, both of them need a key, and somebody has to count what it costs. A key in the box could be read by every
command the agent runs, and the agent's own count is only its claim.

## The decision

1. **The door has two addresses more**, `/model` and `/hub`, on the socket it has for tunnels. The box asks them in
   plain words and without a key. The runner puts the key or the task's token on outside of the box.
2. **What goes on is made anew.** A path, a header and a query pass only when they are on a list. The body is read
   as data and written again, and its model has to be one of the task's. No answer is followed to another address.
   One connection carries one question.
3. **The maker does nothing of its own for a box.** Its search, its code runs, its calls to other servers and an
   address it would fetch are refused with a sentence, since the box may reach only its list. What would make
   the same answer dearer than its price, or ask another model, is taken out.
4. **Each way of asking is a module**, `MishkaRunner.Door.Wire`: Anthropic's messages, OpenAI's responses and chat
   completions ship, and the config `:mishka_runner, :wires` takes more.
5. **A question is counted before it goes and after it is answered**, in a file of the task. Before, it stands there
   with the most it may cost; one that is open when the program dies stays at that. The answer's count is in the
   file before its last part reaches the box. What an answer does not say counts at the most, never as nothing.
6. **The limit in dollars holds between questions.** Once it is reached nothing goes out. One question alone may pass
   it, since nobody knows the length of an answer before; two at once that could pass it together go one after the
   other.

## Consequences

- An agent needs a setting for the address of its model. One that cannot be told an address does not run in a box.
- A new kind of tool of a maker is refused until its wire names it, also when it would be harmless.
- A cached token has one price for writing it. A maker that takes more for keeping it longer is counted too low by
  that difference.
