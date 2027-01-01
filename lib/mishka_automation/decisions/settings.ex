# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.Settings do
  @moduledoc """
  A site's defaults for its decision cards (#30, "Reminders and end times"), each a
  `MishkaCmsCore.Settings` key a site may set for itself, read from the least to the most specific:
  the built-in value, the app config, every site's value, then the site's own.

      config :mishka_automation,
        cards: [remind_after: 30, remind_most: 3, ends_after: 24, on_end: "stop",
                channels: ["admin", "chat"], quiet_hours: true]

  | Key | Means | Built in |
  |---|---|---|
  | `automation.cards.remind_after` | minutes before the people are reminded, twice as long before each next one; `0` never. One person gets one reminder in this time, however many cards wait | `30` |
  | `automation.cards.remind_most` | how many times a card reminds; after the last it is quiet until it ends | `3` |
  | `automation.cards.ends_after` | hours a card waits before it ends | `24` (owner, 2026-12-02) |
  | `automation.cards.yes_lasts` | hours an agent has to run what a person said yes to on a hub card | `24` |
  | `automation.cards.on_end` | `stop` the run, ask the `next` person, or ask the `owner` | `stop` |
  | `automation.cards.channels` | where cards and reminders go: `admin`, `chat` (a person's own chat with the site's bot, once they linked their account, ADR 0096), `email` | `["admin", "chat"]` |
  | `automation.cards.quiet_hours` | no reminder between 22:00 and 07:00 in the site's time zone; the end keeps counting | `true` |

  A workflow's own settings win over its site's for its cards (`get/2`): `card_wait_hours` over
  `ends_after`, and `remind_after_minutes` over `remind_after` when it is set. A step's own
  `timeout_hours` wins over both ends (`MishkaAutomation.Resources.Changes.PutCard`).
  A workflow with `cards_in_chat` off sends its cards to nobody's chat, and a person turns theirs off for
  themselves (`chat_pref/0`).
  `MishkaAutomation.Hooks.CardSettings` registers the keys with the Settings page; the Decisions
  page writes them with the person as the actor.
  """

  require Ash.Query

  alias MishkaAutomation.Alert.Watch
  alias MishkaCmsCore.Settings

  @built_in %{
    remind_after: 30,
    remind_most: 3,
    ends_after: 24,
    yes_lasts: 24,
    on_end: "stop",
    channels: ["admin", "chat"],
    quiet_hours: true
  }

  @keys %{
    remind_after: "automation.cards.remind_after",
    remind_most: "automation.cards.remind_most",
    ends_after: "automation.cards.ends_after",
    yes_lasts: "automation.cards.yes_lasts",
    on_end: "automation.cards.on_end",
    channels: "automation.cards.channels",
    quiet_hours: "automation.cards.quiet_hours"
  }

  @remind_choices [15, 30, 120, 0]
  @most_choices [1, 3, 5]
  @end_choices [1, 4, 24, 72]
  @on_end_choices ["stop", "next", "owner"]
  @channel_choices ["admin", "chat", "email"]
  @chat_pref "automation:card:chat"

  @typedoc "A site's card defaults."
  @type t :: %{
          remind_after: non_neg_integer(),
          remind_most: pos_integer(),
          ends_after: pos_integer(),
          yes_lasts: pos_integer(),
          on_end: String.t(),
          channels: [String.t()],
          quiet_hours: boolean()
        }

  @doc "The settings key of each default."
  @spec keys() :: %{atom() => String.t()}
  def keys, do: @keys

  @doc """
  The type under which a person keeps whether the cards they are asked also arrive in their own chat
  (`MishkaCmsCore.Notify.user_setting_key/1`), on by default.
  """
  @spec chat_pref() :: String.t()
  def chat_pref, do: @chat_pref

  @doc "The choices the form offers: minutes, times, hours, what happens at the end, channels."
  @spec choices() :: %{atom() => list()}
  def choices,
    do: %{
      remind_after: @remind_choices,
      remind_most: @most_choices,
      ends_after: @end_choices,
      on_end: @on_end_choices,
      channels: @channel_choices
    }

  @doc "The built-in defaults after the app config: what a site has before anyone sets one."
  @spec defaults() :: t()
  def defaults,
    do: Map.merge(@built_in, Map.new(Application.get_env(:mishka_automation, :cards, [])))

  @doc "The card defaults of `site_id` (nil: every site's)."
  @spec get(String.t() | nil) :: t()
  def get(site_id \\ nil) do
    Map.new(defaults(), fn {name, default} ->
      {name, @keys |> Map.fetch!(name) |> Settings.get(nil, site_id) |> valid(name, default)}
    end)
  end

  @doc """
  Where each default of `site_id` (nil: every site's) comes from: `:site` when the site set it itself,
  `:every_site` when it was set for all of them, else `:built_in`.
  """
  @spec sources(String.t() | nil) :: %{atom() => :site | :every_site | :built_in}
  def sources(site_id) do
    Map.new(@keys, fn {name, key} ->
      cond do
        is_binary(site_id) and set?(key, name, site_id) -> {name, :site}
        set?(key, name, nil) -> {name, :every_site}
        true -> {name, :built_in}
      end
    end)
  end

  defp set?(key, name, site_id),
    do: key |> Settings.get_own(nil, site_id) |> valid(name, nil) |> is_nil() |> Kernel.not()

  @doc "Whether the people of `site_id`'s cards are told by email too, beside the admin's bell. No query."
  @spec email?(String.t() | nil) :: boolean()
  def email?(site_id), do: "email" in get(site_id).channels

  defp valid(value, :remind_after, _default) when is_integer(value) and value >= 0, do: value

  defp valid(value, name, _default)
       when name in [:remind_most, :ends_after, :yes_lasts] and is_integer(value) and value > 0,
       do: value

  defp valid(value, :on_end, _default) when value in @on_end_choices, do: value
  defp valid(value, :quiet_hours, _default) when is_boolean(value), do: value

  defp valid([_ | _] = value, :channels, default) do
    case Enum.filter(value, &(&1 in @channel_choices)) do
      [] -> default
      kept -> kept
    end
  end

  defp valid(_unset, _name, default), do: default

  @doc """
  The card defaults of a workflow's cards: its site's, with the workflow's own wait
  (`card_wait_hours`) and reminder (`remind_after_minutes`, empty for the site's, `0` never)
  where it set them. With no workflow, the site's.
  """
  @spec get(String.t() | nil, map() | nil) :: t()
  def get(site_id, %{card_wait_hours: hours, remind_after_minutes: minutes}) do
    site = get(site_id)
    %{site | ends_after: hours || site.ends_after, remind_after: minutes || site.remind_after}
  end

  def get(site_id, _no_workflow), do: get(site_id)

  @doc """
  The card defaults of the card `wait`: its workflow's, read in one query, else its site's
  (`get/2`). A card with no run has no workflow.
  """
  @spec of_card(map()) :: t()
  def of_card(%{site_id: site_id} = wait), do: get(site_id, workflow(wait))

  defp workflow(%{run_id: nil}), do: nil

  defp workflow(%{run_id: run_id, site_id: site_id}) do
    query =
      MishkaAutomation.Workflow
      |> Ash.Query.filter(exists(runs, id == ^run_id))
      |> Ash.Query.select([:card_wait_hours, :remind_after_minutes])

    case Ash.read_one(query, tenant: site_id, authorize?: false) do
      {:ok, workflow} -> workflow
      {:error, _unread} -> nil
    end
  end

  @doc """
  Whether `at` falls in the quiet hours of `defaults`: 22:00 to 07:00 in `zone`, the site's time
  zone (`MishkaAutomation.Run.List.zone/1`), as an alert's quiet hours are when it keeps the
  default window (`MishkaAutomation.Alert.Watch.quiet_hour?/3`).
  """
  @spec quiet?(DateTime.t(), t(), String.t()) :: boolean()
  def quiet?(_at, %{quiet_hours: false}, _zone), do: false
  def quiet?(at, _defaults, zone), do: Watch.quiet_hour?(%{}, at, zone)

  # NarratorDoc matches words inside others ("server" and "hold"), not a doc that restates the name.
  # credo:disable-for-next-line ExSlop.Check.Readability.NarratorDoc
  @doc """
  The end of the quiet hours that hold `at`: the next 07:00 in `zone`, in UTC. A zone the server
  does not know is read as UTC; a 07:00 that a clock change skips is the first moment after it.
  """
  @spec quiet_end(DateTime.t(), String.t()) :: DateTime.t()
  def quiet_end(at, zone) do
    local =
      case DateTime.shift_zone(at, zone) do
        {:ok, local} -> local
        {:error, _unknown} -> at
      end

    day =
      case local.hour >= 22 do
        true -> local |> DateTime.to_date() |> Date.add(1)
        false -> DateTime.to_date(local)
      end

    day
    |> DateTime.new(~T[07:00:00], local.time_zone)
    |> morning()
    |> DateTime.shift_zone!("Etc/UTC")
  end

  defp morning({:ok, at}), do: at
  defp morning({:ambiguous, first, _second}), do: first
  defp morning({:gap, _before, just_after}), do: just_after
end
