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
  | `repository`, `base`, `branch` | the address, the full hash of the commit to start from, and the branch the site named; none of the three for a task that changes no code |
  | `model`, `models` | the model the agent starts with, as the machine named it (`MishkaAutomation.Coding.Machines.Hello`), and any other one it may ask; the runner lets no call to another model through |
  | `prices` | US dollars for 1M tokens of each of them (`in`, `out`, `cache_read`, `cache_write`), so the runner can count while the agent works |
  | `prompt` | what the agent is told |
  | `minutes`, `dollars` | when the machine stops it by itself; with `dollars` and a `model`, each model has its price |
  | `hosts` | the only names the box may reach |
  | `hub` | the address of the MCP hub the agent's tools are on |
  | `number` | used once |
  | `ends` | unix seconds after which it may no longer be started |
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Checks.Work
  alias MishkaAutomation.Coding.Push
  alias MishkaAutomation.Shapes

  @code [:repository, :base, :branch]

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
    field :machine, String.t(), enforce: true, derives: "validate(uuid)"
    field :task, String.t(), enforce: true, derives: "validate(uuid)"
    field :attempt, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"

    field :kind, String.t(),
      default: "start",
      derives: "validate(enum=String[start::resume])"

    field :session, String.t(), derives: "validate(optional=[string, not_empty, max_len=200])"

    field :agent, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=80)"
    field :box, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=80)"

    field :model, String.t(),
      derives: "validate(optional=[string, max_len=200, regex=^[A-Za-z0-9][A-Za-z0-9_.:/@-]*$])"

    field :models, list(String.t()),
      default: [],
      derives:
        "validate(list, max_len=20, each=[string, max_len=200, regex=^[A-Za-z0-9][A-Za-z0-9_.:/@-]*$])"

    sub_field :prices, list(struct()),
      structs: true,
      default: [],
      authorized_fields: true,
      derives: "validate(list, max_len=21)" do
      field :model, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=200)"
      field :in, number(), enforce: true, derives: "validate(number, min_len=0)"
      field :out, number(), enforce: true, derives: "validate(number, min_len=0)"
      field :cache_read, number(), derives: "validate(optional=[number, min_len=0])"
      field :cache_write, number(), derives: "validate(optional=[number, min_len=0])"
    end

    field :repository, String.t(),
      derives: "validate(optional=[string, max_len=500, regex=^https://[^\\s@]+$])"

    field :base, String.t(), derives: "validate(optional=[regex=^([0-9a-f]{40}|[0-9a-f]{64})$])"

    field :branch, String.t(),
      derives: "validate(optional=[string, max_len=120, regex=^[a-z0-9]+([-/][a-z0-9]+)*$])"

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

  @doc false
  @spec check(map()) :: {:ok, map()} | {:error, map()}
  def check(given) do
    named = Enum.count(@code, &given[&1])
    priced = Enum.map(given[:prices] || [], & &1.model)
    asked = [given[:model] | given[:models] || []]

    cond do
      named not in [0, length(@code)] ->
        refused(:repository, gettext("A repository goes with its commit and its branch."))

      given[:dollars] && given[:model] && asked -- priced != [] ->
        refused(
          :prices,
          gettext("No price is known for {$model}, so a limit in dollars can't be kept.",
            model: hd(asked -- priced)
          )
        )

      true ->
        {:ok, given}
    end
  end

  defp refused(field, message), do: {:error, %{field: field, action: :check, message: message}}

  @doc """
  What goes over the wire: the JSON of an envelope, of a round of checks
  (`MishkaAutomation.Coding.Checks.Work`) or of a push (`MishkaAutomation.Coding.Push`), and the signature of it by `private_key` (Ed25519), in
  Base64.
  """
  @spec seal(t() | Work.t() | Push.t(), binary()) :: %{body: String.t(), signature: String.t()}
  def seal(%kind{} = work, private_key) when kind in [__MODULE__, Work, Push] do
    body = work |> Shapes.to_data() |> JSON.encode!()

    %{
      body: body,
      signature: :eddsa |> :crypto.sign(:none, body, [private_key, :ed25519]) |> Base.encode64()
    }
  end
end
