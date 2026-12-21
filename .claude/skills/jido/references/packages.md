# Jido package index

Inspect the target dependency declarations and lockfile before recommending an
addition. Choose by capability. Reuse a compatible dependency when it already
serves the goal. Verify the Jido version constraint, distribution source, and
support status against the owning package before proposing a Mix dependency.
Name any prerelease or Git requirement. Add and fetch a dependency only when
the request authorizes installation.

| Package | Select for | Guidance |
| --- | --- | --- |
| [`jido`](https://github.com/agentjido/jido) | Agent definitions, Actions, Signals, Flows, runtime execution, and core AI. | See [core primitives](system.md) and [system design options](composition.md). The consolidated beta.3 includes these capabilities in one package. |
| [`jido_memory`](https://github.com/agentjido/jido_memory) | Recall of facts, prior resolutions, or evidence across turns. | Recipe pending. Check the v3-compatible package line and the store contract. |
| [`ash_jido`](https://github.com/agentjido/ash_jido) | Use selected Ash operations as Jido Actions. | Recipe pending. Keep authorization and domain rules in Ash. |
| [`jido_chat`](https://github.com/agentjido/jido_chat) | Exchange messages with chat providers and manage rooms where required. | See [Chat integration checks](#check-a-jido-chat-integration). Match the provider and compatible release line. |
| [`jido_connect`](https://github.com/agentjido/jido_connect) | Use typed external service connectors. | Recipe pending. Check that the core and provider versions work together. |
| [`jido_harness`](https://github.com/agentjido/jido_harness) | Run coding-agent CLI tasks and sessions. | Recipe pending. Check CLI support and session guarantees. |
| [`jido_realm`](https://github.com/agentjido/jido_realm) | Give agents a workspace with files and provider-specific execution or retention. | Recipe pending. Check provider capabilities. |
| [`jido_ui`](https://github.com/agentjido/jido_ui) | Render agent UI through an independent renderer. | Recipe pending. Check experimental support limits. |
| [`jido_studio`](https://github.com/agentjido/jido_studio) | Inspect and debug agents in a Phoenix dashboard. | Recipe pending. Confirm a v3-compatible source before recommending installation. |

For example, use core for support intake and triage. If the agent must recall
earlier resolutions across turns, recommend `jido_memory` when compatible.
If it only needs to restore its current state after restart, evaluate core
persistence first. Use `ash_jido` when Ash owns ticket operations and
`jido_chat` when a chat provider is part of the goal.

### Check a Jido Chat integration

Check the locked Chat version for its provider adapter and Delivery contract.
On versions with `Jido.Chat.normalize/3`, authenticate at the host boundary,
then normalize and validate a complete Delivery before processing its
Signals. The host owns the inbox, acknowledgments, retries, and access rules.
Scope message receipts to the adapter client, room, and provider message ID
where the provider guarantees that identity. Preserve those keys or map
them explicitly when you move an existing inbox.

Start with a fake adapter. Check a saved receipt, a repeat of the same message
in a new Delivery, the same message ID in a different room or client, and
an invalid Delivery. Check that the reply carries the intended room and
message references and that the host reads the typed operation result.
For retries after a send failure, check the provider's idempotency contract
and decide how the host will reconcile an uncertain result.

### Check a Jido Connect integration

Check the locked versions of Jido, Connect, and the provider for the required
Actions and binding support. With `Jido.Connect.Plugin`, use `connect do` to
declare the bindings and Actions the Agent can use. If the model must select
an Action, make it available in the AI tool list too. If the host stores Agent
definitions, check [catalog references](author.md#check-a-stored-definition)
for the Plugin, its Actions, and the binding data.

Let the host own the service connection, credential leases, and access
policy. Set grants for the operations and resources the Agent needs. Pass
the trusted binding context where the host submits the Turn. Check each
entry point that needs the connection, including scheduled and manual runs.

Start with one read operation. Use fixtures to check an allowed resource, a
denied resource, and a missing binding through the host entry point. Check
required response fields and pagination before a live provider check. If the
host supports replay, replay a saved Turn with the same Signal ID. Check that
the saved result needs no new credential lease or provider request.

A pending recipe identifies a candidate package. Use its versioned source for
implementation and report any unverified compatibility. Promote an entry to a
bundled recipe after an isolated example compiles and verifies the capability
against a recorded Jido version.
