# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Library.ToolChanges do
  @moduledoc """
  How the Library's pages change what a tool may do: through `MishkaAutomation.ToolChange`'s
  `:record`, so the change is saved with its line in the activity log and a loosening change asks
  why. The Library page's policy menu and the Tool page's policy cards, Turn it off and Turn it on
  all come here.

    * `policy/6` sets the tool's policy (`:alone`, `:ask`, `:never`, or nil to follow All sites);
    * `switch/5` turns it on or off;
    * `reads/5` confirms that a tool of an outside server only reads, or takes that back (ADR 0046);
    * `looser?/2` says whether a policy gives more freedom than another, so the page asks why
      before it saves.

  Each answers `:ok`, `{:error, :locked}`, `{:error, :why}` (a loosening change with no reason)
  or `{:error, :refused}`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Servers.ReadClaim
  alias MishkaAutomation.Tools
  alias MishkaCmsCoreWeb.Live.Admin.Ask

  @doc "Whether `to` gives the tool more freedom than `from`."
  @spec looser?(atom() | nil, atom() | nil) :: boolean()
  def looser?(to, from)
      when is_atom(to) and is_atom(from) and not is_nil(to) and not is_nil(from),
      do: rank(to) < rank(from)

  def looser?(_to, _from), do: false

  defp rank(:alone), do: 0
  defp rank(:ask), do: 1
  defp rank(_never), do: 2

  @doc "The word an Undo is kept with in the activity log."
  @spec undo_reason() :: String.t()
  def undo_reason, do: gettext("Undone from the toast")

  @doc """
  Sets `tool` (a `MishkaAutomation.Tools` struct whose policy on `site_id` is `from`) to `to`, as
  `actor`, with `reason`.
  """
  @spec policy(map(), String.t() | nil, map(), atom() | nil, atom() | nil, String.t() | nil) ::
          :ok | {:error, :locked | :why | :refused}
  def policy(actor, site_id, tool, from, to, reason \\ nil) do
    change(actor, site_id, tool, from, %{kind: :policy, to: to && Atom.to_string(to)}, reason)
  end

  @doc """
  Turns `tool` on (`true`) or off (`false`) on `site_id`, as `actor`, with `reason`; nil takes the
  site's own switch away, so the tool follows All sites again (kept as turned on).
  """
  @spec switch(map(), String.t() | nil, map(), boolean() | nil, String.t() | nil) ::
          :ok | {:error, :locked | :why | :refused}
  def switch(actor, site_id, tool, on?, reason \\ nil) do
    attrs = %{kind: kind(on?), follow: is_nil(on?)}
    change(actor, site_id, tool, nil, attrs, reason)
  end

  @doc """
  Confirms that `tool`, an outside server's as `MishkaAutomation.Tools.of/2` read it for the
  person, only reads on `site_id` (`true`), or takes that back (`false`), as `actor`, with `reason`.
  """
  @spec reads(map(), String.t() | nil, map(), boolean(), String.t() | nil) ::
          :ok | {:error, :locked | :why | :refused}
  def reads(actor, site_id, tool, only_reads?, reason \\ nil) do
    kind = if only_reads?, do: :reads_confirmed, else: :reads_withdrawn
    change(actor, site_id, tool, nil, %{kind: kind}, reason)
  end

  @doc """
  Asks before `reads/5` confirms `tool`: the page's `"do_confirm_reads"` event gets the why, and
  confirms the tool it held when it asked.
  """
  @spec ask_reads(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_reads(socket, tool) do
    confirm = [
      title: gettext(~s(Confirm that "{$name}" only reads?), name: Tools.name_of(tool.name)),
      body:
        gettext(
          "Its server says so, and the hub cannot check it. Once you confirm it, a read-only key may call it and it may run without asking. When the server changes the tool, it counts as a change again."
        ),
      tone: :info,
      confirm_label: gettext("It only reads"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("Its documentation says it only lists issues"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, tool, "do_confirm_reads")
  end

  @doc "What a page's toast says once `reads/5` was kept, from `tool` read again."
  @spec reads_text(map()) :: {:ok | :warn, String.t()}
  def reads_text(%{name: name, claim: %ReadClaim{confirmed?: true}}),
    do: {:ok, gettext(~s("{$name}" counts as a read now.), name: name)}

  def reads_text(%{name: name}),
    do: {:warn, gettext(~s("{$name}" counts as a change.), name: name)}

  @doc "What the outside server says of its tool, in one sentence."
  @spec says_text(ReadClaim.t()) :: String.t()
  def says_text(%{says: :reads}), do: gettext("The server says it only reads.")

  def says_text(%{says: :deletes}),
    do: gettext("The server says it may delete or overwrite something.")

  def says_text(_claim), do: gettext("The server does not say that it only reads.")

  @doc "What that means here: whether it holds, and what the server changed when it no longer does."
  @spec means_text(ReadClaim.t()) :: String.t()
  def means_text(%{confirmed?: true}),
    do: gettext("A read-only key may call it. When the server changes it, it is a change again.")

  def means_text(%{changed: [_one | _more] = changed}),
    do:
      gettext(
        "The server changed {$what} since then, so the confirmation no longer holds: it is a change again.",
        what: Enum.map_join(changed, ", ", &part_text/1)
      )

  def means_text(%{says: :reads}),
    do: gettext("Until a person confirms it, it is a change: a read-only key may not call it.")

  def means_text(_claim), do: gettext("It is a change: a read-only key may not call it.")

  @doc "What a page says of a tool its server changed since the site let it run alone, in one sentence."
  @spec alone_text() :: String.t()
  def alone_text, do: gettext("This tool has changed since you let it run alone.")

  @doc "What the server changed there, and what follows."
  @spec alone_why([ReadClaim.part()]) :: String.t()
  def alone_why(changed),
    do:
      gettext(
        "The server changed {$what}, so it asks a person before each call until somebody chooses again.",
        what: Enum.map_join(changed, ", ", &part_text/1)
      )

  @doc "Whether `tool` ran alone and its server changed it since (ADR 0046)."
  @spec alone_changed?(map()) :: boolean()
  def alone_changed?(%{claim: %{alone_changed: [_one | _more]}}), do: true
  def alone_changed?(_tool), do: false

  defp part_text(:server), do: gettext("its address")
  defp part_text(:name), do: gettext("its name")
  defp part_text(:schema), do: gettext("what it takes or gives")
  defp part_text(:description), do: gettext("its description")
  defp part_text(:hint), do: gettext("what it says about itself")

  defp kind(false), do: :off
  defp kind(_on_or_follow), do: :on

  defp change(actor, site_id, tool, from, attrs, reason) do
    {follow?, attrs} = Map.pop(attrs, :follow, false)
    subject = tool |> Map.from_struct() |> Map.merge(%{policy: from, follow: follow?})

    attrs
    |> Map.merge(%{tool: tool.name, reason: reason, subject: subject})
    |> MishkaAutomation.change_tool(actor: actor, tenant: site_id)
    |> case do
      {:ok, _line} -> :ok
      {:error, error} -> {:error, why(error)}
    end
  end

  defp why(%Ash.Error.Invalid{errors: errors}) do
    cond do
      Enum.any?(errors, &(Map.get(&1, :field) == :reason)) -> :why
      Enum.any?(errors, &(Map.get(&1, :field) == :subject)) -> :locked
      true -> :refused
    end
  end

  defp why(_forbidden), do: :refused
end
