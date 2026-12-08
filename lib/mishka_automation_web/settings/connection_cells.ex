# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.ConnectionCells do
  @moduledoc """
  What the connections' gervaz table and form draw (`MishkaAutomation.Resources.Fragments.ConnectionAdmin`,
  its rows `MishkaAutomationWeb.Templates.ConnectionRows`): a row's tile, kind, last use and health
  pill, the counts of the All / Needs a look / Paused switch, and the choices of the form. The
  Connection and Provider pages draw a connection with the same words.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.Design

  @look [:refused, :ends_soon, :ended]

  @doc "The healths the Needs a look switch shows."
  @spec look() :: [atom()]
  def look, do: @look

  @doc "The label of the kind `key`, or the key itself when no plugin knows it now."
  @spec kind_label(String.t()) :: String.t()
  def kind_label(key) do
    case Plugins.fetch(:connection_kinds, key) do
      {:ok, module} -> module.info().label
      :error -> key
    end
  end

  @doc """
  The tile of a connection's row: rose with a warning while it is refused or ended, grey with a
  pause while it is paused, else the colour and icon of its kind.
  """
  @spec look_of(map()) :: %{tone: atom(), icon: String.t()}
  def look_of(%{health: health}) when health in [:refused, :ended], do: %{tone: :r, icon: "warn"}
  def look_of(%{health: :paused}), do: %{tone: :n, icon: "pause"}
  def look_of(%{kind: "api_key"}), do: %{tone: :a, icon: "key"}
  def look_of(%{kind: "bearer"}), do: %{tone: :b, icon: "lock"}
  def look_of(%{kind: "basic"}), do: %{tone: :l, icon: "user"}
  def look_of(%{kind: "webhook_secret"}), do: %{tone: :g, icon: "link"}
  def look_of(_connection), do: %{tone: :l, icon: "plug"}

  @doc """
  When a connection was last used, as its row says it: minutes ago within the hour, the time of
  day today, "yesterday", else days ago.
  """
  @spec last_used_text(DateTime.t() | nil, DateTime.t()) :: String.t()
  def last_used_text(at, now \\ DateTime.utc_now())
  def last_used_text(nil, _now), do: gettext("never yet")

  def last_used_text(at, now) do
    minutes = DateTime.diff(now, at, :minute)
    days = Date.diff(DateTime.to_date(now), DateTime.to_date(at))

    cond do
      minutes < 1 -> gettext("just now")
      minutes < 60 -> ngettext("1 min ago", "%{count} min ago", minutes)
      days == 0 -> Calendar.strftime(at, "%H:%M")
      days == 1 -> gettext("yesterday")
      true -> ngettext("1 day ago", "%{count} days ago", days)
    end
  end

  @doc """
  The health pill of a connection, as `Components.pill/1` draws it: Healthy, "Refused since
  12:45", Ended, Paused, or "Ends in 6 days".
  """
  @spec health_entry(map()) :: map()
  def health_entry(%{health: :refused, refused_at: %DateTime{} = at}),
    do: entry(:bad, gettext("Refused since %{time}", time: Calendar.strftime(at, "%H:%M")))

  def health_entry(%{health: health, ends_at: ends_at}), do: health_entry(health, ends_at)

  @doc "The pill of a health, as `Components.pill/1` draws it."
  @spec health_entry(atom(), DateTime.t() | nil) :: map()
  def health_entry(:ok, _ends_at), do: entry(:ok, gettext("Healthy"))
  def health_entry(:refused, _ends_at), do: entry(:bad, gettext("Refused"))
  def health_entry(:ended, _ends_at), do: entry(:bad, gettext("Ended"))
  def health_entry(:paused, _ends_at), do: entry(:mute, gettext("Paused"))

  def health_entry(:ends_soon, ends_at) do
    days = max(DateTime.diff(ends_at, DateTime.utc_now(), :day), 0)
    entry(:warn, ngettext("Ends in 1 day", "Ends in %{count} days", days))
  end

  def health_entry(_unknown, _ends_at), do: entry(:mute, gettext("Unknown"))

  defp entry(tone, label), do: tone |> Design.tone() |> Map.merge(%{label: label, pulse: nil})

  @doc "The counts of the All / Needs a look / Paused switch, for the reader of `query`."
  @spec counts(Ash.Query.t()) :: %{String.t() => non_neg_integer()}
  def counts(query) do
    base = Ash.Query.unset(query, [:filter, :sort, :limit, :offset, :load])

    aggregates = [
      {:all, :count, query: Ash.Query.new(query.resource)},
      {:look, :count, query: Ash.Query.filter(query.resource, health in ^@look)},
      {:paused, :count, query: Ash.Query.filter(query.resource, health == :paused)}
    ]

    case Ash.aggregate(base, aggregates) do
      {:ok, counts} -> Map.new(counts, fn {name, count} -> {to_string(name), count || 0} end)
      {:error, _error} -> %{}
    end
  end

  @doc "The choice cards of \"How does it sign in?\": every connection kind, the core's first."
  @spec kind_options() :: [keyword()]
  def kind_options do
    for info <- Plugins.infos(:connection_kinds),
        do: [label: info.label, value: info.key, description: info.summary]
  end

  @doc "The keys of the kind chosen in the form: what it keeps beside the secret."
  @spec option_keys(map()) :: [keyword()]
  def option_keys(state) do
    with key when is_binary(key) <- MishkaAutomationWeb.FormState.value(state, :kind, "api_key"),
         {:ok, module} <- Plugins.fetch(:connection_kinds, key),
         settings when not is_nil(settings) <- module.info().settings do
      MishkaCmsCoreWeb.Forms.GuardedKeys.keys(settings)
    else
      _none -> []
    end
  end

  @doc "Whether the kind chosen in the form is sent with a request, so it needs an address."
  @spec sent?(map()) :: boolean()
  def sent?(state) do
    case Plugins.fetch(
           :connection_kinds,
           MishkaAutomationWeb.FormState.value(state, :kind, "api_key")
         ) do
      {:ok, module} -> module.info().sends?
      :error -> true
    end
  end

  @doc ~s(The choices of "It ends"; an edit adds "As it is now".)
  @spec ends_options(map()) :: [{String.t(), String.t()}]
  def ends_options(state) do
    base = [
      {gettext("Never"), "never"},
      {gettext("In 30 days"), "30"},
      {gettext("In 90 days"), "90"},
      {gettext("In a year"), "365"}
    ]

    case state do
      %{mode: :update} -> [{gettext("As it is now"), "keep"} | base]
      _create -> base
    end
  end
end
