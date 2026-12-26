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
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Settings.Channels
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Run.Words

  @look [:refused, :failed, :ends_soon, :ended]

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
  The tile of a connection's row: rose with a warning while it is refused, failed or ended, grey with a
  pause while it is paused, else the colour and icon of its service (`service/2`).
  """
  @spec look_of(map(), [Channels.Channel.t()]) :: %{tone: atom(), icon: String.t()}
  def look_of(%{health: health}, _channels) when health in [:refused, :failed, :ended],
    do: %{tone: :r, icon: "warn"}

  def look_of(%{health: :paused}, _channels), do: %{tone: :n, icon: "pause"}

  def look_of(connection, channels),
    do: connection |> service(channels) |> Map.take([:tone, :icon])

  @doc """
  What a connection is for, as the Kind cell of its row says it: "Model provider" when a model
  provider signs in with it, "Chat channel" or "OAuth app" when one of `channels` (the platforms
  installed plugins add, `MishkaAutomation.Settings.Channels.all/0`) does, "Chat channel" when a channel the site made
  itself sends with it (`for_channel`), else "Webhook secret"
  or "HTTP key" by how it signs in. Its page names how it signs in instead (`kind_label/1`).
  """
  @spec service(map(), [Channels.Channel.t()]) :: %{
          label: String.t(),
          tone: atom(),
          icon: String.t()
        }
  def service(%{name: name} = connection, channels) do
    name = to_string(name)

    cond do
      is_binary(Map.get(connection, :model_provider)) ->
        %{label: gettext("Model provider"), tone: :a, icon: "spark"}

      channel = Channels.of_connection(channels, name) ->
        channel_service(channel.service)

      Map.get(connection, :for_channel) == true ->
        channel_service(:chat)

      Map.get(connection, :kind) == "webhook_secret" ->
        %{label: gettext("Webhook secret"), tone: :g, icon: "link"}

      true ->
        %{label: gettext("HTTP key"), tone: :n, icon: "key"}
    end
  end

  defp channel_service(:oauth_app), do: %{label: gettext("OAuth app"), tone: :b, icon: "git"}
  defp channel_service(_chat), do: %{label: gettext("Chat channel"), tone: :l, icon: "chat"}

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
      minutes < 1 ->
        gettext("just now")

      minutes < 60 ->
        gettext(
          ".input {$count :number}\n.match $count\none {{1 min ago}}\n* {{{$count} min ago}}",
          count: minutes
        )

      days == 0 ->
        Calendar.strftime(at, "%H:%M")

      days == 1 ->
        gettext("yesterday")

      true ->
        gettext(
          ".input {$count :number}\n.match $count\none {{1 day ago}}\n* {{{$count} days ago}}",
          count: days
        )
    end
  end

  @doc """
  A moment as a connection's page says it in the time zone of its site: the time of a call of today,
  with its day before it when it was another day ("21 Oct 14:32").
  """
  @spec when_text(DateTime.t(), String.t() | nil) :: String.t()
  def when_text(at, zone) do
    local = Words.local(at, zone)
    today = DateTime.utc_now() |> Words.local(zone) |> DateTime.to_date()

    case Date.compare(DateTime.to_date(local), today) do
      :eq -> Calendar.strftime(local, "%H:%M")
      _other -> Calendar.strftime(local, "%d %b %H:%M")
    end
  end

  @doc """
  The health pill of a connection, as `Components.pill/1` draws it: Healthy, "Not tested yet",
  "Refused since 12:45" (`when_text/2`), "Test failed", Ended, Paused, or "Ends in 6 days".
  """
  @spec health_entry(map()) :: map()
  def health_entry(%{health: :refused, refused_at: %DateTime{} = at} = connection) do
    zone = connection |> Map.get(:site_id) |> RunList.zone()
    entry(:bad, gettext("Refused since {$time}", time: when_text(at, zone)))
  end

  def health_entry(%{health: health, ends_at: ends_at}), do: health_entry(health, ends_at)

  @doc "The pill of a health, as `Components.pill/1` draws it."
  @spec health_entry(atom(), DateTime.t() | nil) :: map()
  def health_entry(:ok, _ends_at), do: entry(:ok, gettext("Healthy"))
  def health_entry(:untested, _ends_at), do: entry(:mute, gettext("Not tested yet"))
  def health_entry(:failed, _ends_at), do: entry(:bad, gettext("Test failed"))
  def health_entry(:refused, _ends_at), do: entry(:bad, gettext("Refused"))
  def health_entry(:ended, _ends_at), do: entry(:bad, gettext("Ended"))
  def health_entry(:paused, _ends_at), do: entry(:mute, gettext("Paused"))

  def health_entry(:ends_soon, ends_at) do
    days = max(DateTime.diff(ends_at, DateTime.utc_now(), :day), 0)

    entry(
      :warn,
      gettext(
        ".input {$count :number}\n.match $count\none {{Ends in 1 day}}\n* {{Ends in {$count} days}}",
        count: days
      )
    )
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
    with {:ok, module} <- chosen_kind(state),
         settings when not is_nil(settings) <- module.info().settings do
      labels = said(module, :labels, %{})

      for key <- MishkaCmsCoreWeb.Forms.GuardedKeys.keys(settings),
          do: Keyword.update!(key, :label, &Map.get(labels, key[:name], &1))
    else
      _none -> []
    end
  end

  @doc "What the kind chosen in the form says under its keys (`c:MishkaAutomation.ConnectionKind.setup_note/0`)."
  @spec option_note(map()) :: String.t() | nil
  def option_note(state) do
    case chosen_kind(state) do
      {:ok, module} -> said(module, :setup_note, nil)
      :error -> nil
    end
  end

  defp chosen_kind(state),
    do:
      Plugins.fetch(
        :connection_kinds,
        MishkaAutomationWeb.FormState.value(state, :kind, "api_key")
      )

  defp said(module, words, default) do
    case function_exported?(module, words, 0) do
      true -> apply(module, words, [])
      false -> default
    end
  end

  @doc "Whether the kind chosen in the form is sent with a request, so it needs an address."
  @spec sent?(map()) :: boolean()
  def sent?(state) do
    case chosen_kind(state) do
      {:ok, module} -> module.info().sends?
      :error -> true
    end
  end

  @doc """
  The choices of "It ends"; an edit adds "As it is now", and so does a form whose default is to keep
  it (Replace the secret of a connection that still has a while to go).
  """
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
      %{defaults: %{ends_in: "keep"}} -> [{gettext("As it is now"), "keep"} | base]
      _create -> base
    end
  end

  @doc ~s(The choices of "Who may use it": the site's people, a few projects, or only the person who added it.)
  @spec who_options() :: [{String.t(), String.t()}]
  def who_options do
    [
      {gettext("Everyone on the site"), "site"},
      {gettext("People of these projects"), "projects"},
      {gettext("Only me"), "owner"}
    ]
  end

  @doc ~s(Whether "Who may use it" names projects in the form, so their picker shows.)
  @spec names_projects?(map()) :: boolean()
  def names_projects?(state),
    do: to_string(MishkaAutomationWeb.FormState.value(state, :who, "site")) == "projects"

  @doc "The plain words of a connection's `who`, for its page."
  @spec who_text(atom()) :: String.t()
  def who_text(:projects), do: gettext("People of these projects")
  def who_text(:owner), do: gettext("Only the person who added it")
  def who_text(_site), do: gettext("Everyone on the site")
end
