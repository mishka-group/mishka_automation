# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Dispatch.Ready do
  @moduledoc """
  Whether a machine may start agents by itself, and with what (#24, ADR 0077). Its runner decides, by what it
  said last (`MishkaAutomation.Coding.Machines.Hello`): no person switches it on. What is missing is one
  sentence, for the page of the machine and for who makes a task.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.{Coding, CodingMachine, CodingTask, HubClient, Plugins}
  alias MishkaAutomation.Coding.Dispatch.Prices
  alias MishkaAutomation.Coding.Machines.Price
  alias MishkaAutomation.Hub.Auth
  alias MishkaAutomation.Hub.Page.Facts

  @least_runner "0.0.1"
  @group "dev"
  @here ~w(localhost 127.0.0.1)

  @typedoc """
  What a machine starts agents with: its sandboxes that have a way out (`boxes`, of which `strict`), the model
  with its price, and the address of the hub.
  """
  @type t :: %{
          boxes: [String.t()],
          strict: [String.t()],
          strict?: boolean(),
          model: Prices.model(),
          hub: String.t()
        }

  @doc "What `machine` starts agents with, or what is missing. No query."
  @spec of(CodingMachine.t()) :: {:ok, t()} | {:error, String.t()}
  def of(machine) do
    with :ok <- hub_open(machine.site_id),
         :ok <- runner(machine),
         {:ok, boxes} <- boxes(machine),
         {:ok, name, maker} <- program(machine),
         {:ok, model} <- priced(machine, name, maker),
         {:ok, hub} <- hub_at(origin(machine.site_id)) do
      strict = for box <- Plugins.infos(:coding_boxes), box.module.info().strict?, do: box.key
      strict = Enum.filter(boxes, &(&1 in strict))
      {:ok, %{boxes: boxes, strict: strict, strict?: strict != [], model: model, hub: hub}}
    end
  end

  @doc """
  Whether a machine on `site_id` starts agents, for each kind that can: `:ok` when one is ready, else one
  sentence. It is what the first of them lacks, or that there is none. One query.
  """
  @spec kinds(String.t() | nil) :: %{
          runner: :ok | {:error, String.t()},
          server: :ok | {:error, String.t()}
        }
  def kinds(nil) do
    none = {:error, gettext("Pick a site to see its machines.")}
    %{runner: none, server: none}
  end

  def kinds(site_id) do
    machines =
      CodingMachine
      |> Ash.Query.filter(kind != :mcp and is_nil(unpaired_at) and not is_nil(key_hash))
      |> Ash.Query.sort(name: :asc)
      |> Ash.read!(tenant: site_id, authorize?: false)

    Map.new([:runner, :server], fn kind ->
      {kind, machines |> Enum.filter(&(&1.kind == kind)) |> among(kind)}
    end)
  end

  defp among([], :server),
    do: {:error, gettext("No server runner is paired. Pair one on the page Coding agents.")}

  defp among([], :runner),
    do:
      {:error, gettext("No machine with a runner is paired. Pair one on the page Coding agents.")}

  defp among(machines, _kind) do
    stands = Enum.map(machines, &{&1, stand(&1)})

    case Enum.find(stands, hd(stands), &(elem(&1, 1) == :ok)) do
      {_machine, :ok} ->
        :ok

      {machine, {:error, why}} ->
        {:error,
         said(gettext_noop("{$machine} is not ready. {$why}"), machine: machine.name, why: why)}
    end
  end

  defp stand(%{paused_at: %DateTime{}}), do: {:error, gettext("It is paused.")}
  defp stand(machine), do: with({:ok, _ready} <- of(machine), do: :ok)

  # An agent reads its task and hands it in through the hub, so without one it would only spend money.
  defp hub_open(site_id) do
    case Auth.closed_reason(site_id) do
      nil ->
        :ok

      :not_installed ->
        {:error,
         gettext(
           "Automation is not set up on this site yet, so its agent would have no tools. The Overview sets it up."
         )}

      _off ->
        {:error,
         gettext("Automation is turned off on this site, so its agent would have no tools.")}
    end
  end

  @doc "Whether the runner of `machine` is older than this site needs, or says no version."
  @spec old_runner?(CodingMachine.t()) :: boolean()
  def old_runner?(%{version: version}), do: older?(version, @least_runner)

  defp runner(machine) do
    if old_runner?(machine),
      do: {:error, gettext("Its runner is older than this site needs. Add the new one.")},
      else: :ok
  end

  defp boxes(%{boxes: []}),
    do:
      {:error,
       gettext("It has no sandbox to start: Docker does not run, or its image is missing.")}

  defp boxes(%{reach: reach}) do
    case for %{"box" => box, "to" => "listed"} <- reach, do: box do
      [] ->
        {:error,
         gettext(
           "Its sandbox has no way out: the image has no socat, or Docker runs in another machine."
         )}

      boxes ->
        {:ok, boxes}
    end
  end

  defp program(%{agent: key, programs: programs}) do
    with {:ok, agent} <- agent(key) do
      %{label: label} = info = agent.info()

      case Enum.find(programs, &(&1["agent"] == key)) do
        nil -> {:error, said(gettext_noop("Its image has no {$agent}."), agent: label)}
        program -> usable(program, label, info)
      end
    end
  end

  defp agent(key) do
    with {:ok, agent} <- Plugins.fetch(:coding_agents, key), true <- :push in agent.info().ways do
      {:ok, agent}
    else
      _started_by_a_person ->
        {:error, gettext("A runner cannot start its agent: only a person does.")}
    end
  end

  defp usable(program, label, %{least_version: least, maker: maker}) do
    cond do
      older?(program["version"], least) ->
        {:error,
         said(
           gettext_noop(
             "Its {$agent} is {$version}, and {$least} is the oldest that works here."
           ),
           agent: label,
           version: program["version"] || "?",
           least: least
         )}

      program["model"] in [nil, ""] ->
        {:error, said(gettext_noop("It names no model for {$agent}."), agent: label)}

      program["key"] != true ->
        {:error, said(gettext_noop("It has no key for {$model}."), model: program["model"])}

      true ->
        {:ok, program["model"], maker}
    end
  end

  defp older?(_version, nil), do: false

  defp older?(version, least) do
    case is_binary(version) && Version.parse(version) do
      {:ok, version} -> Version.compare(version, least) == :lt
      _unknown -> true
    end
  end

  defp priced(machine, name, maker) do
    case price(machine, name, maker) do
      nil -> {:error, no_price(name)}
      model -> {:ok, model}
    end
  end

  @doc "What `of/1` says of a machine that lacks nothing but the price of its model, `name`."
  @spec no_price(String.t() | nil) :: String.t()
  def no_price(name),
    do:
      said(
        gettext_noop(
          "No price is known for {$model}, so a limit in dollars can't be kept. Type it in the settings of the machine, or say there that it costs nothing."
        ),
        model: name
      )

  defp price(machine, name, maker) do
    case Price.of(machine) do
      nil -> Prices.of(name, maker)
      said -> Prices.typed(said, maker)
    end
  end

  @doc """
  The model `machine` names with its price, whether a person said that (`typed?`) or the price list; nil when it
  names none, or one with no price. No query.
  """
  @spec model(CodingMachine.t()) :: Prices.model() | nil
  def model(machine) do
    maker =
      case Plugins.fetch(:coding_agents, machine.agent) do
        {:ok, agent} -> agent.info().maker
        :error -> nil
      end

    with name when is_binary(name) <- Price.model(machine), do: price(machine, name, maker)
  end

  @doc """
  The address of the hub an agent calls for a site at `origin`. The token of its task goes there, so it is https,
  and http only on this computer.
  """
  @spec hub_at(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def hub_at(origin) do
    case URI.parse(origin) do
      %{scheme: "https", host: <<_, _::binary>>} ->
        {:ok, Facts.address(origin, @group)}

      %{scheme: "http", host: host} when is_binary(host) ->
        if host in @here or String.ends_with?(host, ".localhost"),
          do: {:ok, Facts.address(origin, @group)},
          else: {:error, no_https()}

      _no_address ->
        {:error, no_https()}
    end
  end

  defp no_https,
    do: gettext("This site has no https address, so a runner's agent can't be sent to it.")

  defp said(text, bindings), do: plain("default", text, bindings)

  @doc "The address of `site_id`, as its own pages name it."
  @spec origin(String.t()) :: String.t()
  def origin(site_id), do: Facts.origin(site_id)

  @doc "The US dollars `task` may cost at most, over all its attempts: its own limit, else the site's."
  @spec limit(CodingTask.t()) :: float()
  def limit(%{budget: %Decimal{} = budget}), do: Decimal.to_float(budget)
  def limit(%{site_id: site_id}), do: Coding.settings(site_id).dollars / 1

  ## Whom its agent acts as

  @doc """
  The hub client the agent of `machine` calls the site's tools as, for its owner, or for who paired it when
  it has none. It is made once and renewed when it ended or the owner changed; one a person revoked
  stays so until the machine gets a new key. Two to four reads.
  """
  @spec client(CodingMachine.t()) :: {:ok, HubClient.t()} | {:error, String.t()}
  def client(machine) do
    person_id = machine.owner_id || machine.made_by_id

    case kept(machine) do
      %{revoked_at: %DateTime{}} ->
        {:error, gettext("What its agent signs in with was revoked. Give the machine a new key.")}

      %{user_id: ^person_id} = client ->
        if DateTime.after?(client.ends_at, DateTime.utc_now()),
          do: allowed(client),
          else: made(machine, person_id)

      _none_or_another_person ->
        made(machine, person_id)
    end
  end

  defp kept(%{hub_client_id: nil}), do: nil

  defp kept(machine) do
    Ash.get!(HubClient, machine.hub_client_id,
      tenant: machine.site_id,
      authorize?: false,
      not_found_error?: false
    )
  end

  defp made(_machine, nil), do: {:error, nobody()}

  defp made(machine, person_id) do
    [HubClient, CodingMachine]
    |> Ash.transact(fn ->
      with {:ok, client} <- write(machine, person_id),
           {:ok, _machine} <- bound(machine, client),
           do: {:ok, client}
    end)
    |> case do
      {:ok, {:ok, client}} -> allowed(client)
      {:ok, client} -> allowed(client)
      {:error, _refused} -> {:error, nobody()}
    end
  end

  defp write(machine, person_id) do
    given = %{
      name: String.slice(to_string(machine.name), 0, 80),
      group: @group,
      user_id: person_id,
      made_by_id: person_id
    }

    HubClient
    |> Changeset.for_create(:for_runner, given, tenant: machine.site_id, authorize?: false)
    |> Ash.create()
  end

  defp bound(machine, client) do
    machine
    |> Changeset.for_update(:sign_in_as, %{hub_client_id: client.id},
      tenant: machine.site_id,
      authorize?: false
    )
    |> Ash.update()
  end

  defp allowed(client) do
    case Auth.caller_of(client) do
      {:ok, _caller} -> {:ok, client}
      {:error, _not_allowed} -> {:error, nobody()}
    end
  end

  defp nobody do
    gettext(
      "Its owner may not use the tools of this site. Give the machine an owner who works on it."
    )
  end
end
