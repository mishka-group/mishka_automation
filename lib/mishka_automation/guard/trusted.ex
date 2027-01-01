# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.Trusted do
  @moduledoc """
  The sources a site trusts (ADR 0100): a connection (`MishkaAutomation.Connection`) and a signed webhook
  (`MishkaAutomation.Trigger`) whose words count as the site's own (`MishkaAutomation.Guard.Words.strangers/1`), because a
  person who may change Automation's settings said so (`:trust`, `:untrust`).

    * A connection only over https, and only for an answer from its own host: one that came by a redirect to another
      is a stranger's.
    * A webhook only when it checks a signature. A secret in its address ends up in the logs of others.

  Trust falls by itself when the address of the connection changes, when the webhook's check is loosened, and when its
  workflow goes back to an earlier version or the webhook is brought back. What a template, an import or a copy makes is not
  trusted. A run that began keeps what it was handed.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Connection, StepType, Trigger}

  @typedoc "The trusted sources a definition names: connections by name, in small letters, and starts by key, each with its name."
  @type t :: %{connections: %{String.t() => String.t()}, starts: %{String.t() => String.t()}}

  @none %{connections: %{}, starts: %{}}

  @doc "No trusted source."
  @spec none() :: t()
  def none, do: @none

  @doc "The name of `source`, a connection or a trigger, when the site trusts it, or nil."
  @spec name(map()) :: String.t() | nil
  def name(%Connection{trusted_at: %DateTime{}, name: name}), do: to_string(name)
  def name(%{trusted_at: %DateTime{}, title: title}), do: title
  def name(_untrusted), do: nil

  @doc """
  Whether `source`, a connection or a trigger, may be trusted at all, or the sentence that says why not.

      iex> MishkaAutomation.Guard.Trusted.may(%MishkaAutomation.Trigger{type: "webhook", settings: %{"verify" => "hmac_sha256"}})
      :ok
      iex> MishkaAutomation.Guard.Trusted.may(%MishkaAutomation.Connection{base_url: "https://erp.example"})
      :ok
  """
  @spec may(map()) :: :ok | {:error, String.t()}
  def may(%Connection{base_url: "https://" <> _host}), do: :ok

  def may(%Connection{}),
    do:
      {:error,
       gettext(
         "Only a connection that is sent over https can be trusted: its answers come from its own address."
       )}

  def may(%{type: "webhook", settings: %{"verify" => "hmac_sha256"}}), do: :ok

  def may(_trigger),
    do:
      {:error,
       gettext(
         "Only a webhook that checks a signature can be trusted. Anybody who learns its address can call the others."
       )}

  @doc """
  The trusted sources `definition` (string keys) names on the site `site_id`, its starts those of the workflow
  `workflow_id` (nil for one that is not kept yet). One read for its connections and one for its webhooks, each only when it
  names one that may be trusted (`may/1`).
  """
  @spec of(map(), String.t() | nil, String.t() | nil) :: t()
  def of(definition, site_id, workflow_id) when is_binary(site_id) do
    names =
      for step <- List.wrap(definition["steps"]),
          name = StepType.through(step),
          uniq: true,
          do: String.downcase(name)

    signed? =
      definition["triggers"]
      |> List.wrap()
      |> Enum.any?(&(may(%{type: &1["type"], settings: &1["settings"]}) == :ok))

    %{
      connections: connections(names, site_id),
      starts: if(signed?, do: starts(workflow_id, site_id), else: %{})
    }
  end

  def of(_definition, _no_site, _workflow_id), do: @none

  defp connections([], _site_id), do: %{}

  defp connections(names, site_id) do
    Connection
    |> Ash.Query.filter(name in ^names and not is_nil(trusted_at))
    |> Ash.Query.select([:id, :name])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Map.new(&{&1.name |> to_string() |> String.downcase(), to_string(&1.name)})
  end

  defp starts(nil, _site_id), do: %{}

  defp starts(workflow_id, site_id) do
    Trigger
    |> Ash.Query.filter(
      workflow_id == ^workflow_id and from_draft == true and is_nil(removed_at) and
        not is_nil(trusted_at)
    )
    |> Ash.Query.select([:id, :start_key, :title])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Map.new(&{&1.start_key, &1.title})
  end
end
