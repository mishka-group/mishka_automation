# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Envelope do
  @moduledoc """
  The work a site hands one machine (#24, ADR 0059): what to do, where, within which limits, and
  until when it may be started. It goes out signed with the site's key, so a machine starts nothing
  that a broken proxy or a wrong address handed it.

  `seal/2` makes what goes over the wire, the JSON of the envelope as text and the Ed25519
  signature of exactly those bytes:

      {:ok, envelope} = Envelope.builder(attrs)
      %{body: body, signature: signature} = Envelope.seal(envelope, private_key)

  The other side reads the `body` only after the signature is right. It then refuses an envelope of
  another `machine`, one whose `number` it saw before, and one that is past `ends`.
  `test/fixtures/coding/envelope.json` is one sealed envelope both sides are tested against.

  It carries no key and no credential: the machine holds those of its own.

  | Field | What it is |
  |---|---|
  | `machine`, `task`, `attempt` | who does it, and which try of which task it is |
  | `kind` | `:start`, or `:resume` for the same conversation of the agent |
  | `session` | with `:resume`, the agent's own id of the conversation to go on with |
  | `agent`, `box` | keys of `MishkaAutomation.Coding.Agent` and `MishkaAutomation.Coding.Box` |
  | `repository`, `base`, `branch` | the address, the full hash of the commit to start from, and the branch the site named |
  | `prompt` | what the agent is told |
  | `minutes`, `dollars` | when the machine stops it by itself |
  | `hosts` | the only names the box may reach |
  | `hub` | the address of the MCP hub the agent's tools are on |
  | `number` | used once |
  | `ends` | unix seconds after which it may no longer be started |
  """

  use GuardedStruct

  alias MishkaAutomation.Coding.Checks.Work

  @derive JSON.Encoder
  guardedstruct authorized_fields: true do
    field :machine, String.t(), enforce: true, derives: "validate(uuid)"
    field :task, String.t(), enforce: true, derives: "validate(uuid)"
    field :attempt, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"

    field :kind, String.t(),
      default: "start",
      derives: "validate(enum=String[start::resume])"

    field :session, String.t(), derives: "validate(optional=[string, not_empty, max_len=200])"

    field :agent, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=80)"
    field :box, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=80)"

    field :repository, String.t(),
      enforce: true,
      derives: "validate(string, max_len=500, regex=^https://[^\\s@]+$)"

    field :base, String.t(),
      enforce: true,
      derives: "validate(regex=^([0-9a-f]{40}|[0-9a-f]{64})$)"

    field :branch, String.t(),
      enforce: true,
      derives: "validate(string, max_len=120, regex=^[a-z0-9]+([-/][a-z0-9]+)*$)"

    field :prompt, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=100000)"

    field :minutes, pos_integer(),
      enforce: true,
      derives: "validate(integer, min_len=1, max_len=1440)"

    field :dollars, number(), derives: "validate(optional=[number, min_len=0])"

    field :hosts, list(String.t()),
      default: [],
      derives: "validate(list, max_len=200, each=[string, hostname])"

    field :hub, String.t(),
      enforce: true,
      derives: "validate(string, max_len=500, regex=^https?://[^\\s@]+$)"

    field :number, String.t(), enforce: true, derives: "validate(string, min_len=16, max_len=100)"
    field :ends, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
  end

  @doc """
  What goes over the wire: the JSON of an envelope, or of a round of checks
  (`MishkaAutomation.Coding.Checks.Work`), and the signature of it by `private_key` (Ed25519), in
  Base64.
  """
  @spec seal(t() | Work.t(), binary()) :: %{body: String.t(), signature: String.t()}
  def seal(%kind{} = work, private_key) when kind in [__MODULE__, Work] do
    body = JSON.encode!(work)

    %{
      body: body,
      signature: :eddsa |> :crypto.sign(:none, body, [private_key, :ed25519]) |> Base.encode64()
    }
  end
end
