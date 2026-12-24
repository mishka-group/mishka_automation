# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Workspace do
  @moduledoc """
  The rules of the box a site's code runs in (#24, #40, "Workspace rules"): the box of a new run, a
  setting of the plugin (`MishkaAutomation.Coding.settings/1`), and the names it may reach
  (`MishkaAutomation.CodingHostChange`). They go out signed with the work, so what runs keeps the
  list it started with.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Coding, CodingHostChange, Plugins}
  alias MishkaAutomation.Settings.{PluginSettings, StandIns}

  @first ~w(hex.pm repo.hex.pm builds.hex.pm github.com)
  @most 200
  # Names that mean the machine itself or its own network.
  @inside ~w(localhost local internal lan home corp intranet arpa)

  @doc "How many hosts a list may hold."
  @spec most() :: pos_integer()
  def most, do: @most

  @doc """
  The only names a box of `site_id` may reach, each exact: a name never opens the ones under it.
  For nil, All sites' list, which every site starts from. One read.
  """
  @spec hosts(String.t() | nil) :: [String.t()]
  def hosts(site_id) do
    {all, own} =
      CodingHostChange
      |> Ash.Query.for_read(:standing, %{site_id: site_id}, authorize?: false)
      |> Ash.read!(authorize?: false)
      |> Enum.split_with(&is_nil(&1.site_id))

    Enum.reduce(all ++ own, @first, fn
      %{allowed: true, host: host}, hosts -> if(host in hosts, do: hosts, else: hosts ++ [host])
      %{host: host}, hosts -> List.delete(hosts, host)
    end)
  end

  @doc """
  A host as the list keeps it, or the sentence that says why it is none.

      iex> host(" Registry.npmjs.org ")
      {:ok, "registry.npmjs.org"}

      iex> {:error, _sentence} = host("https://registry.npmjs.org/pkg")
      iex> {:error, _sentence} = host("10.0.0.7")
      iex> {:error, _sentence} = host("db.internal")
  """
  @spec host(term()) :: {:ok, String.t()} | {:error, String.t()}
  def host(text) when is_binary(text) do
    host = text |> String.trim() |> String.downcase()

    cond do
      byte_size(host) > 253 or not name?(host) ->
        {:error, gettext("A host name, like registry.npmjs.org. No address, no path.")}

      host |> String.split(".") |> List.last() |> Kernel.in(@inside) ->
        {:error, gettext("This name is of an inner network. The box may reach only public ones.")}

      true ->
        {:ok, host}
    end
  end

  def host(_none),
    do: {:error, gettext("A host name, like registry.npmjs.org. No address, no path.")}

  # Parts of letters, digits and dashes, and a last part of letters: so no address of numbers, no
  # port, no path, no wildcard, and no name without a dot.
  defp name?(host) do
    Regex.match?(
      ~r/\A(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])\z/,
      host
    )
  end

  @doc "Puts `host` on the list of `site_id` (nil: All sites), with why, as `actor`."
  @spec allow(String.t(), String.t(), String.t() | nil, map()) ::
          {:ok, CodingHostChange.t()} | {:error, Ash.Error.t()}
  def allow(host, why, site_id, actor),
    do: change(:allow, %{host: host, why: why}, site_id, actor)

  @doc "Takes `host` off the list of `site_id` (nil: All sites), as `actor`."
  @spec refuse(String.t(), String.t() | nil, map()) ::
          {:ok, CodingHostChange.t()} | {:error, Ash.Error.t()}
  def refuse(host, site_id, actor), do: change(:refuse, %{host: host}, site_id, actor)

  defp change(action, params, site_id, actor) do
    CodingHostChange
    |> Ash.Changeset.for_create(action, params, actor: actor, tenant: site_id)
    |> Ash.create()
  end

  @doc "The boxes to choose from, with the one a new run of `site_id` starts in as `picked`."
  @spec boxes(String.t() | nil) :: %{picked: String.t(), all: [map()]}
  def boxes(site_id),
    do: %{picked: Coding.settings(site_id).box, all: Plugins.infos(:coding_boxes)}

  @doc "Sets the box a new run starts in, as `actor`; the plugin's other settings stay."
  @spec pick_box(String.t(), String.t() | nil, map()) :: {:ok, map()} | {:error, term()}
  def pick_box(box, site_id, actor) do
    values = Coding.plugin() |> PluginSettings.read(site_id) |> Map.put("box", box)

    case Plugins.fetch(:coding_boxes, box) do
      {:ok, _box} -> StandIns.save_plugin_settings(actor, site_id, Coding.plugin(), values)
      :error -> {:error, :unknown}
    end
  end
end
