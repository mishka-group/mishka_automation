# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubLimits do
  @moduledoc """
  Who besides staff may sign in to the MCP hub (#175, #176), as rows of the Limits part of
  Automation's Settings page, on `"automation:settings:limits"` as any extension's row
  (`MishkaAutomation.Settings.SiteLimits`): saved, checked, put back and gated with the rest. What
  each row means and what it ships with is `MishkaAutomation.Hub.Settings`.

    * agents may register themselves (off);
    * site users may connect agents (off);
    * one switch per group open to site users, "site users may use My account" (on for
      `account`, off for the rest), so a group an extension adds is a row at once;
    * what the new-key form starts with: the days a key ends after (90, 1 to 180) and its calls a
      minute (60, 1 to 600);
    * the tool list budget of an MCP on Auto (`MishkaAutomation.Hub.Protocol.Full.budget/1`):
      the host's `:hub_full_budget` unless set, `0` for no limit; left empty, the site's own value
      goes and the host's holds again;
    * how long a rotated key's old key keeps working (0 minutes, 0 to 10080);
    * how a long answer is shortened (`answer_rows/0`, `MishkaAutomation.Hub.AnswerSize.of/1`), which
      "Long results" on the hub page changes too (`MishkaAutomation.Hub.Page.LongResultsForm`).
  """

  use MishkaInstaller.Event.Hook, event: "automation:settings:limits", initial: %{priority: 20}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{AnswerSize, Catalog, Group, Settings}

  @impl true
  def call(%{rows: rows} = data) when is_list(rows), do: {:reply, %{data | rows: rows ++ rows()}}
  def call(data), do: {:reply, data}

  @doc "The hub's rows, one per setting and one per group open to site users."
  @spec rows() :: [map()]
  def rows do
    keys = Settings.keys()

    [
      %{
        name: "hub.registration",
        key: keys.registration,
        type: :boolean,
        label: gettext_noop("Agents may register themselves"),
        note:
          gettext_noop(
            "an agent with no metadata document of its own registers at /oauth/register"
          ),
        default: false,
        order: 300
      },
      %{
        name: "hub.site_users",
        key: keys.site_users,
        type: :boolean,
        label: gettext_noop("Site users may connect agents"),
        note: gettext_noop("anyone signed in to this site, to the groups switched on below"),
        default: false,
        order: 301
      }
      | group_rows()
    ] ++ key_rows(keys) ++ [budget_row()] ++ answer_rows()
  end

  @doc "The two rows of how a long answer is shortened: its tokens, and whether a text keeps its end."
  @spec answer_rows() :: [map()]
  def answer_rows do
    keys = Settings.keys()
    least..most//_step = Settings.answer_range()

    [
      %{
        name: "hub.answer_tokens",
        key: keys.answer_tokens,
        type: :integer,
        label: gettext_noop("Shorten an MCP hub answer longer than"),
        note:
          gettext_noop(
            "an agent gets what fits and how to read on; an outside server has its own limit"
          ),
        unit: gettext_noop("tokens"),
        min: least,
        max: most,
        default: AnswerSize.shipped_tokens(),
        clearable: true,
        order: 294
      },
      %{
        name: "hub.answer_ends",
        key: keys.answer_ends,
        type: :boolean,
        label: gettext_noop("A shortened text keeps its end too"),
        note:
          gettext_noop("the start and the end, with the cut said between them; off: the start"),
        default: false,
        order: 295
      }
    ]
  end

  defp budget_row,
    do: %{
      name: "hub.full_budget",
      key: MishkaAutomation.Hub.Protocol.Full.budget_key(),
      type: :integer,
      label: gettext_noop("Tool list budget of an MCP"),
      note:
        gettext_noop(
          "an MCP on Auto sends every tool at once while its list fits, else the agent searches; 0: no limit"
        ),
      unit: gettext_noop("tokens"),
      min: 0,
      max: 10_000_000,
      default: MishkaAutomation.Hub.Protocol.Full.host_budget() || 0,
      clearable: true,
      order: 292
    }

  defp key_rows(keys) do
    shipped = Settings.shipped_key()

    [
      %{
        name: "hub.key_days",
        key: keys.key_days,
        type: :integer,
        label: gettext_noop("A new MCP hub key ends after"),
        note: gettext_noop("what the new-key form starts with; a person may pick another"),
        unit: gettext_noop("days"),
        min: 1,
        max: 180,
        default: shipped.ends_in_days,
        order: 290
      },
      %{
        name: "hub.key_calls",
        key: keys.key_calls,
        type: :integer,
        label: gettext_noop("A new MCP hub key's calls a minute"),
        note:
          gettext_noop("what the new-key form starts with; the site's hub limit still counts"),
        unit: gettext_noop("calls"),
        min: 1,
        max: 600,
        default: shipped.calls_a_minute,
        order: 291
      },
      %{
        name: "hub.rotate_overlap",
        key: keys.rotate_overlap,
        type: :integer,
        label: gettext_noop("A rotated MCP hub key's old key keeps working for"),
        note:
          gettext_noop(
            "0 stops it at once; Rotate names it, and Stop the old key now always stops it at once"
          ),
        unit: gettext_noop("minutes"),
        min: 0,
        max: Settings.longest_overlap(),
        default: 0,
        order: 293
      }
    ]
  end

  defp group_rows do
    for {%Group{open_to: :site_user, key: key} = group, index} <-
          Enum.with_index(Catalog.groups()) do
      %{
        name: "hub.site_user_group." <> key,
        key: Settings.group_key(key),
        type: :boolean,
        label: group.label,
        note: gettext_noop("a group of the MCP hub that site users may use"),
        default: key == "account",
        order: 302 + index
      }
    end
  end
end
