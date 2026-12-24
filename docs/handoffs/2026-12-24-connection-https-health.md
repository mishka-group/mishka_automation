<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A connection's secret goes over https, and its health is what was tested

## Where things are

- `lib/mishka_automation/connection/address.ex`: whether a secret may go to an address. Asked as a connection
  is saved (`Changes.ConnectionSetup`), before its secret is opened (`Actions.Sign`) and for every signed
  request (`StepType.Net`), so a kind of another extension keeps it with no line of its own.
- `lib/mishka_automation/connection/secret.ex`: a token that did not come whole. A kind says that its secret
  is one word with `token?: true`.
- `health` of `MishkaAutomation.Connection` reads `taken_at`, `failed_at` and `failed_why`.

## Good to know

- Plain http is for the hosts in `config :mishka_automation, MishkaAutomation.Connection.Address,
  private_hosts: [...]`, for the machine itself with `allow_private_hosts: true`, and for a model provider at
  an address a person types when it runs on the server itself.
- A connection that has an http address from before may be renamed, paused and removed. Its test fails with
  the reason, no step uses it, and its https address asks for the secret again.
- A new secret, address, kind or option is "Not tested yet" until a test or a step's call is taken.
- The three columns are new: a host needs `mix ash.codegen` and a migration.
