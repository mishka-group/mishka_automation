# The AI part: security review

The review #269 asks for, of the AI steps, the model call and their pages, the way
[hub-security-review.md](hub-security-review.md) is the hub's. Read in the code on `master`
(`43752b6d`, and again after `176f7659`) on 2026-12-22. Every test it names runs on the local stand-in provider with answers
written by hand: no text that looks like an attack goes to a real provider.

Automation is not released and runs on no public site, so what the review found was only ever on
local machines, the first finding too. Everything it found is fixed; what a rule under "Never
allowed" still does not hold is at the end.

`test/mishka_automation/ai/security_review_test.exs` holds what no other test held: what a hostile
page or mail can do to a run, and where a provider's key may go.

One rule carries the rest: **a model that obeys a hidden instruction is expected.** A fence makes
that rarer and stops nothing by itself. What stops it is what the step may do: the tools it names,
the person it runs as, the card a person answers, the caps and the budget.

## A key

| Question | Answer | Held by |
|---|---|---|
| Typed | The six pages a key or a secret is typed on log no event of it, and a crash of one names the page and never the value (`SecretPage`, #280). | `secret_page_test.exs`, `secret_params_log_test.exs` |
| Checked | One listing call with no redirect and no retry, its address checked first. A refused key writes nothing, and the sentence is cut free of the key. | `ai/key_check_test.exs` |
| Sealed | A key is a connection: sealed with the endpoint's secret, not public, never answered. A provider's row takes no header whose name says it carries a secret. **Fixed:** the list missed some providers' own names (below, 5). | `connection_test.exs` "the secret is sealed"; `ai/models_test.exs` "a secret header" |
| Read for a call | Opened for that one call on its own site, and handed to ReqLLM as an option of the call; no row, telemetry event or global setting holds it. | `ai/call_test.exs` "a key of one site is never used for another"; `security_review_test.exs` "the run keeps none of it" |
| Sent | To the host it was typed for, over https only: plain http takes no key but for a host of `private_hosts` and the server itself, as for every connection. **Fixed:** the call did not compare the two (1). It connects to the address that was checked, for an answer, a stream, a key's check and Knowledge's calls, and TLS still checks the provider's own name. **Fixed:** the name was looked up again (8). A redirect is never followed. | `security_review_test.exs` "a provider moved to another address"; `ai/pinned_call_test.exs`; `connection_test.exs` "stays with its host"; `settings_providers_test.exs` "asks for its key again" |
| Who pays with it | Every AI step of the site, so its connection is one for everyone on the site. **Fixed:** another one is refused when it is saved as a provider's key, and at the call when it changed since (9). | `ai/models_test.exs` "a key is a connection everyone on the site may use"; `security_review_test.exs` "kept for one person since pays for no call" |
| In a log or a crash report | Cut from every line of ReqLLM, Finch, Req and Mint and from every crash report while the call is in flight, in any process. **Fixed:** an exception the call itself raised went on with the key in it (4). | `ai/auth_log_test.exs` |
| In an error kept on a step | A provider that repeats the key in its answer has it cut, as it is and URL-encoded, before the sentence is made. | `ai/call_test.exs` "a provider's error repeating the key", "a stream's error repeating the key" |
| In a run's data, wherever it is shown | One rule, `Engine.Lines.received/1`, on a step's input and output, its log, an agent's turns, a card, the sandbox's stand-ins, an export and what the hub's tools answer about a run: a value under a name that reads like a secret is `[hidden]`. **Fixed:** only the Input had it, so a Lua step that returned `{api_key, token}` showed both. The next step still gets the values themselves. A count of tokens is shown only when it is a whole number under one of a fixed list of names, so a text under such a name, or a number under any other, stays hidden. | `engine/journal_lines_test.exs` "a number of tokens is shown, a token never is"; `run_page_test.exs` "hides a secret it handed on and logged"; `hub/automation_tools_test.exs` |
| In the hub's tools | No input schema, answer, dry run or call log names a secret. | `hub/security_review_test.exs`, `hub/agent_actions_test.exs` |
| In a recorded fixture | The recorder cuts the key, session ids and account ids before it writes, and the env file of real keys may not be inside the project. | `ai/call_test.exs` "a forward writes the answer without the key" |
| Rotated, removed | A new key replaces the sealed one in place, with who and why in the history and never the value. Removing the connection removes the provider's link with it, and the next call says it has no key. A paused or ended one is refused at the call. | `settings_providers_test.exs`, `connection_history_test.exs` |

## A prompt

- **What is sent:** the step's own text, its instructions, its skills, and the values its
  `{{...}}` names. Nothing else of the run is added. The system prompt never holds a run's value.
- **What a reader of a page does not see** (comments, scripts, styles, templates, attributes) is
  not sent: `security_review_test.exs` "what a reader does not see is not sent".
- **What is kept:** the step run keeps its settings (the prompt as written, not as filled), the
  run's input and the answer, with secret names hidden. An agent's turns keep the model's words,
  its tool calls and each tool's answer. A usage row keeps counts, a model and a price, never a
  text.
- **Who reads it later:** the people of the site who may read the run. **Fixed:** an agent's turns
  ask for the same role in the run's project as its steps do (9), held by
  `run_turns_test.exs` "reads the turns of the runs of their projects only".
- **A key typed into a prompt is a text like any other** and is not hidden. A key belongs in a
  connection.
- **`MishkaAutomation.ask/1`** keeps its question's values in a hidden try's run for up to a day.

## What a tool may reach

| Fence | How | Held by |
|---|---|---|
| Only the tools the step names, and only those its person may use | The model is offered the step's list crossed with the person's catalogue. A made-up name is told unknown. | `scenarios/ai_agent_workflow_test.exs` "a tool the model makes up"; `security_review_test.exs` "that follows it is told an unnamed tool is unknown" |
| It runs as the run's person, on the run's site | Through the hub's own door, so its rules, the Library's "Ask first" and the call log hold. A run a webhook, a schedule or an event starts acts as the workflow's **owner**, so its agent has the owner's tools; with no person to act as, it runs none. | `ai_agent_workflow_test.exs` "a write the Library asks first"; `security_review_test.exs` "started from outside acts as the workflow's owner" |
| A person answers first | A tool in `ask_before`, one the Library asks first, or one the level holds waits on a card. Another site's person cannot answer it. | `ai_agent_workflow_test.exs` "a person of another site cannot answer the card", "at level 2 a tool that reaches outside asks" |
| What a site never allows | A rule under "Never allowed, at any level" is asked at the hub's door for every call of a run, at the moment of the call (`Hub.Rules`, source `blocked`): at every level, for a master too, in the sandbox, after a card was approved, for a call run again after a node stopped. No card is made, the model is told why, the turn says `never allowed`, and the log and the hub's call log name the rule. When the rules cannot be read, no tool of a run runs. **Fixed:** an agent's tools were not asked about (10). | `ai_agent_workflow_test.exs` "what the site never allows, at any level"; `hub/never_allowed_test.exs` |
| A plugin that fails refuses | The gate events stop at the first plugin that raises, and the call is refused with its name. | `ai_agent_workflow_test.exs` "a plugin of the tool fence that fails"; `ai/call_test.exs` "a plugin that raises before a stopping one" |
| No call runs twice | A call's claim is written before it runs (#273). One with no known end is not run again, and the run says so. | `hub/call_key_test.exs`, `hub/call_key_race_test.exs`; `ai_agent_workflow_test.exs` "the engine stopped around a tool" |
| It never moves a provider, its keys or its prices | **Fixed:** the hub left a provider's address and keys to an agent (1). They are a person's now; a job's model and a model's price ask first. | `security_review_test.exs` "is a person's to do"; `hub/agent_actions_contract_test.exs` |
| It ends | Rounds, tool calls, minutes and cost each cap the step. | `ai_agent_workflow_test.exs` "caps"; `ai/agent_test.exs` "the caps" |

`read_skill_file` passes none of these gates, by design, and it is no way around them. It reads a
row, never the disk: a file of a live skill the step names, of the run's site or global, that the
skill's own `SKILL.md` names by its whole path. Each file is read once, three a step at most, and
each read counts as a tool call. Held by `ai_agent_workflow_test.exs` "are three in the whole step,
each once, by the exact path SKILL.md names" and "count toward the step's cap on tool calls", and by
`skills_test.exs` "site A never reads site B's skills" and "a file is named only by its whole path".

## A text from outside

| Text | Its fence | Held by |
|---|---|---|
| A fetched page, a webhook's body, a mail | Between two lines of the prompt, marked so the text cannot write the closing one. The workflow's author writes the fence: a value outside one is sent as plain prompt. **Fixed:** an agent step's goal was not marked (2). | `ai/fence_test.exs`; `security_review_test.exs` "stays inside its fence", "cannot have its fence closed by it" |
| Facts a first model read from the page | Fenced again for the next step. | `security_review_test.exs` "facts that carry the order on" |
| A candidate's answer, for the judge | A mark drawn at random. | `ai/judge_test.exs` "an answer cannot close its fence" |
| A skill's text and its files | Fenced. A skill that writes the fence's own lines is refused when it is saved. | `skills_test.exs` "a skill's text sits in a fence it cannot close" |
| A tool's answer | Sent as a tool's result, never as the person's words, 20,000 letters at most. **Fixed:** the agent is now told it is data (3). | `security_review_test.exs` "is told a tool's answer is data" |

**A model that obeys anyway.** On the template, neither step has a tool: it can change the words of
a draft, which a person sees before the post is made (`security_review_test.exs` "only changes a
draft"). An agent meets the table above and the one below: once it read words from outside, each tool
of it that changes something or reaches outside asks a person, at every level, and when such words
started the run it reads what a signed-out visitor may. The Audit names such a step, and for a start
nobody knows the writer of it names the tools and offers "Ask before them" (7).

## Words from outside

Reading words from outside lowers what a run may do, whatever the words say
([ADR 0100](adr/0100-words-from-outside-lower-rights.md)): the engine marks them and the mark follows
them, a typed answer alone ends it, and a person is asked before a step sends marked text out. What they
take away is tried on a stand-in model that does whatever it read (`MishkaAutomation.Test.Obedient`), never on a
real one: what holds with it holds with every model.

| Question | Answer | Held by |
|---|---|---|
| Which words are marked | What comes through a webhook, a form, an event a visitor caused, "Read an issue" when somebody outside the repository wrote in it, an HTTP call, a tool of an outside server, and every start or step type that says so (`words`). | `guard/words_test.exs` "a webhook is a door", "a step that reads the world", "an issue of people of the repository"; `guard/words_in_runs_test.exs` "a webhook's words", "a form's words", "an event is from outside when a visitor did it" |
| Can a step lose the mark | No. The engine keeps it for every value a step read; a type that says nothing of it hands it on. | `guard/words_test.exs` "a mark goes through any chain of steps and ends at a typed answer alone"; `guard/words_in_runs_test.exs` "in a real run a mark is lost only after a typed answer", "a step whose type says nothing" |
| Does it survive the run's ways | A retry, a loop's rounds, a for-each, a group at once, a run in memory and a run started again keep it; another workflow, a signal and a CMS event the run causes carry it on. | `guard/words_in_runs_test.exs`, a test for each |
| What ends it | A field that can be only what the step said beforehand: a label of its list, a yes or no, a number, a date. The engine checks the value, so free text in such a field keeps the mark. What a person answered is theirs. | `guard/words_test.exs` "a typed field whose value is not of its kind", "what a person answered" |
| A model step with no tool | It runs: it can only write a text, and that text is marked. | `guard/words_test.exs` "a mark goes through any chain of steps" |
| A step that reaches outside, cannot be undone or has a risk class | It asks a person at every level, and its card says why. An approval on the way is enough only when its card showed the very values. | `guard/floor_in_runs_test.exs` "free text in a step that reaches outside", "an approval on the way"; `guard/floor_test.exs` |
| A call that only reads, to an address those words choose | It asks a person at every level, and the card shows the filled address. A host the site's people gave, there or in another step, and the site's own are not their choice. A sandbox only writes it down, also by a step set to run for real there. | `guard/floor_in_runs_test.exs` "to an address those words choose", "checks the links of a page", "is only written down by a sandbox"; `sandbox_stand_in_test.exs` "asks an address of its settings reaches outside"; `guard/floor_test.exs` "words that choose the host" |
| A call that only reads, to a fixed host with those words in its path or query | It runs, and a redirect to another host is not followed: the step fails and says so. | `guard/floor_in_runs_test.exs` "to the author's host", "is not sent on to another host"; `step_type/net_request_test.exs` "to another host is not followed" |
| A tool of an outside server that only reads | It asks when it is handed those words: a step's, an agent's and a Lua script's call alike. | `ai/agent_outside_words_test.exs` "is not called with such words by itself", "a step that uses such a tool"; `guard/floor_test.exs` "the rule is the hub's own" |
| The links of a text made of those words | "Links resolve" opens only links of the site itself and of the hosts the site's people gave the run. | `evals/content_checks_test.exs` "opens only the hosts it is given" |
| An email to people of this site alone | Its level decides, and the mail says which part was written outside. An address that is not a person's of the site, or one those words chose, asks. A site can ask for all of them. | `step_types/send_email_test.exs` "words from outside" |
| What a person sees of them before they answer | Plain text: no live link and no markup of theirs on the card, in the bell or in the mail. | `mishka_automation_web/guard/vouch_card_test.exs`; `decisions/draft_test.exs`; `card_email_test.exs` |
| A coding agent whose task holds them | It works in the strict sandbox, until a person vouched. A trusted source changes nothing there. | `coding/step/session_test.exs`; `ai/own_agent_test.exs` |
| An event nobody described | It counts as from outside. | `guard/words_in_runs_test.exs` |
| A trusted source | A person who manages the site says so for a connection (https) or a webhook that checks a signature. Its mark stays and names it. A step that cannot be taken back or has a risk class asks all the same. Another address, another check, an earlier version brought back or a redirect to another host ends it. | `guard/trusted_test.exs`; `guard/floor_test.exs` |
| Who may trust one | A person in the dashboard. A run, an agent and a hub key are refused. | `guard/trusted_test.exs` |
| A note of Knowledge with words from outside | It keeps that (`from_outside`), and the run, the tool call, the script or the model step that finds it is marked. An edit keeps it. | `guard/knowledge_outside_test.exs` |
| How much may somebody outside start | So many messages a day for each writer and for the door, counted before a run and before any model ([ADR 0110](adr/0110-words-from-outside-have-a-days-limit.md)). Over the writer's nothing starts, over the door's the run waits. A site may limit the money of a door too. | `guard/limits_test.exs`; `mishka_automation_web/guard/limits_doors_test.exs` |
| Can a stranger fill the memory of the counts | No. A door keeps 10,000 names a day, and who comes after shares one count. A day that is over is dropped whole. | `guard/counts_test.exs` "names after the most a door keeps share one count" |
| Who may lift a limit | A person in the dashboard, who may publish the workflow. A run, an agent and a hub key are refused. A known writer has more room and keeps the mark, and counts only where the door proves who writes. | `guard/limits_test.exs` "let it begin", "is known by no name where the webhook checks nothing" |
| A step that can be undone, or reads typed answers alone | Its level decides, as in any run. | `guard/floor_in_runs_test.exs` "a step that can be taken back", "a step filled with typed answers alone" |
| An agent with tools | Each tool that changes something or reaches outside asks, though its rule says "Runs alone"; one that is Never stays so. A tool of an outside server that answered is such words too. | `ai/agent_outside_words_test.exs` "a tool that changes something asks", "a tool a person never lets run", "once a tool of an outside server answered" |
| What an agent reads when such words started the run | What a signed-out visitor of the site may: tools opened to anyone, read as nobody. The step's log names those it was not given. | `ai/agent_outside_words_test.exs` "reads what a signed-out visitor may" |
| A Lua script's call, or any other call of a run at the hub's door | The hub's rules get one more source, `outside`, which can only be stricter. | `guard/floor_test.exs` "a call of a run with such words asks" |
| Who lifts it | A person, with "I read it, go on" on the card: for the words that card named, in that run alone. Words fetched later are new ones. An answer cannot name the words itself. | `guard/floor_in_runs_test.exs` "I read it, go on"; `mishka_automation_web/guard/vouch_card_test.exs` |
| A run in memory | Nobody can be asked there, so a step that would ask ends the run, and a publish says it before. | `guard/floor_in_runs_test.exs` "a run in memory" |
| Is the author told | The Audit names a step that gives such words to an agent with tools. | `mishka_automation_web/ai/step_audit_test.exs` "words from outside given to an agent with tools" |
| What a model reads of them | What a reader of the page sees: hidden markup, comments, letters with no width and keys are out, and the text is cut, at every door. What the run keeps stays as it came. | `guard/clean_test.exs`; `ai/outside_reader_test.exs` "what a reader of the page does not see reaches no model" |
| A lesson made of such work | It waits for a person, and so does every lesson an agent or a run writes, rewrites or brings back. What it rests on is marked for good, and the card says so. Until a person approved it no step, no coding agent and no search is given it, and its title holds none of its words. | `learning/writer_test.exs` "never become a rule by themselves", "mark the lesson for good"; `learning/lesson_reach_test.exs` "the words of an agent or a run" |
| Classify and Extract | They have no tool. A label, a list of labels, a yes or no, a number and a date leave clean; a text is held to its length and keeps the mark. An answer that does not fit is asked for once more, then a person looks at it, unless the workflow has a pipe for it. | `ai/outside_reader_test.exs` "a typed answer", "an answer that does not fit" |

## Money

| Question | Answer | Held by |
|---|---|---|
| Calls at once near a cap | Each holds its worst case under a lock before it is sent, across nodes. | `ai/budget_gate_test.exs` "calls at once near the cap", `ai/budget_gate_nodes_test.exs` |
| A second try | Passes the gate again; a try that was billed and broke keeps its row. | `ai/call_tries_test.exs` |
| A fallback, ours or the provider's | Ours passes the gate as its own call. The provider's own is counted at the dearest model that may answer. | `ai/budget_gate_test.exs` "a refusal's fallback", "a model with a server-side fallback" |
| A provider's monthly cap | Holds with no budget at all, and calls at once never pass it together. | `ai/provider_cap_test.exs` |
| Knowledge's embeds and reranks | Pass the same gate, holds, monthly cap and plugins as a chat call, so a large space cannot spend past a budget. A batch waits; a search answers by its words and says so. | `knowledge/spend_test.exs` |
| A spent budget | Refuses new runs, a schedule's and a webhook's too. | `ai/budget_start_test.exs` |
| A run started many times from outside | A webhook checks a signature or a secret address, unless its author chose "Nothing" (a site can take that choice away). A repeated delivery is one run, and a workflow starts 60 runs a minute at most unless the site says otherwise; what comes past that waits, up to a limit, and past the limit is only counted and answered 429. A trigger that gathers its calls stores one row a call, up to a limit of its own by count and size (#344). **Fixed:** the Audit says when no budget holds such a workflow (6). | `step_audit_test.exs` "a start from outside and money"; `triggers/webhook_test.exs` "a replayed call starts nothing", "a bad, missing or old signature is refused"; `triggers/waiting_test.exs` "300 orders in a minute", "past the starts that may wait"; `triggers/flood_test.exs`; `triggers/gather_test.exs`; `triggers/settings_part_test.exs` |
| A model with no known price | No budget can count it, so none stops it. It reads "no price" and never $0.00, the Audit says it before a publish, and an agent still ends at its rounds and tool calls. | `scenarios/ai_no_price_workflow_test.exs` "Most cost never stops an agent on a model with no price" |

## Sites

Every AI row is of one site and is read by a permission and the person's own site; a master reads
the site they pick. The holds and claims are the engine's, and no person reads them. A live topic is
named after the site, or after a run that was read first. The hub's tools run under the caller's
site. Held for every resource at once, reads, searches, counts and writes, by
`cross_site_test.exs`, and for every tool by `hub/security_review_test.exs`.

## `MishkaAutomation.ask/1`

It checks that its actor is of the site (or a master, or nobody), and **no Automation permission**:
an extension's visitor may ask without a seat in the admin. So the extension that calls it decides
who may ask, how often, and what of a visitor's words goes in. It cannot name a tool, a key, a
provider or a price; the site's budgets and the provider's cap hold it as any call; its answer is a
text or the fields it asked for. Held by `ai/ask_test.exs` "a person of another site", "a master, on
the site they name" and "refuses the call before the provider".

An extension that opens it to visitors sets a limit of its own for each address and fences what the
visitor wrote (`docs/ai.md`, "Ask a model in one call").

## Findings

1. **Fixed, high: a provider's address and its key were not tied together.** A connection's secret
   is sent by a step only to its own host; the model call did not ask. The hub also left a
   provider's address and its keys to an agent, though a connection is a person's. Now
   `AI.Auth.key/3` opens a key only for its connection's host, a changed address asks for the key
   again (in the key window, and on a connection's `:update`), and the hub keeps
   `ModelProvider :create`, `:update` and `ModelProviderKey :add`, `:update` for a person.
   `ModelJob :set` and `Model :add`, `:update` ask first.
2. **Fixed, medium: an agent step's goal had no marked fence.** Its prompt was filled without
   `AI.Fence`, so a text from outside could write the closing line. It now goes through
   `Prompt.messages/2` as every AI step's does, and a sandbox preview shows the prompt with its marks.
3. **Fixed, low: an agent was not told that a tool's answer is data.** Its system prompt now says so.
4. **Fixed, low: an exception raised inside a call kept the key in its terms.** The key was out of
   the filter's table by the time the job logged it. `AI.Auth.unlogged/2` cuts it from what the call
   raises, throws or exits with, its stacktrace included.
5. **Fixed, low: a provider's extra headers took some secret names**, such as `x-goog-api-key`. A
   name with `authorization`, `api-key`, `token`, `secret`, `password` or `cookie` in it is refused.
6. **Fixed, medium ([#290](https://github.com/mishka-group/mishka_automation/issues/290)): nobody was
   told that an AI workflow started from outside has no budget.** The Audit says it on the first AI
   step such a start reaches, unless the workflow, its project or the site has a budget.
7. **Fixed, medium ([#293](https://github.com/mishka-group/mishka_automation/issues/293)): nobody was
   told that an agent started from outside may change something, as the workflow's owner, with no
   card.** The Audit names the tools and offers "Ask before them"; an agent that reads those words asks by
   itself now ("Words from outside"). A webhook, a signal and every CMS
   event count as outside, because an event does not say who caused it. A schedule does not: it
   carries no text, and the clock decides how often it runs. What a scheduled run then fetches is
   still a text from outside, and its fence, its tools and its cards hold it as above.
8. **Fixed, low ([#291](https://github.com/mishka-group/mishka_automation/issues/291)): the address a
   model call checked was looked up again when it connected.** The call now connects to the checked
   address, as the HTTP step does since #285 (`StepType.Net.Pinned`). A host the site's own config
   names in `private_hosts`, and a provider with no address of its own (the library's), are reached
   by name as before.
9. **Fixed, low ([#292](https://github.com/mishka-group/mishka_automation/issues/292)): an agent's
   turns asked for no role in the run's project, and a provider's key did not ask who may use its
   connection.** The turns now ask as the run's steps do, and a provider's key is a connection for
   the whole site (ADR 0042).

10. **Fixed, medium ([#300](https://github.com/mishka-group/mishka_automation/issues/300)): a rule
   under "Never allowed" did not stop an agent's tool.** The engine asked the rule for a step's type
   and for the tool of a "Use a CMS tool" step only, so a tool the page says no workflow may run
   still ran in an agent step. The rule is now part of the verdict of the hub's one door for every
   call that comes from a run. See "Every road to a tool that is never allowed".

## Every road to a tool that is never allowed

What was tried against a rule under "Never allowed, at any level", in the code and in a test.

| Road | What happens | Held by |
|---|---|---|
| An agent step at levels 1 to 4, as a site's admin and as a master | Not offered; a call of it is refused, with no card | `ai_agent_workflow_test.exs` "is not offered, and a call of it is refused" |
| A rule added while the card waits, then approved | Refused after the approval | same file, "added while the card waits" |
| A rule added after the fence let the call go, before it ran | Refused: the door asks again as it runs | "added while the model thinks" |
| The engine stopped before the tool, then the rule was added | Refused when the call is run again; no claim is written | "added after the engine stopped" |
| "Run it for real" in the sandbox | A read is refused as in a real run. **Fixed:** a step of a blocked type (`ai.*`) ran there too | "stops a read in a sandbox try" |
| A workflow another one runs, or one a tool starts | Its own run is asked the same | "holds for the agent of a workflow that another one runs" |
| A tool of an outside server, already approved by its step | The server is never reached | `hub/never_allowed_test.exs` "of a tool of an outside server" |
| Code mode (`lua_eval`) called from a run | Each inner call is refused | same file, "a script's calls" |
| A "Use a CMS tool" step whose tool a plugin changed, or whose rule came while its card waited | The step asks the same verdict as it runs | `step_type/tool_call.ex` `stands/4`, `step_types/tool_call_input_rules_test.exs` |
| A "Use a CMS tool" step whose values a plugin changed while its card waited | It runs nothing and asks again with a new card (`Tools.Handed.seal/1`), a hidden value too | `step_types/tool_call_card_test.exs` "what runs is what was shown" |
| **Fixed:** a "Call a web address" step that calls its own site's hub with a key | It was an agent from outside there. Its signed origin makes it a run's call | `hub_rules_door_test.exs` "a run that calls its own site's hub with a key" |
| **Fixed:** `knowledge.save` and `knowledge.search` of a Lua script, with a rule on those names | Refused, with the sentence | `script_api_test.exs` "a script is no way around" |
| **Fixed (#302):** another name of the same act: `automation:run:start` or the step type `flow.subflow` for `runs.start`, a script's `automation.workflows.list` for `workflows.read`, the Read a file step for `runtime:media:read` | One table of names (`Hub.Rules.Names`), read by Never allowed, the hub's rules and the Library's choice; a script that calls one is refused before it runs | `hub/rule_names_test.exs`, `subflow_test.exs` "a rule that never allows runs.start" |
| **Fixed:** a long for-each running in chunks when the rule is added | The next step of a chunk is stopped for every item | `engine/chunks_test.exs` "a rule added while a chunk runs" |
| An agent that lifts the rule, raises the level or changes a tool's policy | A person's to do, for an agent and a run (`BlockRule :destroy`, `Workflow :raise_level`, `ToolChange`) | `never_allowed_test.exs` "a rule lifts only by a person" |
| `MishkaAutomation.ask/1` | Names no tool, so there is nothing to reach | `ai/ask_test.exs` |
| Knowledge's own model calls (embeds, reranks) | Call no tool | |
| A template's trial | A sandbox run: what changes something is written down, not run | `engine/sandbox.ex` |

**What a rule does not hold, by design or not yet:**

- **Two acts that share an action and are left apart.** `workflows.dry_run` and `workflows.try`
  only try a workflow in the sandbox, and `automation:run:start_from` runs a failed run again from its step. A rule on
  `runs.start` leaves both; each takes a rule of its own.
- **Another step type or tool that does the same**, such as `cms.send_email` beside a mail tool, or a
  "Call a web address" step on a site's API with a key of its own. A rule names a step or a tool,
  not an effect. A rule on `http` stops the last.
- **An agent outside a run.** It is no workflow: the hub's rules, the Library's Never and the key's
  own limits are for it.
- **An Elixir script** runs any code of the server. Only a master lets a site write one.

## Not covered here

- How often a real model follows a hidden instruction. No test asks one, and nothing here relies on
  the answer.
- What a provider keeps of a prompt. That is the site's contract with it.
