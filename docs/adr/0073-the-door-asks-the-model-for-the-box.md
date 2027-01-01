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
   One connection carries one question, from the box to the door and from the door on: one that is kept may be closed
   by the other side just as the next question goes, and nobody knows then whether it was answered and paid. So no
   question, call of a tool or hand-in is sent twice, unless its connection never opened.
3. **The maker does nothing of its own for a box.** Its search, its code runs, its calls to other servers and an
   address it would fetch are refused with a sentence, since the box may reach only its list. What would make
   the same answer dearer than its price, or ask another model, is taken out.
4. **Each way of asking is a module**, `MishkaRunner.Door.Wire`: Anthropic's messages, OpenAI's responses and chat
   completions ship, and the config `:mishka_runner, :wires` takes more.
5. **A question is counted before it goes and after it is answered**, in a file of the task. Before, it stands there
   with the most it may cost; one that is open when the program dies stays at that. The answer's count is in the
   file before its last part reaches the box. What an answer does not say counts at the most, never as nothing.
   Only a question whose connection never opened costs nothing.
6. **The limit in dollars holds between questions.** Once it is reached nothing goes out. One question alone may pass
   it, since nobody knows the length of an answer before; two at once that could pass it together go one after the
   other.

7. **Commits go the same way.** A box has no way to the site but the door, whatever the site's address.
   So the command for an agent that a runner started names `/submits/<token>` at the door. Only the address the site
   gave this box last is open there, for one kind of content of at most 2 MB. No key and no token go with it.

## Consequences

- An agent needs a setting for the address of its model. One that cannot be told an address does not run in a box.
- A new kind of tool of a maker is refused until its wire names it, also when it would be harmless.
- A model has one price for each kind of token. Makers take more for a cache that is kept longer and some for a
  long question, so the site sends the dearest of each. A cached token without a price counts as one that is read
  anew, and writing one at 2.5 times that, the most a maker takes (their pages, 2026-12-25).
- A gateway's own word in a question of chat completions does not go on until its wire names it.
