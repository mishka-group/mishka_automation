# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Caller do
  @moduledoc """
  Who calls the MCP hub, as `MishkaAutomation.Hub.Auth` read it from one request: one user on
  one site (#169), or nobody on an open MCP (#188 stage 7, ADR 0024). A caller is never more than
  its user: every tool it finds and calls is limited by the user's permissions, on `site_id` only.

    * `user`: the user the client acts as, read fresh on each request, with its permissions; nil
      for nobody;
    * `open`: `true` for nobody, a stranger on an open MCP (`MishkaAutomation.Hub.Open`): it is
      never staff, belongs to the site of the request's host and nothing else, reads only the
      tools open to anyone, and every call runs with `actor: nil`;
    * `visitor`: `true` for a run that somebody outside the site asked for, a guest of a chat too: it reads only what a
      signed-out visitor may (`MishkaAutomation.Guard.Visitor`);
    * `site_id`: the site of the request's host, the same as the client's;
    * `client_id`: the `MishkaAutomation.HubClient` it signed in with, and `client_name` its name,
      which a tool's action reads as `context.shared.hub.client_name` (the builder's History);
      `client_kind` whether it is a key (`:key`), an agent's browser sign-in (`:agent`) or an agent a
      runner started (`:runner`, whose one task is `coding_task`), and
      `client_app` the app the call's session said it is (`MishkaAutomation.Hub.ClientApp.named/3`),
      nil when it said none;
    * `group`: the key of the group the client may use, and `tool_group` the
      `MishkaAutomation.Hub.Group` itself when the door already read it, so the catalogue does
      not read a made MCP again for every look of one request (`MishkaAutomation.Hub.Catalog`);
    * `read_only`: a read-only client finds and calls only tools that read;
    * `live_alone`: staff of its site let it change what is live without asking (ADR 0098,
      `MishkaAutomation.Hub.Rules.called/6`);
    * `calls_a_minute`: the client's limit (`MishkaAutomation.Hub.Call`);
    * `origin`: the run a call comes from, when a workflow's own step calls the hub
      (`MishkaAutomation.Engine.Origin`); nil for an agent outside. Every call carries it as
      `context.shared.automation_origin`, so a run it starts keeps its place in the chain and
      the loop guard holds (`MishkaAutomation.Resources.Changes.HubStart`);
    * `script`: the script a call comes from, when a code-mode script made it
      (`MishkaAutomation.Hub.Lua`): the mark its rows of the call log share;
    * `memories`: the memories its searches of Knowledge are kept to, when the workflow of the run it comes from names
      some (`MishkaAutomation.Workflow.Definition.Knowledge`); none is every one its user may read;
    * `rules`: the rules kept on its key or sign-in (`MishkaAutomation.Hub.Rule`, kept as
      `MishkaAutomation.HubRule` rows and read from memory, `MishkaAutomation.Hub.Rules.Kept.of_row/1`), which `MishkaAutomation.Hub.Rules.verdict/4` adds to the site's
      with the source `:key`.
  """

  use GuardedStruct

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  guardedstruct authorized_fields: true do
    field :user, struct()
    field :open, boolean(), default: false, derives: "validate(boolean)"
    field :visitor, boolean(), default: false, derives: "validate(boolean)"
    field :site_id, String.t(), enforce: true, derives: "validate(string, uuid)"
    field :client_id, String.t(), derives: "validate(optional=[string, uuid])"
    field :client_name, String.t(), derives: "validate(optional=[string, max_len=80])"
    field :client_kind, atom(), derives: "validate(optional=[enum=Atom[key::agent::runner]])"
    field :coding_task, String.t(), derives: "validate(optional=[string, uuid])"
    field :client_app, String.t(), derives: "validate(optional=[string, max_len=80])"
    field :group, String.t(), enforce: true, derives: "validate(string, max_len=40)"
    field :tool_group, struct()
    field :read_only, boolean(), default: true, derives: "validate(boolean)"
    field :live_alone, boolean(), default: false, derives: "validate(boolean)"
    field :calls_a_minute, integer(), default: 60, derives: "validate(integer, min_len=1)"
    field :origin, map(), derives: "validate(optional=[map])"
    field :script, String.t(), derives: "validate(optional=[string, uuid])"
    field :memories, list(String.t()), default: [], derives: "validate(list, max_len=50)"
    field :rules, list(struct()), default: [], derives: "validate(list)"
  end

  @doc """
  Whether the caller is staff: a master, or a user who holds anything under `admin:dashboard`.
  Everyone else is a site user, who gets only the tools open to site users.
  """
  @spec staff?(t()) :: boolean()
  def staff?(%__MODULE__{open: true}), do: false
  def staff?(%__MODULE__{user: nil}), do: false
  def staff?(%__MODULE__{user: user}), do: staff_user?(user)

  @doc """
  Whether the caller is a master: a user who belongs to no site, never nobody. A master runs a
  tool's master twin (`MishkaAutomation.Hub.Tool.action_for/2`) and may name another site with a
  call's `site` option (ADR 0027).
  """
  @spec master?(t()) :: boolean()
  def master?(%__MODULE__{open: false, user: %{site_id: nil}}), do: true
  def master?(%__MODULE__{}), do: false

  @doc "The id of the caller's person, nil for nobody (an open MCP's stranger)."
  @spec user_id(t()) :: String.t() | nil
  def user_id(%__MODULE__{user: %{id: id}}), do: id
  def user_id(%__MODULE__{}), do: nil

  @doc "Whether the caller is nobody: a stranger on an open MCP."
  @spec nobody?(t()) :: boolean()
  def nobody?(%__MODULE__{open: true}), do: true
  def nobody?(%__MODULE__{}), do: false

  @doc """
  Whether `user` is staff of the site `site_id`: a master, or a user of that site who holds
  anything under `admin:dashboard`. Who may let an agent change things there
  (`MishkaAutomation.Resources.Validations.HubWrites`, the consent page).
  """
  @spec staff_of?(map() | nil, String.t() | nil) :: boolean()
  def staff_of?(%{site_id: nil} = user, _site_id), do: staff_user?(user)

  def staff_of?(%{site_id: site_id} = user, site_id) when is_binary(site_id),
    do: staff_user?(user)

  def staff_of?(_user, _site_id), do: false

  defp staff_user?(%{site_id: nil}), do: true
  defp staff_user?(user), do: AccessPermissions.holds_under?(user, "admin:dashboard")

  @doc """
  Whether the caller's user belongs to the caller's site: a master belongs to every site, anyone
  else only to their own; nobody (with no user) belongs to the site of the request's host alone. A caller of another site's user finds no tool (`MishkaAutomation.Hub.Catalog`).
  """
  @spec on_own_site?(t()) :: boolean()
  def on_own_site?(%__MODULE__{open: true, user: nil}), do: true
  def on_own_site?(%__MODULE__{open: true}), do: false
  def on_own_site?(%__MODULE__{user: nil}), do: false
  def on_own_site?(%__MODULE__{user: %{site_id: nil}}), do: true
  def on_own_site?(%__MODULE__{user: %{site_id: site_id}, site_id: site_id}), do: true
  def on_own_site?(%__MODULE__{}), do: false
end
