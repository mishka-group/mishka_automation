<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# An API as tools (#366)

The server kind `openapi`: a service with an OpenAPI description joins the hub, each operation a tool (ADR 0083).

| Part | Where |
| --- | --- |
| The kind: reads, calls, checks | `MishkaAutomation.Hub.Servers.OpenApi` |
| The description into operations and tools | `Hub.Servers.OpenApi.Description`, `.Schema`, `.Helpers` |
| The row: `spec`, `spec_facts`, `offered`, `picked` | `MishkaAutomation.HubServer` |
| Picking from a long description | `HubServer :pick`, `MishkaAutomation.HubOperationRow`, `MishkaAutomationWeb.Hub.PickWindow` |
| What a save refuses | `Resources.Validations.HubServerSetup` |
| What a confirmation of a read holds to | `Hub.Servers.ReadClaim.mark/2` |
| The form and the page | `Fragments.HubServerAdmin`, `MishkaAutomationWeb.Hub.ServerTabs` |
| The stand-in service for tests | `MishkaAutomation.Test.OutsideApi` |

## Gotchas

- The five new columns (`refused_at` is every kind's) need `mix ash.codegen` and `mix ash.migrate` in the host.
- `offered` holds up to 2,000 lines and no read loads it unless it asks; a broadcast never carries it.
- An unchanged description is not read again: `spec_facts` keeps the text's hash, its `ETag` and a hash of the
  setup. The setup covers the reader's own number (`@reader`), so raise that number when the reader starts to
  answer other tools for the same text.
- An input's schema with `x-not-listed` (`Servers.not_listed/0`) stands for a longer one: the key is the hash of the
  whole. The words "Its fields are not listed here" are put in when the hub hands the tool out, in the reader's language.
- `picked` is nil until a person picks. After that a new operation of a short description waits to be picked too.
- A reason an operation is left out for is stored as a key and said in the reader's language when it is drawn.
- `MishkaAutomation.StepType.Net` takes `raw: true` for a body nobody read JSON out of.
