# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.ConnectionCells do
  @moduledoc """
  What the connections' gervaz table and form draw (`MishkaAutomation.Resources.Fragments.ConnectionAdmin`):
  the cells of a row (name with its icon, kind, "sealed ••••", last used, health pill), the counts
  of the All / Needs a look / Paused switch, and the choices of the form.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.{Components, Design}
  alias MishkaCmsCoreWeb.Templates.SiteCell

  @look [:refused, :ends_soon, :ended]

  @doc "The healths the Needs a look switch shows."
  @spec look() :: [atom()]
  def look, do: @look

  @doc """
  The name cell: its key icon, its name, what it is for and, for a master on All sites, its site's
  chip.
  """
  @spec name(map(), map()) :: Phoenix.LiveView.Rendered.t()
  def name(record, state) do
    assigns = %{
      name: to_string(record.name),
      description: record.description,
      id: record.id,
      site: site(SiteCell.shown?(state), record)
    }

    ~H"""
    <span class="flex min-w-0 items-center gap-2.5" data-testid={"connection-#{@id}"}>
      <span class="flex size-8 flex-none items-center justify-center rounded-[10px] bg-[#f2f1fc] text-[#4f4bcc]">
        <Components.glyph name="key" size={15} />
      </span>
      <span class="flex min-w-0 flex-col">
        <span class="flex min-w-0 items-center gap-1.5">
          <span class="truncate text-[13px] font-bold text-[#17161a]">{@name}</span>
          <Components.site_label :if={@site} name={@site} testid="connection-site" />
        </span>
        <span :if={@description} class="truncate text-[11.5px] font-medium text-[#6f6d68]">
          {@description}
        </span>
      </span>
    </span>
    """
  end

  defp site(true, record) do
    case SiteCell.name(record) do
      "" -> nil
      name -> name
    end
  end

  defp site(false, _record), do: nil

  @doc "The kind cell: the label of the connection's kind, or its key when no plugin knows it now."
  @spec kind(String.t()) :: Phoenix.LiveView.Rendered.t()
  def kind(key) do
    assigns = %{label: kind_label(key)}

    ~H"""
    <span class="rounded-full bg-[#f6f5f1] px-2.5 py-1 text-[11px] font-bold text-[#3a382f]">
      {@label}
    </span>
    """
  end

  @doc "The label of the kind `key`."
  @spec kind_label(String.t()) :: String.t()
  def kind_label(key) do
    case Plugins.fetch(:connection_kinds, key) do
      {:ok, module} -> module.info().label
      :error -> key
    end
  end

  @doc "The secret cell: the secret is never shown, only that it is sealed."
  @spec sealed(term()) :: Phoenix.LiveView.Rendered.t()
  def sealed(_value) do
    assigns = %{}

    ~H"""
    <span class="font-mono text-[12px] font-semibold text-[#6f6d68]">
      {gettext("sealed")} ••••
    </span>
    """
  end

  @doc "The last-used cell."
  @spec last_used(DateTime.t() | nil) :: Phoenix.LiveView.Rendered.t()
  def last_used(at) do
    assigns = %{text: last_used_text(at)}

    ~H"""
    <span class="text-[12px] font-medium text-[#6f6d68]">{@text}</span>
    """
  end

  defp last_used_text(nil), do: gettext("never yet")

  defp last_used_text(at) do
    case DateTime.diff(DateTime.utc_now(), at, :minute) do
      minutes when minutes < 1 ->
        gettext("just now")

      minutes when minutes < 60 ->
        ngettext("1 minute ago", "%{count} minutes ago", minutes)

      minutes when minutes < 1440 ->
        ngettext("1 hour ago", "%{count} hours ago", div(minutes, 60))

      minutes ->
        ngettext("1 day ago", "%{count} days ago", div(minutes, 1440))
    end
  end

  @doc "The health cell: Healthy, Ends in N days (amber), Refused (rose), Ended, Paused."
  @spec health(map()) :: Phoenix.LiveView.Rendered.t()
  def health(record) do
    assigns = %{entry: health_entry(record.health, record.ends_at), id: record.id}

    ~H"""
    <Components.pill entry={@entry} testid={"connection-health-#{@id}"} />
    """
  end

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
